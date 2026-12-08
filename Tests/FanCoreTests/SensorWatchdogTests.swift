import XCTest
@testable import FanCore

final class SensorWatchdogTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    func testFreshWatchIsNotStale() {
        let watchdog = SensorWatchdog(now: start)
        XCTAssertFalse(watchdog.isStale(at: start.addingTimeInterval(4.9)))
        XCTAssertFalse(watchdog.requiresRelease(at: start.addingTimeInterval(4.9)))
        XCTAssertFalse(watchdog.hasValidSample)
    }

    func testStaleThenRelease() {
        var watchdog = SensorWatchdog(now: start)
        watchdog.recordValidSample(at: start)
        XCTAssertTrue(watchdog.isStale(at: start.addingTimeInterval(5)))
        XCTAssertFalse(watchdog.requiresRelease(at: start.addingTimeInterval(9.9)))
        XCTAssertTrue(watchdog.requiresRelease(at: start.addingTimeInterval(10)))
    }

    func testValidSampleResetsAge() {
        var watchdog = SensorWatchdog(now: start)
        watchdog.recordValidSample(at: start.addingTimeInterval(8))
        XCTAssertEqual(watchdog.age(at: start.addingTimeInterval(9)), 1, accuracy: 0.001)
        XCTAssertFalse(watchdog.isStale(at: start.addingTimeInterval(9)))
        XCTAssertTrue(watchdog.hasValidSample)
    }

    func testRestartGivesNewGracePeriod() {
        var watchdog = SensorWatchdog(now: start)
        watchdog.recordValidSample(at: start)
        watchdog.restart(at: start.addingTimeInterval(100))
        XCTAssertFalse(watchdog.hasValidSample)
        XCTAssertFalse(watchdog.requiresRelease(at: start.addingTimeInterval(105)))
        XCTAssertTrue(watchdog.requiresRelease(at: start.addingTimeInterval(110)))
    }

    func testClockGoingBackwardsIsNotStale() {
        let watchdog = SensorWatchdog(now: start)
        XCTAssertEqual(watchdog.age(at: start.addingTimeInterval(-30)), 0)
    }

    func testReleaseIsNeverBeforeStale() {
        let watchdog = SensorWatchdog(now: start, staleAfter: 8, releaseAfter: 2)
        XCTAssertEqual(watchdog.releaseAfter, 8)
    }
}
