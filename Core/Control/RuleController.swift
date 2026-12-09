import Foundation

/// The user-adjustable tuning of the rules engine ("Fan response" in the window).
/// Persisted by `FanViewModel` under the UserDefaults keys named in CLAUDE.md §3.
struct ResponseSettings: Equatable {
    /// Slew limit while the command rises, in percentage points per second.
    var maximumRiseRatePercentPerSecond: Double = 6.0
    /// Slew limit while the command falls, in percentage points per second.
    var maximumFallRatePercentPerSecond: Double = 3.0
    /// How far a temperature has to fall before cooling demand drops (°C).
    var coolingTemperatureHysteresis: Double = 5.0
    /// Demand changes smaller than this are ignored (percentage points).
    var minimumCommandChangePercent: Double = 4.0
    /// How long a lower demand has to persist before it is accepted.
    var coolingConfirmationSeconds: Double = 8.0

    /// A demand at or above this skips the deadband, the cooling confirmation and the slew limit.
    static let emergencyBypassPercent = 90.0
    /// Below this command, with no demand left, the fans are handed back to macOS.
    static let releaseToAutoPercent = 0.5
}

/// What the rules engine wants done with the fans after one evaluation.
enum RuleCommand: Equatable {
    /// Nothing to send.
    case none
    /// Force every fan to this percentage (0…100) of its own range.
    case apply(percent: Double)
    /// Hand every fan back to macOS.
    case release
}

/// Highest-demand-wins evaluation of the enabled rules (CLAUDE.md §4, pipeline step 3).
enum RuleEvaluator {
    /// Demand of a curve rule: linear from `minSpeed` to `maxSpeed` across `minTemp…maxTemp`,
    /// clamped at both ends, and nil below `minTemp`. An empty or inverted temperature range
    /// gives `minSpeed` once `minTemp` is reached.
    static func curveDemand(_ rule: TriggerRule, temperature: Double) -> Double? {
        guard temperature >= rule.minTemp else { return nil }
        let range = rule.maxTemp - rule.minTemp
        guard range > 0 else { return rule.minSpeedPercent }
        let ratio = min(max((temperature - rule.minTemp) / range, 0), 1)
        return rule.minSpeedPercent + ratio * (rule.maxSpeedPercent - rule.minSpeedPercent)
    }
}

/// The rules → command pipeline, steps 2–7 of CLAUDE.md §4: cooling hysteresis, threshold
/// latch, highest demand wins, deadband with cooling confirmation, slew limiter, emergency
/// bypass, and the release back to macOS once demand is gone.
///
/// Heat responses are never delayed (CLAUDE.md invariant 2): a rise passes the hysteresis at
/// once, a threshold switches on at once, and the deadband and confirmation only hold back
/// *lower* demands. Only the slew limiter shapes a rise, and a demand ≥ 90 % bypasses it.
///
/// Foundation-only so it can be unit-tested (see `Package.swift`). Time comes in as `now`.
struct RuleController {
    /// Whether the last command sent was `apply` (the fans may be forced by the rules).
    private(set) var isApplied = false
    /// The last percentage sent with `apply`, or nil.
    private(set) var lastAppliedPercent: Double? = nil

    private var heldTemperatures: [TriggerRule.SensorType: Double] = [:]
    private var thresholdLatch = ThresholdLatch()
    private var deadbandedPercent: Double? = nil
    private var pendingCoolingPercent: Double? = nil
    private var coolingConfirmationStart: Date? = nil
    private var slewedPercent: Double? = nil
    private var lastEvaluation: Date? = nil

    /// Runs one evaluation (once per poll) and returns what to send to the fans.
    /// A sensor missing from `temperatures` makes its rules contribute nothing.
    mutating func evaluate(
        rules: [TriggerRule],
        temperatures: [TriggerRule.SensorType: Double],
        settings: ResponseSettings,
        now: Date
    ) -> RuleCommand {
        let desired = demand(rules: rules, temperatures: temperatures, settings: settings)
        let stabilized = deadbanded(toward: desired, settings: settings, now: now)
        let slewed = slewLimited(toward: stabilized, settings: settings, now: now)

        // When every rule has cleared, ramp down to the fan minimum first, then hand the fans
        // back to macOS instead of switching to Auto abruptly.
        if desired > 0 || slewed > ResponseSettings.releaseToAutoPercent {
            let emergencyIncrease = stabilized >= ResponseSettings.emergencyBypassPercent
                && (lastAppliedPercent.map { slewed > $0 } ?? true)
            guard !isApplied
                    || lastAppliedPercent == nil
                    || emergencyIncrease
                    || abs(slewed - (lastAppliedPercent ?? slewed)) >= 0.1 else { return .none }
            lastAppliedPercent = slewed
            isApplied = true
            return .apply(percent: min(max(slewed, 0), 100))
        }
        if isApplied {
            reset()
            return .release
        }
        return .none
    }

    /// Forgets everything: the next demand is applied at once, as after the engine starts.
    mutating func reset() {
        forgetAppliedCommand()
        heldTemperatures.removeAll()
        thresholdLatch.reset()
        deadbandedPercent = nil
        clearCoolingConfirmation()
        slewedPercent = nil
        lastEvaluation = nil
    }

