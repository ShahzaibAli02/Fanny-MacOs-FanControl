import XCTest
@testable import FanCore

final class RuleControllerTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 0)
    private var settings = ResponseSettings()
    private var controller = RuleController()

    private func curve(minTemp: Double = 40, maxTemp: Double = 80, minSpeed: Double = 20, maxSpeed: Double = 100,
                       sensor: TriggerRule.SensorType = .cpu) -> TriggerRule {
        TriggerRule(sensor: sensor, ruleType: .curve, minTemp: minTemp, maxTemp: maxTemp,
                    minSpeedPercent: minSpeed, maxSpeedPercent: maxSpeed)
    }

    private func threshold(_ temp: Double, _ pct: Double, sensor: TriggerRule.SensorType = .cpu) -> TriggerRule {
        TriggerRule(sensor: sensor, thresholdTemp: temp, targetSpeedPercent: pct)
    }

    /// Evaluates at `seconds` after t0 with a CPU temperature.
    @discardableResult
    private func step(_ rules: [TriggerRule], cpu: Double?, at seconds: Double,
                      gpu: Double? = nil) -> RuleCommand {
        var temps: [TriggerRule.SensorType: Double] = [:]
        temps[.cpu] = cpu
        temps[.gpu] = gpu
        return controller.evaluate(rules: rules, temperatures: temps, settings: settings,
                                   now: t0.addingTimeInterval(seconds))
    }

    private func percent(_ command: RuleCommand, file: StaticString = #filePath, line: UInt = #line) -> Double? {
        if case .apply(let p) = command { return p }
        return nil
    }

    // MARK: - Demand

    func testCurveInterpolatesAndClamps() {
        let rule = curve()
        XCTAssertNil(RuleEvaluator.curveDemand(rule, temperature: 39.9))
        XCTAssertEqual(RuleEvaluator.curveDemand(rule, temperature: 40), 20)
        XCTAssertEqual(RuleEvaluator.curveDemand(rule, temperature: 60), 60)
        XCTAssertEqual(RuleEvaluator.curveDemand(rule, temperature: 80), 100)
        XCTAssertEqual(RuleEvaluator.curveDemand(rule, temperature: 95), 100)
    }

    func testCurveWithEmptyRangeGivesMinimumSpeed() {
        XCTAssertEqual(RuleEvaluator.curveDemand(curve(minTemp: 60, maxTemp: 60), temperature: 70), 20)
    }

    func testFirstDemandIsAppliedAtOnce() {
        XCTAssertEqual(percent(step([threshold(50, 60)], cpu: 55, at: 0)), 60)
    }

    func testHighestRuleWins() {
        let rules = [threshold(50, 40), threshold(50, 70, sensor: .gpu), curve()]
        // Curve at 60 °C gives 60 %; the GPU threshold gives 70 %.
        XCTAssertEqual(percent(step(rules, cpu: 60, at: 0, gpu: 55)), 70)
    }

    func testDisabledRulesAndMissingSensorsContributeNothing() {
        var off = threshold(50, 90)
        off.isEnabled = false
        XCTAssertEqual(step([off, threshold(50, 80, sensor: .gpu)], cpu: 70, at: 0), .none)
    }

    // MARK: - Slew limiter

    func testRiseIsRateLimited() {
        let rules = [curve()]
        XCTAssertEqual(percent(step(rules, cpu: 40, at: 0)), 20)
        // Demand jumps to 60 %; rise limited to 6 %/s.
        XCTAssertEqual(percent(step(rules, cpu: 60, at: 1))!, 26, accuracy: 1e-9)
        XCTAssertEqual(percent(step(rules, cpu: 60, at: 2))!, 32, accuracy: 1e-9)
    }

    func testFallIsRateLimitedAfterConfirmation() {
        settings.coolingConfirmationSeconds = 0
        let rules = [curve()]
        XCTAssertEqual(percent(step(rules, cpu: 60, at: 0)), 60)
        // Demand drops to 20 %; fall limited to 3 %/s.
        XCTAssertEqual(percent(step(rules, cpu: 40, at: 1))!, 57, accuracy: 1e-9)
        XCTAssertEqual(percent(step(rules, cpu: 40, at: 2))!, 54, accuracy: 1e-9)
    }

    func testEmergencyDemandBypassesSlewLimit() {
        let rules = [curve()]
        _ = step(rules, cpu: 40, at: 0)  // 20 %
        XCTAssertEqual(percent(step(rules, cpu: 76, at: 1)), 92)
    }

    // MARK: - Hysteresis

    func testCurveHoldsTemperatureUntilItFallsByHysteresis() {
        settings.coolingConfirmationSeconds = 0
        settings.minimumCommandChangePercent = 0
        let rules = [curve()]
        _ = step(rules, cpu: 60, at: 0)  // 60 %
        // 57 °C is within the 5 °C hysteresis: demand stays at 60 %, nothing sent.
        XCTAssertEqual(step(rules, cpu: 57, at: 1), .none)
        // 55 °C is 5 °C below: demand drops to 50 %, ramping at 3 %/s.
        XCTAssertEqual(percent(step(rules, cpu: 55, at: 2))!, 57, accuracy: 1e-9)
    }

    func testThresholdLatchesUntilHysteresisBelow() {
        let rules = [threshold(50, 60)]
        XCTAssertEqual(percent(step(rules, cpu: 50, at: 0)), 60)
        XCTAssertEqual(step(rules, cpu: 46, at: 1), .none)  // still latched
        // 45 °C releases the latch; demand 0 waits for the cooling confirmation.
        XCTAssertEqual(step(rules, cpu: 45, at: 2), .none)
    }

    // MARK: - Deadband and cooling confirmation

    func testSmallRiseInsideDeadbandIsIgnored() {
        let rules = [curve()]
        _ = step(rules, cpu: 60, at: 0)  // 60 %
        XCTAssertEqual(step(rules, cpu: 61, at: 1), .none)  // 62 %, below the 4 % deadband
        XCTAssertNotNil(percent(step(rules, cpu: 62, at: 2)))  // 64 %
    }

    func testLowerDemandWaitsForConfirmation() {
        let rules = [curve()]
        _ = step(rules, cpu: 60, at: 0)  // 60 %
        for second in 1...7 {
            XCTAssertEqual(step(rules, cpu: 50, at: Double(second)), .none, "second \(second)")
        }
        // Confirmed 8 s after the drop began (at 1 s): the fall starts.
        XCTAssertEqual(step(rules, cpu: 50, at: 8), .none)
        XCTAssertEqual(percent(step(rules, cpu: 50, at: 9))!, 57, accuracy: 1e-9)
    }

    func testRenewedDemandRestartsConfirmation() {
        let rules = [curve()]
        _ = step(rules, cpu: 60, at: 0)   // 60 %
        _ = step(rules, cpu: 50, at: 1)   // pending 40 %
        _ = step(rules, cpu: 60, at: 5)   // back up: cancels the pending release
        _ = step(rules, cpu: 50, at: 6)   // pending again from 6 s
        XCTAssertEqual(step(rules, cpu: 50, at: 13), .none)  // 7 s: not yet
        XCTAssertNotNil(percent(step(rules, cpu: 50, at: 14)))
    }

    func testRiseDuringConfirmationIsNeverDelayed() {
        let rules = [curve()]
        _ = step(rules, cpu: 60, at: 0)  // 60 %
        _ = step(rules, cpu: 50, at: 1)  // pending
        // A big rise during the confirmation passes at once (≥ 90 % bypass).
        XCTAssertEqual(percent(step(rules, cpu: 80, at: 2)), 100)
    }

    // MARK: - Release

    func testRampsDownThenReleasesToMacOS() {
        settings.coolingConfirmationSeconds = 0
        settings.maximumFallRatePercentPerSecond = 10
        let rules = [threshold(50, 20)]
        XCTAssertEqual(percent(step(rules, cpu: 60, at: 0)), 20)
        XCTAssertEqual(percent(step(rules, cpu: 40, at: 1))!, 10, accuracy: 1e-9)
        // At 0 % with no demand the fans go straight back to macOS.
        XCTAssertEqual(step(rules, cpu: 40, at: 2), .release)
        XCTAssertFalse(controller.isApplied)
        // Right after a release the next demand is applied at once.
        XCTAssertEqual(percent(step(rules, cpu: 60, at: 3)), 20)
    }

    func testDemandAfterIdlePollsRampsFromZero() {
        // Polls without demand prime the limiter at 0 %, so a later demand below 90 % ramps
        // in at the rise rate (behaviour kept from before the extraction).
        let rules = [threshold(50, 60)]
        XCTAssertEqual(step(rules, cpu: 40, at: 0), .none)
        XCTAssertEqual(percent(step(rules, cpu: 55, at: 1))!, 6, accuracy: 1e-9)
    }

    func testNoDemandFromStartSendsNothing() {
        XCTAssertEqual(step([threshold(50, 60)], cpu: 40, at: 0), .none)
    }

    func testForgetAppliedCommandResendsNextEvaluation() {
        let rules = [threshold(50, 60)]
        _ = step(rules, cpu: 55, at: 0)
        XCTAssertEqual(step(rules, cpu: 55, at: 1), .none)
        controller.forgetAppliedCommand()
        XCTAssertEqual(percent(step(rules, cpu: 55, at: 2)), 60)
    }

    func testResetAppliesNextDemandAtOnce() {
        let rules = [curve()]
        _ = step(rules, cpu: 40, at: 0)  // 20 %
        controller.reset()
        XCTAssertEqual(percent(step(rules, cpu: 60, at: 1)), 60)
    }
}
