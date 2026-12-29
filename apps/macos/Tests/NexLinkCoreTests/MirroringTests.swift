import XCTest
@testable import NexLinkCore

final class MirroringTests: XCTestCase {
    func testScrcpyLocatorAndVersionParsing() throws {
        let locator = ScrcpyExecutableLocator(
            environment: ["PATH": "/usr/local/bin:/usr/bin"],
            isExecutable: { $0 == "/usr/local/bin/scrcpy" }
        )

        XCTAssertEqual(try locator.locate(), "/usr/local/bin/scrcpy")
        XCTAssertThrowsError(try locator.locate(customPath: "/missing/scrcpy"))

        let sample = """
        scrcpy 3.3.4 <https://github.com/Genymobile/scrcpy>
        Dependencies (compiled / linked):
         - SDL: 2.32.10 / 2.32.10
        """
        let info = ScrcpyExecutableLocator.parseVersion(sample, executablePath: "/usr/local/bin/scrcpy")
        XCTAssertEqual(info.version, "3.3.4")
        XCTAssertEqual(info.executablePath, "/usr/local/bin/scrcpy")
    }

    func testMirroringConfigBuildsSafeArgumentArrays() throws {
        let config = MirroringConfig(
            maxSize: .p1080,
            maxFPS: .fps60,
            bitRate: .mbps12,
            stayAwake: true,
            turnScreenOff: true,
            readOnly: false,
            alwaysOnTop: true,
            windowTitle: "NexLink — Redmi\nInjected"
        )

        let args = try config.buildArguments(forSerial: "6b293430")
        XCTAssertEqual(args, [
            "--serial", "6b293430",
            "--max-fps", "60",
            "--video-bit-rate", "12M",
            "--max-size", "1080",
            "--stay-awake",
            "--turn-screen-off",
            "--always-on-top",
            "--window-title", "NexLink — RedmiInjected"
        ])
    }

    func testBorderlessFlagAppendedOnlyWhenEnabled() throws {
        let defaultArgs = try MirroringConfig().buildArguments(forSerial: "6b293430")
        XCTAssertFalse(defaultArgs.contains("--window-borderless"))

        let borderlessArgs = try MirroringConfig(borderless: true).buildArguments(forSerial: "6b293430")
        XCTAssertTrue(borderlessArgs.contains("--window-borderless"))
    }

    func testReadOnlySuppressesControlFlagsAndRejectsBadSerial() throws {
        let readOnlyConfig = MirroringConfig(
            maxSize: .native,
            maxFPS: .fps30,
            bitRate: .mbps4,
            stayAwake: true,
            turnScreenOff: true,
            readOnly: true,
            alwaysOnTop: false
        )

        let args = try readOnlyConfig.buildArguments(forSerial: "192.168.1.12:41313")
        XCTAssertFalse(args.contains("--max-size"))
        XCTAssertFalse(args.contains("--stay-awake"))
        XCTAssertFalse(args.contains("--turn-screen-off"))
        XCTAssertTrue(args.contains("--no-control"))

        XCTAssertThrowsError(try readOnlyConfig.buildArguments(forSerial: "bad;rm -rf /"))
    }
}
