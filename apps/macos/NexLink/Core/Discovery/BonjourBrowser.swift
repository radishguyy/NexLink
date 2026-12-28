import Foundation
import Network

public enum BonjourBrowserState: Sendable, Equatable {
    case idle
    case browsing
    case unavailable(String)
    case failed(String)

    public var displayName: String {
        switch self {
        case .idle: "Stopped"
        case .browsing: "Listening"
        case .unavailable(let reason): "Unavailable: \(reason)"
        case .failed(let reason): "Failed: \(reason)"
        }
    }
}

/// Discovers NexLink companion devices advertising `_nexlink._tcp` using Apple's Network.framework.
/// Strictly separate from ADB wireless discovery.
public final class BonjourBrowser: @unchecked Sendable {
    public typealias ServicesHandler = @Sendable ([DiscoveredService]) -> Void
    public typealias StateHandler = @Sendable (BonjourBrowserState) -> Void

    private let serviceType: String
    private let domain: String
    private let queue = DispatchQueue(label: "com.nexlink.macos.bonjour", qos: .utility)
    private var browser: NWBrowser?
    private var pathMonitor: NWPathMonitor?
    private var activeConnections: [NWBrowser.Result: NWConnection] = [:]
    private var discoveredByKey: [String: DiscoveredService] = [:]
    private var isStarted = false
    private let lock = NSLock()

    public var onServicesUpdated: ServicesHandler?
    public var onStateChanged: StateHandler?

    public init(serviceType: String = ServiceTXTParser.serviceType, domain: String = "local.") {
        self.serviceType = serviceType
        self.domain = domain
    }

