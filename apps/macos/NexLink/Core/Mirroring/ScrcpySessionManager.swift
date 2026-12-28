import Foundation
import Observation

public enum MirroringSessionState: Sendable, Equatable {
    case idle
    case starting
    case running(pid: Int32, startedAt: Date)
    case stopping
    case failed(String)

    public var isActive: Bool {
        switch self {
        case .starting, .running:
            return true
        case .idle, .stopping, .failed:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .idle: "Idle"
        case .starting: "Starting…"
        case .running: "Mirroring Active"
        case .stopping: "Stopping…"
        case .failed(let message): "Error: \(message)"
        }
    }
}

/// Manages live `scrcpy` screen mirroring subprocesses on macOS without shell interpolation.
@Observable
@MainActor
public final class ScrcpySessionManager {
    public private(set) var scrcpyPath: String?
    public private(set) var scrcpyVersion: ScrcpyVersionInfo?
    public private(set) var statusMessage: String = "Checking scrcpy…"
    public private(set) var sessionStates: [String: MirroringSessionState] = [:]
    public private(set) var recentLogLines: [String] = []

    public var customScrcpyPath: String {
        didSet {
            UserDefaults.standard.set(customScrcpyPath, forKey: Self.customScrcpyPathKey)
            Task { await refreshAvailability() }
        }
    }

    private static let customScrcpyPathKey = "nexlink.customScrcpyPath"

    private let locator: ScrcpyExecutableLocator
    private let processRunner: any ProcessExecuting
    private var runningProcesses: [String: Process] = [:]

    public init(
        locator: ScrcpyExecutableLocator = ScrcpyExecutableLocator(),
        processRunner: any ProcessExecuting = ProcessRunner()
    ) {
        self.locator = locator
        self.processRunner = processRunner
        self.customScrcpyPath = UserDefaults.standard.string(forKey: Self.customScrcpyPathKey) ?? ""
    }

    public func refreshAvailability() async {
        do {
            let path = try locator.locate(customPath: customScrcpyPath)
            scrcpyPath = path
            let result = try await processRunner.run(executablePath: path, arguments: ["--version"], timeout: 5.0)
            let info = ScrcpyExecutableLocator.parseVersion(result.stdout, executablePath: path)
            scrcpyVersion = info
            statusMessage = "Ready (\(info.version ?? "detected"))"
        } catch {
            scrcpyPath = nil
            scrcpyVersion = nil
            statusMessage = error.localizedDescription
        }
    }

    public func state(forSerial serial: String) -> MirroringSessionState {
        sessionStates[serial] ?? .idle
    }

    public var activeSerials: [String] {
        sessionStates.compactMap { serial, state in
            state.isActive ? serial : nil
        }.sorted()
    }

    public func startMirroring(
        serial: String,
        config: MirroringConfig,
        adbPath: String? = nil
    ) throws {
        if let current = sessionStates[serial], current.isActive {
            throw ScrcpyError.alreadyRunning(serial: serial)
        }

        let executable = try locator.locate(customPath: customScrcpyPath)
        let arguments = try config.buildArguments(forSerial: serial)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        var env = ProcessInfo.processInfo.environment
        if let adbPath, !adbPath.isEmpty {
            env["ADB"] = adbPath
        }
        process.environment = env

        let stderrPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = stdoutPipe

        let stderrBuffer = LogAccumulator()
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: chunk, as: UTF8.self)
            stderrBuffer.append(text)
            let lines = text.split(whereSeparator: \.isNewline).map(String.init)
            if !lines.isEmpty {
                Task { @MainActor [weak self] in
                    self?.appendLogs(lines)
                }
            }
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            }
        }

        sessionStates[serial] = .starting

        process.terminationHandler = { [weak self] finished in
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            let exitCode = finished.terminationStatus
            let capturedErr = stderrBuffer.snapshot()
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasStopping = self.sessionStates[serial] == .stopping
                self.runningProcesses.removeValue(forKey: serial)
                if wasStopping || exitCode == 0 || exitCode == 15 {
                    self.sessionStates[serial] = .idle
                } else {
                    let detail = capturedErr.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
                    self.sessionStates[serial] = .failed(
                        ScrcpyError.processExited(code: exitCode, detail: detail).localizedDescription
                    )
                }
            }
        }

        do {
            try process.run()
            runningProcesses[serial] = process
            sessionStates[serial] = .running(pid: process.processIdentifier, startedAt: Date())
            NexLinkLogger.transport.info("Started scrcpy mirroring for \(serial, privacy: .public) (pid \(process.processIdentifier))")
        } catch {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            sessionStates[serial] = .failed(error.localizedDescription)
            throw ScrcpyError.launchFailed(error.localizedDescription)
        }
    }

    public func stopMirroring(serial: String) {
        guard let process = runningProcesses[serial] else {
            sessionStates[serial] = .idle
            return
        }
        sessionStates[serial] = .stopping
        if process.isRunning {
            process.terminate()
            let pid = process.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
                if process.isRunning {
                    kill(pid, SIGKILL)
                }
            }
        }
    }

    public func stopAll() {
        for serial in Array(runningProcesses.keys) {
            stopMirroring(serial: serial)
        }
    }

    private func appendLogs(_ lines: [String]) {
        recentLogLines.append(contentsOf: lines)
        if recentLogLines.count > 40 {
            recentLogLines.removeFirst(recentLogLines.count - 40)
        }
    }
}

private final class LogAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""

    func append(_ text: String) {
        lock.withLock {
            buffer.append(text)
            if buffer.count > 8_192 {
                buffer = String(buffer.suffix(4_096))
            }
        }
    }

    func snapshot() -> String {
        lock.withLock { buffer }
    }
}
