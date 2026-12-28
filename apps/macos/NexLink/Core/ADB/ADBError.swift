import Foundation

public enum ADBError: LocalizedError, Sendable, Equatable {
    case executableNotFound(searchedPaths: [String])
    case customExecutableInvalid(String)
    case serverUnavailable(String)
    case commandFailed(command: String, message: String)
    case pairingFailed(String)
    case connectionFailed(String)
    case disconnectionFailed(String)
    case deviceUnauthorized(serial: String)
    case deviceOffline(serial: String)
    case deviceNotFound(serial: String)
    case timeout(command: String, seconds: TimeInterval)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let paths):
            let list = paths.joined(separator: ", ")
            return "ADB executable not found. Searched: \(list). Configure a custom path in Settings or install Android platform-tools."
        case .customExecutableInvalid(let path):
            return "Configured ADB path is not executable: \(path)"
        case .serverUnavailable(let detail):
            return "ADB server is unavailable: \(detail)"
        case .commandFailed(let command, let message):
            return "ADB command '\(command)' failed: \(message)"
        case .pairingFailed(let message):
            return "Wireless pairing failed: \(message)"
        case .connectionFailed(let message):
            return "Wireless connection failed: \(message)"
        case .disconnectionFailed(let message):
            return "Failed to disconnect device: \(message)"
        case .deviceUnauthorized(let serial):
            return "Device \(serial) is unauthorized. Unlock the Android phone and accept the USB/Wireless debugging prompt."
        case .deviceOffline(let serial):
            return "Device \(serial) is offline. Check the USB cable or Wi-Fi connection."
        case .deviceNotFound(let serial):
            return "Device \(serial) is no longer connected."
        case .timeout(let command, let seconds):
            return "ADB command '\(command)' timed out after \(String(format: "%.1f", seconds))s."
        case .cancelled:
            return "ADB operation was cancelled."
        }
    }
}
