import XCTest
@testable import FanCore

final class TemperatureFilterTests: XCTestCase {
    func testFirstValidSampleIsAccepted() {
        var filter = TemperatureFilter.dieTemperature()
        XCTAssertEqual(filter.accept(42), 42)
    }

    func testOutOfBoundsAndMissingSamplesKeepLastValue() {
        var filter = TemperatureFilter.dieTemperature()
        XCTAssertNil(filter.accept(nil))
        XCTAssertNil(filter.accept(0))
        _ = filter.accept(50)
        XCTAssertEqual(filter.accept(nil), 50)
        XCTAssertEqual(filter.accept(200), 50)
        XCTAssertEqual(filter.accept(.nan), 50)
        XCTAssertEqual(filter.accept(-5), 50)
    }

    func testLargeRiseIsAcceptedImmediately() {
        // Regression for P0-2: 40 °C then a sustained 75 °C used to latch at 40 forever.
        var filter = TemperatureFilter.dieTemperature()
        _ = filter.accept(40)
        XCTAssertEqual(filter.accept(75), 75)
        XCTAssertEqual(filter.accept(76), 76)
    }

    func testSmallFallIsAcceptedImmediately() {
        var filter = TemperatureFilter.dieTemperature()
        _ = filter.accept(80)
        XCTAssertEqual(filter.accept(60), 60)
    }

    func testLargeFallNeedsThreeConsistentSamples() {
        var filter = TemperatureFilter.dieTemperature()
        _ = filter.accept(95)
        XCTAssertEqual(filter.accept(45), 95)
        XCTAssertEqual(filter.accept(46), 95)
        XCTAssertEqual(filter.accept(44), 44)
        XCTAssertEqual(filter.accept(43), 43)
    }

    func testSingleGlitchLowIsIgnored() {
        var filter = TemperatureFilter.dieTemperature()
        _ = filter.accept(90)
        XCTAssertEqual(filter.accept(20), 90)
        XCTAssertEqual(filter.accept(91), 91)
        // The glitch is forgotten: a new fall starts counting from scratch.
        XCTAssertEqual(filter.accept(30), 91)
        XCTAssertEqual(filter.accept(31), 91)
        XCTAssertEqual(filter.accept(30), 30)
    }

    func testInconsistentFallSamplesRestartConfirmation() {
        var filter = TemperatureFilter.dieTemperature()
        _ = filter.accept(110)
        XCTAssertEqual(filter.accept(80), 110)
        XCTAssertEqual(filter.accept(20), 110)  // 60 °C away from the previous candidate
        XCTAssertEqual(filter.accept(21), 110)
        XCTAssertEqual(filter.accept(22), 22)
    }

    func testBatteryUsesTighterStep() {
        var filter = TemperatureFilter.batteryTemperature()
        _ = filter.accept(40)
        XCTAssertEqual(filter.accept(30), 40)
        XCTAssertEqual(filter.accept(30), 40)
        XCTAssertEqual(filter.accept(30), 30)
        XCTAssertEqual(filter.accept(80), 30)  // out of battery bounds
    }

    func testResetForgetsHistory() {
        var filter = TemperatureFilter.dieTemperature()
        _ = filter.accept(95)
        _ = filter.accept(40)
        filter.reset()
        XCTAssertNil(filter.accepted)
        XCTAssertEqual(filter.accept(40), 40)
    }

    func testLostSensorExpiresAfterMissedSampleLimit() {
        var filter = TemperatureFilter(bounds: 10...115, maximumStep: 25, missedSampleLimit: 3)
        _ = filter.accept(70)
        XCTAssertEqual(filter.accept(nil), 70)
        XCTAssertEqual(filter.accept(nil), 70)
        XCTAssertNil(filter.accept(nil), "a lost sensor must not freeze at its last value")
        XCTAssertEqual(filter.accept(50), 50, "a returning sensor starts fresh")
    }

    func testValidSampleResetsMissedCount() {
        var filter = TemperatureFilter(bounds: 10...115, maximumStep: 25, missedSampleLimit: 3)
        _ = filter.accept(70)
        _ = filter.accept(nil)
        _ = filter.accept(nil)
        _ = filter.accept(71)
        XCTAssertEqual(filter.accept(nil), 71)
        XCTAssertEqual(filter.accept(nil), 71)
    }
}
