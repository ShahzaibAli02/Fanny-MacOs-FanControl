import XCTest
@testable import FanCore

final class FanCommandCoalescerTests: XCTestCase {
    private func drain(_ queue: inout FanCommandCoalescer) -> [FanCommand] {
        var commands: [FanCommand] = []
        while let command = queue.next() { commands.append(command) }
        return commands
    }

    func testFirstSubmitStartsDrainingAndLaterSubmitsDoNot() {
        var queue = FanCommandCoalescer()
        XCTAssertTrue(queue.submit(.set(fan: 0, mode: 1, rpm: 2000)))
        XCTAssertFalse(queue.submit(.set(fan: 1, mode: 1, rpm: 2000)))
        XCTAssertTrue(queue.isDraining)
        _ = drain(&queue)
        XCTAssertFalse(queue.isDraining)
        XCTAssertTrue(queue.submit(.set(fan: 0, mode: 1, rpm: 2100)), "a new drain starts once the last one finished")
    }

    func testKeepsOnlyTheLatestCommandPerFanInFirstSubmissionOrder() {
        var queue = FanCommandCoalescer()
        _ = queue.submit(.set(fan: 0, mode: 1, rpm: 2000))
        _ = queue.submit(.set(fan: 1, mode: 1, rpm: 2100))
        _ = queue.submit(.set(fan: 0, mode: 1, rpm: 2200))
        _ = queue.submit(.set(fan: 0, mode: 1, rpm: 2400))
        XCTAssertEqual(drain(&queue), [.set(fan: 0, mode: 1, rpm: 2400), .set(fan: 1, mode: 1, rpm: 2100)])
    }

    /// Invariant 4: a stale set must never land after a reset.
    func testResetDropsPendingSetsAndRunsBeforeLaterOnes() {
        var queue = FanCommandCoalescer()
        _ = queue.submit(.set(fan: 0, mode: 1, rpm: 5000))
        _ = queue.submit(.set(fan: 1, mode: 1, rpm: 5000))
        _ = queue.submit(.reset)
        XCTAssertEqual(drain(&queue), [.reset])

        _ = queue.submit(.set(fan: 0, mode: 1, rpm: 5000))
        _ = queue.submit(.reset)
        _ = queue.submit(.set(fan: 1, mode: 1, rpm: 3000))
        XCTAssertEqual(drain(&queue), [.reset, .set(fan: 1, mode: 1, rpm: 3000)])
    }

    /// A command submitted while another is in flight runs after it, never concurrently.
    func testSubmitDuringDrainIsPickedUpByTheSameDrain() {
        var queue = FanCommandCoalescer()
        _ = queue.submit(.set(fan: 0, mode: 1, rpm: 2000))
        XCTAssertEqual(queue.next(), .set(fan: 0, mode: 1, rpm: 2000))
        XCTAssertFalse(queue.submit(.reset), "the running drain picks it up")
        XCTAssertEqual(queue.next(), .reset)
        XCTAssertNil(queue.next())
        XCTAssertFalse(queue.hasPendingCommands)
    }

    func testHelperArguments() {
        XCTAssertEqual(FanCommand.set(fan: 1, mode: 1, rpm: 3000).helperArguments, ["set", "1", "1", "3000"])
        XCTAssertEqual(FanCommand.set(fan: 0, mode: 0, rpm: 3000).helperArguments, ["set", "0", "0"])
        XCTAssertEqual(FanCommand.set(fan: 0, mode: 1, rpm: nil).helperArguments, ["set", "0", "1"])
        XCTAssertEqual(FanCommand.reset.helperArguments, ["reset"])
    }
}
