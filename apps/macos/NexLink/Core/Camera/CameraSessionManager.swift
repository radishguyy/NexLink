import AVFoundation
import CoreMedia
import Foundation
import Network
import Observation
import Security

/// Thread-safe fan-out broadcaster for decoded `CMSampleBuffer` frames (feeds SwiftUI preview,
/// detached clean camera window, and any future CoreMediaIO virtual webcam sink).
public final class CameraFrameBroadcaster: @unchecked Sendable {
    public typealias FrameSink = @Sendable (CMSampleBuffer) -> Void
    private let lock = NSLock()
    private var sinks: [UUID: FrameSink] = [:]

    public init() {}

    @discardableResult
    public func addSink(_ sink: @escaping FrameSink) -> UUID {
        let id = UUID()
        lock.withLock { sinks[id] = sink }
        return id
    }

    public func removeSink(_ id: UUID) {
        lock.withLock { _ = sinks.removeValue(forKey: id) }
    }

    public func broadcast(_ sampleBuffer: CMSampleBuffer) {
        let current = lock.withLock { Array(sinks.values) }
        for sink in current {
            sink(sampleBuffer)
        }
    }
}

/// Coordinates Android CameraX H.264 streaming over TLS 1.3 and Intel QuickSync VideoToolbox decoding.
@Observable
@MainActor
public final class CameraSessionManager {
    public private(set) var state: CameraStreamState = .idle
    public private(set) var activePeerId: String?
    public private(set) var activePeerName: String?
    public var config = CameraConfig()

    public let broadcaster = CameraFrameBroadcaster()

    private struct SessionEntry {
        let peerName: String
        let host: String
        let serverCertFingerprint: String
        let transport: TLSSessionTransport
    }

    private var sessions: [String: SessionEntry] = [:]
    private var readyContinuation: CheckedContinuation<(Int, String), Error>?
    private var mediaConnection: NWConnection?
    private let mediaQueue = DispatchQueue(label: "com.nexlink.macos.camera-media", qos: .userInteractive)
    private let decoder = H264VideoDecoder()
    private let stats = StreamStatsCounter()
    private var statsTask: Task<Void, Never>?

    public init() {
        let broadcaster = self.broadcaster
        let stats = self.stats
        decoder.setFrameHandler { sampleBuffer, width, height in
            stats.recordDecodedFrame(width: width, height: height)
            broadcaster.broadcast(sampleBuffer)
        }
    }

    public func registerSession(
        peerDeviceId: String,
        peerDeviceName: String,
        host: String,
        serverCertFingerprint: String,
        transport: TLSSessionTransport
    ) {
        sessions[peerDeviceId] = SessionEntry(
            peerName: peerDeviceName,
            host: host,
            serverCertFingerprint: serverCertFingerprint.lowercased(),
            transport: transport
        )
    }

    public func unregisterSession(peerDeviceId: String) {
        sessions.removeValue(forKey: peerDeviceId)
        if activePeerId == peerDeviceId {
            teardownMediaChannel(newState: .idle)
        }
    }

    public func startCamera(forPeerId peerDeviceId: String) async {
        guard let entry = sessions[peerDeviceId] else {
            state = .failed("No active authenticated TLS session for this device.")
            return
        }

        if state.isActive {
            await stopCamera()
        }

        activePeerId = peerDeviceId
        activePeerName = entry.peerName
        state = .starting

        do {
            try await entry.transport.sendMessage(
                SessionMessage(
                    type: .cameraStart,
                    cameraLens: config.lens.rawValue,
                    videoWidth: config.resolution.width,
                    videoHeight: config.resolution.height,
                    videoFPS: config.fps.rawValue,
                    videoBitRateBps: config.bitRate.rawValue,
                    torchEnabled: config.torchEnabled
                )
            )

            let (mediaPort, mediaToken) = try await waitForCameraReady(timeoutSeconds: 12)
            try await connectMediaStream(
                host: entry.host,
                port: mediaPort,
                expectedCertFP: entry.serverCertFingerprint,
                mediaToken: mediaToken
            )
            startStatsLoop()
        } catch {
            teardownMediaChannel(newState: .failed(error.localizedDescription))
        }
    }

    public func updateLiveControls() async {
        guard state.isActive, let peerId = activePeerId, let entry = sessions[peerId] else { return }
        try? await entry.transport.sendMessage(
            SessionMessage(
                type: .cameraUpdate,
                cameraLens: config.lens.rawValue,
                videoWidth: config.resolution.width,
                videoHeight: config.resolution.height,
                videoFPS: config.fps.rawValue,
                videoBitRateBps: config.bitRate.rawValue,
                torchEnabled: config.torchEnabled
            )
        )
    }

