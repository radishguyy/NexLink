import XCTest
@testable import NexLinkCore

final class DeviceRegistryAndDiscoveryTests: XCTestCase {
    func testParseValidTXTRecordAndStripDisallowedKeys() throws {
        let txt: [String: String] = [
            "v": "1",
            "id": "dev-abc-123",
            "name": "Redmi Note 17 Pro 5G",
            "plat": "android",
            "mfr": "Xiaomi",
            "model": "25090RA98G",
            "os": "15",
            "pairingCode": "999999",
            "adbPort": "5555",
            "token": "secret-token"
        ]

        let service = try ServiceTXTParser.parse(
            serviceName: "Redmi-NexLink",
            txtRecords: txt,
            host: "192.168.1.42",
            port: 49200
        )

        XCTAssertEqual(service.id, "dev-abc-123")
        XCTAssertEqual(service.displayName, "Redmi Note 17 Pro 5G")
        XCTAssertEqual(service.platform, .android)
        XCTAssertEqual(service.manufacturer, "Xiaomi")
        XCTAssertEqual(service.host, "192.168.1.42")
        XCTAssertEqual(service.port, 49200)

        let device = service.toDevice()
        XCTAssertEqual(device.connectionType, .bonjour)
        XCTAssertEqual(device.connectionState, .discovered)
        XCTAssertEqual(device.activeLayers, [.discovery])
    }

    func testRejectInvalidTXTRecords() {
        XCTAssertThrowsError(try ServiceTXTParser.parse(serviceName: "S", txtRecords: ["id": "a", "plat": "android"]))
        XCTAssertThrowsError(try ServiceTXTParser.parse(serviceName: "S", txtRecords: ["v": "99", "id": "a", "plat": "android"]))
        XCTAssertThrowsError(try ServiceTXTParser.parse(serviceName: "S", txtRecords: ["v": "1", "id": "bad id!", "plat": "android"]))
        XCTAssertThrowsError(try ServiceTXTParser.parse(serviceName: "S", txtRecords: ["v": "1", "id": "a", "plat": "windows"]))
    }

    func testDeduplicatesADBAndBonjourOnMatchingHost() {
        var registry = DeviceRegistry()
        let t0 = Date(timeIntervalSince1970: 1_000)

        let adbDevice = Device(
            id: "adb:192.168.1.42:41235",
            name: "192.168.1.42:41235",
            manufacturer: "Unknown",
            model: "25090RA98G",
            platform: .android,
            osVersion: "Android 15",
            connectionType: .wifi,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "192.168.1.42:41235",
            activeLayers: [.adbConnection],
            endpointHost: "192.168.1.42",
            endpointPort: 41235
        )

        let bonjourService = DiscoveredService(
            id: "companion-1",
            serviceName: "NexLink-Companion",
            protocolVersion: "1",
            displayName: "Redmi Note 17 Pro 5G",
            platform: .android,
            manufacturer: "Xiaomi",
            model: "25090RA98G",
            osVersion: "15",
            host: "192.168.1.42",
            port: 49200,
            discoveredAt: t0
        )

        let merged = registry.reconcile(adbDevices: [adbDevice], bonjourServices: [bonjourService], now: t0)
        XCTAssertEqual(merged.count, 1, "ADB and Bonjour entries on same IP must deduplicate")
        XCTAssertEqual(merged[0].name, "Redmi Note 17 Pro 5G")
        XCTAssertEqual(merged[0].manufacturer, "Xiaomi")
        XCTAssertTrue(merged[0].activeLayers.contains(.adbConnection))
        XCTAssertTrue(merged[0].activeLayers.contains(.discovery))
    }

