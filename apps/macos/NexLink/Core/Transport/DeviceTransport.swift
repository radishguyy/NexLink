import Foundation

/// Core transport abstraction for NexLink connectivity layers.
/// Note: An active `DeviceTransport` over ADB does NOT imply an authenticated NexLink session.
public protocol DeviceTransport: Sendable {
    var transportType: ConnectionType { get }
    func connect() async throws
    func disconnect() async
    func send(_ data: Data) async throws
    func receive() -> AsyncThrowingStream<Data, Error>
}

public enum TransportError: LocalizedError, Sendable, Equatable {
    case notConnected
    case alreadyConnected
    case unsupportedOperation(String)
    case connectionFailed(String)
    case timeout

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            "Transport is not connected."
        case .alreadyConnected:
            "Transport is already connected."
        case .unsupportedOperation(let reason):
            "Unsupported transport operation: \(reason)"
        case .connectionFailed(let reason):
            "Connection failed: \(reason)"
        case .timeout:
            "Transport operation timed out."
        }
    }
}