    public func start() {
        queue.async { [weak self] in
            guard let self, !self.isStarted else { return }
            self.isStarted = true
            self.startPathMonitor()
            self.createAndStartBrowser()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isStarted = false
            self.browser?.cancel()
            self.browser = nil
            self.pathMonitor?.cancel()
            self.pathMonitor = nil
            for connection in self.activeConnections.values {
                connection.cancel()
            }
            self.activeConnections.removeAll()
            self.discoveredByKey.removeAll()
            self.emitState(.idle)
            self.emitServices()
        }
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, self.isStarted else { return }
            if path.status == .unsatisfied {
                NexLinkLogger.discovery.warning("No local network interface available for Bonjour discovery.")
                self.emitState(.unavailable("No active local network interface."))
            } else if self.browser?.state == .ready {
                self.emitState(.browsing)
            }
        }
        monitor.start(queue: queue)
        self.pathMonitor = monitor
    }

    private func createAndStartBrowser() {
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: serviceType, domain: domain)
        let browser = NWBrowser(for: descriptor, using: parameters)

        browser.stateUpdateHandler = { [weak self] newState in
            guard let self else { return }
            switch newState {
            case .ready:
                NexLinkLogger.discovery.info("Bonjour browser ready for \(self.serviceType, privacy: .public)")
                self.emitState(.browsing)
            case .waiting(let error):
                NexLinkLogger.discovery.warning("Bonjour browser waiting: \(error.localizedDescription, privacy: .public)")
                self.emitState(.unavailable(error.localizedDescription))
            case .failed(let error):
                NexLinkLogger.discovery.error("Bonjour browser failed: \(error.localizedDescription, privacy: .public)")
                self.emitState(.failed(error.localizedDescription))
            case .cancelled:
                self.emitState(.idle)
            default:
                break
            }
        }

        browser.browseResultsChangedHandler = { [weak self] results, changes in
            self?.handleChanges(results: results, changes: changes)
        }

        self.browser = browser
        browser.start(queue: queue)
    }

    private func handleChanges(results: Set<NWBrowser.Result>, changes: Set<NWBrowser.Result.Change>) {
        for change in changes {
            switch change {
            case .added(let result):
                processResult(result)
            case .changed(old: let oldResult, new: let newResult, flags: _):
                if oldResult != newResult {
                    removeResult(oldResult)
                }
                processResult(newResult)
            case .removed(let result):
                removeResult(result)
            case .identical:
                break
            @unknown default:
                break
            }
        }

        // Remove any stale services not present in `results`.
        let validKeys = Set(results.compactMap { serviceKey(for: $0) })
        let staleKeys = Set(discoveredByKey.keys).subtracting(validKeys)
        for key in staleKeys {
            discoveredByKey.removeValue(forKey: key)
        }
        emitServices()
    }

    private func processResult(_ result: NWBrowser.Result) {
        guard case .service(let name, _, _, _) = result.endpoint else { return }

        var txtStrings: [String: String] = [:]
        if case .bonjour(let txtRecord) = result.metadata {
            txtStrings = txtRecord.dictionary
        }

        do {
            let service = try ServiceTXTParser.parse(
                serviceName: name,
                txtRecords: txtStrings,
                host: nil,
                port: nil
            )
            discoveredByKey[service.id] = service
            resolveEndpoint(for: result, baseService: service)
        } catch {
            NexLinkLogger.discovery.debug(
                "Skipping incompatible _nexlink._tcp service '\(name, privacy: .public)': \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func removeResult(_ result: NWBrowser.Result) {
        activeConnections[result]?.cancel()
        activeConnections.removeValue(forKey: result)
        if let key = serviceKey(for: result) {
            discoveredByKey.removeValue(forKey: key)
        }
    }

    private func serviceKey(for result: NWBrowser.Result) -> String? {
        if case .bonjour(let txtRecord) = result.metadata,
           let id = txtRecord.dictionary["id"], !id.isEmpty {
            return id
        }
        if case .service(let name, _, _, _) = result.endpoint {
            return discoveredByKey.first(where: { $0.value.serviceName == name })?.key
        }
        return nil
    }

    /// Resolves the remote host and port for a discovered service without transmitting application data.
    /// Prefers IPv4 so dual-stack hosts match wireless ADB IPv4 endpoints (`adb connect <ipv4>:<port>`),
    /// falling back to dual-stack if IPv4 resolution fails (e.g. IPv6-only networks).
    private func resolveEndpoint(for result: NWBrowser.Result, baseService: DiscoveredService, preferIPv4: Bool = true) {
        activeConnections[result]?.cancel()
        let parameters = NWParameters.tcp
        if preferIPv4,
           let ipOptions = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }
        let connection = NWConnection(to: result.endpoint, using: parameters)
        activeConnections[result] = connection

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard self.activeConnections[result] === connection else {
                    connection.cancel()
                    return
                }
                if let remoteEndpoint = connection.currentPath?.remoteEndpoint,
                   case .hostPort(let host, let port) = remoteEndpoint {
                    let hostString = self.cleanHostString(host)
                    let updated = DiscoveredService(
                        id: baseService.id,
                        serviceName: baseService.serviceName,
                        protocolVersion: baseService.protocolVersion,
                        displayName: baseService.displayName,
                        platform: baseService.platform,
                        manufacturer: baseService.manufacturer,
                        model: baseService.model,
                        osVersion: baseService.osVersion,
                        host: hostString,
                        port: Int(port.rawValue),
                        discoveredAt: baseService.discoveredAt
                    )
                    self.discoveredByKey[baseService.id] = updated
                    self.emitServices()
                }
                connection.cancel()
                self.activeConnections.removeValue(forKey: result)
            case .failed:
                guard self.activeConnections[result] === connection else { return }
                self.activeConnections.removeValue(forKey: result)
                if preferIPv4, self.isStarted {
                    self.resolveEndpoint(for: result, baseService: baseService, preferIPv4: false)
                }
            case .cancelled:
                if self.activeConnections[result] === connection {
                    self.activeConnections.removeValue(forKey: result)
                }
            default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func cleanHostString(_ host: NWEndpoint.Host) -> String {
        let raw: String
        switch host {
        case .ipv4(let address):
            raw = "\(address)"
        case .ipv6(let address):
            raw = "\(address)"
        case .name(let name, _):
            raw = name
        @unknown default:
            raw = "\(host)"
        }
        return DeviceRegistry.normalizeHost(raw)
    }

    private func emitServices() {
        let snapshot = Array(discoveredByKey.values).sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        let handler = lock.withLock { onServicesUpdated }
        handler?(snapshot)
    }

    private func emitState(_ state: BonjourBrowserState) {
        let handler = lock.withLock { onStateChanged }
        handler?(state)
    }
}