    func testDeduplicatesLinkLocalIPv6BonjourWithWirelessADBAndPreservesMarketName() {
        var registry = DeviceRegistry()
        let t0 = Date(timeIntervalSince1970: 1_000)

        let usbDevice = Device(
            id: "adb:6b293430",
            name: "REDMI Note 17 Pro 5G",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .usb,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "6b293430",
            activeLayers: [.adbConnection]
        )

        let wifiDevice = Device(
            id: "adb:192.168.1.12:41313",
            name: "REDMI Note 17 Pro 5G",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .wifi,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "192.168.1.12:41313",
            activeLayers: [.adbConnection],
            endpointHost: "192.168.1.12",
            endpointPort: 41313
        )

        let bonjourService = DiscoveredService(
            id: "7186e546-6d50-4edb-9759-b9af3e0cdf81",
            serviceName: "NexLink-7186e546",
            protocolVersion: "1",
            displayName: "Xiaomi 2607DRA18G",
            platform: .android,
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            osVersion: "16",
            host: "FE80::2C5E:ECFF:FEB1:9F88%en0",
            port: 42585,
            discoveredAt: t0
        )

        let merged = registry.reconcile(adbDevices: [usbDevice, wifiDevice], bonjourServices: [bonjourService], now: t0)
        XCTAssertEqual(merged.count, 2, "Bonjour link-local IPv6 service must merge into wireless ADB entry")

        let matchedWiFi = merged.first(where: { $0.id == "adb:192.168.1.12:41313" })
        XCTAssertNotNil(matchedWiFi)
        XCTAssertEqual(matchedWiFi?.name, "REDMI Note 17 Pro 5G", "Should preserve richer ADB market name")
        XCTAssertTrue(matchedWiFi?.activeLayers.contains(.discovery) ?? false)
        XCTAssertTrue(matchedWiFi?.availableTransports.contains(.bonjour) ?? false)
    }

    func testDeduplicatesNormalizedHosts() {
        var registry = DeviceRegistry()
        let t0 = Date(timeIntervalSince1970: 1_000)

        let adbDevice = Device(
            id: "adb:192.168.1.12:41313",
            name: "192.168.1.12:41313",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .wifi,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "192.168.1.12:41313",
            activeLayers: [.adbConnection],
            endpointHost: "192.168.1.12",
            endpointPort: 41313
        )

        let bonjourService = DiscoveredService(
            id: "companion-mapped",
            serviceName: "NexLink-Mapped",
            protocolVersion: "1",
            displayName: "Xiaomi 2607DRA18G",
            platform: .android,
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            osVersion: "16",
            host: "::ffff:192.168.1.12",
            port: 42585,
            discoveredAt: t0
        )

        let merged = registry.reconcile(adbDevices: [adbDevice], bonjourServices: [bonjourService], now: t0)
        XCTAssertEqual(merged.count, 1)
        XCTAssertTrue(merged[0].activeLayers.contains(.discovery))
        XCTAssertEqual(DeviceRegistry.normalizeHost("[FE80::1%en0]"), "fe80::1")
    }

    func testDoesNotFalselyMergeDistinctIPv4OrAmbiguousWiFiDevices() {
        var registry = DeviceRegistry()
        let t0 = Date(timeIntervalSince1970: 1_000)

        let wifiA = Device(
            id: "adb:192.168.1.12:41313",
            name: "Phone A",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .wifi,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "192.168.1.12:41313",
            activeLayers: [.adbConnection],
            endpointHost: "192.168.1.12",
            endpointPort: 41313
        )

        let differentIPv4Bonjour = DiscoveredService(
            id: "other-phone",
            serviceName: "NexLink-Other",
            protocolVersion: "1",
            displayName: "Xiaomi 2607DRA18G",
            platform: .android,
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            osVersion: "16",
            host: "192.168.1.99",
            port: 42585,
            discoveredAt: t0
        )

        var list = registry.reconcile(adbDevices: [wifiA], bonjourServices: [differentIPv4Bonjour], now: t0)
        XCTAssertEqual(list.count, 2, "Distinct IPv4 hosts must not be merged by metadata")

        let wifiB = Device(
            id: "adb:192.168.1.13:41313",
            name: "Phone B",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .wifi,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "192.168.1.13:41313",
            activeLayers: [.adbConnection],
            endpointHost: "192.168.1.13",
            endpointPort: 41313
        )

        let linkLocalBonjour = DiscoveredService(
            id: "ambiguous-ll",
            serviceName: "NexLink-Ambiguous",
            protocolVersion: "1",
            displayName: "Xiaomi 2607DRA18G",
            platform: .android,
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            osVersion: "16",
            host: "fe80::abcd%en0",
            port: 42585,
            discoveredAt: t0
        )

        list = registry.reconcile(adbDevices: [wifiA, wifiB], bonjourServices: [linkLocalBonjour], now: t0)
        XCTAssertEqual(list.count, 3, "Ambiguous link-local Bonjour service must not guess between two identical Wi-Fi phones")
    }