    public func stopCamera() async {
        if let peerId = activePeerId, let entry = sessions[peerId] {
            state = .stopping
            try? await entry.transport.sendMessage(SessionMessage(type: .cameraStop))
        }
        teardownMediaChannel(newState: .idle)
    }

    public func handleControlMessage(_ message: SessionMessage, fromPeerId peerId: String) {
        switch message.type {
        case .cameraReady:
            guard let port = message.mediaPort, let token = message.mediaToken, !token.isEmpty else {
                resumeReady(throwing: TLSSessionError.unexpectedMessage("Malformed camera.ready payload."))
                return
            }
            resumeReady(returning: (port, token))

        case .cameraError:
            let detail = message.errorMessage ?? message.errorCode ?? "Camera error on Android."
            if readyContinuation != nil {
                resumeReady(throwing: TLSSessionError.handshakeFailed(detail))
            } else if activePeerId == peerId {
                teardownMediaChannel(newState: .failed(detail))
            }

        case .cameraStop:
            if activePeerId == peerId {
                teardownMediaChannel(newState: .idle)
            }

        default:
            break
        }
    }

    /// Launches `scrcpy 3.3.4 --video-source=camera` as an optional ADB-backed lens viewer (supports all 8 lenses).
    public func launchScrcpyCameraPreview(
        serial: String,
        facing: CameraLens,
        scrcpyPath: String,
        adbPath: String?
    ) throws {
        let validatedSerial = try InputValidator.validateSerial(serial)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: scrcpyPath)
        process.arguments = [
            "--serial", validatedSerial,
            "--video-source=camera",
            "--camera-facing=\(facing.rawValue)",
            "--camera-size=\(config.resolution.rawValue)",
            "--camera-fps=\(config.fps.rawValue)",
            "--no-audio",
            "--window-title", "NexLink Camera (scrcpy)"
        ]
        var env = ProcessInfo.processInfo.environment
        if let adbPath, !adbPath.isEmpty {
            env["ADB"] = adbPath
        }
        process.environment = env
        try process.run()
    }

    // MARK: - Dedicated TLS 1.3 Binary Media Channel

    private func connectMediaStream(
        host: String,
        port: Int,
        expectedCertFP: String,
        mediaToken: String
    ) async throws {
        let normalizedHost = DeviceRegistry.normalizeHost(host)
        let endpoint = try WirelessEndpoint(host: normalizedHost, port: port)

        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(secOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(secOptions, .TLSv13)

        // Pin strictly to the exact Android TLS certificate already verified on the control session.
        sec_protocol_options_set_verify_block(secOptions, { _, secTrust, complete in
            let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let leaf = chain.first else {
                complete(false)
                return
            }
            let actualFP = PairingSAS.sha256Hex(SecCertificateCopyData(leaf) as Data)
            complete(actualFP.caseInsensitiveCompare(expectedCertFP) == .orderedSame)
        }, mediaQueue)

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = 8
        tcpOptions.noDelay = true
        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)

        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(endpoint.port)) else {
            throw TransportError.connectionFailed("Invalid camera media port \(endpoint.port).")
        }

        let conn = NWConnection(host: NWEndpoint.Host(endpoint.host), port: nwPort, using: parameters)
        mediaConnection?.cancel()
        mediaConnection = conn
        stats.reset()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = MediaResumeGate()
            let timeoutTask = Task {
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                gate.resumeOnce {
                    conn.cancel()
                    continuation.resume(throwing: TLSSessionError.timeout)
                }
            }

            conn.stateUpdateHandler = { [weak self] newState in
                guard let self else { return }
                switch newState {
                case .ready:
                    timeoutTask.cancel()
                    gate.resumeOnce { continuation.resume() }
                case .failed(let error):
                    timeoutTask.cancel()
                    gate.resumeOnce { continuation.resume(throwing: TransportError.connectionFailed(error.localizedDescription)) }
                    Task { @MainActor [weak self] in
                        if self?.mediaConnection === conn {
                            self?.teardownMediaChannel(newState: .failed(error.localizedDescription))
                        }
                    }
                case .cancelled:
                    timeoutTask.cancel()
                    gate.resumeOnce { continuation.resume(throwing: TransportError.connectionFailed("Camera stream cancelled.")) }
                default:
                    break
                }
            }
            conn.start(queue: mediaQueue)
        }

        // Send 4-byte length-prefixed one-time mediaToken frame to authorize media stream.
        let tokenFrame = try SessionFrameCodec.encodeFrame(payload: Data(mediaToken.utf8))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            conn.send(content: tokenFrame, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: TransportError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }

        // Start binary H.264 receive loop.
        let codecBox = MediaCodecBox()
        startMediaReceiveLoop(on: conn, codecBox: codecBox, decoder: decoder, stats: stats)
    }

    private nonisolated func startMediaReceiveLoop(
        on conn: NWConnection,
        codecBox: MediaCodecBox,
        decoder: H264VideoDecoder,
        stats: StreamStatsCounter
    ) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 131_072) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                Task { @MainActor [weak self] in
                    if self?.mediaConnection === conn {
                        self?.teardownMediaChannel(newState: .failed(error.localizedDescription))
                    }
                }
                return
            }

            if let data, !data.isEmpty {
                stats.recordBytes(data.count)
                do {
                    let frames = try codecBox.appendAndExtract(data)
                    for frame in frames {
                        decoder.decode(annexBData: frame.payload, ptsUs: frame.ptsUs)
                    }
                } catch {
                    conn.cancel()
                    Task { @MainActor [weak self] in
                        if self?.mediaConnection === conn {
                            self?.teardownMediaChannel(newState: .failed(error.localizedDescription))
                        }
                    }
                    return
                }
            }

            if isComplete {
                Task { @MainActor [weak self] in
                    if self?.mediaConnection === conn {
                        self?.teardownMediaChannel(newState: .idle)
                    }
                }
                return
            }

            self.startMediaReceiveLoop(on: conn, codecBox: codecBox, decoder: decoder, stats: stats)
        }
    }

    private func startStatsLoop() {
        statsTask?.cancel()
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { break }
                let snap = self.stats.sampleAndResetWindow()
                if snap.width > 0 {
                    self.state = .streaming(width: snap.width, height: snap.height, fps: snap.fps, mbps: snap.mbps)
                }
            }
        }
    }

    private func teardownMediaChannel(newState: CameraStreamState) {
        statsTask?.cancel()
        statsTask = nil
        resumeReady(throwing: CancellationError())
        mediaConnection?.cancel()
        mediaConnection = nil
        decoder.invalidate()
        activePeerId = nil
        activePeerName = nil
        state = newState
    }

    private func waitForCameraReady(timeoutSeconds: TimeInterval) async throws -> (Int, String) {
        try await withCheckedThrowingContinuation { continuation in
            readyContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard let self, self.readyContinuation != nil else { return }
                self.resumeReady(throwing: TLSSessionError.timeout)
            }
        }
    }

    private func resumeReady(returning value: (Int, String)) {
        guard let cont = readyContinuation else { return }
        readyContinuation = nil
        cont.resume(returning: value)
    }

    private func resumeReady(throwing error: Error) {
        guard let cont = readyContinuation else { return }
        readyContinuation = nil
        cont.resume(throwing: error)
    }
}