    /// The fans were released elsewhere (a failed write): the next evaluation sends its
    /// command again, but the response shaping keeps its state.
    mutating func forgetAppliedCommand() {
        isApplied = false
        lastAppliedPercent = nil
    }

    // MARK: - Steps

    /// Highest demand of the enabled rules, 0 when none demands cooling.
    private mutating func demand(
        rules: [TriggerRule],
        temperatures: [TriggerRule.SensorType: Double],
        settings: ResponseSettings
    ) -> Double {
        thresholdLatch.retain(only: Set(rules.filter { $0.isEnabled && $0.ruleType == .threshold }.map(\.id)))
        var highest: Double? = nil
        for rule in rules where rule.isEnabled {
            guard let measured = temperatures[rule.sensor] else { continue }
            let held = heldTemperature(measured, sensor: rule.sensor, settings: settings)
            let ruleDemand: Double?
            switch rule.ruleType {
            case .threshold:
                // The latch applies the hysteresis around the rule's own threshold, on the
                // measured temperature, so a rise is never delayed.
                let active = thresholdLatch.isActive(
                    ruleID: rule.id,
                    temperature: measured,
                    threshold: rule.thresholdTemp,
                    hysteresis: settings.coolingTemperatureHysteresis
                )
                ruleDemand = active ? rule.targetSpeedPercent : nil
            case .curve:
                ruleDemand = RuleEvaluator.curveDemand(rule, temperature: held)
            }
            if let ruleDemand, ruleDemand > (highest ?? -.infinity) {
                highest = ruleDemand
            }
        }
        return highest ?? 0
    }

    /// Passes rises at once, but holds the last accepted temperature while it falls, until
    /// it is at least the hysteresis below it, so sensor noise doesn't pump the demand.
    private mutating func heldTemperature(
        _ temperature: Double,
        sensor: TriggerRule.SensorType,
        settings: ResponseSettings
    ) -> Double {
        guard let held = heldTemperatures[sensor] else {
            heldTemperatures[sensor] = temperature
            return temperature
        }
        let hysteresis = max(settings.coolingTemperatureHysteresis, 0)
        if temperature >= held || temperature <= held - hysteresis {
            heldTemperatures[sensor] = temperature
            return temperature
        }
        return held
    }

    /// Ignores demand changes smaller than the deadband. A lower demand also has to persist
    /// for the confirmation interval, so a short dip in load doesn't release fan speed.
    private mutating func deadbanded(toward desired: Double, settings: ResponseSettings, now: Date) -> Double {
        guard let previous = deadbandedPercent else {
            deadbandedPercent = desired
            clearCoolingConfirmation()
            return desired
        }
        if desired >= ResponseSettings.emergencyBypassPercent {
            deadbandedPercent = desired
            clearCoolingConfirmation()
            return desired
        }

        let change = desired - previous
        if change >= 0 {
            // A renewed demand cancels a pending cooling release.
            clearCoolingConfirmation()
            if change >= settings.minimumCommandChangePercent {
                deadbandedPercent = desired
            }
            return deadbandedPercent ?? desired
        }

        // A recovery that reverses before it is confirmed restarts the confirmation, even
        // if it stays below the current target.
        if let pending = pendingCoolingPercent, desired > pending {
            pendingCoolingPercent = desired
            coolingConfirmationStart = now
        }

        guard abs(change) >= settings.minimumCommandChangePercent else { return previous }

        let interval = max(settings.coolingConfirmationSeconds, 0)
        guard interval > 0 else {
            deadbandedPercent = desired
            clearCoolingConfirmation()
            return desired
        }

        guard let pending = pendingCoolingPercent else {
            pendingCoolingPercent = desired
            coolingConfirmationStart = now
            return previous
        }
        pendingCoolingPercent = min(pending, desired)
        guard let start = coolingConfirmationStart, now.timeIntervalSince(start) >= interval else {
            return previous
        }
        let confirmed = pendingCoolingPercent ?? desired
        deadbandedPercent = confirmed
        clearCoolingConfirmation()
        return confirmed
    }

    private mutating func clearCoolingConfirmation() {
        pendingCoolingPercent = nil
        coolingConfirmationStart = nil
    }

    /// Moves the command at a bounded rate per second (rise and fall set separately). The
    /// first demand is applied at once, and a demand ≥ 90 % is never limited.
    private mutating func slewLimited(toward desired: Double, settings: ResponseSettings, now: Date) -> Double {
        defer { lastEvaluation = now }
        guard let previous = slewedPercent, let previousDate = lastEvaluation else {
            slewedPercent = desired
            return desired
        }
        if desired >= ResponseSettings.emergencyBypassPercent {
            slewedPercent = desired
            return desired
        }
        let elapsed = max(now.timeIntervalSince(previousDate), 0.01)
        let change = desired - previous
        let rate = change >= 0 ? settings.maximumRiseRatePercentPerSecond : settings.maximumFallRatePercentPerSecond
        let maximumChange = max(rate, 0.1) * elapsed
        let slewed = previous + min(max(change, -maximumChange), maximumChange)
        slewedPercent = slewed
        return slewed
    }
}
