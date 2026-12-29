import Foundation

public enum TransferDirection: String, Codable, Sendable, Equatable {
    case outgoing
    case incoming

    public var displayName: String {
        switch self {
        case .outgoing: "Sent"
        case .incoming: "Received"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .outgoing: "arrow.up.circle"
        case .incoming: "arrow.down.circle"
        }
    }
}

public enum TransferState: Sendable, Equatable {
    case offering
    case transferring
    case verifying
    case completed
    case cancelled
    case failed(String)

    public var isActive: Bool {
        switch self {
        case .offering, .transferring, .verifying:
            return true
        case .completed, .cancelled, .failed:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .offering: "Offering…"
        case .transferring: "Transferring…"
        case .verifying: "Verifying SHA-256…"
        case .completed: "Verified"
        case .cancelled: "Cancelled"
        case .failed(let message): "Failed: \(message)"
        }
    }
}

public struct FileTransferItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let peerDeviceId: String
    public let peerDeviceName: String
    public let fileName: String
    public let sizeBytes: Int64
    public var bytesTransferred: Int64
    public let direction: TransferDirection
    public var state: TransferState
    public var localURL: URL?
    public var sha256Hex: String?
    public let startedAt: Date
    public var completedAt: Date?
    public var bytesPerSecond: Double

    public init(
        id: String,
        peerDeviceId: String,
        peerDeviceName: String,
        fileName: String,
        sizeBytes: Int64,
        bytesTransferred: Int64 = 0,
        direction: TransferDirection,
        state: TransferState = .offering,
        localURL: URL? = nil,
        sha256Hex: String? = nil,
        startedAt: Date = Date(),
        completedAt: Date? = nil,
        bytesPerSecond: Double = 0
    ) {
        self.id = id
        self.peerDeviceId = peerDeviceId
        self.peerDeviceName = peerDeviceName
        self.fileName = fileName
        self.sizeBytes = sizeBytes
        self.bytesTransferred = bytesTransferred
        self.direction = direction
        self.state = state
        self.localURL = localURL
        self.sha256Hex = sha256Hex
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.bytesPerSecond = bytesPerSecond
    }

    public var progress: Double {
        guard sizeBytes > 0 else { return state == .completed ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(bytesTransferred) / Double(sizeBytes)))
    }
}

public enum FileTransferError: LocalizedError, Sendable, Equatable {
    case noActiveSession
    case fileNotFound(String)
    case directoryNotSupported
    case fileTooLarge(Int64)
    case rejected(String)
    case cancelled
    case integrityMismatch
    case offsetMismatch(expected: Int64, actual: Int64)
    case ioFailure(String)
    case timeout

    public var errorDescription: String? {
        switch self {
        case .noActiveSession:
            return "No active authenticated TLS session for this device."
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .directoryNotSupported:
            return "Sending folders directly is not yet supported. Choose an individual file."
        case .fileTooLarge(let size):
            return "File size (\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))) exceeds the 2 GiB safety limit."
        case .rejected(let reason):
            return "Transfer rejected by peer: \(reason)"
        case .cancelled:
            return "Transfer cancelled."
        case .integrityMismatch:
            return "SHA-256 verification failed. The corrupted temporary file was deleted."
        case .offsetMismatch(let expected, let actual):
            return "Transfer stream offset mismatch (expected \(expected), got \(actual))."
        case .ioFailure(let reason):
            return "File I/O error: \(reason)"
        case .timeout:
            return "Timed out waiting for peer file transfer acknowledgment."
        }
    }
}