    func testDisconnectAndReconnectLifecycle() {
        var registry = DeviceRegistry()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 1_010)
        let t2 = Date(timeIntervalSince1970: 1_020)

        let usbDevice = Device(
            id: "adb:USB1",
            name: "Test Phone",
            manufacturer: "Xiaomi",
            model: "M1",
            platform: .android,
            osVersion: "Android 15",
            connectionType: .usb,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "USB1",
            activeLayers: [.adbConnection]
        )

        var list = registry.reconcile(adbDevices: [usbDevice], bonjourServices: [], now: t0)
        XCTAssertEqual(list.first?.connectionState, .connected)

        // Device unplugged -> marked disconnected (retained for reconnection UX).
        list = registry.reconcile(adbDevices: [], bonjourServices: [], now: t1)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.connectionState, .disconnected)
        XCTAssertFalse(list.first?.activeLayers.contains(.adbConnection) ?? true)

        // Device plugged back in -> recovers to connected.
        list = registry.reconcile(adbDevices: [usbDevice], bonjourServices: [], now: t2)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.connectionState, .connected)
        XCTAssertEqual(list.first?.lastSeen, t2)
    }

    func testTrustedDeviceStoreRoundTripWithoutSecrets() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("trusted.json")
        let store = TrustedDeviceStore(fileURL: fileURL)

        let record = TrustedDeviceRecord(
            id: "adb:192.168.1.42:41235",
            name: "Test Device",
            manufacturer: "Xiaomi",
            model: "25090RA98G",
            osVersion: "Android 15",
            preferredHost: "192.168.1.42",
            lastConnectionPort: 41235,
            lastConnectionType: .wifi
        )

        try await store.upsert(record)
        let loaded = await store.loadAll()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].preferredHost, "192.168.1.42")

        try await store.remove(id: record.id)
        let afterRemove = await store.loadAll()
        XCTAssertTrue(afterRemove.isEmpty)
    }

    func testUnifiesUSBAndWiFiDevicesByHardwareSerialAndOverlaysSessionLayer() {
        var registry = DeviceRegistry()
        let t0 = Date(timeIntervalSince1970: 2_000)

        let usb = Device(
            id: "adb:6b293430",
            name: "REDMI Note 17 Pro 5G",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .usb,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "6b293430",
            hardwareSerial: "6b293430",
            activeLayers: [.adbConnection]
        )

        let wifi = Device(
            id: "adb:192.168.1.12:41313",
            name: "REDMI Note 17 Pro 5G",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .wifi,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "192.168.1.12:41313",
            hardwareSerial: "6b293430",
            activeLayers: [.adbConnection],
            endpointHost: "192.168.1.12",
            endpointPort: 41313
        )

        let bonjour = DiscoveredService(
            id: "companion-redmi",
            serviceName: "NexLink-comp",
            protocolVersion: "1",
            displayName: "Xiaomi 2607DRA18G",
            platform: .android,
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            osVersion: "16",
            host: "192.168.1.12",
            port: 54321,
            discoveredAt: t0
        )

        let result = registry.reconcile(
            adbDevices: [wifi, usb],
            bonjourServices: [bonjour],
            pairedCompanionIDs: ["companion-redmi"],
            authenticatedCompanionLatencies: ["companion-redmi": 4],
            now: t0
        )

        XCTAssertEqual(result.count, 1, "Simultaneous USB + Wi-Fi + Bonjour for the same phone must unify into 1 device card")
        let unified = result[0]
        XCTAssertEqual(unified.connectionType, .usb)
        XCTAssertEqual(unified.usbSerial, "6b293430")
        XCTAssertEqual(unified.wifiSerial, "192.168.1.12:41313")
        XCTAssertEqual(unified.availableADBSerials.map(\.serial), ["6b293430", "192.168.1.12:41313"])
        XCTAssertEqual(unified.endpointPort, 41313, "ADB Wi-Fi port must stay distinct from companion TLS port")
        XCTAssertEqual(unified.companionPort, 54321)
        XCTAssertEqual(unified.sessionLatencyMs, 4)
        XCTAssertTrue(unified.activeLayers.contains(.adbConnection))
        XCTAssertTrue(unified.activeLayers.contains(.discovery))
        XCTAssertTrue(unified.activeLayers.contains(.nexlinkPairing))
        XCTAssertTrue(unified.activeLayers.contains(.authenticatedSession))
    }

    func testBonjourAttachesToConnectedWiFiDeviceNotStaleDisconnectedUSBDevice() {
        var registry = DeviceRegistry()
        let t0 = Date(timeIntervalSince1970: 3_000)
        let t1 = Date(timeIntervalSince1970: 3_010)

        let usb = Device(
            id: "adb:6b293430",
            name: "REDMI Note 17 Pro 5G",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .usb,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "6b293430",
            hardwareSerial: "6b293430",
            activeLayers: [.adbConnection]
        )

        let wifi = Device(
            id: "adb:192.168.1.12:41313",
            name: "REDMI Note 17 Pro 5G",
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            platform: .android,
            osVersion: "Android 16",
            connectionType: .wifi,
            connectionState: .connected,
            lastSeen: t0,
            adbSerial: "192.168.1.12:41313",
            hardwareSerial: "6b293430",
            activeLayers: [.adbConnection],
            endpointHost: "192.168.1.12",
            endpointPort: 41313
        )

        let bonjour = DiscoveredService(
            id: "7186e546-6d50-4edb-9759-b9af3e0cdf81",
            serviceName: "NexLink-7186e546",
            protocolVersion: "1",
            displayName: "Xiaomi 2607DRA18G",
            platform: .android,
            manufacturer: "Xiaomi",
            model: "2607DRA18G",
            osVersion: "16",
            host: "192.168.1.12",
            port: 39653,
            discoveredAt: t0
        )

        // Step 1: Both USB and Wi-Fi connected (unified into adb:6b293430 carrying endpointHost 192.168.1.12).
        _ = registry.reconcile(adbDevices: [usb, wifi], bonjourServices: [bonjour], now: t0)

        // Step 2: USB unplugged; Wi-Fi remains connected as adb:192.168.1.12:41313.
        let afterUnplug = registry.reconcile(adbDevices: [wifi], bonjourServices: [bonjour], now: t1)
        let connectedCard = afterUnplug.first { $0.id == "adb:192.168.1.12:41313" }
        let disconnectedCard = afterUnplug.first { $0.id == "adb:6b293430" }

        XCTAssertNotNil(connectedCard)
        XCTAssertTrue(connectedCard?.activeLayers.contains(.discovery) ?? false, "Live Wi-Fi card must receive Discovery badge")
        XCTAssertEqual(connectedCard?.companionPort, 39653, "Live Wi-Fi card must expose Pair TLS port")

        XCTAssertNotNil(disconnectedCard)
        XCTAssertEqual(disconnectedCard?.connectionState, .disconnected)
        XCTAssertFalse(disconnectedCard?.activeLayers.contains(.discovery) ?? true, "Disconnected card must not steal Discovery badge")
        XCTAssertNil(disconnectedCard?.companionPort, "Disconnected card must not show Pair TLS")
        XCTAssertEqual(disconnectedCard?.availableTransports, [.usb], "Disconnected USB card must not show stale Wi-Fi badge")
    }

    func testNormalizedIPv4ZoneSuffixProducesValidWirelessEndpoint() throws {
        let normalized = DeviceRegistry.normalizeHost("192.168.1.12%en0")
        XCTAssertEqual(normalized, "192.168.1.12")
        let endpoint = try WirelessEndpoint(host: normalized, port: 39653)
        XCTAssertEqual(endpoint.addressString, "192.168.1.12:39653")
    }
}
