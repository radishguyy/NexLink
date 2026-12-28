import Foundation
import NexLinkCore

public enum CLICommand: Equatable, Sendable {
    case help
    case doctor(json: Bool)
    case adbVersion(json: Bool)
    case devices(watch: Bool, json: Bool)
    case wifiPair(host: String, pairingPort: Int, code: String?)
    case wifiConnect(host: String, connectionPort: Int)
    case wifiDisconnect(serial: String)
    case diagnostics(json: Bool)
}

public enum CLIParseError: LocalizedError, Equatable, Sendable {
    case missingArguments
    case unknownCommand(String)
    case invalidUsage(String)
    case validation(String)

    public var errorDescription: String? {
        switch self {
        case .missingArguments:
            "Missing command. Run 'nexlink --help' for usage."
        case .unknownCommand(let cmd):
            "Unknown command '\(cmd)'. Run 'nexlink --help' for usage."
        case .invalidUsage(let message):
            message
        case .validation(let message):
            message
        }
    }
}

public enum CLIParser {
    public static let usageText = """
    nexlink — NexLink local connectivity CLI (Milestone 1)

    USAGE:
      nexlink doctor [--json] [--adb <path>]
      nexlink adb version [--json] [--adb <path>]
      nexlink devices [--watch] [--json] [--adb <path>]
      nexlink wifi pair <ip> <pairing-port> [--code <6-digits>] [--adb <path>]
      nexlink wifi connect <ip> <connection-port> [--adb <path>]
      nexlink wifi disconnect <serial> [--adb <path>]
      nexlink diagnostics [--json] [--adb <path>]

    NOTES:
      - If --code is omitted during `wifi pair`, you will be prompted securely on stdin.
      - Pairing port and connection port are distinct Android Wireless Debugging ports.
      - Pairing codes are never logged or saved to disk.
    """

    public struct ParsedInvocation: Equatable, Sendable {
        public let command: CLICommand
        public let customADBPath: String?
    }

    public static func parse(arguments: [String]) throws -> ParsedInvocation {
        var args = arguments
        var json = false
        var watch = false
        var customADBPath: String?
        var pairingCode: String?

        // Extract global/known flags cleanly while preserving positional order.
        var positionals: [String] = []
        var i = 0
        while i < args.count {
            let token = args[i]
            switch token {
            case "-h", "--help", "help":
                return ParsedInvocation(command: .help, customADBPath: nil)
            case "--json":
                json = true
            case "--watch", "-w":
                watch = true
            case "--adb":
                guard i + 1 < args.count else {
                    throw CLIParseError.invalidUsage("Flag '--adb' requires an executable path.")
                }
                i += 1
                customADBPath = args[i]
            case "--code":
                guard i + 1 < args.count else {
                    throw CLIParseError.invalidUsage("Flag '--code' requires a 6-digit pairing code.")
                }
                i += 1
                pairingCode = args[i]
            default:
                if token.hasPrefix("-") {
                    throw CLIParseError.invalidUsage("Unknown flag '\(token)'. Run 'nexlink --help' for usage.")
                }
                positionals.append(token)
            }
            i += 1
        }
        args = positionals

        guard let first = args.first else {
            throw CLIParseError.missingArguments
        }

        switch first {
        case "doctor":
            guard args.count == 1 else {
                throw CLIParseError.invalidUsage("Usage: nexlink doctor [--json]")
            }
            return ParsedInvocation(command: .doctor(json: json), customADBPath: customADBPath)

        case "diagnostics":
            guard args.count == 1 else {
                throw CLIParseError.invalidUsage("Usage: nexlink diagnostics [--json]")
            }
            return ParsedInvocation(command: .diagnostics(json: json), customADBPath: customADBPath)

        case "devices":
            guard args.count == 1 else {
                throw CLIParseError.invalidUsage("Usage: nexlink devices [--watch] [--json]")
            }
            return ParsedInvocation(command: .devices(watch: watch, json: json), customADBPath: customADBPath)

        case "adb":
            guard args.count == 2, args[1] == "version" else {
                throw CLIParseError.invalidUsage("Usage: nexlink adb version [--json]")
            }
            return ParsedInvocation(command: .adbVersion(json: json), customADBPath: customADBPath)

        case "wifi":
            guard args.count >= 2 else {
                throw CLIParseError.invalidUsage("Usage: nexlink wifi <pair|connect|disconnect> ...")
            }
            switch args[1] {
            case "pair":
                guard args.count == 4 else {
                    throw CLIParseError.invalidUsage("Usage: nexlink wifi pair <ip> <pairing-port> [--code <6-digits>]")
                }
                do {
                    let host = try InputValidator.validateHost(args[2])
                    let port = try InputValidator.validatePort(string: args[3])
                    let validatedCode = try pairingCode.map { try InputValidator.validatePairingCode($0) }
                    return ParsedInvocation(
                        command: .wifiPair(host: host, pairingPort: port, code: validatedCode),
                        customADBPath: customADBPath
                    )
                } catch {
                    throw CLIParseError.validation(error.localizedDescription)
                }

            case "connect":
                guard args.count == 4 else {
                    throw CLIParseError.invalidUsage("Usage: nexlink wifi connect <ip> <connection-port>")
                }
                do {
                    let host = try InputValidator.validateHost(args[2])
                    let port = try InputValidator.validatePort(string: args[3])
                    return ParsedInvocation(
                        command: .wifiConnect(host: host, connectionPort: port),
                        customADBPath: customADBPath
                    )
                } catch {
                    throw CLIParseError.validation(error.localizedDescription)
                }

            case "disconnect":
                guard args.count == 3 else {
                    throw CLIParseError.invalidUsage("Usage: nexlink wifi disconnect <serial>")
                }
                do {
                    let serial = try InputValidator.validateSerial(args[2])
                    return ParsedInvocation(
                        command: .wifiDisconnect(serial: serial),
                        customADBPath: customADBPath
                    )
                } catch {
                    throw CLIParseError.validation(error.localizedDescription)
                }

            default:
                throw CLIParseError.invalidUsage("Unknown wifi subcommand '\(args[1])'. Expected pair, connect, or disconnect.")
            }

        default:
            throw CLIParseError.unknownCommand(first)
        }
    }
}
