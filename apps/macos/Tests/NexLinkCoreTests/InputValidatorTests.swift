import XCTest
@testable import NexLinkCore

final class InputValidatorTests: XCTestCase {
    func testValidHosts() throws {
        XCTAssertEqual(try InputValidator.validateHost("192.168.1.42"), "192.168.1.42")
        XCTAssertEqual(try InputValidator.validateHost("10.0.0.5"), "10.0.0.5")
        XCTAssertEqual(try InputValidator.validateHost("fe80::1"), "fe80::1")
        XCTAssertEqual(try InputValidator.validateHost("[::1]"), "::1")
        XCTAssertEqual(try InputValidator.validateHost("phone.local"), "phone.local")
    }

    func testInvalidHostsRejected() {
        let badHosts = [
            "",
            "   ",
            "999.999.999.999",
            "192.168.1.1; rm -rf /",
            "192.168.1.1 && echo pwned",
            "host with spaces",
            "-leadingdash.local",
            "http://192.168.1.1"
        ]
        for host in badHosts {
            XCTAssertThrowsError(try InputValidator.validateHost(host), "Expected host '\(host)' to fail")
        }
    }

    func testPortValidation() throws {
        XCTAssertEqual(try InputValidator.validatePort(string: "1"), 1)
        XCTAssertEqual(try InputValidator.validatePort(string: "41235"), 41235)
        XCTAssertEqual(try InputValidator.validatePort(string: "65535"), 65535)

        for bad in ["", "0", "-1", "65536", "abc", "5555;ls"] {
            XCTAssertThrowsError(try InputValidator.validatePort(string: bad), "Expected port '\(bad)' to fail")
        }
    }

    func testPairingCodeValidation() throws {
        XCTAssertEqual(try InputValidator.validatePairingCode("004912"), "004912")
        for bad in ["", "12345", "1234567", "12345a", "12 345"] {
            XCTAssertThrowsError(try InputValidator.validatePairingCode(bad), "Expected code '\(bad)' to fail")
        }
    }

    func testSerialValidation() throws {
        XCTAssertEqual(try InputValidator.validateSerial("ABC12345"), "ABC12345")
        XCTAssertEqual(try InputValidator.validateSerial("192.168.1.42:41235"), "192.168.1.42:41235")
        XCTAssertEqual(try InputValidator.validateSerial("adb-abc123._adb-tls-connect._tcp"), "adb-abc123._adb-tls-connect._tcp")
        XCTAssertThrowsError(try InputValidator.validateSerial("-flag"))
        XCTAssertThrowsError(try InputValidator.validateSerial("abc;whoami"))
    }
}
