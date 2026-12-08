import Foundation

/// Validates temperature samples from one sensor without ever freezing on a real level change.
///
/// - Samples outside `bounds`, missing, or not finite are ignored and the last accepted value
///   is kept, but only for `missedSampleLimit` samples in a row. After that the sensor counts
///   as lost and the filter returns nil, so a rule never acts on a frozen reading (P0-5).
/// - A **rise** is always accepted at once, however large: a false high only makes the fans
///   faster, while delaying a real rise would delay cooling (CLAUDE.md invariant 2).
/// - A **fall** larger than `maximumStep` is held until `confirmationSamples` consecutive
///   samples agree with each other (within `maximumStep`). The old filter rejected such a
///   sample and every later one, so a real drop, or a rise after a bad low sample, could
///   latch the reading for good (KNOWN_ISSUES P0-2).
///
/// Foundation-only so it can be unit-tested.
struct TemperatureFilter {
    let bounds: ClosedRange<Double>
    let maximumStep: Double
    let confirmationSamples: Int
    let missedSampleLimit: Int

    private(set) var accepted: Double?
    private var pendingFall: [Double] = []
    private var missedSamples = 0

    init(
        bounds: ClosedRange<Double>,
        maximumStep: Double,
        confirmationSamples: Int = 3,
        missedSampleLimit: Int = 10
    ) {
        self.bounds = bounds
        self.maximumStep = maximumStep
        self.confirmationSamples = max(confirmationSamples, 1)
        self.missedSampleLimit = max(missedSampleLimit, 1)
    }

    /// CPU and GPU die temperatures.
    static func dieTemperature() -> TemperatureFilter {
        TemperatureFilter(bounds: 10.0...115.0, maximumStep: 25.0)
    }

    /// Battery temperature, which changes slowly.
    static func batteryTemperature() -> TemperatureFilter {
        TemperatureFilter(bounds: 5.0...70.0, maximumStep: 8.0)
    }

    /// Feeds one sample and returns the value to use: the sample, or the last accepted value.
    mutating func accept(_ candidate: Double?) -> Double? {
        guard let candidate, candidate.isFinite, bounds.contains(candidate) else {
            missedSamples += 1
            if missedSamples >= missedSampleLimit {
                reset()
            }
            return accepted
        }
        missedSamples = 0
        guard let current = accepted else {
            return take(candidate)
        }
        if candidate >= current || current - candidate <= maximumStep {
            return take(candidate)
        }

        // A large fall: wait until it is confirmed by consistent samples.
        if let last = pendingFall.last, abs(candidate - last) > maximumStep {
            pendingFall = [candidate]
        } else {
            pendingFall.append(candidate)
        }
        if pendingFall.count >= confirmationSamples {
            return take(candidate)
        }
        return current
    }

    /// Forgets the history, for example after wake from sleep.
    mutating func reset() {
        accepted = nil
        pendingFall.removeAll()
        missedSamples = 0
    }

    private mutating func take(_ value: Double) -> Double {
        accepted = value
        pendingFall.removeAll()
        return value
    }
}
