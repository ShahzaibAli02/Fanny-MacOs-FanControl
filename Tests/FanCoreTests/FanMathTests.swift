import XCTest
@testable import FanCore

final class FanMathTests: XCTestCase {
    func testRPMForPercentEndpointsAndMidpoint() {
        XCTAssertEqual(FanMath.rpm(forPercent: 0, minimum: 1200, maximum: 6000), 1200)
        XCTAssertEqual(FanMath.rpm(forPercent: 100, minimum: 1200, maximum: 6000), 6000)
        XCTAssertEqual(FanMath.rpm(forPercent: 50, minimum: 1200, maximum: 6000), 3600)
    }

    func testRPMForPercentClampsOutOfRangeAndNonFinite() {
        XCTAssertEqual(FanMath.rpm(forPercent: -10, minimum: 1200, maximum: 6000), 1200)
        XCTAssertEqual(FanMath.rpm(forPercent: 150, minimum: 1200, maximum: 6000), 6000)
        XCTAssertEqual(FanMath.rpm(forPercent: .nan, minimum: 1200, maximum: 6000), 1200)
        XCTAssertEqual(FanMath.rpm(forPercent: .infinity, minimum: 1200, maximum: 6000), 1200)
    }

    func testRPMForPercentWithEmptyRangeReturnsMinimum() {
        XCTAssertEqual(FanMath.rpm(forPercent: 50, minimum: 2000, maximum: 2000), 2000)
        XCTAssertEqual(FanMath.rpm(forPercent: 50, minimum: 3000, maximum: 2000), 3000)
    }

    func testPercentForRPM() {
        XCTAssertEqual(FanMath.percent(forRPM: 3600, minimum: 1200, maximum: 6000)!, 50, accuracy: 1e-9)
        XCTAssertEqual(FanMath.percent(forRPM: 0, minimum: 1200, maximum: 6000), 0)
        XCTAssertEqual(FanMath.percent(forRPM: 9000, minimum: 1200, maximum: 6000), 100)
        XCTAssertNil(FanMath.percent(forRPM: 2000, minimum: 2000, maximum: 2000))
    }

    func testRoundTrip() {
        for percent in stride(from: 0.0, through: 100.0, by: 5.0) {
            let rpm = FanMath.rpm(forPercent: percent, minimum: 1000, maximum: 5000)
            XCTAssertEqual(FanMath.percent(forRPM: rpm, minimum: 1000, maximum: 5000)!, percent, accuracy: 0.05)
        }
    }

    /// The M1 Pro ranges seen in testing: fan 0 is 1200–5779, fan 1 is 1200–6241 (P1-3).
    func testLinkedFanMatchesTheSamePercentageOfItsOwnRange() {
        func matched(_ rpm: Int) -> Int {
            FanMath.rpm(matching: rpm, sourceMinimum: 1200, sourceMaximum: 5779,
                        targetMinimum: 1200, targetMaximum: 6241)
        }
        XCTAssertEqual(matched(5779), 6241, "max maps to max, not capped at the source max")
        XCTAssertEqual(matched(1200), 1200)
        XCTAssertEqual(matched(4863), 5233, "80 % of each range")
        XCTAssertEqual(matched(9000), 6241, "out-of-range input is clamped")
    }

    func testLinkedFanWithEmptySourceRangeUsesTargetMinimum() {
        XCTAssertEqual(FanMath.rpm(matching: 3000, sourceMinimum: 2000, sourceMaximum: 2000,
                                   targetMinimum: 1200, targetMaximum: 6241), 1200)
    }

    func testAutomaticModes() {
        XCTAssertTrue(FanMath.isAutomaticMode(0))
        XCTAssertTrue(FanMath.isAutomaticMode(3))
        XCTAssertFalse(FanMath.isAutomaticMode(1))
        XCTAssertFalse(FanMath.isAutomaticMode(2))
    }

    func testManualStartUsesTargetWithinRange() {
        XCTAssertEqual(FanMath.manualStartRPM(target: 3000, current: 2500, minimum: 1200, maximum: 5779), 3000)
    }

    func testManualStartUsesActualSpeedWhenTargetIsZero() {
        // Apple Silicon reports a target of 0 in Auto (UI-3: the slider showed a negative %).
        XCTAssertEqual(FanMath.manualStartRPM(target: 0, current: 2400, minimum: 1200, maximum: 5779), 2400)
    }

    func testManualStartClampsToRange() {
        XCTAssertEqual(FanMath.manualStartRPM(target: 0, current: 0, minimum: 1200, maximum: 5779), 1200)
        XCTAssertEqual(FanMath.manualStartRPM(target: 9000, current: 7000, minimum: 1200, maximum: 5779), 5779)
    }

    func testManualStartWithInvertedRangeReturnsMinimum() {
        XCTAssertEqual(FanMath.manualStartRPM(target: 3000, current: 3000, minimum: 2000, maximum: 1000), 2000)
    }
}
