import XCTest
@testable import FanCore

final class ControlOwnershipTests: XCTestCase {
    func testStartsWithMacOS() {
        let ownership = ControlOwnership()
        XCTAssertEqual(ownership.owner, .system)
        XCTAssertFalse(ownership.isRulesEngineEnabled)
    }

    func testEnablingRulesFromSystemTakesOwnershipWithoutReset() {
        var ownership = ControlOwnership()
        let effects = ownership.setRulesEnabled(true, ruleWasApplied: false)
        XCTAssertEqual(ownership.owner, .rules)
        XCTAssertEqual(effects, [.clearNotice])
    }

    func testEnablingRulesReleasesManualSetting() {
        var ownership = ControlOwnership()
        _ = ownership.takeManualControl()
        ownership.setManualTarget(fanID: 0, rpm: 3000)
        let effects = ownership.setRulesEnabled(true, ruleWasApplied: false)
        XCTAssertEqual(ownership.owner, .rules)
        XCTAssertTrue(ownership.manualTargets.isEmpty)
        XCTAssertEqual(effects, [.releaseFans, .clearNotice])
    }

    func testDisablingRulesReleasesOnlyWhenARuleWasApplied() {
        var idle = ControlOwnership()
        _ = idle.setRulesEnabled(true, ruleWasApplied: false)
        XCTAssertEqual(idle.setRulesEnabled(false, ruleWasApplied: false), [.resetRuleController])
        XCTAssertEqual(idle.owner, .system)

        var forcing = ControlOwnership()
        _ = forcing.setRulesEnabled(true, ruleWasApplied: false)
        XCTAssertEqual(forcing.setRulesEnabled(false, ruleWasApplied: true), [.releaseFans, .resetRuleController])
    }

    func testSettingTheSameRulesStateIsANoOp() {
        var ownership = ControlOwnership()
        XCTAssertEqual(ownership.setRulesEnabled(false, ruleWasApplied: true), [])
        XCTAssertEqual(ownership.owner, .system)
    }

    func testManualActionPausesRulesWithoutReset() {
        var ownership = ControlOwnership()
        _ = ownership.setRulesEnabled(true, ruleWasApplied: false)
        let effects = ownership.takeManualControl()
        XCTAssertEqual(ownership.owner, .manual)
        XCTAssertFalse(ownership.isRulesEngineEnabled)
        XCTAssertEqual(effects, [.resetRuleController, .notice(.rulesPausedForManual)])
        XCTAssertFalse(effects.contains(.releaseFans))
    }

    func testManualActionFromSystemHasNoEffects() {
        var ownership = ControlOwnership()
        XCTAssertEqual(ownership.takeManualControl(), [])
        XCTAssertEqual(ownership.owner, .manual)
    }

    func testLastManualFanBackToAutoAsksForFullReset() {
        var ownership = ControlOwnership()
        _ = ownership.takeManualControl()
        ownership.setManualTarget(fanID: 0, rpm: 3000)
        ownership.setManualTarget(fanID: 1, rpm: 3200)
        XCTAssertFalse(ownership.setAutomatic(fanIDs: [0]))
        XCTAssertTrue(ownership.setAutomatic(fanIDs: [1]))
    }

    func testResetReturnsToMacOSAndTurnsRulesOff() {
        var ownership = ControlOwnership()
        _ = ownership.setRulesEnabled(true, ruleWasApplied: false)
        let effects = ownership.reset(ruleWasApplied: true)
        XCTAssertEqual(ownership.owner, .system)
        XCTAssertFalse(ownership.isRulesEngineEnabled)
        XCTAssertEqual(effects.filter { $0 == .releaseFans }.count, 1)
        XCTAssertTrue(effects.contains(.resetRuleController))
    }

