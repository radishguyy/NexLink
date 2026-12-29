import Foundation
import Observation

/// Central application state coordinator driving the SwiftUI interface.
/// All device entries come strictly from real ADB enumeration, Bonjour discovery, and TLS sessions.
@Observable
@MainActor
public final class ConnectionManager {
    public private(set) var devices: [Device] = []
    public private(set) var trustedDevices: [TrustedDeviceRecord] = []
    public private(set) var pinnedPeers: [PinnedPeerRecord] = []
    public private(set) var activePairingPrompt: ActivePairingPrompt?
    public private(set) var adbPath: String?
    public private(set) var adbVersion: ADBVersionInfo?
    public private(set) var adbStatusMessage: String = "Checking ADB…"
    public private(set) var bonjourState: BonjourBrowserState = .idle
    public private(set) var isRefreshing: Bool = false
    public private(set) var isPerformingAction: Bool = false
    public private(set) var lastUpdated: Date?
    public private(set) var lastError: String?
    public private(set) var lastSuccessMessage: String?

    public let mirroring: ScrcpySessionManager
    public let fileTransfer: FileTransferManager
    public let camera: CameraSessionManager

    public var customADBPath: String {
        didSet {
            UserDefaults.standard.set(customADBPath, forKey: Self.customADBPathKey)
            Task {
                await adbClient.setCustomExecutablePath(customADBPath)
                await refreshAll()
            }
        }
    }

    public var autoReconnectPinnedPeers: Bool {
        didSet {
            UserDefaults.standard.set(autoReconnectPinnedPeers, forKey: Self.autoReconnectKey)
            if autoReconnectPinnedPeers {
                manuallyEndedCompanionIDs.removeAll()
                attemptAutoReconnectIfEligible()
            }
        }
    }

    private static let customADBPathKey = "nexlink.customADBPath"
    private static let autoReconnectKey = "nexlink.autoReconnectPinnedPeers"

    private let adbClient: ADBClient
    private let bonjourBrowser: BonjourBrowser
    private let trustedStore: TrustedDeviceStore
    private let identityManager: DeviceIdentityManager
    private var registry = DeviceRegistry()
    private var latestADBDevices: [Device] = []
    private var latestBonjourServices: [DiscoveredService] = []
    private var activeSessions: [String: TLSSessionTransport] = [:]
    private var activeSessionLatencies: [String: Int?] = [:]
    private var keepaliveTasks: [String: Task<Void, Never>] = [:]
    private var connectingCompanionIDs: Set<String> = []
    private var manuallyEndedCompanionIDs: Set<String> = []
    private var lastAutoReconnectAttempt: [String: Date] = [:]
    private var pollingTask: Task<Void, Never>?

    public init(
        adbClient: ADBClient = ADBClient(),
        bonjourBrowser: BonjourBrowser = BonjourBrowser(),
        trustedStore: TrustedDeviceStore = TrustedDeviceStore(),
        identityManager: DeviceIdentityManager = DeviceIdentityManager(),
        mirroring: ScrcpySessionManager = ScrcpySessionManager(),
        fileTransfer: FileTransferManager = FileTransferManager(),
        camera: CameraSessionManager = CameraSessionManager()
    ) {
        self.adbClient = adbClient
        self.bonjourBrowser = bonjourBrowser
        self.trustedStore = trustedStore
        self.identityManager = identityManager
        self.mirroring = mirroring
        self.fileTransfer = fileTransfer
        self.camera = camera
        self.customADBPath = UserDefaults.standard.string(forKey: Self.customADBPathKey) ?? ""
        if UserDefaults.standard.object(forKey: Self.autoReconnectKey) == nil {
            self.autoReconnectPinnedPeers = true
        } else {
            self.autoReconnectPinnedPeers = UserDefaults.standard.bool(forKey: Self.autoReconnectKey)
        }

        configureBonjourCallbacks()
    }

    public var connectedDevices: [Device] {
        devices.filter { $0.connectionState == .connected }
    }

    public var availableDevices: [Device] {
        devices.filter { $0.connectionState != .connected }
    }

    public var authenticatedDevices: [Device] {
        devices.filter { $0.activeLayers.contains(.authenticatedSession) && $0.companionDeviceId != nil }
    }

