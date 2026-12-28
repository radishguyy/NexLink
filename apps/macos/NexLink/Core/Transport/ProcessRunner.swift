import Foundation

/// Captured output from a subprocess execution.
public struct ProcessResult: Sendable, Equatable {
    public let executablePath: String
    public let arguments: [String]
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(executablePath: String, arguments: [String], exitCode: Int32, stdout: String, stderr: String) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var succeeded: Bool {
        exitCode == 0
    }
}

public enum ProcessRunnerError: LocalizedError, Sendable, Equatable {
    case executableNotFound(String)
    case launchFailed(String)
    case timedOut(seconds: TimeInterval)
    case cancelled
    case nonZeroExit(code: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let path):
            return "Executable not found or not executable: \(path)"
        case .launchFailed(let message):
            return "Failed to launch process: \(message)"
        case .timedOut(let seconds):
            return "Process timed out after \(String(format: "%.1f", seconds)) seconds."
        case .cancelled:
            return "Process execution was cancelled."
        case .nonZeroExit(let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? "Process exited with code \(code)."
                : "Process exited with code \(code): \(trimmed)"
        }
    }
}

/// Protocol enabling dependency injection of mock command runners in tests.
public protocol ProcessExecuting: Sendable {
    func run(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> ProcessResult
}

/// Safe `Process`-based subprocess runner using explicit argument arrays (no shell interpolation).
/// Supports timeouts, cooperative task cancellation, and concurrent stdout/stderr draining.
public struct ProcessRunner: ProcessExecuting, Sendable {
    public init() {}

    public func run(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval = 15.0
    ) async throws -> ProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw ProcessRunnerError.executableNotFound(executablePath)
        }

        try Task.checkCancellation()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // Prevent subprocesses (like `adb pair` if missing args) from blocking on stdin.
        process.standardInput = FileHandle.nullDevice

        let state = ExecutionState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.setContinuation(continuation)

                let stdoutHandle = stdoutPipe.fileHandleForReading
                let stderrHandle = stderrPipe.fileHandleForReading

                stdoutHandle.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                    } else {
                        state.appendStdout(chunk)
                    }
                }

                stderrHandle.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                    } else {
                        state.appendStderr(chunk)
                    }
                }

                process.terminationHandler = { finishedProcess in
                    stdoutHandle.readabilityHandler = nil
                    stderrHandle.readabilityHandler = nil

                    let remainingOut = stdoutHandle.readDataToEndOfFile()
                    if !remainingOut.isEmpty {
                        state.appendStdout(remainingOut)
                    }
                    let remainingErr = stderrHandle.readDataToEndOfFile()
                    if !remainingErr.isEmpty {
                        state.appendStderr(remainingErr)
                    }

                    state.finishTimeout()

                    if state.wasCancelled {
                        state.resume(with: .failure(ProcessRunnerError.cancelled))
                        return
                    }
                    if state.didTimeout {
                        state.resume(with: .failure(ProcessRunnerError.timedOut(seconds: timeout)))
                        return
                    }

                    let result = ProcessResult(
                        executablePath: executablePath,
                        arguments: arguments,
                        exitCode: finishedProcess.terminationStatus,
                        stdout: String(decoding: state.stdoutData, as: UTF8.self),
                        stderr: String(decoding: state.stderrData, as: UTF8.self)
                    )
                    state.resume(with: .success(result))
                }

                do {
                    try process.run()
                    state.attach(process: process)

                    if state.wasCancelled {
                        terminateProcess(process)
                        return
                    }

                    let timeoutWork = DispatchWorkItem {
                        if state.markTimedOut() {
                            terminateProcess(process)
                        }
                    }
                    state.setTimeoutWork(timeoutWork)
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(
                        deadline: .now() + max(0.05, timeout),
                        execute: timeoutWork
                    )
                } catch {
                    stdoutHandle.readabilityHandler = nil
                    stderrHandle.readabilityHandler = nil
                    state.resume(with: .failure(ProcessRunnerError.launchFailed(error.localizedDescription)))
                }
            }
        } onCancel: {
            if let processToStop = state.markCancelled() {
                terminateProcess(processToStop)
            }
        }
    }
}

private func terminateProcess(_ process: Process) {
    guard process.isRunning else { return }
    process.terminate()
    let pid = process.processIdentifier
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
        if process.isRunning {
            kill(pid, SIGKILL)
        }
    }
}

private final class ExecutionState: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ProcessResult, Error>?
    private var process: Process?
    private var timeoutWork: DispatchWorkItem?
    private var _stdout = Data()
    private var _stderr = Data()
    private var _didTimeout = false
    private var _wasCancelled = false
    private var _hasResumed = false

    func setContinuation(_ continuation: CheckedContinuation<ProcessResult, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func attach(process: Process) {
        lock.withLock { self.process = process }
    }

    func setTimeoutWork(_ item: DispatchWorkItem) {
        lock.withLock { self.timeoutWork = item }
    }

    func finishTimeout() {
        lock.withLock {
            timeoutWork?.cancel()
            timeoutWork = nil
        }
    }

    func appendStdout(_ data: Data) {
        lock.withLock { _stdout.append(data) }
    }

    func appendStderr(_ data: Data) {
        lock.withLock { _stderr.append(data) }
    }

    var stdoutData: Data { lock.withLock { _stdout } }
    var stderrData: Data { lock.withLock { _stderr } }
    var didTimeout: Bool { lock.withLock { _didTimeout } }
    var wasCancelled: Bool { lock.withLock { _wasCancelled } }

    func markTimedOut() -> Bool {
        lock.withLock {
            guard !_hasResumed, !_wasCancelled else { return false }
            _didTimeout = true
            return true
        }
    }

    func markCancelled() -> Process? {
        lock.withLock {
            _wasCancelled = true
            timeoutWork?.cancel()
            timeoutWork = nil
            return process
        }
    }

    func resume(with result: Result<ProcessResult, Error>) {
        let cont: CheckedContinuation<ProcessResult, Error>? = lock.withLock {
            guard !_hasResumed else { return nil }
            _hasResumed = true
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(with: result)
    }
}
