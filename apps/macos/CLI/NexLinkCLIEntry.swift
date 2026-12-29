import Foundation
import NexLinkCore

@main
struct NexLinkCLIEntry {
    static func main() async {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let invocation: CLIParser.ParsedInvocation
        do {
            invocation = try CLIParser.parse(arguments: rawArgs)
        } catch {
            printError(error.localizedDescription)
            exit(2)
        }

        let client = ADBClient(customExecutablePath: invocation.customADBPath)
        let scrcpyLocator = ScrcpyExecutableLocator()

        switch invocation.command {
        case .help:
            print(CLIParser.usageText)
            exit(0)

        case .doctor(let json):
            let exitCode = await runDoctor(
                client: client,
                scrcpyLocator: scrcpyLocator,
                customScrcpyPath: invocation.customScrcpyPath,
                json: json
            )
            exit(exitCode)

        case .adbVersion(let json):
            let exitCode = await runADBVersion(client: client, json: json)
            exit(exitCode)

        case .devices(let watch, let json):
            let exitCode = await runDevices(client: client, watch: watch, json: json)
            exit(exitCode)

        case .wifiPair(let host, let port, let providedCode):
            let exitCode = await runWifiPair(client: client, host: host, port: port, providedCode: providedCode)
            exit(exitCode)

        case .wifiConnect(let host, let port):
            let exitCode = await runWifiConnect(client: client, host: host, port: port)
            exit(exitCode)

        case .wifiDisconnect(let serial):
            let exitCode = await runWifiDisconnect(client: client, serial: serial)
            exit(exitCode)

        case .sessionConnect(let host, let port, let allowPairing):
            let exitCode = await runSessionConnect(host: host, port: port, allowPairing: allowPairing)
            exit(exitCode)

        case .fileSend(let host, let port, let filePath):
            let exitCode = await runFileSend(host: host, port: port, filePath: filePath)
            exit(exitCode)

        case .mirror(let serial, let config):
            let exitCode = await runMirror(
                serial: serial,
                config: config,
                client: client,
                scrcpyLocator: scrcpyLocator,
                customScrcpyPath: invocation.customScrcpyPath
            )
            exit(exitCode)

        case .diagnostics(let json):
            let exitCode = await runDiagnostics(
                client: client,
                scrcpyLocator: scrcpyLocator,
                customScrcpyPath: invocation.customScrcpyPath,
                json: json
            )
            exit(exitCode)
        }
    }

    private struct DoctorReport: Codable {
        let platform: String
        let architecture: String
        let osVersion: String
        let adbAvailable: Bool
        let adbPath: String?
        let adbVersion: String?
        let adbPlatformToolsVersion: String?
        let scrcpyAvailable: Bool
        let scrcpyPath: String?
        let scrcpyVersion: String?
        let connectedDeviceCount: Int
        let status: String
        let notes: [String]
    }

    private struct DiagnosticsReport: Codable {
        let timestamp: String
        let architecture: String
        let osVersion: String
        let adbPath: String?
        let adbVersion: ADBVersionInfo?
        let scrcpyPath: String?
        let scrcpyVersion: String?
        let bonjourServiceType: String
        let devices: [Device.SchemaSnapshot]
        let errors: [String]
    }

    private static func inspectScrcpy(
        locator: ScrcpyExecutableLocator,
        customPath: String?
    ) async -> (path: String?, version: String?, error: String?) {
        do {
            let path = try locator.locate(customPath: customPath)
            let runner = ProcessRunner()
            let result = try await runner.run(executablePath: path, arguments: ["--version"], timeout: 5.0)
            let info = ScrcpyExecutableLocator.parseVersion(result.stdout, executablePath: path)
            return (path, info.version, nil)
        } catch {
            return (nil, nil, error.localizedDescription)
        }
    }

