import Foundation

/// Represents a wireless network endpoint (IP host and TCP port).
/// Distinguishes pairing port from connection port explicitly.
public struct WirelessEndpoint: Codable, Sendable, Equatable, Hashable {
    public let host: String
    public let port: Int

    public init(host: String, port: Int) throws {
        let validatedHost = try InputValidator.validateHost(host)
        let validatedPort = try InputValidator.validatePort(port)
        self.host = validatedHost
        self.port = validatedPort
    }

    /// Formats endpoint for `adb pair` / `adb connect` (bracketed IPv6 when needed).
    public var addressString: String {
        if host.contains(":") && !host.hasPrefix("[") {
            return "[\(host)]:\(port)"
        }
        return "\(host):\(port)"
    }
}

/// Ephemeral pairing request. Pairing code is intentionally NOT `Codable`
/// so it cannot be accidentally serialized to disk or JSON logs.
public struct WirelessPairingRequest: Sendable, CustomStringConvertible {
    public let endpoint: WirelessEndpoint
    public let pairingCode: String

    public init(host: String, pairingPort: Int, pairingCode: String) throws {
        self.endpoint = try WirelessEndpoint(host: host, port: pairingPort)
        self.pairingCode = try InputValidator.validatePairingCode(pairingCode)
    }

    public var description: String {
        "WirelessPairingRequest(endpoint: \(endpoint.addressString), pairingCode: [REDACTED])"
    }
}

/// Non-secret trusted device metadata persisted locally.
/// Never stores pairing codes, tokens, or raw credentials.
public struct TrustedDeviceRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var manufacturer: String
    public var model: String
    public var osVersion: String
    public var preferredHost: String?
    public var lastConnectionPort: Int?
    public var lastConnectionType: ConnectionType
    public var lastSeen: Date
    public var trustEstablishedAt: Date

    public init(
        id: String,
        name: String,
        manufacturer: String,
        model: String,
        osVersion: String,
        preferredHost: String? = nil,
        lastConnectionPort: Int? = nil,
        lastConnectionType: ConnectionType,
        lastSeen: Date = Date(),
        trustEstablishedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.model = model
        self.osVersion = osVersion
        self.preferredHost = preferredHost
        self.lastConnectionPort = lastConnectionPort
        self.lastConnectionType = lastConnectionType
        self.lastSeen = lastSeen
        self.trustEstablishedAt = trustEstablishedAt
    }
}
