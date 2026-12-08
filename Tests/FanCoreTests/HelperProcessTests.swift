import XCTest
@testable import FanCore

final class HelperProcessTests: XCTestCase {
    func testCapturesStdoutAndExitStatus() {
        let result = HelperProcess.run(executable: "/bin/echo", arguments: ["{\"fans\":[]}"], timeout: 5)
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.exitStatus, 0)
        XCTAssertEqual(String(decoding: result.stdout, as: UTF8.self), "{\"fans\":[]}\n")
        XCTAssertNil(result.failureDescription)
    }

    func testStderrIsNotMixedIntoStdout() {
        let result = HelperProcess.run(
            executable: "/bin/sh",
            arguments: ["-c", "echo diagnostic >&2; echo payload"],
            timeout: 5
        )
        XCTAssertEqual(String(decoding: result.stdout, as: UTF8.self), "payload\n")
    }

    func testNonZeroExitIsAFailure() {
        let result = HelperProcess.run(executable: "/bin/sh", arguments: ["-c", "exit 3"], timeout: 5)
        XCTAssertFalse(result.succeeded)
        XCTAssertEqual(result.exitStatus, 3)
        XCTAssertEqual(result.failureDescription, "exit 3")
    }

    func testHungProcessIsKilledAfterTimeout() {
        let start = Date()
        let result = HelperProcess.run(executable: "/bin/sleep", arguments: ["30"], timeout: 0.5, killGrace: 0.5)
        XCTAssertTrue(result.timedOut)
        XCTAssertFalse(result.succeeded)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testProcessIgnoringSIGTERMIsKilled() {
        let start = Date()
        let result = HelperProcess.run(
            executable: "/bin/sh",
            arguments: ["-c", "trap '' TERM; sleep 30"],
            timeout: 0.5,
            killGrace: 0.5
        )
        XCTAssertTrue(result.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testMissingExecutableReportsLaunchError() {
        let result = HelperProcess.run(executable: "/nonexistent/smc-helper", arguments: ["get"], timeout: 1)
        XCTAssertNotNil(result.launchError)
        XCTAssertFalse(result.succeeded)
    }

    func testLargeOutputDoesNotDeadlock() {
        // More than a pipe buffer (64 KiB), written before the process exits.
        let result = HelperProcess.run(
            executable: "/bin/sh",
            arguments: ["-c", "head -c 200000 /dev/zero"],
            timeout: 5
        )
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.stdout.count, 200_000)
    }
}
