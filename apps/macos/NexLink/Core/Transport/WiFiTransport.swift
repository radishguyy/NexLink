import Foundation

/// Transport managing a wireless ADB connection endpoint (distinct from pairing port).
public final class WiFiTransport: DeviceTransport, @unchecked Sendable {
    public let transportType: ConnectionType = .wifi
    public let endpoint: WirelessEndpoint
    private let client: ADBClient
    private let lock = NSLock()
    private var isConnected = false

    public init(endpoint: WirelessEndpoint, client: ADBClient = ADBClient()) {
        self.endpoint = endpoint
        self.client = client
    }

    public func connect() async throws {
        _ = try await client.connect(endpoint: endpoint)
        lock.withLock { isConnected = true }
    }

    public func disconnect() async {
        lock.withLock { isConnected = false }
        _ = try? await client.disconnect(serial: endpoint.addressString)
    }

    public func send(_ data: Data) async throws {
        guard lock.withLock({ isConnected }) else {
            throw TransportError.notConnected
        }
        // Direct TLS-authenticated TCP session transport is scheduled for Milestone 2.
        throw TransportError.unsupportedOperation(
            "Milestone 1 supports wireless ADB connect/disconnect; TLS session payloads arrive in Milestone 2."
        )
    }

    public func receive() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(
                throwing: TransportError.unsupportedOperation(
                    "Milestone 1 supports wireless ADB connect/disconnect; TLS session streams arrive in Milestone 2."
                )
            )
        }
    }
}
