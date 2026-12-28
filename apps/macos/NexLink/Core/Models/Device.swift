import Foundation

/// Shared conceptual device model aligned with `packages/protocol/device.schema.json`.
public struct Device: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public var name: String
    public var manufacturer: String
    public var model: String
    public var platform: DevicePlatform
    public var osVersion: String
    public var connectionType: ConnectionType
    public var connectionState: ConnectionState
    public var lastSeen: Date

    // Runtime connectivity metadata (kept optional & non-secret).
    public var adbSerial: String?
    public var activeLayers: Set<ConnectionLayer>
    public var availableTransports: Set<ConnectionType>
    public var endpointHost: String?
    public var endpointPort: Int?
    public var lastError: String?

    public init(
        id: String,
        name: String,
        manufacturer: String = "Unknown",
        model: String = "Unknown",
        platform: DevicePlatform = .android,
        osVersion: String = "Unknown",
        connectionType: ConnectionType = .unknown,
        connectionState: ConnectionState = .discovered,
        lastSeen: Date = Date(),
        adbSerial: String? = nil,
        activeLayers: Set<ConnectionLayer> = [],
        availableTransports: Set<ConnectionType> = [],
        endpointHost: String? = nil,
        endpointPort: Int? = nil,
        lastError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.model = model
        self.platform = platform
        self.osVersion = osVersion
        self.connectionType = connectionType
        self.connectionState = connectionState
        self.lastSeen = lastSeen
        self.adbSerial = adbSerial
        self.activeLayers = activeLayers
        var transports = availableTransports
        if connectionType != .unknown {
            transports.insert(connectionType)
        }
        self.availableTransports = transports
        self.endpointHost = endpointHost
        self.endpointPort = endpointPort
        self.lastError = lastError
    }

    public mutating func transition(to next: ConnectionState, error: String? = nil, at timestamp: Date = Date()) {
        guard connectionState.canTransition(to: next) else { return }
        connectionState = next
        lastSeen = timestamp
        lastError = error
    }

    /// Strict schema-only payload matching `packages/protocol/device.schema.json`.
    public struct SchemaSnapshot: Codable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let manufacturer: String
        public let model: String
        public let platform: DevicePlatform
        public let osVersion: String
        public let connectionType: ConnectionType
        public let connectionState: ConnectionState
        public let lastSeen: String
    }

    public func schemaSnapshot() -> SchemaSnapshot {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return SchemaSnapshot(
            id: id,
            name: name,
            manufacturer: manufacturer,
            model: model,
            platform: platform,
            osVersion: osVersion,
            connectionType: connectionType,
            connectionState: connectionState,
            lastSeen: formatter.string(from: lastSeen)
        )
    }

    public static func makePreviewDevices() -> [Device] {
        [
            Device(
                id: "preview-usb-01",
                name: "Redmi Note 17 Pro 5G",
                manufacturer: "Xiaomi",
                model: "25090RA98G",
                platform: .android,
                osVersion: "Android 15",
                connectionType: .usb,
                connectionState: .connected,
                adbSerial: "PREVIEW001",
                activeLayers: [.adbConnection]
            ),
            Device(
                id: "preview-wifi-02",
                name: "Pixel Test Device",
                manufacturer: "Google",
                model: "Pixel 8",
                platform: .android,
                osVersion: "Android 15",
                connectionType: .wifi,
                connectionState: .unauthorized,
                adbSerial: "192.168.1.50:38921",
                activeLayers: [.adbConnection],
                endpointHost: "192.168.1.50",
                endpointPort: 38921
            )
        ]
    }
}
