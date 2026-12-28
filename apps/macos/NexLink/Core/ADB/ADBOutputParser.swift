import Foundation

/// Parsed entry from `adb devices -l`.
public struct ADBDeviceListing: Sendable, Equatable {
    public let serial: String
    public let rawState: String
    public let state: ConnectionState
    public let transport: ConnectionType
    public let product: String?
    public let model: String?
    public let deviceCode: String?
    public let transportID: String?
    public let endpointHost: String?
    public let endpointPort: Int?

    public init(
        serial: String,
        rawState: String,
        state: ConnectionState,
        transport: ConnectionType,
        product: String? = nil,
        model: String? = nil,
        deviceCode: String? = nil,
        transportID: String? = nil,
        endpointHost: String? = nil,
        endpointPort: Int? = nil
    ) {
        self.serial = serial
        self.rawState = rawState
        self.state = state
        self.transport = transport
        self.product = product
        self.model = model
        self.deviceCode = deviceCode
        self.transportID = transportID
        self.endpointHost = endpointHost
        self.endpointPort = endpointPort
    }
}

/// Parsed ADB version metadata from `adb version`.
public struct ADBVersionInfo: Codable, Sendable, Equatable {
    public let rawOutput: String
    public let bridgeVersion: String?
    public let platformToolsVersion: String?
    public let installedPath: String?

    public init(rawOutput: String, bridgeVersion: String?, platformToolsVersion: String?, installedPath: String?) {
        self.rawOutput = rawOutput
        self.bridgeVersion = bridgeVersion
        self.platformToolsVersion = platformToolsVersion
        self.installedPath = installedPath
    }
}

/// Pure, testable parser for ADB CLI outputs.
public enum ADBOutputParser {
    public static func parseVersion(_ output: String) -> ADBVersionInfo {
        var bridgeVersion: String?
        var platformToolsVersion: String?
        var installedPath: String?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Android Debug Bridge version ") {
                bridgeVersion = String(line.dropFirst("Android Debug Bridge version ".count))
            } else if line.hasPrefix("Version ") {
                platformToolsVersion = String(line.dropFirst("Version ".count))
            } else if line.hasPrefix("Installed as ") {
                installedPath = String(line.dropFirst("Installed as ".count))
            }
        }

        return ADBVersionInfo(
            rawOutput: output.trimmingCharacters(in: .whitespacesAndNewlines),
            bridgeVersion: bridgeVersion,
            platformToolsVersion: platformToolsVersion,
            installedPath: installedPath
        )
    }

    public static func parseDevicesList(_ output: String) -> [ADBDeviceListing] {
        var listings: [ADBDeviceListing] = []
        var seenSerials = Set<String>()

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Skip header and daemon status chatter.
            if line.hasPrefix("List of devices attached") ||
                line.hasPrefix("* daemon") ||
                line.hasPrefix("adb server version") {
                continue
            }

            let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard tokens.count >= 2 else { continue }

            let serial = tokens[0]
            guard !seenSerials.contains(serial) else { continue }
            seenSerials.insert(serial)

            let rawState = tokens[1]
            let state = mapADBState(rawState)
            var attributes: [String: String] = [:]

            for token in tokens.dropFirst(2) {
                guard let separator = token.firstIndex(of: ":") else { continue }
                let key = String(token[..<separator])
                let value = String(token[token.index(after: separator)...])
                attributes[key] = value
            }

            let (host, port) = parseEndpoint(from: serial)
            let transport = inferTransport(serial: serial, hasEndpoint: host != nil)

            listings.append(
                ADBDeviceListing(
                    serial: serial,
                    rawState: rawState,
                    state: state,
                    transport: transport,
                    product: attributes["product"],
                    model: attributes["model"]?.replacingOccurrences(of: "_", with: " "),
                    deviceCode: attributes["device"],
                    transportID: attributes["transport_id"],
                    endpointHost: host,
                    endpointPort: port
                )
            )
        }

        return listings
    }

    public static func mapADBState(_ rawState: String) -> ConnectionState {
        switch rawState.lowercased() {
        case "device":
            .connected
        case "unauthorized":
            .unauthorized
        case "offline":
            .offline
        case "authorizing", "connecting":
            .connecting
        case "disconnected", "no":
            .disconnected
        default:
            .error
        }
    }

    public static func inferTransport(serial: String, hasEndpoint: Bool) -> ConnectionType {
        if hasEndpoint || serial.contains("_adb-tls-connect._tcp") || serial.contains("_adb._tcp") {
            return .wifi
        }
        if serial.hasPrefix("emulator-") {
            return .unknown
        }
        return .usb
    }

    /// Extracts host and port if `serial` looks like `IPv4:port` or `[IPv6]:port`.
    public static func parseEndpoint(from serial: String) -> (String?, Int?) {
        if serial.hasPrefix("["), let closeBracket = serial.firstIndex(of: "]") {
            let afterBracket = serial.index(after: closeBracket)
            if afterBracket < serial.endIndex, serial[afterBracket] == ":" {
                let host = String(serial[serial.index(after: serial.startIndex)..<closeBracket])
                let portString = String(serial[serial.index(after: afterBracket)...])
                if let port = Int(portString), (1...65535).contains(port) {
                    return (host, port)
                }
            }
            return (nil, nil)
        }

        let parts = serial.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2,
           let port = Int(parts[1]),
           (1...65535).contains(port) {
            let host = String(parts[0])
            if InputValidator.isValidIPv4(host) || InputValidator.isValidHostname(host) {
                return (host, port)
            }
        }
        return (nil, nil)
    }

    /// Evaluates `adb pair` output (since adb sometimes exits 0 even on pairing failure).
    public static func isPairingSuccessful(output: String, stderr: String, exitCode: Int32) -> Bool {
        guard exitCode == 0 else { return false }
        let combined = "\(output)\n\(stderr)".lowercased()
        if combined.contains("successfully paired") {
            return true
        }
        return false
    }

    /// Evaluates `adb connect` output (since adb often exits 0 with "failed to connect"!).
    public static func isConnectionSuccessful(output: String, stderr: String, exitCode: Int32) -> Bool {
        guard exitCode == 0 else { return false }
        let combined = "\(output)\n\(stderr)".lowercased()
        if combined.contains("failed to connect") ||
            combined.contains("cannot connect") ||
            combined.contains("unable to connect") ||
            combined.contains("connection refused") {
            return false
        }
        return combined.contains("connected to ") || combined.contains("already connected to ")
    }

    /// Evaluates `adb disconnect` output.
    public static func isDisconnectionSuccessful(output: String, stderr: String, exitCode: Int32) -> Bool {
        guard exitCode == 0 else { return false }
        let combined = "\(output)\n\(stderr)".lowercased()
        if combined.contains("error:") || combined.contains("no such device") {
            return false
        }
        return combined.contains("disconnected")
    }
}