    private static func runDoctor(
        client: ADBClient,
        scrcpyLocator: ScrcpyExecutableLocator,
        customScrcpyPath: String?,
        json: Bool
    ) async -> Int32 {
        let arch = currentArchitecture()
        let osVersion = cleanOSVersion()
        var notes: [String] = []
        var adbPath: String?
        var versionInfo: ADBVersionInfo?
        var deviceCount = 0

        do {
            adbPath = try await client.executablePath()
            versionInfo = try await client.version()
            let listings = try await client.listDeviceListings()
            deviceCount = listings.filter { $0.state == .connected }.count
            if listings.isEmpty {
                notes.append("No Android devices currently attached via ADB.")
            }
            let unauthorized = listings.filter { $0.state == .unauthorized }.count
            if unauthorized > 0 {
                notes.append("\(unauthorized) device(s) awaiting debugging authorization.")
            }
        } catch {
            notes.append(error.localizedDescription)
        }

        let scrcpy = await inspectScrcpy(locator: scrcpyLocator, customPath: customScrcpyPath)
        if let scrcpyError = scrcpy.error {
            notes.append("scrcpy unavailable (mirroring disabled): \(scrcpyError)")
        }

        let healthy = adbPath != nil && versionInfo != nil
        let report = DoctorReport(
            platform: "macOS",
            architecture: arch,
            osVersion: osVersion,
            adbAvailable: healthy,
            adbPath: adbPath,
            adbVersion: versionInfo?.bridgeVersion,
            adbPlatformToolsVersion: versionInfo?.platformToolsVersion,
            scrcpyAvailable: scrcpy.path != nil,
            scrcpyPath: scrcpy.path,
            scrcpyVersion: scrcpy.version,
            connectedDeviceCount: deviceCount,
            status: healthy ? "ok" : "degraded",
            notes: notes
        )

        if json {
            printJSON(report)
        } else {
            print("NexLink Doctor")
            print("  OS:             macOS \(osVersion)")
            print("  Arch:           \(arch)")
            print("  ADB Path:       \(adbPath ?? "NOT FOUND")")
            print("  ADB Version:    \(versionInfo?.bridgeVersion ?? "unavailable") (\(versionInfo?.platformToolsVersion ?? "-"))")
            print("  scrcpy Path:    \(scrcpy.path ?? "NOT FOUND")")
            print("  scrcpy Version: \(scrcpy.version ?? "unavailable")")
            print("  Connected:      \(deviceCount) device(s)")
            print("  Status:         \(report.status.uppercased())")
            for note in notes {
                print("  Note:           \(note)")
            }
        }
        return healthy ? 0 : 1
    }

    private static func runADBVersion(client: ADBClient, json: Bool) async -> Int32 {
        do {
            let info = try await client.version()
            if json {
                printJSON(info)
            } else {
                print(info.rawOutput)
            }
            return 0
        } catch {
            printError(error.localizedDescription)
            return 1
        }
    }

    private static func runDevices(client: ADBClient, watch: Bool, json: Bool) async -> Int32 {
        repeat {
            do {
                let devices = try await client.enumerateDevices()
                if json {
                    printJSON(devices.map { $0.schemaSnapshot() })
                } else {
                    if watch {
                        let ts = ISO8601DateFormatter().string(from: Date())
                        print("[\(ts)] \(devices.count) device(s)")
                    }
                    if devices.isEmpty {
                        print("No Android devices attached.")
                    } else {
                        for device in devices {
                            let serial = device.adbSerial ?? device.id
                            print(
                                "\(serial)\t\(device.connectionType.rawValue)\t\(device.connectionState.rawValue)\t\(device.name)\t\(device.osVersion)"
                            )
                        }
                    }
                }
            } catch {
                printError(error.localizedDescription)
                if !watch { return 1 }
            }

            if watch {
                fflush(stdout)
                try? await Task.sleep(for: .seconds(2))
            }
        } while watch && !Task.isCancelled

        return 0
    }

    private static func runWifiPair(client: ADBClient, host: String, port: Int, providedCode: String?) async -> Int32 {
        let rawCode: String
        if let providedCode {
            rawCode = providedCode
        } else {
            fputs("Enter 6-digit Wireless debugging pairing code for \(host):\(port): ", stderr)
            fflush(stderr)
            guard let line = readLine(strippingNewline: true) else {
                printError("No pairing code provided.")
                return 2
            }
            rawCode = line
        }

        do {
            let request = try WirelessPairingRequest(host: host, pairingPort: port, pairingCode: rawCode)
            let output = try await client.pair(request: request)
            print(output.isEmpty ? "Successfully paired with \(request.endpoint.addressString)." : output)
            return 0
        } catch {
            printError(error.localizedDescription)
            return 1
        }
    }

    private static func runWifiConnect(client: ADBClient, host: String, port: Int) async -> Int32 {
        do {
            let endpoint = try WirelessEndpoint(host: host, port: port)
            let output = try await client.connect(endpoint: endpoint)
            print(output.isEmpty ? "Connected to \(endpoint.addressString)." : output)
            return 0
        } catch {
            printError(error.localizedDescription)
            return 1
        }
    }

    private static func runWifiDisconnect(client: ADBClient, serial: String) async -> Int32 {
        do {
            let output = try await client.disconnect(serial: serial)
            print(output.isEmpty ? "Disconnected \(serial)." : output)
            return 0
        } catch {
            printError(error.localizedDescription)
            return 1
        }
    }

    private static func runSessionConnect(host: String, port: Int, allowPairing: Bool) async -> Int32 {
        do {
            let endpoint = try WirelessEndpoint(host: host, port: port)
            let transport = TLSSessionTransport(endpoint: endpoint)
            try await transport.connect()
            let info = try await transport.performHandshake(allowPairing: allowPairing) { prompt in
                print("Pairing verification code for \(prompt.deviceName): \(prompt.sasCode)")
                print("Confirm this 6-digit code matches your Android device and tap Allow.")
                fflush(stdout)
            }
            let rtt = try await transport.ping()
            print("Authenticated TLS session with \(info.peerDeviceName) (\(info.peerDeviceId)) — ping RTT: \(rtt) ms")
            await transport.disconnect()
            return 0
        } catch {
            printError(error.localizedDescription)
            return 1
        }
    }

