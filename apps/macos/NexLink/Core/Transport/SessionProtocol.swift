import CryptoKit
import Foundation

/// Errors raised while encoding or decoding framed NexLink session messages.
public enum SessionFrameError: LocalizedError, Sendable, Equatable {
    case payloadTooLarge(Int)
    case emptyPayload
    case invalidJSON(String)
    case unexpectedEOF

    public var errorDescription: String? {
        switch self {
        case .payloadTooLarge(let size):
            return "Session frame size (\(size) bytes) exceeds maximum allowed limit (\(SessionFrameCodec.maxPayloadBytes) bytes)."
        case .emptyPayload:
            return "Session frame payload cannot be empty."
        case .invalidJSON(let detail):
            return "Malformed session message JSON: \(detail)"
        case .unexpectedEOF:
            return "Connection closed mid-frame."
        }
    }
}

/// Pure, incremental 4-byte big-endian length-prefixed frame codec.
public struct SessionFrameCodec: Sendable {
    public static let headerBytes = 4
    public static let maxPayloadBytes = 1_048_576 // 1 MiB

    private var buffer = Data()

    public init() {}

    public static func encodeFrame(payload: Data) throws -> Data {
        guard !payload.isEmpty else {
            throw SessionFrameError.emptyPayload
        }
        guard payload.count <= maxPayloadBytes else {
            throw SessionFrameError.payloadTooLarge(payload.count)
        }
        var length = UInt32(payload.count).bigEndian
        var frame = Data(capacity: headerBytes + payload.count)
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }

    public static func encodeMessage(_ message: SessionMessage) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(message)
        return try encodeFrame(payload: payload)
    }

    public static func decodeMessage(from payload: Data) throws -> SessionMessage {
        do {
            return try JSONDecoder().decode(SessionMessage.self, from: payload)
        } catch {
            throw SessionFrameError.invalidJSON(error.localizedDescription)
        }
    }

    /// Appends raw bytes from a TCP/TLS stream and extracts all complete frame payloads.
    public mutating func appendAndExtractFrames(_ chunk: Data) throws -> [Data] {
        buffer.append(chunk)
        var frames: [Data] = []

        while buffer.count >= Self.headerBytes {
            let length = buffer.withUnsafeBytes { raw -> Int in
                let b0 = UInt32(raw[0]) << 24
                let b1 = UInt32(raw[1]) << 16
                let b2 = UInt32(raw[2]) << 8
                let b3 = UInt32(raw[3])
                return Int(b0 | b1 | b2 | b3)
            }

            guard length > 0 else {
                buffer.removeAll(keepingCapacity: false)
                throw SessionFrameError.emptyPayload
            }
            guard length <= Self.maxPayloadBytes else {
                buffer.removeAll(keepingCapacity: false)
                throw SessionFrameError.payloadTooLarge(length)
            }

            let totalFrameBytes = Self.headerBytes + length
            guard buffer.count >= totalFrameBytes else {
                break
            }

            let payloadStart = buffer.index(buffer.startIndex, offsetBy: Self.headerBytes)
            let payloadEnd = buffer.index(buffer.startIndex, offsetBy: totalFrameBytes)
            frames.append(Data(buffer[payloadStart..<payloadEnd]))
            buffer.removeSubrange(buffer.startIndex..<payloadEnd)
        }

        return frames
    }

    public var bufferedByteCount: Int {
        buffer.count
    }
}

/// Canonical message types for NexLink Session Protocol v1.
public enum SessionMessageType: String, Codable, Sendable, Equatable {
    case authChallenge = "auth.challenge"
    case authResponse = "auth.response"
    case pairConfirm = "pair.confirm"
    case pairReject = "pair.reject"
    case sessionHello = "session.hello"
    case sessionAck = "session.ack"
    case sessionPing = "session.ping"
    case sessionPong = "session.pong"
    case sessionError = "session.error"
}

/// Wire envelope transmitted as UTF-8 JSON inside each length-prefixed frame.
public struct SessionMessage: Codable, Sendable, Equatable {
    public let version: Int
    public let type: SessionMessageType
    public let deviceId: String?
    public let deviceName: String?
    public let fingerprint: String?
    public let publicKeyDerBase64: String?
    public let nonceBase64: String?
    public let signatureDerBase64: String?
    public let pairingRequested: Bool?
    public let authenticated: Bool?
    public let capabilities: [String]?
    public let timestampMs: Int64?
    public let errorCode: String?
    public let errorMessage: String?

    public init(
        version: Int = 1,
        type: SessionMessageType,
        deviceId: String? = nil,
        deviceName: String? = nil,
        fingerprint: String? = nil,
        publicKeyDerBase64: String? = nil,
        nonceBase64: String? = nil,
        signatureDerBase64: String? = nil,
        pairingRequested: Bool? = nil,
        authenticated: Bool? = nil,
        capabilities: [String]? = nil,
        timestampMs: Int64? = nil,
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) {
        self.version = version
        self.type = type
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.fingerprint = fingerprint
        self.publicKeyDerBase64 = publicKeyDerBase64
        self.nonceBase64 = nonceBase64
        self.signatureDerBase64 = signatureDerBase64
        self.pairingRequested = pairingRequested
        self.authenticated = authenticated
        self.capabilities = capabilities
        self.timestampMs = timestampMs
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }
}

/// Cryptographic helpers shared identically across macOS (Swift) and Android (Kotlin).
public enum PairingSAS {
    /// Computes lowercase hex SHA-256 digest of raw data.
    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Computes a deterministic, symmetric 6-digit Short Authentication String (SAS)
    /// from two peer certificate/key fingerprints so both devices display the exact same code.
    public static func computeCode(fingerprintA: String, fingerprintB: String) -> String {
        let a = fingerprintA.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let b = fingerprintB.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ordered = a <= b ? (a, b) : (b, a)
        let input = "nexlink-sas-v1:\(ordered.0):\(ordered.1)"
        let digest = Array(SHA256.hash(data: Data(input.utf8)))
        let value = (UInt32(digest[0]) << 24)
            | (UInt32(digest[1]) << 16)
            | (UInt32(digest[2]) << 8)
            | UInt32(digest[3])
        return String(format: "%06u", value % 1_000_000)
    }

    /// Canonical message signed by the macOS client to bind its identity to the TLS server cert and fresh nonce.
    public static func authSignaturePayload(serverCertFingerprint: String, nonceBase64: String) -> Data {
        let normalizedFP = serverCertFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Data("nexlink-auth-v1:\(normalizedFP):\(nonceBase64)".utf8)
    }
}
