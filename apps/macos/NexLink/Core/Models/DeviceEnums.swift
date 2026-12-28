import Foundation

/// Operating system platform of a connected or discovered device.
public enum DevicePlatform: String, Codable, Sendable, CaseIterable, Equatable {
    case android
    case macos
    case unknown
}

/// Physical or logical transport type through which a device is seen.
public enum ConnectionType: String, Codable, Sendable, CaseIterable, Equatable {
    case usb
    case wifi
    case bonjour
    case unknown

    public var displayName: String {
        switch self {
        case .usb: "USB"
        case .wifi: "Wi-Fi"
        case .bonjour: "Bonjour"
        case .unknown: "Unknown"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .usb: "cable.connector"
        case .wifi: "wifi"
        case .bonjour: "dot.radiowaves.left.and.right"
        case .unknown: "questionmark.circle"
        }
    }
}

/// Connection lifecycle state for a device.
public enum ConnectionState: String, Codable, Sendable, CaseIterable, Equatable {
    case discovered
    case connecting
    case connected
    case unauthorized
    case offline
    case disconnected
    case error

    public var displayName: String {
        switch self {
        case .discovered: "Discovered"
        case .connecting: "Connecting"
        case .connected: "Connected"
        case .unauthorized: "Unauthorized"
        case .offline: "Offline"
        case .disconnected: "Disconnected"
        case .error: "Error"
        }
    }

    public var isActionableConnect: Bool {
        switch self {
        case .discovered, .disconnected, .offline, .error:
            true
        case .connecting, .connected, .unauthorized:
            false
        }
    }

    /// Valid transitions enforced for explicit lifecycle tracking.
    public func canTransition(to next: ConnectionState) -> Bool {
        if self == next { return true }
        switch (self, next) {
        case (.discovered, .connecting),
             (.discovered, .connected),
             (.discovered, .unauthorized),
             (.discovered, .offline),
             (.discovered, .disconnected),
             (.discovered, .error):
            return true
        case (.connecting, .connected),
             (.connecting, .unauthorized),
             (.connecting, .offline),
             (.connecting, .disconnected),
             (.connecting, .error):
            return true
        case (.connected, .offline),
             (.connected, .unauthorized),
             (.connected, .disconnected),
             (.connected, .error):
            return true
        case (.unauthorized, .connecting),
             (.unauthorized, .connected),
             (.unauthorized, .offline),
             (.unauthorized, .disconnected),
             (.unauthorized, .error):
            return true
        case (.offline, .connecting),
             (.offline, .connected),
             (.offline, .unauthorized),
             (.offline, .disconnected),
             (.offline, .error):
            return true
        case (.disconnected, .discovered),
             (.disconnected, .connecting),
             (.disconnected, .connected),
             (.disconnected, .unauthorized),
             (.disconnected, .offline),
             (.disconnected, .error):
            return true
        case (.error, .discovered),
             (.error, .connecting),
             (.error, .connected),
             (.error, .unauthorized),
             (.error, .offline),
             (.error, .disconnected):
            return true
        default:
            return false
        }
    }
}

/// Explicitly separates the four distinct connectivity concepts in NexLink.
/// ADB enumeration is NEVER conflated with an authenticated NexLink session.
public enum ConnectionLayer: String, Codable, Sendable, Equatable {
    /// Device was observed via Bonjour/mDNS (`_nexlink._tcp`) only.
    case discovery
    /// Device is visible/attached over ADB (USB or wireless ADB).
    case adbConnection
    /// Device has completed explicit user-approved NexLink pairing (Milestone 2+).
    case nexlinkPairing
    /// Active TLS-authenticated NexLink application session (Milestone 2+).
    case authenticatedSession

    public var displayName: String {
        switch self {
        case .discovery: "Discovery"
        case .adbConnection: "ADB"
        case .nexlinkPairing: "Paired"
        case .authenticatedSession: "Session"
        }
    }
}