    public func start() {
        Task {
            if !customADBPath.isEmpty {
                await adbClient.setCustomExecutablePath(customADBPath)
            }
            trustedDevices = await trustedStore.loadAll()
            pinnedPeers = await identityManager.loadPinnedPeers()
            await mirroring.refreshAvailability()
            await refreshAll()
            attemptAutoReconnectIfEligible()
        }

        bonjourBrowser.start()

        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self else { break }
                await self.refreshADB(silent: true)
            }
        }
    }

    public func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        bonjourBrowser.stop()
        mirroring.stopAll()
        for task in keepaliveTasks.values {
            task.cancel()
        }
        keepaliveTasks.removeAll()
        let sessionsToClose = Array(activeSessions)
        activeSessions.removeAll()
        activeSessionLatencies.removeAll()
        for (peerId, _) in sessionsToClose {
            fileTransfer.unregisterSession(peerDeviceId: peerId)
            camera.unregisterSession(peerDeviceId: peerId)
        }
        Task {
            for (_, session) in sessionsToClose {
                await session.disconnect()
            }
        }
    }

    public func refreshAll() async {
        await refreshADB(silent: false)
        trustedDevices = await trustedStore.loadAll()
        pinnedPeers = await identityManager.loadPinnedPeers()
        await mirroring.refreshAvailability()
        reconcileDevices()
    }

    public func refreshADB(silent: Bool = false) async {
        if !silent {
            isRefreshing = true
        }
        defer {
            if !silent {
                isRefreshing = false
            }
        }

        do {
            let path = try await adbClient.executablePath()
            adbPath = path
            let version = try await adbClient.version()
            adbVersion = version
            adbStatusMessage = "Ready (\(version.bridgeVersion ?? "detected"))"

            let enumerated = try await adbClient.enumerateDevices()
            latestADBDevices = enumerated
            reconcileDevices()
            lastUpdated = Date()
            if !silent {
                lastError = nil
            }
        } catch {
            adbPath = nil
            adbVersion = nil
            adbStatusMessage = error.localizedDescription
            latestADBDevices = []
            reconcileDevices()
            if !silent {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Authenticated NexLink TLS Session & Pairing (Milestone 2A / 3A)

    public func connectOrPairNexLinkSession(for device: Device, allowPairing: Bool = true, silent: Bool = false) async {
        if !silent {
            clearAlerts()
        }
        guard let companionHost = device.companionHost,
              let companionPort = device.companionPort,
              let companionId = device.companionDeviceId else {
            if !silent {
                lastError = "No active _nexlink._tcp companion endpoint found for '\(device.name)'. Ensure NexLink is running on Android."
            }
            return
        }

        guard !connectingCompanionIDs.contains(companionId) else { return }
        connectingCompanionIDs.insert(companionId)
        manuallyEndedCompanionIDs.remove(companionId)
        defer { connectingCompanionIDs.remove(companionId) }

        await disconnectNexLinkSession(companionId: companionId, userInitiated: false)

        if !silent {
            isPerformingAction = true
        }
        defer {
            if !silent {
                isPerformingAction = false
            }
            activePairingPrompt = nil
        }

        do {
            let normalizedHost = DeviceRegistry.normalizeHost(companionHost)
            let endpoint = try WirelessEndpoint(host: normalizedHost, port: companionPort)
            let transport = TLSSessionTransport(endpoint: endpoint, identityManager: identityManager)
            try await transport.connect()

            let info = try await transport.performHandshake(allowPairing: allowPairing) { [weak self] prompt in
                Task { @MainActor [weak self] in
                    self?.activePairingPrompt = prompt
                }
            }

            activeSessions[info.peerDeviceId] = transport
            pinnedPeers = await identityManager.loadPinnedPeers()
            fileTransfer.registerSession(
                peerDeviceId: info.peerDeviceId,
                peerDeviceName: device.name,
                transport: transport
            )
            camera.registerSession(
                peerDeviceId: info.peerDeviceId,
                peerDeviceName: device.name,
                host: normalizedHost,
                serverCertFingerprint: info.serverCertFingerprint,
                transport: transport
            )

            // Multiplex incoming session messages cleanly across FileTransferManager & CameraSessionManager.
            let peerId = info.peerDeviceId
            let peerName = device.name
            transport.onMessageReceived = { [weak self] message in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if message.type.rawValue.hasPrefix("camera.") {
                        self.camera.handleControlMessage(message, fromPeerId: peerId)
                    } else {
                        self.fileTransfer.handleSessionMessage(message, fromPeerId: peerId, peerName: peerName)
                    }
                }
            }
            transport.onDisconnected = { [weak self] disconnectError in
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessions[peerId] === transport else { return }
                    await self.disconnectNexLinkSession(companionId: peerId, userInitiated: false)
                    if let message = disconnectError?.localizedDescription {
                        if message.localizedCaseInsensitiveContains("unpaired") {
                            try? await self.identityManager.unpair(deviceId: peerId)
                            self.pinnedPeers = await self.identityManager.loadPinnedPeers()
                            self.reconcileDevices()
                        }
                        self.lastError = message
                    }
                }
            }

            let rtt = try? await transport.ping()
            activeSessionLatencies[info.peerDeviceId] = rtt
            startKeepalive(for: info.peerDeviceId, transport: transport)
            reconcileDevices()

            if !silent {
                if info.newlyPaired {
                    lastSuccessMessage = "Paired and authenticated TLS session with \(info.peerDeviceName)."
                } else {
                    let rttText = rtt.map { " (\($0) ms)" } ?? ""
                    lastSuccessMessage = "Authenticated TLS session with \(info.peerDeviceName)\(rttText)."
                }
            }
        } catch {
            if !silent {
                lastError = error.localizedDescription
            }
        }
    }

    public func disconnectNexLinkSession(companionId: String, userInitiated: Bool = true) async {
        if userInitiated {
            manuallyEndedCompanionIDs.insert(companionId)
        }
        keepaliveTasks[companionId]?.cancel()
        keepaliveTasks.removeValue(forKey: companionId)
        fileTransfer.unregisterSession(peerDeviceId: companionId)
        camera.unregisterSession(peerDeviceId: companionId)
        if let session = activeSessions.removeValue(forKey: companionId) {
            await session.disconnect()
        }
        activeSessionLatencies.removeValue(forKey: companionId)
        reconcileDevices()
    }

    public func unpairNexLinkPeer(deviceId: String) async {
        if let active = activeSessions[deviceId] {
            try? await active.sendMessage(
                SessionMessage(
                    type: .sessionError,
                    errorCode: "peer_unpaired",
                    errorMessage: "Unpaired on Mac."
                )
            )
            try? await Task.sleep(for: .milliseconds(80))
        }
        await disconnectNexLinkSession(companionId: deviceId, userInitiated: true)
        do {
            try await identityManager.unpair(deviceId: deviceId)
            pinnedPeers = await identityManager.loadPinnedPeers()
            reconcileDevices()
            lastSuccessMessage = "Unpaired device \(deviceId.prefix(8))… from Keychain."
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func dismissPairingPrompt() {
        activePairingPrompt = nil
    }

    private func attemptAutoReconnectIfEligible() {
        guard autoReconnectPinnedPeers else { return }
        let pinnedSet = Set(pinnedPeers.map(\.id))
        let now = Date()

        for device in devices {
            guard let companionId = device.companionDeviceId,
                  device.companionHost != nil,
                  device.companionPort != nil,
                  pinnedSet.contains(companionId),
                  activeSessions[companionId] == nil,
                  !connectingCompanionIDs.contains(companionId),
                  !manuallyEndedCompanionIDs.contains(companionId) else {
                continue
            }

            if let lastTry = lastAutoReconnectAttempt[companionId],
               now.timeIntervalSince(lastTry) < 15.0 {
                continue
            }
            lastAutoReconnectAttempt[companionId] = now

            Task { [weak self] in
                await self?.connectOrPairNexLinkSession(for: device, allowPairing: false, silent: true)
            }
        }
    }

    private func startKeepalive(for companionId: String, transport: TLSSessionTransport) {
        keepaliveTasks[companionId]?.cancel()
        keepaliveTasks[companionId] = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { break }
                do {
                    let rtt = try await transport.ping(timeoutSeconds: 6.0)
                    self.activeSessionLatencies[companionId] = rtt
                    self.reconcileDevices()
                } catch {
                    await self.disconnectNexLinkSession(companionId: companionId, userInitiated: false)
                    break
                }
            }
        }
    }

    // MARK: - Wireless ADB Workflows (Milestone 1)

    public func pairWirelessDevice(host: String, pairingPortString: String, pairingCode: String) async -> Bool {
        clearAlerts()
        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            let port = try InputValidator.validatePort(string: pairingPortString)
            let request = try WirelessPairingRequest(host: host, pairingPort: port, pairingCode: pairingCode)
            let message = try await adbClient.pair(request: request)
            lastSuccessMessage = message.isEmpty ? "Paired with \(request.endpoint.addressString)." : message
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func connectWirelessDevice(host: String, connectionPortString: String) async -> Bool {
        clearAlerts()
        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            let port = try InputValidator.validatePort(string: connectionPortString)
            let endpoint = try WirelessEndpoint(host: host, port: port)
            let message = try await adbClient.connect(endpoint: endpoint)
            lastSuccessMessage = message.isEmpty ? "Connected to \(endpoint.addressString)." : message
            await refreshADB(silent: true)

            if let connected = devices.first(where: { $0.endpointHost == endpoint.host && $0.endpointPort == endpoint.port }) {
                let record = TrustedDeviceRecord(
                    id: connected.id,
                    name: connected.name,
                    manufacturer: connected.manufacturer,
                    model: connected.model,
                    osVersion: connected.osVersion,
                    preferredHost: endpoint.host,
                    lastConnectionPort: endpoint.port,
                    lastConnectionType: .wifi,
                    lastSeen: Date()
                )
                try? await trustedStore.upsert(record)
                trustedDevices = await trustedStore.loadAll()
            }
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func reconnect(device: Device) async {
        if device.companionHost != nil, device.companionPort != nil, device.adbSerial == nil {
            await connectOrPairNexLinkSession(for: device)
            return
        }
        guard let host = device.endpointHost, let port = device.endpointPort else {
            await refreshADB(silent: false)
            return
        }
        _ = await connectWirelessDevice(host: host, connectionPortString: String(port))
    }

    public func disconnect(device: Device) async {
        clearAlerts()

        if let companionId = device.companionDeviceId, activeSessions[companionId] != nil {
            await disconnectNexLinkSession(companionId: companionId, userInitiated: true)
        }

        if let wifiSerial = device.wifiSerial {
            isPerformingAction = true
            defer { isPerformingAction = false }
            do {
                let message = try await adbClient.disconnect(serial: wifiSerial)
                lastSuccessMessage = message.isEmpty ? "Disconnected \(wifiSerial)." : message
                await refreshADB(silent: true)
            } catch {
                lastError = error.localizedDescription
            }
            return
        }

        guard device.adbSerial != nil else {
            registry.removeDisconnected(id: device.id)
            devices = registry.allDevices
            return
        }

        if device.connectionType == .usb {
            lastError = "USB device '\(device.name)' is physically attached. Unplug the cable or turn off USB debugging to disconnect."
        }
    }

    public func removeTrustedDevice(id: String) async {
        do {
            try await trustedStore.remove(id: id)
            trustedDevices = await trustedStore.loadAll()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func clearAlerts() {
        lastError = nil
        lastSuccessMessage = nil
    }

    private func configureBonjourCallbacks() {
        bonjourBrowser.onServicesUpdated = { [weak self] services in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.latestBonjourServices = services
                self.reconcileDevices()
                self.attemptAutoReconnectIfEligible()
            }
        }
        bonjourBrowser.onStateChanged = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.bonjourState = state
            }
        }
    }

    private func reconcileDevices() {
        let pairedSet = Set(pinnedPeers.map(\.id))
        devices = registry.reconcile(
            adbDevices: latestADBDevices,
            bonjourServices: latestBonjourServices,
            pairedCompanionIDs: pairedSet,
            authenticatedCompanionLatencies: activeSessionLatencies,
            now: Date()
        )
    }
}