private final class MediaCodecBox: @unchecked Sendable {
    private var codec = CameraFrameCodec()
    func appendAndExtract(_ data: Data) throws -> [CameraBinaryFrame] {
        try codec.appendAndExtract(data)
    }
}

private final class MediaResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func resumeOnce(_ block: () -> Void) {
        let shouldRun = lock.withLock {
            guard !resumed else { return false }
            resumed = true
            return true
        }
        if shouldRun { block() }
    }
}

private final class StreamStatsCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var frameCount = 0
    private var byteCount = 0
    private var width = 0
    private var height = 0
    private var lastSample = Date()

    func reset() {
        lock.withLock {
            frameCount = 0
            byteCount = 0
            width = 0
            height = 0
            lastSample = Date()
        }
    }

    func recordBytes(_ count: Int) {
        lock.withLock { byteCount += count }
    }

    func recordDecodedFrame(width: Int, height: Int) {
        lock.withLock {
            frameCount += 1
            self.width = width
            self.height = height
        }
    }

    func sampleAndResetWindow() -> (width: Int, height: Int, fps: Double, mbps: Double) {
        lock.withLock {
            let now = Date()
            let elapsed = max(0.1, now.timeIntervalSince(lastSample))
            let fps = Double(frameCount) / elapsed
            let mbps = (Double(byteCount) * 8.0) / (elapsed * 1_000_000.0)
            frameCount = 0
            byteCount = 0
            lastSample = now
            return (width, height, fps, mbps)
        }
    }
}
