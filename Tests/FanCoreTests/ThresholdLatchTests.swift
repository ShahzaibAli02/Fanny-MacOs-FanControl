import XCTest
@testable import FanCore

final class ThresholdLatchTests: XCTestCase {
    private let rule = UUID()

    func testSwitchesOnImmediatelyAtThreshold() {
        var latch = ThresholdLatch()
        XCTAssertFalse(latch.isActive(ruleID: rule, temperature: 49.9, threshold: 50, hysteresis: 5))
        XCTAssertTrue(latch.isActive(ruleID: rule, temperature: 50, threshold: 50, hysteresis: 5))
    }

    func testStaysOnInsideTheBandAndReleasesAtThresholdMinusHysteresis() {
        var latch = ThresholdLatch()
        XCTAssertTrue(latch.isActive(ruleID: rule, temperature: 51, threshold: 50, hysteresis: 5))
        XCTAssertTrue(latch.isActive(ruleID: rule, temperature: 46, threshold: 50, hysteresis: 5))
        XCTAssertTrue(latch.isActive(ruleID: rule, temperature: 45.1, threshold: 50, hysteresis: 5))
        XCTAssertFalse(latch.isActive(ruleID: rule, temperature: 45, threshold: 50, hysteresis: 5))
        // Once released it needs the threshold again, not just the band.
        XCTAssertFalse(latch.isActive(ruleID: rule, temperature: 48, threshold: 50, hysteresis: 5))
    }

    /// The trace seen on an M1 Pro: a CPU reading 46–51 °C against a 50 °C rule must hold
    /// the rule on instead of toggling it (P1-16).
    func testNoisyIdleNearThresholdDoesNotToggle() {
        var latch = ThresholdLatch()
        let readings: [Double] = [50, 47, 46, 51, 46, 48, 46.5, 50.2, 46, 47]
        let states = readings.map { latch.isActive(ruleID: rule, temperature: $0, threshold: 50, hysteresis: 5) }
        XCTAssertEqual(states, Array(repeating: true, count: readings.count))
    }

    func testZeroOrInvalidHysteresisBehavesLikeAPlainThreshold() {
        for hysteresis in [0.0, -3, .nan, .infinity] {
            var latch = ThresholdLatch()
            XCTAssertTrue(latch.isActive(ruleID: rule, temperature: 50, threshold: 50, hysteresis: hysteresis))
            XCTAssertFalse(latch.isActive(ruleID: rule, temperature: 49.9, threshold: 50, hysteresis: hysteresis),
                           "hysteresis \(hysteresis)")
        }
    }

    func testRulesAreIndependentAndRetainForgetsRemovedRules() {
        var latch = ThresholdLatch()
        let other = UUID()
        XCTAssertTrue(latch.isActive(ruleID: rule, temperature: 60, threshold: 50, hysteresis: 5))
        XCTAssertFalse(latch.isActive(ruleID: other, temperature: 60, threshold: 70, hysteresis: 5))
        latch.retain(only: [other])
        XCTAssertFalse(latch.isActive(ruleID: rule, temperature: 47, threshold: 50, hysteresis: 5))
    }

    func testResetClearsEveryRule() {
        var latch = ThresholdLatch()
        _ = latch.isActive(ruleID: rule, temperature: 60, threshold: 50, hysteresis: 5)
        latch.reset()
        XCTAssertTrue(latch.activeRuleIDs.isEmpty)
        XCTAssertFalse(latch.isActive(ruleID: rule, temperature: 47, threshold: 50, hysteresis: 5))
    }
}
