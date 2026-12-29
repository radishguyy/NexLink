import Foundation
import Network
import Security

public enum TLSSessionError: LocalizedError, Sendable, Equatable {
    case missingPeerCertificate
    case certificateFingerprintMismatch(expected: String, actual: String)
    case pairingRejected(String)
    case handshakeFailed(String)
    case unexpectedMessage(String)
    case timeout

    public var errorDescription: String? {
        switch self {
        case .missingPeerCertificate:
            return "Android peer did not present a TLS certificate."
        case .certificateFingerprintMismatch:
            return "Peer certificate fingerprint mismatch. The device identity changed or a MITM was detected. Unpair and re-pair if you reinstalled the Android app."
        case .pairingRejected(let reason):
            return "Pairing rejected: \(reason)"
        case .handshakeFailed(let reason):
            return "TLS session handshake failed: \(reason)"
        case .unexpectedMessage(let detail):
            return "Unexpected protocol message: \(detail)"
        case .timeout:
            return "Timed out waiting for Android peer response."
        }
    }
}

/// Active pairing challenge surfaced to the UI so the user can compare the 6-digit SAS code.
public struct ActivePairingPrompt: Sendable, Equatable, Identifiable {
    public let id: String // Peer device ID
    public let deviceName: String
    public let sasCode: String
    public let serverFingerprint: String

    public init(id: String, deviceName: String, sasCode: String, serverFingerprint: String) {
        self.id = id
        self.deviceName = deviceName
        self.sasCode = sasCode
        self.serverFingerprint = serverFingerprint
    }
}

/// Result of completing the authenticated TLS handshake.
public struct AuthenticatedSessionInfo: Sendable, Equatable {
    public let peerDeviceId: String
    public let peerDeviceName: String
    public let serverCertFingerprint: String
    public let capabilities: [String]
    public let newlyPaired: Bool
}

/// Thread-safe FIFO frame queue bridging Network.framework callbacks to Swift concurrency cleanly.
private actor SessionFrameQueue {
    private var buffered: [Data] = []
    private var waiters: [UUID: CheckedContinuation<Data?, Error>] = [:]
    private var waiterOrder: [UUID] = []
    private var isClosed = false
    private var terminalError: Error?

    func push(_ frame: Data) {
        guard !isClosed else { return }
        if !waiterOrder.isEmpty {
            let id = waiterOrder.removeFirst()
            if let waiter = waiters.removeValue(forKey: id) {
                waiter.resume(returning: frame)
                return
            }
        }
        buffered.append(frame)
    }

    func finish(throwing error: Error?) {
        guard !isClosed else { return }
        isClosed = true
        terminalError = error
        let pendingIds = waiterOrder
        waiterOrder.removeAll()
        for id in pendingIds {
            if let waiter = waiters.removeValue(forKey: id) {
                if let error {
                    waiter.resume(throwing: error)
                } else {
                    waiter.resume(returning: nil)
                }
            }
        }
    }

    func next(timeoutSeconds: TimeInterval? = nil) async throws -> Data? {
        if !buffered.isEmpty {
            return buffered.removeFirst()
        }
        if isClosed {
            if let terminalError {
                throw terminalError
            }
            return nil
        }

        let waiterId = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters[waiterId] = continuation
                waiterOrder.append(waiterId)

                if let timeoutSeconds {
                    Task {
                        try? await Task.sleep(for: .seconds(timeoutSeconds))
                        self.timeoutWaiter(id: waiterId)
                    }
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterId) }
        }
    }

    private func timeoutWaiter(id: UUID) {
        if let waiter = waiters.removeValue(forKey: id) {
            waiterOrder.removeAll { $0 == id }
            waiter.resume(throwing: TLSSessionError.timeout)
        }
    }

    private func cancelWaiter(id: UUID) {
        if let waiter = waiters.removeValue(forKey: id) {
            waiterOrder.removeAll { $0 == id }
            waiter.resume(throwing: CancellationError())
        }
    }
}

/// Coordinates pending `session.ping` / `session.pong` waiters safely across concurrent file traffic.
private actor PingCoordinator {
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]

    func waitForPong(timeoutSeconds: TimeInterval) async throws {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters[id] = continuation
                Task {
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    self.timeout(id: id)
                }
            }
        } onCancel: {
            Task { await self.cancel(id: id) }
        }
    }

    func resolveNextPong() {
        if let firstKey = waiters.keys.first, let cont = waiters.removeValue(forKey: firstKey) {
            cont.resume()
        }
    }

    func failAll(with error: Error) {
        let all = waiters
        waiters.removeAll()
        for cont in all.values {
            cont.resume(throwing: error)
        }
    }

    private func timeout(id: UUID) {
        if let cont = waiters.removeValue(forKey: id) {
            cont.resume(throwing: TLSSessionError.timeout)
        }
    }

    private func cancel(id: UUID) {
        if let cont = waiters.removeValue(forKey: id) {
            cont.resume(throwing: CancellationError())
        }
    }
}

