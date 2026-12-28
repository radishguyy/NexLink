import XCTest
@testable import NexLinkCLI

final class CLIParserTests: XCTestCase {
    func testParseDoctorAndDiagnostics() throws {
        XCTAssertEqual(try CLIParser.parse(arguments: ["doctor", "--json"]).command, .doctor(json: true))
        XCTAssertEqual(try CLIParser.parse(arguments: ["diagnostics"]).command, .diagnostics(json: false))
        XCTAssertEqual(try CLIParser.parse(arguments: ["adb", "version", "--json"]).command, .adbVersion(json: true))
        XCTAssertEqual(try CLIParser.parse(arguments: ["devices", "--watch", "--json"]).command, .devices(watch: true, json: true))
    }

    func testParseCustomADBPath() throws {
        let parsed = try CLIParser.parse(arguments: ["doctor", "--adb", "/opt/homebrew/bin/adb"])
        XCTAssertEqual(parsed.customADBPath, "/opt/homebrew/bin/adb")
        XCTAssertEqual(parsed.command, .doctor(json: false))
    }

    func testParseWifiCommands() throws {
        let pair = try CLIParser.parse(arguments: ["wifi", "pair", "192.168.1.42", "37099", "--code", "482913"])
        XCTAssertEqual(pair.command, .wifiPair(host: "192.168.1.42", pairingPort: 37099, code: "482913"))

        let pairInteractive = try CLIParser.parse(arguments: ["wifi", "pair", "192.168.1.42", "37099"])
        XCTAssertEqual(pairInteractive.command, .wifiPair(host: "192.168.1.42", pairingPort: 37099, code: nil))

        let connect = try CLIParser.parse(arguments: ["wifi", "connect", "192.168.1.42", "41235"])
        XCTAssertEqual(connect.command, .wifiConnect(host: "192.168.1.42", connectionPort: 41235))

        let disconnect = try CLIParser.parse(arguments: ["wifi", "disconnect", "192.168.1.42:41235"])
        XCTAssertEqual(disconnect.command, .wifiDisconnect(serial: "192.168.1.42:41235"))
    }

    func testRejectInvalidCLIInputs() {
        XCTAssertThrowsError(try CLIParser.parse(arguments: []))
        XCTAssertThrowsError(try CLIParser.parse(arguments: ["unknown"]))
        XCTAssertThrowsError(try CLIParser.parse(arguments: ["wifi", "connect", "999.999.1.1", "41235"]))
        XCTAssertThrowsError(try CLIParser.parse(arguments: ["wifi", "connect", "192.168.1.42", "70000"]))
        XCTAssertThrowsError(try CLIParser.parse(arguments: ["wifi", "pair", "192.168.1.42", "37099", "--code", "abc"]))
        XCTAssertThrowsError(try CLIParser.parse(arguments: ["wifi", "disconnect", "-bad"]))
        XCTAssertThrowsError(try CLIParser.parse(arguments: ["adb", "shell"]))
    }
}
