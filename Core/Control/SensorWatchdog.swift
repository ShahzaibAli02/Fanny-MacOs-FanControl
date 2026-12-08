import Foundation

/// Tracks how long ago the last valid sensor sample arrived (KNOWN_ISSUES P0-5).
///
/// After `staleAfter` seconds the UI says the data is stale. After `releaseAfter` seconds the
/// app must stop forcing the fans and hand them back to macOS (CLAUDE.md invariant 1): without
/// readings the rules can't react to heat, and a manual speed could be wrong for the load.
///
/// Foundation-only so it can be unit-tested.
struct SensorWatchdog {
    let staleAfter: TimeInterval
    let releaseAfter: TimeInterval

    /// The last valid sample, or the moment the watch (re)started if none has arrived since.
    private(set) var reference: Date
    private(set) var hasValidSample = false

    init(now: Date, staleAfter: TimeInterval = 5, releaseAfter: TimeInterval = 10) {
        self.reference = now
        self.staleAfter = staleAfter
        self.releaseAfter = max(releaseAfter, staleAfter)
    }

    mutating func recordValidSample(at now: Date) {
        reference = now
        hasValidSample = true
    }

    /// Starts a fresh grace period, for example after wake from sleep.
    mutating func restart(at now: Date) {
        reference = now
        hasValidSample = false
    }

    func age(at now: Date) -> TimeInterval {
        max(now.timeIntervalSince(reference), 0)
    }

    func isStale(at now: Date) -> Bool {
        age(at: now) >= staleAfter
    }

    func requiresRelease(at now: Date) -> Bool {
        age(at: now) >= releaseAfter
    }
}