/// Real TLS 1.3 `DeviceTransport` backed by Apple's `Network.framework` (`NWConnection`).
/// Implements length-prefixed framing, channel-bound ECDSA authentication, SAS pairing,
/// cert pinning, and a single-reader multiplexed session message router.
public final class TLSSessionTransport: DeviceTransport, @unchecked Sendable {
    public let transportType: ConnectionType = .wifi
    public let endpoint: WirelessEndpoint

    private let identityManager: DeviceIdentityManager
    private let queue = DispatchQueue(label: "com.nexlink.macos.tls-session", qos: .userInitiated)
    private let lock = NSLock()
    private let frameQueue = SessionFrameQueue()
    private let pingCoordinator = PingCoordinator()

    private var connection: NWConnection?
    private var codec = SessionFrameCodec()
    private var observedServerFingerprint: String?
    private var isConnectedState = false
    private var routerTask: Task<Void, Never>?

    public var onDisconnected: (@Sendable (Error?) -> Void)? {
        get { lock.withLock { _onDisconnected } }
        set { lock.withLock { _onDisconnected = newValue } }
    }
    private var _onDisconnected: (@Sendable (Error?) -> Void)?

    public var onMessageReceived: (@Sendable (SessionMessage) -> Void)? {
        get { lock.withLock { _onMessageReceived } }
        set { lock.withLock { _onMessageReceived = newValue } }
    }
    private var _onMessageReceived: (@Sendable (SessionMessage) -> Void)?

    public init(
        endpoint: WirelessEndpoint,
        identityManager: DeviceIdentityManager = DeviceIdentityManager()
    ) {
        self.endpoint = endpoint
        self.identityManager = identityManager
    }

    public func currentServerFingerprint() -> String? {
        lock.withLock { observedServerFingerprint }
    }

    /// Establishes the TLS connection and captures the Android peer's leaf certificate SHA-256 fingerprint.
    public func connect() async throws {
        guard !lock.withLock({ isConnectedState }) else {
            throw TransportError.alreadyConnected
        }

        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(secOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(secOptions, .TLSv13)

        sec_protocol_options_set_verify_block(secOptions, { [weak self] _, secTrust, complete in
            let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let leaf = chain.first else {
                complete(false)
                return
            }
            let certData = SecCertificateCopyData(leaf) as Data
            let fingerprint = PairingSAS.sha256Hex(certData)
            self?.lock.withLock {
                self?.observedServerFingerprint = fingerprint
            }
            complete(true)
        }, queue)

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = 10
        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)

        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(endpoint.port)) else {
            throw TransportError.connectionFailed("Invalid port \(endpoint.port).")
        }
        let conn = NWConnection(host: NWEndpoint.Host(endpoint.host), port: nwPort, using: parameters)

        lock.withLock {
            self.connection = conn
            self.codec = SessionFrameCodec()
            self.observedServerFingerprint = nil
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeGate()
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { return }
                gate.resumeOnce {
                    conn.cancel()
                    let err = TLSSessionError.timeout
                    Task { await self.frameQueue.finish(throwing: err) }
                    continuation.resume(throwing: err)
                }
            }

