import Foundation

public enum CameraLens: String, CaseIterable, Codable, Sendable, Identifiable {
    case back
    case front

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .back: "Back Camera"
        case .front: "Front Camera"
        }
    }
}

public enum CameraResolution: String, CaseIterable, Codable, Sendable, Identifiable {
    case p720 = "1280x720"
    case p1080 = "1920x1080"

    public var id: String { rawValue }

    public var width: Int {
        switch self {
        case .p720: 1280
        case .p1080: 1920
        }
    }

    public var height: Int {
        switch self {
        case .p720: 720
        case .p1080: 1080
        }
    }

    public var displayName: String {
        switch self {
        case .p720: "720p (1280×720)"
        case .p1080: "1080p (1920×1080)"
        }
    }
}

public enum CameraFPS: Int, CaseIterable, Codable, Sendable, Identifiable {
    case fps24 = 24
    case fps30 = 30

    public var id: Int { rawValue }
    public var displayName: String { "\(rawValue) fps" }
}

public enum CameraBitRate: Int, CaseIterable, Codable, Sendable, Identifiable {
    case mbps2 = 2_000_000
    case mbps4 = 4_000_000
    case mbps8 = 8_000_000

    public var id: Int { rawValue }
    public var displayName: String { "\(rawValue / 1_000_000) Mbps" }
}

public struct CameraConfig: Codable, Sendable, Equatable {
    public var lens: CameraLens
    public var resolution: CameraResolution
    public var fps: CameraFPS
    public var bitRate: CameraBitRate
    public var torchEnabled: Bool
    public var mirrorHorizontally: Bool

    public init(
        lens: CameraLens = .back,
        resolution: CameraResolution = .p720,
        fps: CameraFPS = .fps30,
        bitRate: CameraBitRate = .mbps4,
        torchEnabled: Bool = false,
        mirrorHorizontally: Bool = false
    ) {
        self.lens = lens
        self.resolution = resolution
        self.fps = fps
        self.bitRate = bitRate
        self.torchEnabled = torchEnabled
        self.mirrorHorizontally = mirrorHorizontally
    }
}

public enum CameraStreamState: Sendable, Equatable {
    case idle
    case starting
    case streaming(width: Int, height: Int, fps: Double, mbps: Double)
    case stopping
    case failed(String)

    public var isActive: Bool {
        switch self {
        case .starting, .streaming:
            return true
        case .idle, .stopping, .failed:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .idle: "Stopped"
        case .starting: "Starting Camera…"
        case .streaming(let w, let h, let fps, let mbps):
            String(format: "Live · %dx%d · %.0f fps · %.1f Mbps", w, h, fps, mbps)
        case .stopping: "Stopping…"
        case .failed(let message): "Error: \(message)"
        }
    }
}

/// Decoded binary camera media frame (`[4B len][1B flags][8B ptsUs][H.264 Annex-B payload]`).
public struct CameraBinaryFrame: Sendable, Equatable {
    public static let flagCodecConfig: UInt8 = 1 << 0
    public static let flagKeyFrame: UInt8 = 1 << 1

    public let flags: UInt8
    public let ptsUs: Int64
    public let payload: Data

    public init(flags: UInt8, ptsUs: Int64, payload: Data) {
        self.flags = flags
        self.ptsUs = ptsUs
        self.payload = payload
    }

    public var isCodecConfig: Bool { (flags & Self.flagCodecConfig) != 0 }
    public var isKeyFrame: Bool { (flags & Self.flagKeyFrame) != 0 }
}

public enum CameraCodecError: LocalizedError, Sendable, Equatable {
    case emptyPayload
    case frameTooLarge(Int)

    public var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return "Camera media frame payload cannot be empty."
        case .frameTooLarge(let size):
            return "Camera media frame (\(size) bytes) exceeds 2 MiB safety limit."
        }
    }
}

/// Incremental binary camera frame codec matching Android `CameraStreamCodec` byte-for-byte.
public struct CameraFrameCodec: Sendable {
    public static let headerBytes = 13 // 4B payloadLength + 1B flags + 8B ptsUs
    public static let maxPayloadBytes = 2_097_152 // 2 MiB

