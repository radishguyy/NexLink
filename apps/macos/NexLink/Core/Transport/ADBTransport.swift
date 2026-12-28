import Foundation

/// Transport backed by an attached ADB device (USB or wireless ADB).
/// Note: Establishing an ADB transport does NOT represent an authenticated NexLink session.
public final class ADBTransport: DeviceTransport, @unchecked Sendable {
    public let transportType: ConnectionType
    public let serial: String
    private let client: ADBClient
    private let lock = NSLock()
    private var isConnected = false

    public init(serial: String, transportType: ConnectionType = .usb, client: ADBClient = ADBClient()) {
        self.serial = serial
        self.transportType = transportType
        self.client = client
    }

    public func connect() async throws {
        let listings = try await client.listDeviceListings()
        guard let match = listings.first(where: { $0.serial == serial }) else {
            throw ADBError.deviceNotFound(serial: serial)
        }
        switch match.state {
        case .connected:
            lock.withLock { isConnected = true }
        case .unauthorized:
            throw ADBError.deviceUnauthorized(serial: serial)
        case .offline:
            throw ADBError.deviceOffline(serial: serial)
        default:
            throw TransportError.connectionFailed("Device \(serial) is in state '\(match.rawState)'.")
        }
    }

    public func disconnect() async {
        lock.withLock { isConnected = false }
        if transportType == .wifi {
            _ = try? await client.disconnect(serial: serial)
        }
    }

    public func send(_ data: Data) async throws {
        guard lock.withLock({ isConnected }) else {
            throw TransportError.notConnected
        }
        // Raw framed NexLink application transport over ADB forward/socket is scheduled for Milestone 2.
        throw TransportError.unsupportedOperation(
            "Milestone 1 supports ADB connectivity & discovery; framed session payloads arrive in Milestone 2."
        )
    }

    public func receive() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(
                throwing: TransportError.unsupportedOperation(
                    "Milestone 1 supports ADB connectivity & discovery; framed session streams arrive in Milestone 2."
                )
            )
        }
    }
}
