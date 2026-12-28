import XCTest
@testable import NexLinkCore

final class ProcessRunnerTests: XCTestCase {
    private let runner = ProcessRunner()

    func testRunsExecutableWithoutShellInterpolation() async throws {
        let result = try await runner.run(executablePath: "/bin/echo", arguments: ["hello", "$HOME;uname"], timeout: 5)
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "hello $HOME;uname")
    }

    func testNonZeroExitReported() async throws {
        let result = try await runner.run(executablePath: "/usr/bin/false", arguments: [], timeout: 5)
        XCTAssertFalse(result.succeeded)
        XCTAssertNotEqual(result.exitCode, 0)
    }

    func testMissingExecutableThrows() async {
        do {
            _ = try await runner.run(executablePath: "/nonexistent/binary/xyz", arguments: [], timeout: 5)
            XCTFail("Expected executableNotFound")
        } catch let error as ProcessRunnerError {
            XCTAssertEqual(error, .executableNotFound("/nonexistent/binary/xyz"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testTimeoutEnforced() async {
        do {
            _ = try await runner.run(executablePath: "/bin/sleep", arguments: ["5"], timeout: 0.2)
            XCTFail("Expected timedOut")
        } catch let error as ProcessRunnerError {
            if case .timedOut = error {
                // expected
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
