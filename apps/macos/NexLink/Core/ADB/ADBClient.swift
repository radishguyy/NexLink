import Foundation

/// Properties queried from a connected Android device via `adb shell getprop`.
public struct ADBDeviceProperties: Sendable, Equatable {
    public let manufacturer: String
    public let brand: String?
    public let model: String
    public let marketName: String?
    public let androidVersion: String
    public let sdkLevel: String?
    public let hardwareSerial: String?

    public var displayName: String {
        if let marketName, !marketName.isEmpty {
            return marketName
        }
        if !manufacturer.isEmpty, manufacturer != "Unknown", !model.lowercased().hasPrefix(manufacturer.lowercased()) {
            return "\(manufacturer) \(model)"
        }
        return model.isEmpty ? "Android Device" : model
    }
}

/// Safe, testable ADB abstraction layer.
/// Uses explicit argument arrays and timeouts; never constructs shell strings.
public actor ADBClient {
    private let runner: any ProcessExecuting
    private let locator: ADBExecutableLocator
    private var customExecutablePath: String?

    public init(
        runner: any ProcessExecuting = ProcessRunner(),
        locator: ADBExecutableLocator = ADBExecutableLocator(),
        customExecutablePath: String? = nil
    ) {
        self.runner = runner
        self.locator = locator
        self.customExecutablePath = customExecutablePath
    }

    public func setCustomExecutablePath(_ path: String?) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customExecutablePath = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public func executablePath() throws -> String {
        try locator.locate(customPath: customExecutablePath)
    }

    public func version(timeout: TimeInterval = 5.0) async throws -> ADBVersionInfo {
        let result = try await execute(["version"], timeout: timeout, commandLabel: "version")
        guard result.succeeded else {
            throw ADBError.commandFailed(command: "version", message: cleanedError(from: result))
        }
        return ADBOutputParser.parseVersion(result.stdout)
    }

    public func listDeviceListings(timeout: TimeInterval = 10.0) async throws -> [ADBDeviceListing] {
        let result = try await execute(["devices", "-l"], timeout: timeout, commandLabel: "devices -l")
        guard result.succeeded else {
            let detail = cleanedError(from: result)
            if detail.lowercased().contains("cannot connect to daemon") || detail.lowercased().contains("server") {
                throw ADBError.serverUnavailable(detail)
            }
            throw ADBError.commandFailed(command: "devices -l", message: detail)
        }
        return ADBOutputParser.parseDevicesList(result.stdout)
    }

    /// Enumerates all connected/visible ADB devices and enriches connected ones with `getprop` metadata.
    public func enumerateDevices(timeout: TimeInterval = 10.0) async throws -> [Device] {
        let listings = try await listDeviceListings(timeout: timeout)
        let now = Date()
        var devices: [Device] = []

        for listing in listings {
            var device = Device(
                id: "adb:\(listing.serial)",
                name: listing.model ?? listing.serial,
                manufacturer: "Unknown",
                model: listing.model ?? listing.product ?? "Unknown",
                platform: .android,
                osVersion: "Unknown",
                connectionType: listing.transport,
                connectionState: listing.state,
                lastSeen: now,
                adbSerial: listing.serial,
                activeLayers: [.adbConnection],
                endpointHost: listing.endpointHost,
                endpointPort: listing.endpointPort
            )

            if listing.state == .connected {
                if let props = try? await fetchProperties(for: listing.serial, timeout: 5.0) {
                    device.manufacturer = props.manufacturer
                    device.model = props.model
                    device.name = props.displayName
                    device.hardwareSerial = props.hardwareSerial
                    device.osVersion = props.androidVersion.hasPrefix("Android ")
                        ? props.androidVersion
                        : "Android \(props.androidVersion)"
                }
            } else if listing.state == .unauthorized {
                device.lastError = "Awaiting debugging authorization on device."
            } else if listing.state == .offline {
                device.lastError = "Device reported offline by ADB."
            }

            devices.append(device)
        }

        return devices
    }

    public func fetchProperties(for serial: String, timeout: TimeInterval = 5.0) async throws -> ADBDeviceProperties {
        let validatedSerial = try InputValidator.validateSerial(serial)

        async let manufacturerRaw = getProp("ro.product.manufacturer", serial: validatedSerial, timeout: timeout)
        async let brandRaw = getProp("ro.product.brand", serial: validatedSerial, timeout: timeout)
        async let modelRaw = getProp("ro.product.model", serial: validatedSerial, timeout: timeout)
        async let marketNameRaw = getProp("ro.product.marketname", serial: validatedSerial, timeout: timeout)
        async let osRaw = getProp("ro.build.version.release", serial: validatedSerial, timeout: timeout)
        async let sdkRaw = getProp("ro.build.version.sdk", serial: validatedSerial, timeout: timeout)
        async let hwSerialRaw = getProp("ro.serialno", serial: validatedSerial, timeout: timeout)

        let manufacturer = (try await manufacturerRaw).nonEmpty ?? "Unknown"
        let brand = (try await brandRaw).nonEmpty
        let model = (try await modelRaw).nonEmpty ?? "Unknown"
        let marketName = (try await marketNameRaw).nonEmpty
        let osVersion = (try await osRaw).nonEmpty ?? "Unknown"
        let sdk = (try await sdkRaw).nonEmpty
        let hwSerial = (try await hwSerialRaw).nonEmpty

        return ADBDeviceProperties(
            manufacturer: manufacturer,
            brand: brand,
            model: model,
            marketName: marketName,
            androidVersion: osVersion,
            sdkLevel: sdk,
            hardwareSerial: hwSerial
        )
    }

    /// Pairs with an Android Wireless Debugging endpoint using a distinct pairing port and 6-digit code.
    /// Never logs or persists the pairing code.
    public func pair(request: WirelessPairingRequest, timeout: TimeInterval = 20.0) async throws -> String {
        let result = try await execute(
            ["pair", request.endpoint.addressString, request.pairingCode],
            timeout: timeout,
            commandLabel: "pair \(request.endpoint.addressString)"
        )

        if ADBOutputParser.isPairingSuccessful(
            output: result.stdout,
            stderr: result.stderr,
            exitCode: result.exitCode
        ) {
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let detail = cleanedError(from: result)
        throw ADBError.pairingFailed(detail.isEmpty ? "Pairing was rejected by device." : detail)
    }

    /// Connects to an Android Wireless Debugging connection port (distinct from the pairing port).
    public func connect(endpoint: WirelessEndpoint, timeout: TimeInterval = 15.0) async throws -> String {
        let result = try await execute(
            ["connect", endpoint.addressString],
            timeout: timeout,
            commandLabel: "connect \(endpoint.addressString)"
        )

        if ADBOutputParser.isConnectionSuccessful(
            output: result.stdout,
            stderr: result.stderr,
            exitCode: result.exitCode
        ) {
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let detail = cleanedError(from: result)
        throw ADBError.connectionFailed(detail.isEmpty ? "Unable to reach \(endpoint.addressString)." : detail)
    }

    public func disconnect(serial: String, timeout: TimeInterval = 10.0) async throws -> String {
        let validatedSerial = try InputValidator.validateSerial(serial)
        let result = try await execute(
            ["disconnect", validatedSerial],
            timeout: timeout,
            commandLabel: "disconnect \(validatedSerial)"
        )

        if ADBOutputParser.isDisconnectionSuccessful(
            output: result.stdout,
            stderr: result.stderr,
            exitCode: result.exitCode
        ) {
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let detail = cleanedError(from: result)
        throw ADBError.disconnectionFailed(detail.isEmpty ? "Could not disconnect \(validatedSerial)." : detail)
    }

    private func getProp(_ key: String, serial: String, timeout: TimeInterval) async throws -> String {
        let result = try await execute(
            ["-s", serial, "shell", "getprop", key],
            timeout: timeout,
            commandLabel: "getprop \(key)"
        )
        guard result.succeeded else {
            return ""
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func execute(_ arguments: [String], timeout: TimeInterval, commandLabel: String) async throws -> ProcessResult {
        let path = try locator.locate(customPath: customExecutablePath)
        let redacted = NexLinkLogger.redactedArguments(arguments)
        NexLinkLogger.adb.debug("Running adb \(redacted, privacy: .public)")

        do {
            return try await runner.run(executablePath: path, arguments: arguments, timeout: timeout)
        } catch let error as ProcessRunnerError {
            switch error {
            case .timedOut(let seconds):
                throw ADBError.timeout(command: commandLabel, seconds: seconds)
            case .cancelled:
                throw ADBError.cancelled
            case .executableNotFound:
                throw ADBError.executableNotFound(searchedPaths: [path])
            case .launchFailed(let message):
                throw ADBError.serverUnavailable(message)
            case .nonZeroExit(_, let stderr):
                throw ADBError.commandFailed(command: commandLabel, message: stderr)
            }
        }
    }

    private func cleanedError(from result: ProcessResult) -> String {
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderr.isEmpty { return stderr }
        return stdout
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