    private static func runFileSend(host: String, port: Int, filePath: String) async -> Int32 {
        let fileURL = URL(fileURLWithPath: (filePath as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            printError("File not found: \(fileURL.path)")
            return 2
        }

        do {
            let endpoint = try WirelessEndpoint(host: host, port: port)
            let transport = TLSSessionTransport(endpoint: endpoint)
            try await transport.connect()
            let info = try await transport.performHandshake(allowPairing: true) { prompt in
                print("Pairing verification code for \(prompt.deviceName): \(prompt.sasCode)")
                print("Confirm this 6-digit code matches your Android device and tap Allow.")
                fflush(stdout)
            }

            let transferManager = await MainActor.run { FileTransferManager() }
            let item = try await transferManager.sendFileSync(
                at: fileURL,
                peerDeviceId: info.peerDeviceId,
                peerDeviceName: info.peerDeviceName,
                transport: transport
            ) { sent, total in
                if total > 0 {
                    let pct = Int((Double(sent) / Double(total)) * 100.0)
                    fputs("\rSending \(fileURL.lastPathComponent): \(pct)% (\(sent)/\(total) bytes)", stderr)
                    fflush(stderr)
                }
            }
            fputs("\n", stderr)
            print("Verified transfer of '\(item.fileName)' (\(item.sizeBytes) bytes) SHA-256: \(item.sha256Hex ?? "-")")
            await transport.disconnect()
            return 0
        } catch {
            printError(error.localizedDescription)
            return 1
        }
    }

    private static func runMirror(
        serial: String,
        config: MirroringConfig,
        client: ADBClient,
        scrcpyLocator: ScrcpyExecutableLocator,
        customScrcpyPath: String?
    ) async -> Int32 {
        do {
            let executable = try scrcpyLocator.locate(customPath: customScrcpyPath)
            let args = try config.buildArguments(forSerial: serial)
            let adbPath = try? await client.executablePath()

            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = args
            var env = ProcessInfo.processInfo.environment
            if let adbPath {
                env["ADB"] = adbPath
            }
            process.environment = env

            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            printError(error.localizedDescription)
            return 1
        }
    }

    private static func runDiagnostics(
        client: ADBClient,
        scrcpyLocator: ScrcpyExecutableLocator,
        customScrcpyPath: String?,
        json: Bool
    ) async -> Int32 {
        var errors: [String] = []
        var adbPath: String?
        var versionInfo: ADBVersionInfo?
        var devices: [Device] = []

        do {
            adbPath = try await client.executablePath()
            versionInfo = try await client.version()
            devices = try await client.enumerateDevices()
        } catch {
            errors.append(error.localizedDescription)
        }

        let scrcpy = await inspectScrcpy(locator: scrcpyLocator, customPath: customScrcpyPath)

        let formatter = ISO8601DateFormatter()
        let report = DiagnosticsReport(
            timestamp: formatter.string(from: Date()),
            architecture: currentArchitecture(),
            osVersion: cleanOSVersion(),
            adbPath: adbPath,
            adbVersion: versionInfo,
            scrcpyPath: scrcpy.path,
            scrcpyVersion: scrcpy.version,
            bonjourServiceType: ServiceTXTParser.serviceType,
            devices: devices.map { $0.schemaSnapshot() },
            errors: errors
        )

        if json {
            printJSON(report)
        } else {
            print("NexLink Diagnostics (\(report.timestamp))")
            print("  Architecture:   \(report.architecture)")
            print("  macOS:          \(report.osVersion)")
            print("  ADB Path:       \(report.adbPath ?? "NOT FOUND")")
            print("  ADB Version:    \(report.adbVersion?.bridgeVersion ?? "unavailable")")
            print("  scrcpy Path:    \(report.scrcpyPath ?? "NOT FOUND")")
            print("  scrcpy Version: \(report.scrcpyVersion ?? "unavailable")")
            print("  Bonjour Type:   \(report.bonjourServiceType)")
            print("  Devices:        \(report.devices.count)")
            for device in report.devices {
                print("    - \(device.name) [\(device.connectionType.rawValue), \(device.connectionState.rawValue)] (\(device.id))")
            }
            if !errors.isEmpty {
                print("  Errors:")
                for err in errors {
                    print("    ! \(err)")
                }
            }
        }
        return errors.isEmpty ? 0 : 1
    }

    private static func cleanOSVersion() -> String {
        let raw = ProcessInfo.processInfo.operatingSystemVersionString
        if raw.hasPrefix("Version ") {
            return String(raw.dropFirst("Version ".count))
        }
        return raw
    }

    private static func currentArchitecture() -> String {
        #if arch(x86_64)
        "x86_64"
        #elseif arch(arm64)
        "arm64"
        #else
        "unknown"
        #endif
    }

    private static func printJSON<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) {
            print(text)
        }
    }

    private static func printError(_ message: String) {
        fputs("error: \(message)\n", stderr)
    }
}
