import Foundation

/// Pure decoding of SMC key payloads and the Intel forced-fan bitmask.
///
/// Compiled into the app, the helper and the `FanCore` test target, so it may import only
/// Foundation. `Core/SMC.swift` reads and writes the raw bytes; this file gives them meaning.
enum SMCValueDecoding {
    /// Fraction bits of the signed fixed-point types: `spXY` stores a big-endian two's
    /// complement Int16 with Y fraction bits (hex digit), e.g. `sp78` = value / 256.
    private static let signedFractionBits: [String: Int] = [
        "sp1e": 14, "sp3c": 12, "sp4b": 11, "sp5a": 10, "sp69": 9, "sp78": 8,
        "sp87": 7, "sp96": 6, "spa5": 5, "spb4": 4, "spf0": 0,
    ]

    /// Decodes a payload of a known numeric type, or returns nil for an unknown type or a
    /// payload too short for it.
    static func decode(dataType: String, bytes: [UInt8]) -> Double? {
        switch dataType {
        case "ui8 ":
            guard bytes.count >= 1 else { return nil }
            return Double(bytes[0])
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            let value = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
            return Double(value)
        case "flt ":
            // Apple Silicon stores floats little-endian.
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            return Double(Float(bitPattern: bits))
        case "fpe2":
            // Unsigned 14.2 fixed point, big-endian (Intel RPM); the fraction is dropped.
            guard bytes.count >= 2 else { return nil }
            return Double((Int(bytes[0]) << 6) + (Int(bytes[1]) >> 2))
        default:
            guard let fractionBits = signedFractionBits[dataType], bytes.count >= 2 else { return nil }
            // Signed (KNOWN_ISSUES P1-12): the old code read these as unsigned.
            let raw = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            return Double(raw) / Double(1 << fractionBits)
        }
    }

    /// The Intel `FS! ` bitmask with fan `fan` forced or released; bit n is fan n
    /// (KNOWN_ISSUES P1-11). Nil when the fan doesn't fit in the 16-bit mask.
    static func forcedFanMask(current: UInt16, fan: Int, forced: Bool) -> UInt16? {
        guard (0..<16).contains(fan) else { return nil }
        let bit = UInt16(1) << UInt16(fan)
        return forced ? current | bit : current & ~bit
    }
}
