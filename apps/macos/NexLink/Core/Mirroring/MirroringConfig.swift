import Foundation

/// Resolution cap presets for `scrcpy --max-size`.
public enum MirroringMaxSize: Int, CaseIterable, Codable, Sendable, Identifiable {
    case native = 0
    case p1080 = 1080
    case p1280 = 1280
    case p1600 = 1600

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .native: "Native"
        case .p1080: "1080p"
        case .p1280: "1280p"
        case .p1600: "1600p"
        }
    }
}

/// Frame rate presets for `scrcpy --max-fps`.
public enum MirroringMaxFPS: Int, CaseIterable, Codable, Sendable, Identifiable {
    case fps30 = 30
    case fps60 = 60

    public var id: Int { rawValue }
    public var displayName: String { "\(rawValue) fps" }
}

/// Bitrate presets for `scrcpy --video-bit-rate`.
public enum MirroringBitRate: String, CaseIterable, Codable, Sendable, Identifiable {
    case mbps4 = "4M"
    case mbps8 = "8M"
    case mbps12 = "12M"
    case mbps16 = "16M"

    public var id: String { rawValue }
    public var displayName: String { "\(rawValue.dropLast()) Mbps" }
}

/// Strongly-typed configuration converted directly to safe `Process` argument arrays.
/// Never builds shell strings.
public struct MirroringConfig: Codable, Sendable, Equatable {
    public var maxSize: MirroringMaxSize
    public var maxFPS: MirroringMaxFPS
    public var bitRate: MirroringBitRate
    public var stayAwake: Bool
    public var turnScreenOff: Bool
    public var readOnly: Bool
    public var alwaysOnTop: Bool
    public var borderless: Bool
    public var windowTitle: String?

    public init(
        maxSize: MirroringMaxSize = .p1280,
        maxFPS: MirroringMaxFPS = .fps60,
        bitRate: MirroringBitRate = .mbps8,
        stayAwake: Bool = true,
        turnScreenOff: Bool = false,
        readOnly: Bool = false,
        alwaysOnTop: Bool = false,
        borderless: Bool = false,
        windowTitle: String? = nil
    ) {
        self.maxSize = maxSize
        self.maxFPS = maxFPS
        self.bitRate = bitRate
        self.stayAwake = stayAwake
        self.turnScreenOff = turnScreenOff
        self.readOnly = readOnly
        self.alwaysOnTop = alwaysOnTop
        self.borderless = borderless
        self.windowTitle = windowTitle
    }

    private enum CodingKeys: String, CodingKey {
        case maxSize
        case maxFPS
        case bitRate
        case stayAwake
        case turnScreenOff
        case readOnly
        case alwaysOnTop
        case borderless
        case windowTitle
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.maxSize = try container.decodeIfPresent(MirroringMaxSize.self, forKey: .maxSize) ?? .p1280
        self.maxFPS = try container.decodeIfPresent(MirroringMaxFPS.self, forKey: .maxFPS) ?? .fps60
        self.bitRate = try container.decodeIfPresent(MirroringBitRate.self, forKey: .bitRate) ?? .mbps8
        self.stayAwake = try container.decodeIfPresent(Bool.self, forKey: .stayAwake) ?? true
        self.turnScreenOff = try container.decodeIfPresent(Bool.self, forKey: .turnScreenOff) ?? false
        self.readOnly = try container.decodeIfPresent(Bool.self, forKey: .readOnly) ?? false
        self.alwaysOnTop = try container.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? false
        self.borderless = try container.decodeIfPresent(Bool.self, forKey: .borderless) ?? false
        self.windowTitle = try container.decodeIfPresent(String.self, forKey: .windowTitle)
    }

    /// Builds validated argument array targeting an explicit ADB serial (`-s`).
    public func buildArguments(forSerial rawSerial: String) throws -> [String] {
        let serial: String
        do {
            serial = try InputValidator.validateSerial(rawSerial)
        } catch {
            throw ScrcpyError.invalidSerial(rawSerial)
        }

        var args: [String] = [
            "--serial", serial,
            "--max-fps", String(maxFPS.rawValue),
            "--video-bit-rate", bitRate.rawValue
        ]

        if maxSize != .native {
            args.append(contentsOf: ["--max-size", String(maxSize.rawValue)])
        }
        if stayAwake && !readOnly {
            args.append("--stay-awake")
        }
        if turnScreenOff && !readOnly {
            args.append("--turn-screen-off")
        }
        if readOnly {
            args.append("--no-control")
        }
        if alwaysOnTop {
            args.append("--always-on-top")
        }
        if borderless {
            args.append("--window-borderless")
        }
        if let title = sanitizedWindowTitle() {
            args.append(contentsOf: ["--window-title", title])
        }

        return args
    }

    private func sanitizedWindowTitle() -> String? {
        guard let windowTitle else { return nil }
        let cleaned = windowTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { !$0.isNewline }
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(64))
    }
}
