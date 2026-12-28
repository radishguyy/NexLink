import Foundation

/// Locates the `adb` executable without relying on shell expansion.
public struct ADBExecutableLocator: Sendable {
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
                throw ADBError.customExecutableInvalid(trimmed)
            }
            return trimmed
        }

        let candidates = candidatePaths()
        for path in candidates where isExecutable(path) {
            return path
        }
        throw ADBError.executableNotFound(searchedPaths: candidates)
    }

    public func candidatePaths() -> [String] {
        var paths: [String] = []

        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/adb"
                if !paths.contains(candidate) {
                    paths.append(candidate)
                }
            }
        }

        let home = environment["HOME"] ?? NSHomeDirectory()
        let fallbacks = [
            "/usr/local/bin/adb",
            "/opt/homebrew/bin/adb",
            environment["ANDROID_HOME"].map { "\($0)/platform-tools/adb" },
            environment["ANDROID_SDK_ROOT"].map { "\($0)/platform-tools/adb" },
            "\(home)/Library/Android/sdk/platform-tools/adb"
        ].compactMap { $0 }

        for candidate in fallbacks where !paths.contains(candidate) {
            paths.append(candidate)
        }

        return paths
    }
}
