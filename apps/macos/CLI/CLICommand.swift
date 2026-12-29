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
    case sessionConnect(host: String, port: Int, allowPairing: Bool)
    case fileSend(host: String, port: Int, filePath: String)
    case mirror(serial: String, config: MirroringConfig)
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
            return "Missing command. Run 'nexlink --help' for usage."
        case .unknownCommand(let cmd):
            return "Unknown command '\(cmd)'. Run 'nexlink --help' for usage."
        case .invalidUsage(let message):
            return message
        case .validation(let message):
            return message
        }
    }
}

public enum CLIParser {
    public static let usageText = """
    nexlink — NexLink local connectivity & mirroring CLI (Milestone 2)

    USAGE:
      nexlink doctor [--json] [--adb <path>] [--scrcpy <path>]
      nexlink adb version [--json] [--adb <path>]
      nexlink devices [--watch] [--json] [--adb <path>]
      nexlink wifi pair <ip> <pairing-port> [--code <6-digits>] [--adb <path>]
      nexlink wifi connect <ip> <connection-port> [--adb <path>]
      nexlink wifi disconnect <serial> [--adb <path>]
      nexlink session connect <ip> <tls-port> [--pair]
      nexlink file send <ip> <tls-port> <file-path>
      nexlink mirror <serial> [--max-size <0|1080|1280|1600>] [--max-fps <30|60>] [--bit-rate <4M|8M|12M|16M>] [--stay-awake] [--turn-screen-off] [--read-only] [--always-on-top] [--adb <path>] [--scrcpy <path>]
      nexlink diagnostics [--json] [--adb <path>] [--scrcpy <path>]

    NOTES:
      - If --code is omitted during `wifi pair`, you will be prompted securely on stdin.
      - `session connect --pair` performs TLS 1.3 handshake with 6-digit SAS verification against Android companion.
      - Pairing codes and private keys are never logged or saved in plaintext.
    """

    public struct ParsedInvocation: Equatable, Sendable {
        public let command: CLICommand
        public let customADBPath: String?
        public let customScrcpyPath: String?
    }

    public static func parse(arguments: [String]) throws -> ParsedInvocation {
        var json = false
        var watch = false
        var allowPairing = false
        var customADBPath: String?
        var customScrcpyPath: String?
        var pairingCode: String?
        var maxSize: MirroringMaxSize = .p1280
        var maxFPS: MirroringMaxFPS = .fps60
        var bitRate: MirroringBitRate = .mbps8
        var stayAwake = false
        var turnScreenOff = false
        var readOnly = false
        var alwaysOnTop = false

        var positionals: [String] = []
        var i = 0
        while i < arguments.count {
            let token = arguments[i]
            switch token {
            case "-h", "--help", "help":
                return ParsedInvocation(command: .help, customADBPath: nil, customScrcpyPath: nil)
            case "--json":
                json = true
            case "--watch", "-w":
                watch = true
            case "--pair":
                allowPairing = true
            case "--stay-awake":
                stayAwake = true
            case "--turn-screen-off":
                turnScreenOff = true
            case "--read-only":
                readOnly = true
            case "--always-on-top":
                alwaysOnTop = true
            case "--adb":
                guard i + 1 < arguments.count else {
                    throw CLIParseError.invalidUsage("Flag '--adb' requires an executable path.")
                }
                i += 1
                customADBPath = arguments[i]
            case "--scrcpy":
                guard i + 1 < arguments.count else {
                    throw CLIParseError.invalidUsage("Flag '--scrcpy' requires an executable path.")
                }
                i += 1
                customScrcpyPath = arguments[i]
            case "--code":
                guard i + 1 < arguments.count else {
                    throw CLIParseError.invalidUsage("Flag '--code' requires a 6-digit pairing code.")
                }
                i += 1
                pairingCode = arguments[i]
            case "--max-size":
                guard i + 1 < arguments.count else {
                    throw CLIParseError.invalidUsage("Flag '--max-size' requires 0, 1080, 1280, or 1600.")
                }
                i += 1
                guard let raw = Int(arguments[i]), let parsed = MirroringMaxSize(rawValue: raw) else {
                    throw CLIParseError.validation("Invalid --max-size '\(arguments[i])'. Allowed: 0, 1080, 1280, 1600.")
                }
                maxSize = parsed
            case "--max-fps":
                guard i + 1 < arguments.count else {
                    throw CLIParseError.invalidUsage("Flag '--max-fps' requires 30 or 60.")
                }
                i += 1
                guard let raw = Int(arguments[i]), let parsed = MirroringMaxFPS(rawValue: raw) else {
                    throw CLIParseError.validation("Invalid --max-fps '\(arguments[i])'. Allowed: 30, 60.")
                }
                maxFPS = parsed
            case "--bit-rate":
                guard i + 1 < arguments.count else {
                    throw CLIParseError.invalidUsage("Flag '--bit-rate' requires 4M, 8M, 12M, or 16M.")
                }
                i += 1
                guard let parsed = MirroringBitRate(rawValue: arguments[i].uppercased()) else {
                    throw CLIParseError.validation("Invalid --bit-rate '\(arguments[i])'. Allowed: 4M, 8M, 12M, 16M.")
                }
                bitRate = parsed
            default:
                if token.hasPrefix("-") {
                    throw CLIParseError.invalidUsage("Unknown flag '\(token)'. Run 'nexlink --help' for usage.")
                }
                positionals.append(token)
            }
            i += 1
        }

        let args = positionals
        guard let first = args.first else {
            throw CLIParseError.missingArguments
        }

        switch first {
        case "doctor":
            guard args.count == 1 else {
                throw CLIParseError.invalidUsage("Usage: nexlink doctor [--json]")
            }
            return ParsedInvocation(command: .doctor(json: json), customADBPath: customADBPath, customScrcpyPath: customScrcpyPath)

        case "diagnostics":
            guard args.count == 1 else {
                throw CLIParseError.invalidUsage("Usage: nexlink diagnostics [--json]")
            }
            return ParsedInvocation(command: .diagnostics(json: json), customADBPath: customADBPath, customScrcpyPath: customScrcpyPath)

        case "devices":
            guard args.count == 1 else {
                throw CLIParseError.invalidUsage("Usage: nexlink devices [--watch] [--json]")
            }
            return ParsedInvocation(command: .devices(watch: watch, json: json), customADBPath: customADBPath, customScrcpyPath: customScrcpyPath)

        case "adb":
            guard args.count == 2, args[1] == "version" else {
                throw CLIParseError.invalidUsage("Usage: nexlink adb version [--json]")
            }
            return ParsedInvocation(command: .adbVersion(json: json), customADBPath: customADBPath, customScrcpyPath: customScrcpyPath)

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
                        customADBPath: customADBPath,
                        customScrcpyPath: customScrcpyPath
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
                        customADBPath: customADBPath,
                        customScrcpyPath: customScrcpyPath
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
                        customADBPath: customADBPath,
                        customScrcpyPath: customScrcpyPath
                    )
                } catch {
                    throw CLIParseError.validation(error.localizedDescription)
                }

