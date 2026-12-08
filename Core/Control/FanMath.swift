import Foundation

/// Pure conversions between a fan's RPM range and a 0–100 % command.
///
/// Every percentage in the app is relative to *that fan's own* range:
/// `rpm = minimum + percent/100 × (maximum − minimum)`.
/// Foundation-only so it can be unit-tested (see `Package.swift`).
enum FanMath {
    /// RPM for a percentage of the fan's range. The percentage is clamped to 0…100 and the
    /// result is rounded to the nearest RPM. An empty or inverted range returns `minimum`.
    static func rpm(forPercent percent: Double, minimum: Int, maximum: Int) -> Int {
        guard maximum > minimum, percent.isFinite else { return minimum }
        let clamped = min(max(percent, 0), 100)
        return minimum + Int((Double(maximum - minimum) * clamped / 100).rounded())
    }

    /// Percentage (0…100, clamped) of the fan's range that `rpm` represents.
    /// Returns nil when the range is empty or inverted, because no percentage is meaningful.
    static func percent(forRPM rpm: Int, minimum: Int, maximum: Int) -> Double? {
        guard maximum > minimum else { return nil }
        let value = 100 * Double(rpm - minimum) / Double(maximum - minimum)
        return min(max(value, 0), 100)
    }

    /// The RPM on another fan that matches `rpm` on the source fan, as the same percentage of
    /// each fan's own range. Linked fans use this so a fan with a wider range isn't capped at
    /// the other fan's maximum (KNOWN_ISSUES P1-3). An empty source range maps to the
    /// target's minimum.
    static func rpm(
        matching rpm: Int,
        sourceMinimum: Int,
        sourceMaximum: Int,
        targetMinimum: Int,
        targetMaximum: Int
    ) -> Int {
        let percent = percent(forRPM: rpm, minimum: sourceMinimum, maximum: sourceMaximum) ?? 0
        return self.rpm(forPercent: percent, minimum: targetMinimum, maximum: targetMaximum)
    }
}
