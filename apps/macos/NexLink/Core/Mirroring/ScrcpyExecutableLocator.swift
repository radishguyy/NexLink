import Foundation

public enum ScrcpyError: LocalizedError, Sendable, Equatable {
    case executableNotFound(searchedPaths: [String])
    case customExecutableInvalid(String)
    case invalidSerial(String)
    case alreadyRunning(serial: String)
    case launchFailed(String)
    case processExited(code: Int32, detail: String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let paths):
            return "scrcpy executable not found. Searched: \(paths.joined(separator: ", ")). Install via Homebrew (`brew install scrcpy`) or set a custom path in Settings."
        case .customExecutableInvalid(let path):
            return "Configured scrcpy path is not executable: \(path)"
        case .invalidSerial(let serial):
            return "Invalid target ADB serial for mirroring: '\(serial)'."
        case .alreadyRunning(let serial):
            return "A mirroring session is already active for \(serial)."
        case .launchFailed(let message):
            return "Failed to launch scrcpy: \(message)"
        case .processExited(let code, let detail):
            return detail.isEmpty ? "scrcpy exited with code \(code)." : "scrcpy exited (\(code)): \(detail)"
        }
    }
}

public struct ScrcpyVersionInfo: Codable, Sendable, Equatable {
    public let rawOutput: String
    public let version: String?
    public let executablePath: String

    public init(rawOutput: String, version: String?, executablePath: String) {
        self.rawOutput = rawOutput
        self.version = version
        self.executablePath = executablePath
    }
}

/// Locates the `scrcpy` binary without shell expansion, mirroring `ADBExecutableLocator`.
public struct ScrcpyExecutableLocator: Sendable {
    private let isExecutable: @Sendable (String) -> Bool
    private let environment: [String: String]

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) {
        self.environment = environment
        self.isExecutable = isExecutable
    }

    public func locate(customPath: String? = nil) throws -> String {
        if let customPath, !customPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isExecutable(trimmed) else {
                throw ScrcpyError.customExecutableInvalid(trimmed)
            }
            return trimmed
        }

        let candidates = candidatePaths()
        for path in candidates where isExecutable(path) {
            return path
        }
        throw ScrcpyError.executableNotFound(searchedPaths: candidates)
    }

    public func candidatePaths() -> [String] {
        var paths: [String] = []
        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/scrcpy"
                if !paths.contains(candidate) {
                    paths.append(candidate)
                }
            }
        }

        let fallbacks = [
            "/usr/local/bin/scrcpy",
            "/opt/homebrew/bin/scrcpy",
            "/usr/local/opt/scrcpy/bin/scrcpy"
        ]
        for candidate in fallbacks where !paths.contains(candidate) {
            paths.append(candidate)
        }
        return paths
    }

    public static func parseVersion(_ output: String, executablePath: String) -> ScrcpyVersionInfo {
        var version: String?
        if let firstLine = output.split(whereSeparator: \.isNewline).first {
            let tokens = firstLine.split(whereSeparator: \.isWhitespace).map(String.init)
            if tokens.count >= 2, tokens[0].lowercased() == "scrcpy" {
                version = tokens[1]
            }
        }
        return ScrcpyVersionInfo(
            rawOutput: output.trimmingCharacters(in: .whitespacesAndNewlines),
            version: version,
            executablePath: executablePath
        )
    }
}