            default:
                throw CLIParseError.invalidUsage("Unknown wifi subcommand '\(args[1])'. Expected pair, connect, or disconnect.")
            }

        case "session":
            guard args.count == 4, args[1] == "connect" else {
                throw CLIParseError.invalidUsage("Usage: nexlink session connect <ip> <tls-port> [--pair]")
            }
            do {
                let host = try InputValidator.validateHost(args[2])
                let port = try InputValidator.validatePort(string: args[3])
                return ParsedInvocation(
                    command: .sessionConnect(host: host, port: port, allowPairing: allowPairing),
                    customADBPath: customADBPath,
                    customScrcpyPath: customScrcpyPath
                )
            } catch {
                throw CLIParseError.validation(error.localizedDescription)
            }

        case "file":
            guard args.count == 5, args[1] == "send" else {
                throw CLIParseError.invalidUsage("Usage: nexlink file send <ip> <tls-port> <file-path>")
            }
            do {
                let host = try InputValidator.validateHost(args[2])
                let port = try InputValidator.validatePort(string: args[3])
                let path = args[4].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty else {
                    throw CLIParseError.validation("File path cannot be empty.")
                }
                return ParsedInvocation(
                    command: .fileSend(host: host, port: port, filePath: path),
                    customADBPath: customADBPath,
                    customScrcpyPath: customScrcpyPath
                )
            } catch let error as CLIParseError {
                throw error
            } catch {
                throw CLIParseError.validation(error.localizedDescription)
            }

        case "mirror":
            guard args.count == 2 else {
                throw CLIParseError.invalidUsage("Usage: nexlink mirror <serial> [options]")
            }
            do {
                let serial = try InputValidator.validateSerial(args[1])
                let config = MirroringConfig(
                    maxSize: maxSize,
                    maxFPS: maxFPS,
                    bitRate: bitRate,
                    stayAwake: stayAwake,
                    turnScreenOff: turnScreenOff,
                    readOnly: readOnly,
                    alwaysOnTop: alwaysOnTop,
                    windowTitle: "NexLink — \(serial)"
                )
                return ParsedInvocation(
                    command: .mirror(serial: serial, config: config),
                    customADBPath: customADBPath,
                    customScrcpyPath: customScrcpyPath
                )
            } catch {
                throw CLIParseError.validation(error.localizedDescription)
            }

        default:
            throw CLIParseError.unknownCommand(first)
        }
    }
}
