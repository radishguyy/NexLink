import XCTest
@testable import NexLinkCore

final class ADBOutputParserTests: XCTestCase {
    func testParseVersionOutput() {
        let sample = """
        Android Debug Bridge version 1.0.41
        Version 36.0.2-14143358
        Installed as /usr/local/bin/adb
        Running on Darwin 24.6.0 (x86_64)
        """
        let info = ADBOutputParser.parseVersion(sample)
        XCTAssertEqual(info.bridgeVersion, "1.0.41")
        XCTAssertEqual(info.platformToolsVersion, "36.0.2-14143358")
        XCTAssertEqual(info.installedPath, "/usr/local/bin/adb")
    }

    func testParseMultipleDevicesWithMixedStatesAndTransports() {
        let sample = """
        * daemon not running; starting now at tcp:5037
        * daemon started successfully
        List of devices attached
        ABC1234567             device usb:1-1 product:marble model:25090RA98G device:marble transport_id:1
        192.168.1.42:41235     device product:oriole model:Pixel_6 device:oriole transport_id:2
        XYZ9876543             unauthorized transport_id:3
        192.168.1.99:39001     offline transport_id:4
        ABC1234567             device transport_id:99
        """

        let listings = ADBOutputParser.parseDevicesList(sample)
        XCTAssertEqual(listings.count, 4, "Duplicate serial must be ignored")

        XCTAssertEqual(listings[0].serial, "ABC1234567")
        XCTAssertEqual(listings[0].transport, .usb)
        XCTAssertEqual(listings[0].state, .connected)
        XCTAssertEqual(listings[0].model, "25090RA98G")
        XCTAssertNil(listings[0].endpointHost)

        XCTAssertEqual(listings[1].serial, "192.168.1.42:41235")
        XCTAssertEqual(listings[1].transport, .wifi)
        XCTAssertEqual(listings[1].state, .connected)
        XCTAssertEqual(listings[1].model, "Pixel 6")
        XCTAssertEqual(listings[1].endpointHost, "192.168.1.42")
        XCTAssertEqual(listings[1].endpointPort, 41235)

        XCTAssertEqual(listings[2].serial, "XYZ9876543")
        XCTAssertEqual(listings[2].state, .unauthorized)

        XCTAssertEqual(listings[3].serial, "192.168.1.99:39001")
        XCTAssertEqual(listings[3].transport, .wifi)
        XCTAssertEqual(listings[3].state, .offline)
    }

    func testParseIPv6EndpointSerial() {
        let sample = """
        List of devices attached
        [fe80::1]:37881        device product:test model:Test_Phone device:test transport_id:5
        """
        let listings = ADBOutputParser.parseDevicesList(sample)
        XCTAssertEqual(listings.count, 1)
        XCTAssertEqual(listings[0].transport, .wifi)
        XCTAssertEqual(listings[0].endpointHost, "fe80::1")
        XCTAssertEqual(listings[0].endpointPort, 37881)
    }

    func testParseEmptyDevicesList() {
        let sample = """
        List of devices attached

        """
        XCTAssertTrue(ADBOutputParser.parseDevicesList(sample).isEmpty)
    }

    func testPairConnectDisconnectResultParsing() {
        XCTAssertTrue(ADBOutputParser.isPairingSuccessful(output: "Successfully paired to 192.168.1.42:37099", stderr: "", exitCode: 0))
        XCTAssertFalse(ADBOutputParser.isPairingSuccessful(output: "Failed: Wrong password or connection was dropped.", stderr: "", exitCode: 0))
        XCTAssertFalse(ADBOutputParser.isPairingSuccessful(output: "Successfully paired", stderr: "", exitCode: 1))

        XCTAssertTrue(ADBOutputParser.isConnectionSuccessful(output: "connected to 192.168.1.42:41235", stderr: "", exitCode: 0))
        XCTAssertTrue(ADBOutputParser.isConnectionSuccessful(output: "already connected to 192.168.1.42:41235", stderr: "", exitCode: 0))
        XCTAssertFalse(ADBOutputParser.isConnectionSuccessful(output: "failed to connect to '192.168.1.42:41235': Connection refused", stderr: "", exitCode: 0))

        XCTAssertTrue(ADBOutputParser.isDisconnectionSuccessful(output: "disconnected 192.168.1.42:41235", stderr: "", exitCode: 0))
        XCTAssertFalse(ADBOutputParser.isDisconnectionSuccessful(output: "error: no such device '192.168.1.42:41235'", stderr: "", exitCode: 0))
    }
}
