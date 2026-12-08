import XCTest
@testable import FanCore

final class SMCValueDecodingTests: XCTestCase {
    func testUnsignedIntegers() {
        XCTAssertEqual(SMCValueDecoding.decode(dataType: "ui8 ", bytes: [2]), 2)
        XCTAssertEqual(SMCValueDecoding.decode(dataType: "ui16", bytes: [0x01, 0x02]), 258)
        XCTAssertEqual(SMCValueDecoding.decode(dataType: "ui32", bytes: [0, 0, 0x01, 0x00]), 256)
    }

    func testLittleEndianFloat() {
        let bytes = withUnsafeBytes(of: Float(2345.5).bitPattern.littleEndian, Array.init)
        XCTAssertEqual(SMCValueDecoding.decode(dataType: "flt ", bytes: bytes), 2345.5)
    }

    func testFPE2() {
        // 5000 RPM = 5000 << 2 = 0x4E20
        XCTAssertEqual(SMCValueDecoding.decode(dataType: "fpe2", bytes: [0x4E, 0x20]), 5000)
    }

    func testSignedFixedPointPositive() {
        // 45.5 °C in sp78 = 45.5 × 256 = 0x2D80
        XCTAssertEqual(SMCValueDecoding.decode(dataType: "sp78", bytes: [0x2D, 0x80]), 45.5)
    }

    func testSignedFixedPointNegative() {
        // −5 °C in sp78 = −1280 = 0xFB00 (P1-12: was decoded as 251)
        XCTAssertEqual(SMCValueDecoding.decode(dataType: "sp78", bytes: [0xFB, 0x00]), -5)
        XCTAssertEqual(SMCValueDecoding.decode(dataType: "spf0", bytes: [0xFF, 0xFF]), -1)
    }

    func testUnknownTypeAndShortPayload() {
        XCTAssertNil(SMCValueDecoding.decode(dataType: "{fds", bytes: Array(repeating: 0, count: 16)))
        XCTAssertNil(SMCValueDecoding.decode(dataType: "flt ", bytes: [0, 0]))
        XCTAssertNil(SMCValueDecoding.decode(dataType: "sp78", bytes: [1]))
    }

    func testForcedFanMask() {
        XCTAssertEqual(SMCValueDecoding.forcedFanMask(current: 0, fan: 0, forced: true), 0b01)
        XCTAssertEqual(SMCValueDecoding.forcedFanMask(current: 0b01, fan: 1, forced: true), 0b11)
        XCTAssertEqual(SMCValueDecoding.forcedFanMask(current: 0b11, fan: 0, forced: false), 0b10)
        XCTAssertEqual(SMCValueDecoding.forcedFanMask(current: 0b100, fan: 2, forced: false), 0)
        // Forcing a fan that is already forced keeps it forced (the old table cleared it).
        XCTAssertEqual(SMCValueDecoding.forcedFanMask(current: 0b01, fan: 0, forced: true), 0b01)
        XCTAssertNil(SMCValueDecoding.forcedFanMask(current: 0, fan: 16, forced: true))
        XCTAssertNil(SMCValueDecoding.forcedFanMask(current: 0, fan: -1, forced: true))
    }
}