    private var buffer = Data()

    public init() {}

    public static func encode(_ frame: CameraBinaryFrame) throws -> Data {
        guard !frame.payload.isEmpty else { throw CameraCodecError.emptyPayload }
        guard frame.payload.count <= maxPayloadBytes else {
            throw CameraCodecError.frameTooLarge(frame.payload.count)
        }
        var out = Data(capacity: headerBytes + frame.payload.count)
        var lengthBE = UInt32(frame.payload.count).bigEndian
        var ptsBE = frame.ptsUs.bigEndian
        withUnsafeBytes(of: &lengthBE) { out.append(contentsOf: $0) }
        out.append(frame.flags)
        withUnsafeBytes(of: &ptsBE) { out.append(contentsOf: $0) }
        out.append(frame.payload)
        return out
    }

    public mutating func appendAndExtract(_ chunk: Data) throws -> [CameraBinaryFrame] {
        buffer.append(chunk)
        var frames: [CameraBinaryFrame] = []

        while buffer.count >= Self.headerBytes {
            let header: (Int, UInt8, Int64) = buffer.withUnsafeBytes { raw in
                let b0 = UInt32(raw[0]) << 24
                let b1 = UInt32(raw[1]) << 16
                let b2 = UInt32(raw[2]) << 8
                let b3 = UInt32(raw[3])
                let len = Int(b0 | b1 | b2 | b3)
                let f = raw[4]
                var pts: UInt64 = 0
                for idx in 0..<8 {
                    pts = (pts << 8) | UInt64(raw[5 + idx])
                }
                return (len, f, Int64(bitPattern: pts))
            }
            let length = header.0
            let flags = header.1
            let ptsUs = header.2

            guard length > 0 else {
                buffer.removeAll(keepingCapacity: false)
                throw CameraCodecError.emptyPayload
            }
            guard length <= Self.maxPayloadBytes else {
                buffer.removeAll(keepingCapacity: false)
                throw CameraCodecError.frameTooLarge(length)
            }

            let totalBytes = Self.headerBytes + length
            guard buffer.count >= totalBytes else { break }

            let start = buffer.index(buffer.startIndex, offsetBy: Self.headerBytes)
            let end = buffer.index(buffer.startIndex, offsetBy: totalBytes)
            frames.append(CameraBinaryFrame(flags: flags, ptsUs: ptsUs, payload: Data(buffer[start..<end])))
            buffer.removeSubrange(buffer.startIndex..<end)
        }

        return frames
    }
}

/// Pure Annex-B H.264 start-code splitter (`0x00 0x00 0x00 0x01` and `0x00 0x00 0x01`).
public enum H264AnnexBParser {
    public static func extractNALUnits(from data: Data) -> [Data] {
        let bytes = Array(data)
        let count = bytes.count
        guard count >= 4 else { return [] }

        var offsets: [(startCodeStart: Int, nalStart: Int)] = []
        var i = 0
        while i + 2 < count {
            if bytes[i] == 0x00 && bytes[i + 1] == 0x00 {
                if i + 3 < count && bytes[i + 2] == 0x00 && bytes[i + 3] == 0x01 {
                    offsets.append((i, i + 4))
                    i += 4
                    continue
                } else if bytes[i + 2] == 0x01 {
                    offsets.append((i, i + 3))
                    i += 3
                    continue
                }
            }
            i += 1
        }

        guard !offsets.isEmpty else { return [] }
        var units: [Data] = []
        for idx in 0..<offsets.count {
            let nalStart = offsets[idx].nalStart
            let nalEnd = (idx + 1 < offsets.count) ? offsets[idx + 1].startCodeStart : count
            if nalEnd > nalStart {
                units.append(Data(bytes[nalStart..<nalEnd]))
            }
        }
        return units
    }

    public static func nalUnitType(of nalUnit: Data) -> UInt8? {
        guard let first = nalUnit.first else { return nil }
        return first & 0x1F
    }
}
