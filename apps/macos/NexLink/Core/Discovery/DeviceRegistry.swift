import Foundation

/// Pure state reconciliation engine that merges ADB devices and Bonjour-discovered services
/// without duplicating entries or losing track of recently disconnected devices.
public struct DeviceRegistry: Sendable {
    public private(set) var devicesByID: [String: Device] = [:]

    public init() {}

    public var allDevices: [Device] {
        devicesByID.values.sorted { lhs, rhs in
            let rankLHS = sortRank(for: lhs.connectionState)
            let rankRHS = sortRank(for: rhs.connectionState)
            if rankLHS != rankRHS { return rankLHS < rankRHS }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public mutating func reconcile(
        adbDevices: [Device],
        bonjourServices: [DiscoveredService],
        now: Date = Date()
    ) -> [Device] {
        let activeADBIDs = Set(adbDevices.map(\.id))
        var activeBonjourIDs = Set<String>()

        // 1. Update or insert ADB devices.
        for incoming in adbDevices {
            if var existing = devicesByID[incoming.id] {
                existing.connectionType = incoming.connectionType
                existing.adbSerial = incoming.adbSerial
                existing.activeLayers.insert(.adbConnection)
                existing.availableTransports.insert(incoming.connectionType)
                existing.endpointHost = incoming.endpointHost ?? existing.endpointHost
                existing.endpointPort = incoming.endpointPort ?? existing.endpointPort
                if incoming.manufacturer != "Unknown" { existing.manufacturer = incoming.manufacturer }
                if incoming.model != "Unknown" { existing.model = incoming.model }
                if incoming.osVersion != "Unknown" { existing.osVersion = incoming.osVersion }
                if !incoming.name.isEmpty, incoming.name != incoming.adbSerial {
                    existing.name = incoming.name
                }
                existing.transition(to: incoming.connectionState, error: incoming.lastError, at: now)
                devicesByID[incoming.id] = existing
            } else {
                devicesByID[incoming.id] = incoming
            }
        }

        // 2. Mark previously seen ADB devices that disappeared as disconnected (for reconnect UX).
        for (id, var existing) in devicesByID where id.hasPrefix("adb:") && !activeADBIDs.contains(id) {
            if existing.connectionState != .disconnected {
                existing.transition(to: .disconnected, error: nil, at: now)
                existing.activeLayers.remove(.adbConnection)
                devicesByID[id] = existing
            }
        }

        // 3. Reconcile Bonjour services (deduplicate against an ADB device if host matches,
        // or via unambiguous metadata fallback when host is unresolved / link-local IPv6).
        for service in bonjourServices {
            let bonjourID = "nexlink:\(service.id)"
            activeBonjourIDs.insert(bonjourID)

            // If an ADB device matches, enrich it instead of duplicating.
            if let matchID = matchingADBDeviceID(for: service) {
                var matched = devicesByID[matchID]!
                matched.activeLayers.insert(.discovery)
                matched.availableTransports.insert(.bonjour)
                if matched.manufacturer == "Unknown", service.manufacturer != "Unknown" {
                    matched.manufacturer = service.manufacturer
                }
                if matched.model == "Unknown", service.model != "Unknown" {
                    matched.model = service.model
                }
                if matched.osVersion == "Unknown", service.osVersion != "Unknown" {
                    matched.osVersion = Self.normalizeOSVersion(service.osVersion)
                }
                if Self.shouldAdoptDisplayName(from: service, into: matched) {
                    matched.name = service.displayName
                }
                matched.lastSeen = now
                devicesByID[matchID] = matched
                // Remove standalone duplicate if previously added.
                devicesByID.removeValue(forKey: bonjourID)
                continue
            }

            if var existing = devicesByID[bonjourID] {
                existing.name = service.displayName
                existing.manufacturer = service.manufacturer
                existing.model = service.model
                existing.osVersion = Self.normalizeOSVersion(service.osVersion)
                existing.endpointHost = service.host ?? existing.endpointHost
                existing.endpointPort = service.port ?? existing.endpointPort
                existing.activeLayers.insert(.discovery)
                existing.availableTransports.insert(.bonjour)
                existing.transition(to: .discovered, error: nil, at: now)
                devicesByID[bonjourID] = existing
            } else {
                devicesByID[bonjourID] = service.toDevice()
            }
        }

        // 4. Remove disappeared Bonjour-only devices (ephemeral mDNS presence).
        for id in Array(devicesByID.keys) where id.hasPrefix("nexlink:") && !activeBonjourIDs.contains(id) {
            devicesByID.removeValue(forKey: id)
        }

        return allDevices
    }

    public mutating func removeDisconnected(id: String) {
        devicesByID.removeValue(forKey: id)
    }

    private func matchingADBDeviceID(for service: DiscoveredService) -> String? {
        let adbEntries = devicesByID.filter { $0.key.hasPrefix("adb:") }

        // 1. Primary match: exact normalized endpoint host match.
        if let rawHost = service.host {
            let normalizedServiceHost = Self.normalizeHost(rawHost)
            if !normalizedServiceHost.isEmpty,
               let hostMatch = adbEntries.first(where: {
                   guard let adbHost = $0.value.endpointHost else { return false }
                   return Self.normalizeHost(adbHost) == normalizedServiceHost
               })?.key {
                return hostMatch
            }
        }

        // 2. Fallback match: only when Bonjour host is unresolved or IPv6 link-local (e.g. fe80::...%en0).
        // Avoids merging two different devices that resolved to distinct IPv4 addresses.
        guard Self.allowsMetadataFallback(forHost: service.host),
              service.manufacturer != "Unknown",
              service.model != "Unknown" else {
            return nil
        }

        let serviceOS = Self.normalizeOSVersion(service.osVersion)
        let candidates = adbEntries.values.filter { device in
            guard device.connectionState != .disconnected,
                  device.platform == service.platform,
                  device.manufacturer != "Unknown",
                  device.model != "Unknown",
                  device.manufacturer.caseInsensitiveCompare(service.manufacturer) == .orderedSame,
                  device.model.caseInsensitiveCompare(service.model) == .orderedSame else {
                return false
            }
            if serviceOS != "Unknown", device.osVersion != "Unknown" {
                return device.osVersion.caseInsensitiveCompare(serviceOS) == .orderedSame
            }
            return true
        }

        // Prefer a unique Wi-Fi ADB candidate first; avoid guessing if multiple distinct Wi-Fi hosts match.
        let wifiCandidates = candidates.filter { $0.connectionType == .wifi }
        if !wifiCandidates.isEmpty {
            let distinctHosts = Set(wifiCandidates.compactMap { $0.endpointHost.map(Self.normalizeHost) })
            return distinctHosts.count == 1 ? wifiCandidates.first?.id : nil
        }

        return candidates.count == 1 ? candidates.first?.id : nil
    }

    static func normalizeHost(_ rawHost: String) -> String {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if let zoneIndex = host.firstIndex(of: "%") {
            host = String(host[..<zoneIndex])
        }
        if host.hasSuffix(".") {
            host = String(host.dropLast())
        }
        if host.hasPrefix("::ffff:") {
            let candidate = String(host.dropFirst("::ffff:".count))
            if InputValidator.isValidIPv4(candidate) {
                return candidate
            }
        }
        return host
    }

    private static func allowsMetadataFallback(forHost rawHost: String?) -> Bool {
        guard let rawHost else { return true }
        let normalized = normalizeHost(rawHost)
        return normalized.isEmpty || normalized.hasPrefix("fe80:")
    }

    private static func normalizeOSVersion(_ rawOS: String) -> String {
        if rawOS.hasPrefix("Android ") || rawOS == "Unknown" {
            return rawOS
        }
        return "Android \(rawOS)"
    }

    private static func shouldAdoptDisplayName(from service: DiscoveredService, into device: Device) -> Bool {
        guard service.displayName != service.serviceName, !service.displayName.isEmpty else {
            return false
        }
        return device.name.isEmpty
            || device.name == "Unknown"
            || device.name == device.adbSerial
            || device.name == device.model
    }

    private func sortRank(for state: ConnectionState) -> Int {
        switch state {
        case .connected: 0
        case .connecting: 1
        case .unauthorized: 2
        case .discovered: 3
        case .offline: 4
        case .error: 5
        case .disconnected: 6
        }
    }
}
