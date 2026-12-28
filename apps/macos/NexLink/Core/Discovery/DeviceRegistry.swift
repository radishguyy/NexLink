import Foundation

/// Pure state reconciliation engine that merges ADB devices (unifying USB + Wi-Fi for the same
/// `ro.serialno`) and Bonjour-discovered services without duplicating entries or conflating
/// ADB attachment with an authenticated NexLink TLS session.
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
        pairedCompanionIDs: Set<String> = [],
        authenticatedCompanionLatencies: [String: Int?] = [:],
        now: Date = Date()
    ) -> [Device] {
        // 0. Unify simultaneous USB + Wi-Fi ADB connections sharing the exact same non-empty `hardwareSerial`.
        let unifiedADB = Self.unifyADBDevicesByHardwareSerial(adbDevices)
        let activeADBIDs = Set(unifiedADB.map(\.id))
        var activeBonjourIDs = Set<String>()

        // Remove stale standalone Wi-Fi entries that got absorbed into a unified hardware-serial USB entry.
        let absorbedWifiSerials = Set(unifiedADB.compactMap { device -> String? in
            guard device.usbSerial != nil, let wifi = device.wifiSerial else { return nil }
            return "adb:\(wifi)"
        })
        for absorbedID in absorbedWifiSerials {
            devicesByID.removeValue(forKey: absorbedID)
        }

        // 1. Update or insert ADB devices.
        for incoming in unifiedADB {
            if var existing = devicesByID[incoming.id] {
                existing.connectionType = incoming.connectionType
                existing.adbSerial = incoming.adbSerial
                existing.hardwareSerial = incoming.hardwareSerial ?? existing.hardwareSerial
                existing.usbSerial = incoming.usbSerial
                existing.wifiSerial = incoming.wifiSerial
                existing.activeLayers.insert(.adbConnection)
                existing.availableTransports = incoming.availableTransports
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
                existing.usbSerial = nil
                existing.wifiSerial = nil
                if existing.connectionType != .unknown {
                    existing.availableTransports = [existing.connectionType]
                }
                devicesByID[id] = existing
            }
        }

        // Clear stale Bonjour layer/companion endpoint before re-applying currently visible Bonjour services.
        for (id, var existing) in devicesByID where id.hasPrefix("adb:") {
            existing.activeLayers.remove(.discovery)
            existing.availableTransports.remove(.bonjour)
            existing.companionDeviceId = nil
            existing.companionHost = nil
            existing.companionPort = nil
            devicesByID[id] = existing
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
                matched.companionDeviceId = service.id
                matched.companionHost = service.host ?? matched.companionHost
                matched.companionPort = service.port ?? matched.companionPort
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
                existing.companionDeviceId = service.id
                existing.companionHost = service.host ?? existing.companionHost
                existing.companionPort = service.port ?? existing.companionPort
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

        // 5. Overlay explicit NexLink TLS pairing & authenticated session layers (strictly separate from ADB).
        for (id, var device) in devicesByID {
            device.activeLayers.remove(.nexlinkPairing)
            device.activeLayers.remove(.authenticatedSession)
            device.sessionLatencyMs = nil

            if let companionId = device.companionDeviceId {
                if pairedCompanionIDs.contains(companionId) {
                    device.activeLayers.insert(.nexlinkPairing)
                }
                if let latencyEntry = authenticatedCompanionLatencies[companionId] {
                    device.activeLayers.insert(.nexlinkPairing)
                    device.activeLayers.insert(.authenticatedSession)
                    device.sessionLatencyMs = latencyEntry
                    if device.connectionState == .discovered {
                        device.transition(to: .connected, error: nil, at: now)
                    }
                }
            }
            devicesByID[id] = device
        }

        return allDevices
    }

    public mutating func removeDisconnected(id: String) {
        devicesByID.removeValue(forKey: id)
    }

    /// Merges simultaneous USB + Wi-Fi ADB devices that report the exact same non-empty `hardwareSerial` (`ro.serialno`).
    static func unifyADBDevicesByHardwareSerial(_ devices: [Device]) -> [Device] {
        var result: [Device] = []
        var indexByHardwareSerial: [String: Int] = [:]

        for incoming in devices {
            guard let hw = incoming.hardwareSerial?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !hw.isEmpty else {
                result.append(incoming)
                continue
            }

            let key = hw.lowercased()
            guard let existingIndex = indexByHardwareSerial[key] else {
                indexByHardwareSerial[key] = result.count
                result.append(incoming)
                continue
            }

            var merged = result[existingIndex]
            let incomingIsUSB = incoming.connectionType == .usb
            let mergedIsUSB = merged.connectionType == .usb

            if incomingIsUSB && !mergedIsUSB {
                // Promote USB as primary ID/transport while retaining Wi-Fi serial & host/port.
                let wifiSerial = merged.wifiSerial ?? merged.adbSerial
                let wifiHost = merged.endpointHost
                let wifiPort = merged.endpointPort

                var promoted = incoming
                promoted.usbSerial = incoming.usbSerial ?? incoming.adbSerial
                promoted.wifiSerial = wifiSerial
                promoted.endpointHost = wifiHost ?? incoming.endpointHost
                promoted.endpointPort = wifiPort ?? incoming.endpointPort
                promoted.availableTransports.formUnion(merged.availableTransports)
                promoted.activeLayers.formUnion(merged.activeLayers)
                if promoted.manufacturer == "Unknown" { promoted.manufacturer = merged.manufacturer }
                if promoted.model == "Unknown" { promoted.model = merged.model }
                if promoted.osVersion == "Unknown" { promoted.osVersion = merged.osVersion }
                result[existingIndex] = promoted
            } else {
                merged.usbSerial = merged.usbSerial ?? incoming.usbSerial
                merged.wifiSerial = merged.wifiSerial ?? incoming.wifiSerial
                merged.endpointHost = merged.endpointHost ?? incoming.endpointHost
                merged.endpointPort = merged.endpointPort ?? incoming.endpointPort
                merged.availableTransports.formUnion(incoming.availableTransports)
                merged.activeLayers.formUnion(incoming.activeLayers)
                if merged.manufacturer == "Unknown" { merged.manufacturer = incoming.manufacturer }
                if merged.model == "Unknown" { merged.model = incoming.model }
                if merged.osVersion == "Unknown" { merged.osVersion = incoming.osVersion }
                result[existingIndex] = merged
            }
        }

        return result
    }

    private func matchingADBDeviceID(for service: DiscoveredService) -> String? {
        // Never attach live Bonjour discovery metadata/Pair TLS actions to disconnected ADB entries.
        let adbEntries = devicesByID.filter {
            $0.key.hasPrefix("adb:") && $0.value.connectionState != .disconnected
        }

        // 1. Primary match: exact normalized endpoint host match (preferring connected entries deterministically).
        if let rawHost = service.host {
            let normalizedServiceHost = Self.normalizeHost(rawHost)
            if !normalizedServiceHost.isEmpty {
                let hostMatches = adbEntries
                    .filter {
                        guard let adbHost = $0.value.endpointHost else { return false }
                        return Self.normalizeHost(adbHost) == normalizedServiceHost
                    }
                    .sorted { lhs, rhs in
                        let rankLHS = sortRank(for: lhs.value.connectionState)
                        let rankRHS = sortRank(for: rhs.value.connectionState)
                        if rankLHS != rankRHS { return rankLHS < rankRHS }
                        return lhs.key < rhs.key
                    }
                if let bestMatch = hostMatches.first?.key {
                    return bestMatch
                }
            }
        }

        // 2. Fallback match: only when Bonjour host is unresolved or IPv6 link-local (e.g. fe80::...%en0),
        // OR when the only matching connected ADB device is USB-only (no Wi-Fi IP yet).
        guard service.manufacturer != "Unknown", service.model != "Unknown" else {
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

        if Self.allowsMetadataFallback(forHost: service.host) {
            let wifiCandidates = candidates.filter { $0.connectionType == .wifi || $0.wifiSerial != nil }
            if !wifiCandidates.isEmpty {
                let distinctHosts = Set(wifiCandidates.compactMap { $0.endpointHost.map(Self.normalizeHost) })
                return distinctHosts.count == 1 ? wifiCandidates.first?.id : nil
            }
            return candidates.count == 1 ? candidates.first?.id : nil
        }

        // If service resolved to a real IPv4 address, allow merging ONLY into a single USB-only ADB device
        // that has no conflicting IPv4 endpoint of its own.
        let usbOnlyCandidates = candidates.filter { $0.endpointHost == nil && $0.usbSerial != nil }
        if usbOnlyCandidates.count == 1 && candidates.count == 1 {
            return usbOnlyCandidates.first?.id
        }

        return nil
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
