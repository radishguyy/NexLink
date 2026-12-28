import Foundation
import Darwin

/// Validation errors for user-supplied connectivity inputs.
public enum ValidationError: LocalizedError, Sendable, Equatable {
    case emptyHost
    case invalidHost(String)
    case invalidPort(String)
    case invalidPairingCode
    case invalidSerial(String)

    public var errorDescription: String? {
        switch self {
        case .emptyHost:
            "IP address or hostname cannot be empty."
        case .invalidHost(let value):
            "Invalid IP address or local hostname: '\(value)'."
        case .invalidPort(let value):
            "Port must be an integer between 1 and 65535 (got '\(value)')."
        case .invalidPairingCode:
            "Pairing code must be a 6-digit numeric code."
        case .invalidSerial(let value):
            "Invalid ADB device serial: '\(value)'."
        }
    }
}

/// Strict input validator for network endpoints, pairing codes, and ADB serials.
public enum InputValidator {
    /// Validates an IPv4 address, IPv6 address, or safe local hostname (RFC 1123 subset).
    public static func validateHost(_ rawHost: String) throws -> String {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        guard !host.isEmpty else { throw ValidationError.emptyHost }
        guard host.count <= 253 else { throw ValidationError.invalidHost(rawHost) }

        if isValidIPv4(host) || isValidIPv6(host) || isValidHostname(host) {
            return host
        }
        throw ValidationError.invalidHost(rawHost)
    }

    public static func isValidIPv4(_ host: String) -> Bool {
        var addr = in_addr()
        return host.withCString { inet_pton(AF_INET, $0, &addr) == 1 }
    }

    public static func isValidIPv6(_ host: String) -> Bool {
        var addr = in6_addr()
        return host.withCString { inet_pton(AF_INET6, $0, &addr) == 1 }
    }

    public static func isValidHostname(_ host: String) -> Bool {
        // Reject strings with shell metacharacters, slashes, spaces, or colons.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        guard host.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63 else { return false }
            guard !label.hasPrefix("-"), !label.hasSuffix("-") else { return false }
        }
        // Reject all-numeric malformed IPv4 like "999.999.999.999".
        let allNumericOrDots = host.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789.").contains($0) }
        if allNumericOrDots {
            return false
        }
        return true
    }

    public static func validatePort(_ port: Int) throws -> Int {
        guard (1...65535).contains(port) else {
            throw ValidationError.invalidPort(String(port))
        }
        return port
    }

    public static func validatePort(string rawPort: String) throws -> Int {
        let trimmed = rawPort.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed), (1...65535).contains(value) else {
            throw ValidationError.invalidPort(rawPort)
        }
        return value
    }

    /// Android Wireless Debugging pairing codes are 6 ASCII digits.
    public static func validatePairingCode(_ rawCode: String) throws -> String {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 6, trimmed.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else {
            throw ValidationError.invalidPairingCode
        }
        return trimmed
    }

    /// Validates an ADB serial identifier before passing to `adb -s <serial>`.
    public static func validateSerial(_ rawSerial: String) throws -> String {
        let trimmed = rawSerial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128 else {
            throw ValidationError.invalidSerial(rawSerial)
        }
        // Allow USB serials, IP:port, bracketed IPv6:port, and mDNS service names (`adb-..._adb-tls-connect._tcp`).
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-:[()]")
        guard !trimmed.hasPrefix("-"),
              trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw ValidationError.invalidSerial(rawSerial)
        }
        return trimmed
    }
}
