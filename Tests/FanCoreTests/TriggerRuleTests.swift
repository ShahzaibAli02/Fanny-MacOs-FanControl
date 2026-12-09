import XCTest
@testable import FanCore

final class TriggerRuleTests: XCTestCase {
    private func decode(_ json: String) throws -> TriggerRule {
        try JSONDecoder().decode(TriggerRule.self, from: Data(json.utf8))
    }

    func testRoundTripKeepsEveryField() throws {
        let rule = TriggerRule(isEnabled: true, sensor: .gpu, thresholdTemp: 70, targetSpeedPercent: 65,
                               ruleType: .curve, minTemp: 45, maxTemp: 85, minSpeedPercent: 10, maxSpeedPercent: 90)
        let decoded = try JSONDecoder().decode(TriggerRule.self, from: JSONEncoder().encode(rule))
        XCTAssertEqual(decoded, rule)
    }

    func testEnumValuesMatchCaseInsensitively() throws {
        let rule = try decode(#"{"sensor":"cpu","ruleType":"threshold"}"#)
        XCTAssertEqual(rule.sensor, .cpu)
        XCTAssertEqual(rule.ruleType, .threshold)
        XCTAssertTrue(rule.isEnabled)
        XCTAssertEqual(try decode(#"{"ruleType":"min/max curve"}"#).ruleType, .curve)
    }

    func testUnknownEnumValueLoadsDisabled() throws {
        XCTAssertFalse(try decode(#"{"sensor":"SSD"}"#).isEnabled)
        XCTAssertFalse(try decode(#"{"ruleType":"bogus"}"#).isEnabled)
    }

    func testWrongJSONTypeLoadsDisabled() throws {
        XCTAssertFalse(try decode(#"{"sensor":123}"#).isEnabled)
        XCTAssertFalse(try decode(#"{"ruleType":{}}"#).isEnabled)
    }

    func testMissingOrNullFieldsUseDefaults() throws {
        let rule = try decode(#"{"sensor":null}"#)
        XCTAssertEqual(rule.sensor, .cpu)
        XCTAssertEqual(rule.ruleType, .threshold)
        XCTAssertEqual(rule.thresholdTemp, 45)
        XCTAssertTrue(rule.isEnabled)
    }
}
