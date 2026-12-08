import Foundation

/// On/off state for threshold rules, with hysteresis anchored at each rule's threshold.
///
/// A rule switches **on** as soon as the temperature reaches its threshold, so a heat rise is
/// never delayed. Once on, it stays on until the temperature falls to
/// `threshold − hysteresis`. Without this latch a sensor that idles near the threshold
/// (for example a CPU reading 46–51 °C against a 50 °C rule) switches the rule on and off
/// every few seconds and the fans surge (KNOWN_ISSUES P1-16).
///
/// Foundation-only so it can be unit-tested (see `Package.swift`).
struct ThresholdLatch {
    private(set) var activeRuleIDs: Set<UUID> = []

    /// Updates and returns whether the rule is active for this temperature sample.
    /// A negative or non-finite hysteresis is treated as zero.
    mutating func isActive(ruleID: UUID, temperature: Double, threshold: Double, hysteresis: Double) -> Bool {
        let band = hysteresis.isFinite ? max(hysteresis, 0) : 0
        if temperature >= threshold {
            activeRuleIDs.insert(ruleID)
            return true
        }
        if activeRuleIDs.contains(ruleID) && temperature > threshold - band {
            return true
        }
        activeRuleIDs.remove(ruleID)
        return false
    }

    /// Forgets rules that are no longer evaluated (deleted or disabled), so re-enabling
    /// one starts from "off" and is decided by its threshold alone.
    mutating func retain(only ruleIDs: Set<UUID>) {
        activeRuleIDs.formIntersection(ruleIDs)
    }

    mutating func reset() {
        activeRuleIDs.removeAll()
    }
}
