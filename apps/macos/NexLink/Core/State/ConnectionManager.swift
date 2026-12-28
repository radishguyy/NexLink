import Foundation
import Observation

/// Central application state coordinator driving the SwiftUI interface.
/// All device entries come strictly from real ADB enumeration and Bonjour discovery.
@Observable
@MainActor
public final class ConnectionManager {
    public private(set) var devices: [Device] = []
    public private(set) var trustedDevices: [TrustedDeviceRecord] = []
    public private(set) var adbPath: String?
    public private(set) var adbVersion: ADBVersionInfo?
    public private(set) var adbStatusMessage: String = "Checking ADB…"
    public private(set) var bonjourState: BonjourBrowserState = .idle
    public private(set) var isRefreshing: Bool = false
    public private(set) var isPerformingAction: Bool = false
    public private(set) var lastUpdated: Date?
    public private(set) var lastError: String?
    public private(set) var lastSuccessMessage: String?

    public var customADBPath: String {
        didSet {
            UserDefaults.standard.set(customADBPath, forKey: Self.customADBPathKey)
            Task {
                await adbClient.setCustomExecutablePath(customADBPath)
                await refreshAll()
            }
        }
    }

    private static let customADBPathKey = "nexlink.customADBPath"

    private let adbClient: ADBClient
    private let bonjourBrowser: BonjourBrowser
    private let trustedStore: TrustedDeviceStore
    private var registry = DeviceRegistry()
    private var latestADBDevices: [Device] = []
    private var latestBonjourServices: [DiscoveredService] = []
    private var pollingTask: Task<Void, Never>?

    public init(
        adbClient: ADBClient = ADBClient(),
        bonjourBrowser: BonjourBrowser = BonjourBrowser(),
        trustedStore: TrustedDeviceStore = TrustedDeviceStore()
    ) {
        self.adbClient = adbClient
        self.bonjourBrowser = bonjourBrowser
        self.trustedStore = trustedStore
        self.customADBPath = UserDefaults.standard.string(forKey: Self.customADBPathKey) ?? ""

        configureBonjourCallbacks()
    }

    public var connectedDevices: [Device] {
        devices.filter { $0.connectionState == .connected }
    }

    public var availableDevices: [Device] {
        devices.filter { $0.connectionState != .connected }
    }

    public func start() {
        Task {
            if !customADBPath.isEmpty {
                await adbClient.setCustomExecutablePath(customADBPath)
            }
            trustedDevices = await trustedStore.loadAll()
            await refreshAll()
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
    }

    public func refreshAll() async {
        await refreshADB(silent: false)
        trustedDevices = await trustedStore.loadAll()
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
        guard let host = device.endpointHost, let port = device.endpointPort else {
            await refreshADB(silent: false)
            return
        }
        _ = await connectWirelessDevice(host: host, connectionPortString: String(port))
    }

    public func disconnect(device: Device) async {
        clearAlerts()
        guard let serial = device.adbSerial else {
            registry.removeDisconnected(id: device.id)
            devices = registry.allDevices
            return
        }

        if device.connectionType == .usb {
            lastError = "USB device '\(device.name)' is physically attached. Unplug the cable or turn off USB debugging to disconnect."
            return
        }

        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            let message = try await adbClient.disconnect(serial: serial)
            lastSuccessMessage = message.isEmpty ? "Disconnected \(serial)." : message
            await refreshADB(silent: true)
        } catch {
            lastError = error.localizedDescription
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
        devices = registry.reconcile(
            adbDevices: latestADBDevices,
            bonjourServices: latestBonjourServices,
            now: Date()
        )
    }
}
