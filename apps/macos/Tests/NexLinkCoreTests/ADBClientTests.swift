import XCTest
@testable import NexLinkCore

private actor MockProcessRunner: ProcessExecuting {
    private let handler: @Sendable (String, [String]) throws -> ProcessResult
    private(set) var recordedCalls: [[String]] = []

    init(_ handler: @escaping @Sendable (String, [String]) throws -> ProcessResult) {
        self.handler = handler
    }

    func run(executablePath: String, arguments: [String], timeout: TimeInterval) async throws -> ProcessResult {
        recordedCalls.append(arguments)
        return try handler(executablePath, arguments)
    }
}

final class ADBClientTests: XCTestCase {
    private let mockLocator = ADBExecutableLocator(
        environment: ["PATH": "/usr/local/bin"],
        isExecutable: { $0 == "/usr/local/bin/adb" }
    )

    func testEnumerateMultipleDevicesAndEnrichConnectedMetadata() async throws {
        let runner = MockProcessRunner { path, args in
            if args == ["devices", "-l"] {
                return ProcessResult(
                    executablePath: path,
                    arguments: args,
                    exitCode: 0,
                    stdout: """
                    List of devices attached
                    USB001                 device product:redmi model:25090RA98G transport_id:1
                    USB002                 unauthorized transport_id:2
                    192.168.1.55:41000     offline transport_id:3
                    """,
                    stderr: ""
                )
            }
            if args.count == 5, args[0] == "-s", args[1] == "USB001", args[2] == "shell", args[3] == "getprop" {
                let values: [String: String] = [
                    "ro.product.manufacturer": "Xiaomi",
                    "ro.product.brand": "Redmi",
                    "ro.product.model": "25090RA98G",
                    "ro.product.marketname": "Redmi Note 17 Pro 5G",
                    "ro.build.version.release": "15",
                    "ro.build.version.sdk": "35",
                    "ro.serialno": "USB001"
                ]
                return ProcessResult(executablePath: path, arguments: args, exitCode: 0, stdout: values[args[4]] ?? "", stderr: "")
            }
            XCTFail("Unexpected command: \(args)")
            return ProcessResult(executablePath: path, arguments: args, exitCode: 1, stdout: "", stderr: "unexpected")
        }

        let client = ADBClient(runner: runner, locator: mockLocator)
        let devices = try await client.enumerateDevices()

        XCTAssertEqual(devices.count, 3)

        XCTAssertEqual(devices[0].name, "Redmi Note 17 Pro 5G")
        XCTAssertEqual(devices[0].manufacturer, "Xiaomi")
        XCTAssertEqual(devices[0].osVersion, "Android 15")
        XCTAssertEqual(devices[0].connectionType, .usb)
        XCTAssertEqual(devices[0].connectionState, .connected)
        XCTAssertEqual(devices[0].activeLayers, [.adbConnection])

        XCTAssertEqual(devices[1].connectionState, .unauthorized)
        XCTAssertNotNil(devices[1].lastError)

        XCTAssertEqual(devices[2].connectionState, .offline)
        XCTAssertEqual(devices[2].connectionType, .wifi)
    }

    func testServerUnavailableErrorMapping() async {
        let runner = MockProcessRunner { path, args in
            ProcessResult(
                executablePath: path,
                arguments: args,
                exitCode: 1,
                stdout: "",
                stderr: "* cannot connect to daemon at tcp:5037: Connection refused"
            )
        }
        let client = ADBClient(runner: runner, locator: mockLocator)

        do {
            _ = try await client.listDeviceListings()
            XCTFail("Expected serverUnavailable error")
        } catch let error as ADBError {
            if case .serverUnavailable = error {
                // expected
            } else {
                XCTFail("Unexpected ADBError: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testTimeoutErrorMapping() async {
        let runner = MockProcessRunner { _, _ in
            throw ProcessRunnerError.timedOut(seconds: 5.0)
        }
        let client = ADBClient(runner: runner, locator: mockLocator)

        do {
            _ = try await client.version(timeout: 5.0)
            XCTFail("Expected timeout error")
        } catch let error as ADBError {
            XCTAssertEqual(error, .timeout(command: "version", seconds: 5.0))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testWirelessPairAndConnectWorkflows() async throws {
        let runner = MockProcessRunner { path, args in
            if args == ["pair", "192.168.1.42:37099", "482913"] {
                return ProcessResult(
                    executablePath: path,
                    arguments: args,
                    exitCode: 0,
                    stdout: "Successfully paired to 192.168.1.42:37099 [guid=adb-test]",
                    stderr: ""
                )
            }
            if args == ["connect", "192.168.1.42:41235"] {
                return ProcessResult(
                    executablePath: path,
                    arguments: args,
                    exitCode: 0,
                    stdout: "connected to 192.168.1.42:41235",
                    stderr: ""
                )
            }
            return ProcessResult(executablePath: path, arguments: args, exitCode: 1, stdout: "", stderr: "unexpected")
        }

        let client = ADBClient(runner: runner, locator: mockLocator)
        let pairingRequest = try WirelessPairingRequest(host: "192.168.1.42", pairingPort: 37099, pairingCode: "482913")
        XCTAssertFalse(pairingRequest.description.contains("482913"), "Pairing code must be redacted in descriptions")

        let pairOut = try await client.pair(request: pairingRequest)
        XCTAssertTrue(pairOut.contains("Successfully paired"))

        let connectEndpoint = try WirelessEndpoint(host: "192.168.1.42", port: 41235)
        let connectOut = try await client.connect(endpoint: connectEndpoint)
        XCTAssertTrue(connectOut.contains("connected to"))
    }

    func testLoggerRedactsPairingCode() {
        let redacted = NexLinkLogger.redactedArguments(["pair", "192.168.1.42:37099", "123456"])
        XCTAssertEqual(redacted, "pair 192.168.1.42:37099 [REDACTED]")
        XCTAssertFalse(redacted.contains("123456"))
    }

    func testCustomExecutableInvalidThrowsError() async {
        let client = ADBClient(locator: mockLocator, customExecutablePath: "/does/not/exist/adb")
        do {
            _ = try await client.executablePath()
            XCTFail("Expected customExecutableInvalid")
        } catch let error as ADBError {
            XCTAssertEqual(error, .customExecutableInvalid("/does/not/exist/adb"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