            conn.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    timeoutTask.cancel()
                    self.lock.withLock { self.isConnectedState = true }
                    self.startReceiveLoop(on: conn)
                    gate.resumeOnce { continuation.resume() }
                case .failed(let error):
                    timeoutTask.cancel()
                    let wrapped = TransportError.connectionFailed(error.localizedDescription)
                    Task { await self.frameQueue.finish(throwing: wrapped) }
                    gate.resumeOnce { continuation.resume(throwing: wrapped) }
                case .waiting(let error):
                    NexLinkLogger.transport.debug("TLS connection waiting: \(error.localizedDescription, privacy: .public)")
                case .cancelled:
                    timeoutTask.cancel()
                    Task { await self.frameQueue.finish(throwing: nil) }
                    gate.resumeOnce { continuation.resume(throwing: TransportError.connectionFailed("Connection cancelled.")) }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }

        guard currentServerFingerprint() != nil else {
            await disconnect()
            throw TLSSessionError.missingPeerCertificate
        }
    }

    /// Performs the NexLink v1 authenticated handshake (and optional explicit SAS pairing) over the active TLS link,
    /// then automatically starts the multiplexed message router for pings and bidirectional file transfer.
    public func performHandshake(
        allowPairing: Bool,
        onPairingPrompt: (@Sendable (ActivePairingPrompt) -> Void)? = nil
    ) async throws -> AuthenticatedSessionInfo {
        guard let observedFP = currentServerFingerprint() else {
            throw TLSSessionError.missingPeerCertificate
        }

        // 1. Receive server auth.challenge
        guard let challengeData = try await frameQueue.next(timeoutSeconds: 10) else {
            throw TLSSessionError.handshakeFailed("Peer closed connection before sending challenge.")
        }
        let challenge = try SessionFrameCodec.decodeMessage(from: challengeData)
        guard challenge.type == .authChallenge,
              let peerId = challenge.deviceId,
              let peerName = challenge.deviceName,
              let claimedFP = challenge.fingerprint?.lowercased(),
              let nonceBase64 = challenge.nonceBase64 else {
            throw TLSSessionError.unexpectedMessage("Expected auth.challenge, got \(challenge.type.rawValue).")
        }

        guard claimedFP == observedFP else {
            throw TLSSessionError.certificateFingerprintMismatch(expected: claimedFP, actual: observedFP)
        }

        let isAlreadyPinned = await identityManager.isPinned(deviceId: peerId, serverCertFingerprint: observedFP)
        if let existingPin = await identityManager.pinnedPeer(forDeviceId: peerId), !isAlreadyPinned {
            throw TLSSessionError.certificateFingerprintMismatch(
                expected: existingPin.serverCertFingerprint,
                actual: observedFP
            )
        }

        if !isAlreadyPinned && !allowPairing {
            throw TLSSessionError.pairingRejected("Device is not paired yet. Start explicit pairing first.")
        }

        // 2. Compute client identity, SAS code, and channel-bound ECDSA signature.
        let localId = try await identityManager.localDeviceId()
        let localName = await identityManager.localDisplayName()
        let localPubDer = try await identityManager.publicKeyDerBase64()
        let localFP = try await identityManager.localFingerprint()
        let signature = try await identityManager.signAuthChallenge(
            serverCertFingerprint: observedFP,
            nonceBase64: nonceBase64
        )

        if !isAlreadyPinned {
            let sas = PairingSAS.computeCode(fingerprintA: localFP, fingerprintB: observedFP)
            onPairingPrompt?(ActivePairingPrompt(
                id: peerId,
                deviceName: peerName,
                sasCode: sas,
                serverFingerprint: observedFP
            ))
        }

        let response = SessionMessage(
            type: .authResponse,
            deviceId: localId,
            deviceName: localName,
            fingerprint: localFP,
            publicKeyDerBase64: localPubDer,
            nonceBase64: nonceBase64,
            signatureDerBase64: signature,
            pairingRequested: !isAlreadyPinned
        )
        try await sendMessage(response)

        // 3. Await pair.confirm / pair.reject / session.ack
        var newlyPaired = false
        while true {
            let waitSeconds: TimeInterval = isAlreadyPinned ? 10 : 65
            guard let frameData = try await frameQueue.next(timeoutSeconds: waitSeconds) else {
                throw TLSSessionError.handshakeFailed("Peer closed connection during authentication.")
            }
            let message = try SessionFrameCodec.decodeMessage(from: frameData)
            switch message.type {
            case .pairConfirm:
                newlyPaired = true
                let pin = PinnedPeerRecord(
                    id: peerId,
                    deviceName: peerName,
                    serverCertFingerprint: observedFP
                )
                try await identityManager.pinPeer(pin)
                try await sendMessage(SessionMessage(
                    type: .sessionHello,
                    deviceId: localId,
                    deviceName: localName,
                    capabilities: ["ping", "files"]
                ))
            case .pairReject:
                throw TLSSessionError.pairingRejected(message.errorMessage ?? "Rejected on Android device.")
            case .sessionAck:
                guard message.authenticated == true else {
                    throw TLSSessionError.handshakeFailed("Server did not confirm authenticated state.")
                }
                if !isAlreadyPinned && !newlyPaired {
                    let pin = PinnedPeerRecord(
                        id: peerId,
                        deviceName: peerName,
                        serverCertFingerprint: observedFP
                    )
                    try await identityManager.pinPeer(pin)
                    newlyPaired = true
                }
                startSessionRouter()
                return AuthenticatedSessionInfo(
                    peerDeviceId: peerId,
                    peerDeviceName: peerName,
                    serverCertFingerprint: observedFP,
                    capabilities: message.capabilities ?? ["ping"],
                    newlyPaired: newlyPaired
                )
            case .sessionError:
                throw TLSSessionError.handshakeFailed(message.errorMessage ?? message.errorCode ?? "Unknown server error")
            default:
                throw TLSSessionError.unexpectedMessage("Unexpected message '\(message.type.rawValue)' during handshake.")
            }
        }
    }

    /// Sends a `session.ping` frame and waits for a `session.pong` routed via the multiplexed reader loop.
    public func ping(timeoutSeconds: TimeInterval = 5.0) async throws -> Int {
        let startMs = Int64(Date().timeIntervalSince1970 * 1000)
        try await sendMessage(SessionMessage(type: .sessionPing, timestampMs: startMs))
        try await pingCoordinator.waitForPong(timeoutSeconds: timeoutSeconds)
        let endMs = Int64(Date().timeIntervalSince1970 * 1000)
        return max(0, Int(endMs - startMs))
    }

    public func sendMessage(_ message: SessionMessage) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(message)
        try await send(payload)
    }

    public func send(_ data: Data) async throws {
        guard let conn = lock.withLock({ isConnectedState ? connection : nil }) else {
            throw TransportError.notConnected
        }
        let framed = try SessionFrameCodec.encodeFrame(payload: data)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            conn.send(content: framed, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: TransportError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    public func receive() -> AsyncThrowingStream<Data, Error> {
        let inbox = frameQueue
        return AsyncThrowingStream { continuation in
            let readerTask = Task {
                do {
                    while !Task.isCancelled {
                        guard let frame = try await inbox.next() else {
                            continuation.finish()
                            return
                        }
                        continuation.yield(frame)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                readerTask.cancel()
            }
        }
    }

    public func disconnect() async {
        let (conn, task): (NWConnection?, Task<Void, Never>?) = lock.withLock {
            isConnectedState = false
            let c = connection
            let t = routerTask
            connection = nil
            routerTask = nil
            return (c, t)
        }
        task?.cancel()
        conn?.cancel()
        await frameQueue.finish(throwing: nil)
        await pingCoordinator.failAll(with: TransportError.notConnected)
    }

    private func startSessionRouter() {
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                while !Task.isCancelled {
                    guard let frame = try await self.frameQueue.next() else {
                        await self.pingCoordinator.failAll(with: TransportError.notConnected)
                        self.onDisconnected?(nil)
                        return
                    }
                    guard let message = try? SessionFrameCodec.decodeMessage(from: frame) else {
                        continue
                    }
                    switch message.type {
                    case .sessionPing:
                        try? await self.sendMessage(SessionMessage(type: .sessionPong, timestampMs: message.timestampMs))
                    case .sessionPong:
                        await self.pingCoordinator.resolveNextPong()
                    case .sessionError where message.errorCode == "peer_unpaired" || message.errorCode == "service_stopped":
                        let reason = message.errorMessage ?? message.errorCode ?? "Session closed by Android."
                        let err = TLSSessionError.handshakeFailed(reason)
                        await self.pingCoordinator.failAll(with: err)
                        self.onDisconnected?(err)
                        await self.disconnect()
                        return
                    default:
                        self.onMessageReceived?(message)
                    }
                }
            } catch {
                await self.pingCoordinator.failAll(with: error)
                self.onDisconnected?(error)
            }
        }
        lock.withLock {
            routerTask?.cancel()
            routerTask = task
        }
    }

    private func startReceiveLoop(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                let wrapped = TransportError.connectionFailed(error.localizedDescription)
                Task { await self.frameQueue.finish(throwing: wrapped) }
                return
            }
            if let data, !data.isEmpty {
                do {
                    let frames = try self.lock.withLock {
                        try self.codec.appendAndExtractFrames(data)
                    }
                    if !frames.isEmpty {
                        Task {
                            for frame in frames {
                                await self.frameQueue.push(frame)
                            }
                        }
                    }
                } catch {
                    Task { await self.frameQueue.finish(throwing: error) }
                    conn.cancel()
                    return
                }
            }
            if isComplete {
                Task { await self.frameQueue.finish(throwing: nil) }
                return
            }
            self.startReceiveLoop(on: conn)
        }
    }
}

private final class ResumeGate: @unchecked Sendable {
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
