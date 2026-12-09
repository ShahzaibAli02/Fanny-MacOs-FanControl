import Foundation

/// A side effect an ownership change asks the caller to carry out.
enum OwnershipEffect: Equatable {
    /// Queue a `reset`: every fan back to macOS.
    case releaseFans
    /// Clear the rules pipeline (hysteresis, slew limiter, applied command).
    case resetRuleController
    /// Make the rules engine re-send its command on the next poll.
    case forgetAppliedRuleCommand
    /// Remove any control notice.
    case clearNotice
    /// Show a one-off explanation of an automatic change of control.
    case notice(OwnershipNotice)
}

enum OwnershipNotice: Equatable {
    case rulesPausedForManual
    case sensorDataLost
    case rulesOffAfterWriteFailures
}

/// Who controls the fans, and the transitions between owners (CLAUDE.md §4 "Who controls the
/// fans"). Pure state: the view model carries out the returned effects. Unit-tested.
struct ControlOwnership: Equatable {
    static let maximumConsecutiveWriteFailures = 3

    private(set) var owner: ControlOwner = .system
    private(set) var isRulesEngineEnabled = false
    /// RPM the user chose per fan while the owner is `.manual`.
    private(set) var manualTargets: [Int: Int] = [:]
    private(set) var consecutiveWriteFailures = 0

    /// Turns the rules engine on or off. `ruleWasApplied`: the engine is forcing fans now.
    mutating func setRulesEnabled(_ enabled: Bool, ruleWasApplied: Bool) -> [OwnershipEffect] {
        guard enabled != isRulesEngineEnabled else { return [] }
        isRulesEngineEnabled = enabled
        if enabled {
            // Rules take over from a manual setting: release the manual speeds first, so fans
            // don't stay forced while no rule demands cooling.
            var effects: [OwnershipEffect] = []
            if owner == .manual {
                manualTargets.removeAll()
                effects.append(.releaseFans)
            }
            owner = .rules
            effects.append(.clearNotice)
            return effects
        }
        owner = .system
        return (ruleWasApplied ? [.releaseFans] : []) + [.resetRuleController]
    }

    /// Any manual action takes control from the rules engine (without a reset, because the
    /// manual speeds follow at once) and from macOS.
    mutating func takeManualControl() -> [OwnershipEffect] {
        defer { owner = .manual }
        guard isRulesEngineEnabled else { return [] }
        isRulesEngineEnabled = false
        return [.resetRuleController, .notice(.rulesPausedForManual)]
    }

    mutating func setManualTarget(fanID: Int, rpm: Int) {
        manualTargets[fanID] = rpm
    }

    /// Fans go back to Auto. Returns true when no manual fan is left, in which case the caller
    /// should do a full `reset()`.
    mutating func setAutomatic(fanIDs: [Int]) -> Bool {
        for id in fanIDs { manualTargets.removeValue(forKey: id) }
        return manualTargets.isEmpty
    }

    /// The user's Reset: every fan back to macOS, and the rules engine off.
    mutating func reset(ruleWasApplied: Bool) -> [OwnershipEffect] {
        manualTargets.removeAll()
        var effects = setRulesEnabled(false, ruleWasApplied: ruleWasApplied)
        owner = .system
        effects.append(.releaseFans)
        return Self.deduplicated(effects)
    }

    /// No valid sample for too long: a manual setting ends, the rules engine stays on and
    /// resumes with fresh readings, and the fans go back to macOS.
    mutating func sensorDataLost() -> [OwnershipEffect] {
        if owner == .manual {
            manualTargets.removeAll()
            owner = .system
        }
        return [.resetRuleController, .releaseFans, .notice(.sensorDataLost)]
    }

    /// Records a finished fan write. `isReset`: the command was a `reset`.
    mutating func writeFinished(
        isReset: Bool,
        succeeded: Bool,
        isTerminating: Bool,
        ruleWasApplied: Bool
    ) -> [OwnershipEffect] {
        if succeeded {
            if !isReset { consecutiveWriteFailures = 0 }
            return []
        }
        guard !isReset else { return [] }
        consecutiveWriteFailures += 1
        guard !isTerminating else { return [] }
        // A failed `set` may have left the fan half-configured, so hand every fan back.
        if owner == .manual {
            manualTargets.removeAll()
            owner = .system
        }
        if isRulesEngineEnabled && consecutiveWriteFailures >= Self.maximumConsecutiveWriteFailures {
            var effects = setRulesEnabled(false, ruleWasApplied: ruleWasApplied)
            effects += [.releaseFans, .notice(.rulesOffAfterWriteFailures)]
            return Self.deduplicated(effects)
        }
        // Let the rules engine retry from scratch on the next poll.
        return [.forgetAppliedRuleCommand, .releaseFans]
    }

    private static func deduplicated(_ effects: [OwnershipEffect]) -> [OwnershipEffect] {
        var result: [OwnershipEffect] = []
        for effect in effects where !result.contains(effect) { result.append(effect) }
        return result
    }
}
