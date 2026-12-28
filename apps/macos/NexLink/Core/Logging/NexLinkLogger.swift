import Foundation
import os

/// Structured logger using Apple's unified logging system (`os.Logger`) with secret redaction.
public enum NexLinkLogger {
    private static let subsystem = "com.nexlink.macos"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let adb = Logger(subsystem: subsystem, category: "adb")
    public static let discovery = Logger(subsystem: subsystem, category: "discovery")
    public static let transport = Logger(subsystem: subsystem, category: "transport")
    public static let security = Logger(subsystem: subsystem, category: "security")
    public static let persistence = Logger(subsystem: subsystem, category: "persistence")

    /// Redacts sensitive tokens such as 6-digit pairing codes from argument lists before logging.
    public static func redactedArguments(_ arguments: [String]) -> String {
        guard !arguments.isEmpty else { return "" }
        var output: [String] = []
        var redactNext = false
        for (index, arg) in arguments.enumerated() {
            if redactNext {
                output.append("[REDACTED]")
                redactNext = false
                continue
            }
            if arg == "pair" && index == 0 {
                output.append(arg)
                // `adb pair <host:port> [code]` — redact the 3rd token if present.
                if arguments.count >= 3 {
                    output.append(arguments[1])
                    output.append("[REDACTED]")
                    break
                }
                continue
            }
            if arg == "--code" || arg == "-c" {
                output.append(arg)
                redactNext = true
                continue
            }
            output.append(arg)
        }
        return output.joined(separator: " ")
    }
}
