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
}
