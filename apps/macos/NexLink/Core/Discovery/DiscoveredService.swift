import Foundation

/// Represents a discovered NexLink companion service advertised via `_nexlink._tcp`.
/// ADB wireless services are intentionally NOT represented here.
public struct DiscoveredService: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let serviceName: String
    public let protocolVersion: String
    public let displayName: String
    public let platform: DevicePlatform
    public let manufacturer: String
    public let model: String
    public let osVersion: String
    public let host: String?
    public let port: Int?
    public let discoveredAt: Date

    public init(
        id: String,
        serviceName: String,
        protocolVersion: String,
        displayName: String,
        platform: DevicePlatform,
        manufacturer: String = "Unknown",
        model: String = "Unknown",
        osVersion: String = "Unknown",
        host: String? = nil,
        port: Int? = nil,
        discoveredAt: Date = Date()
    ) {
        self.id = id
        self.serviceName = serviceName
        self.protocolVersion = protocolVersion
        self.displayName = displayName
        self.platform = platform
        self.manufacturer = manufacturer
        self.model = model
        self.osVersion = osVersion
        self.host = host
        self.port = port
        self.discoveredAt = discoveredAt
    }

    public func toDevice() -> Device {
        Device(
            id: "nexlink:\(id)",
            name: displayName,
            manufacturer: manufacturer,
            model: model,
            platform: platform,
            osVersion: osVersion.hasPrefix("Android ") || osVersion == "Unknown" ? osVersion : "Android \(osVersion)",
            connectionType: .bonjour,
            connectionState: .discovered,
            lastSeen: discoveredAt,
            adbSerial: nil,
            activeLayers: [.discovery],
            endpointHost: host,
            endpointPort: port,
            companionDeviceId: id,
            companionHost: host,
            companionPort: port
        )
    }
}

/// Parses and validates `_nexlink._tcp` TXT records according to `packages/protocol/service-discovery.json`.
public enum ServiceTXTParser {
    public static let serviceType = "_nexlink._tcp"
    public static let supportedProtocolVersion = "1"
    public static let disallowedKeys: Set<String> = [
        "pairingcode", "secret", "token", "adbport", "serial", "imei"
    ]

    public enum ParseError: LocalizedError, Sendable, Equatable {
        case missingRequiredKey(String)
        case unsupportedVersion(String)
        case invalidIdentifier
        case invalidPlatform(String)

        public var errorDescription: String? {
            switch self {
            case .missingRequiredKey(let key):
                "TXT record is missing required key '\(key)'."
            case .unsupportedVersion(let version):
                "Unsupported NexLink discovery protocol version: '\(version)'."
            case .invalidIdentifier:
                "TXT record 'id' is empty or exceeds 64 characters."
            case .invalidPlatform(let platform):
                "TXT record 'plat' is invalid: '\(platform)'."
            }
        }
    }

    public static func parse(
        serviceName: String,
        txtRecords: [String: String],
        host: String? = nil,
        port: Int? = nil,
        discoveredAt: Date = Date()
    ) throws -> DiscoveredService {
        // Strip disallowed sensitive keys immediately if an external peer accidentally sends them.
        var sanitized: [String: String] = [:]
        for (key, value) in txtRecords {
            let lower = key.lowercased()
            guard !disallowedKeys.contains(lower) else {
                NexLinkLogger.security.warning("Ignoring disallowed TXT key '\(lower, privacy: .public)' on _nexlink._tcp service.")
                continue
            }
            sanitized[lower] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let version = sanitized["v"], !version.isEmpty else {
            throw ParseError.missingRequiredKey("v")
        }
        guard version == supportedProtocolVersion else {
            throw ParseError.unsupportedVersion(version)
        }

        guard let id = sanitized["id"], !id.isEmpty else {
            throw ParseError.missingRequiredKey("id")
        }
        guard id.count <= 64,
              id.unicodeScalars.allSatisfy({
                  CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0)
              }) else {
            throw ParseError.invalidIdentifier
        }

        guard let rawPlat = sanitized["plat"], !rawPlat.isEmpty else {
            throw ParseError.missingRequiredKey("plat")
        }
        guard let platform = DevicePlatform(rawValue: rawPlat.lowercased()), platform != .unknown else {
            throw ParseError.invalidPlatform(rawPlat)
        }

        let name = sanitized["name"].flatMap { $0.isEmpty ? nil : String($0.prefix(63)) } ?? serviceName
        let manufacturer = sanitized["mfr"].flatMap { $0.isEmpty ? nil : String($0.prefix(48)) } ?? "Unknown"
        let model = sanitized["model"].flatMap { $0.isEmpty ? nil : String($0.prefix(48)) } ?? "Unknown"
        let osVersion = sanitized["os"].flatMap { $0.isEmpty ? nil : String($0.prefix(24)) } ?? "Unknown"

        let validatedPort = port.flatMap { (1...65535).contains($0) ? $0 : nil }

        return DiscoveredService(
            id: id,
            serviceName: serviceName,
            protocolVersion: version,
            displayName: name,
            platform: platform,
            manufacturer: manufacturer,
            model: model,
            osVersion: osVersion,
            host: host,
            port: validatedPort,
            discoveredAt: discoveredAt
        )
    }

    /// Decodes raw DNS-SD TXT dictionary entries (`[String: Data]`) into UTF-8 strings.
    public static func decodeTXTData(_ rawDictionary: [String: Data]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, data) in rawDictionary {
            if let value = String(data: data, encoding: .utf8) {
                result[key] = value
            }
        }
        return result
    }
}