    func testResetFromManualClearsTargets() {
        var ownership = ControlOwnership()
        _ = ownership.takeManualControl()
        ownership.setManualTarget(fanID: 0, rpm: 3000)
        XCTAssertEqual(ownership.reset(ruleWasApplied: false), [.releaseFans])
        XCTAssertTrue(ownership.manualTargets.isEmpty)
        XCTAssertEqual(ownership.owner, .system)
    }

    func testSensorLossEndsManualButKeepsRulesOn() {
        var manual = ControlOwnership()
        _ = manual.takeManualControl()
        manual.setManualTarget(fanID: 0, rpm: 3000)
        XCTAssertEqual(manual.sensorDataLost(), [.resetRuleController, .releaseFans, .notice(.sensorDataLost)])
        XCTAssertEqual(manual.owner, .system)
        XCTAssertTrue(manual.manualTargets.isEmpty)

        var rules = ControlOwnership()
        _ = rules.setRulesEnabled(true, ruleWasApplied: false)
        _ = rules.sensorDataLost()
        XCTAssertEqual(rules.owner, .rules)
        XCTAssertTrue(rules.isRulesEngineEnabled)
    }

    func testFailedManualSetReturnsToMacOS() {
        var ownership = ControlOwnership()
        _ = ownership.takeManualControl()
        ownership.setManualTarget(fanID: 0, rpm: 3000)
        let effects = ownership.writeFinished(isReset: false, succeeded: false, isTerminating: false, ruleWasApplied: false)
        XCTAssertEqual(ownership.owner, .system)
        XCTAssertTrue(ownership.manualTargets.isEmpty)
        XCTAssertEqual(effects, [.forgetAppliedRuleCommand, .releaseFans])
    }

    func testRulesTurnOffAfterThreeConsecutiveFailedSets() {
        var ownership = ControlOwnership()
        _ = ownership.setRulesEnabled(true, ruleWasApplied: false)
        for _ in 0..<2 {
            let effects = ownership.writeFinished(isReset: false, succeeded: false, isTerminating: false, ruleWasApplied: true)
            XCTAssertEqual(effects, [.forgetAppliedRuleCommand, .releaseFans])
            XCTAssertTrue(ownership.isRulesEngineEnabled)
        }
        let effects = ownership.writeFinished(isReset: false, succeeded: false, isTerminating: false, ruleWasApplied: true)
        XCTAssertFalse(ownership.isRulesEngineEnabled)
        XCTAssertEqual(ownership.owner, .system)
        XCTAssertEqual(effects.filter { $0 == .releaseFans }.count, 1)
        XCTAssertTrue(effects.contains(.notice(.rulesOffAfterWriteFailures)))
    }

    func testOnlyASuccessfulSetClearsTheFailureCount() {
        var ownership = ControlOwnership()
        _ = ownership.setRulesEnabled(true, ruleWasApplied: false)
        _ = ownership.writeFinished(isReset: false, succeeded: false, isTerminating: false, ruleWasApplied: true)
        _ = ownership.writeFinished(isReset: false, succeeded: false, isTerminating: false, ruleWasApplied: true)
        _ = ownership.writeFinished(isReset: true, succeeded: true, isTerminating: false, ruleWasApplied: false)
        XCTAssertEqual(ownership.consecutiveWriteFailures, 2)
        _ = ownership.writeFinished(isReset: false, succeeded: true, isTerminating: false, ruleWasApplied: true)
        XCTAssertEqual(ownership.consecutiveWriteFailures, 0)
    }

    func testFailedResetAndFailuresWhileQuittingChangeNothing() {
        var ownership = ControlOwnership()
        _ = ownership.takeManualControl()
        XCTAssertEqual(ownership.writeFinished(isReset: true, succeeded: false, isTerminating: false, ruleWasApplied: false), [])
        XCTAssertEqual(ownership.writeFinished(isReset: false, succeeded: false, isTerminating: true, ruleWasApplied: false), [])
        XCTAssertEqual(ownership.owner, .manual)
    }
}
