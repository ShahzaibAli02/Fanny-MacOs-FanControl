import Foundation

/// A fan write for the privileged helper.
enum FanCommand: Equatable {
    /// `smc-helper set <fan> <mode> [rpm]`
    case set(fan: Int, mode: Int, rpm: Int?)
    /// `smc-helper reset`: every fan back to the system controller.
    case reset

    var helperArguments: [String] {
        switch self {
        case let .set(fan, mode, rpm):
            var arguments = ["set", "\(fan)", "\(mode)"]
            if mode == 1, let rpm { arguments.append("\(rpm)") }
            return arguments
        case .reset:
            return ["reset"]
        }
    }
}

/// Orders and coalesces fan writes so that exactly one helper call runs at a time.
///
/// - Only the **latest** pending command per fan is kept. A rule ramp or repeated presets
///   produce one helper call per fan per drain instead of one per step.
/// - A `reset` drops every pending `set`, so a stale `set` can never land after it
///   (CLAUDE.md invariant 4). Commands submitted after the reset run after it.
///
/// The caller owns the actual execution: when `submit` returns true it starts a drain loop
/// that calls `next()` until it returns nil, running each command serially.
/// Foundation-only so it can be unit-tested (see `Package.swift`).
struct FanCommandCoalescer {
    private var resetPending = false
    private var pendingSets: [Int: FanCommand] = [:]
    private var setOrder: [Int] = []
    private(set) var isDraining = false

    var hasPendingCommands: Bool { resetPending || !setOrder.isEmpty }

    /// Queues a command. Returns true when the caller must start draining.
    mutating func submit(_ command: FanCommand) -> Bool {
        switch command {
        case .reset:
            pendingSets.removeAll()
            setOrder.removeAll()
            resetPending = true
        case let .set(fan, _, _):
            if pendingSets[fan] == nil { setOrder.append(fan) }
            pendingSets[fan] = command
        }
        guard !isDraining else { return false }
        isDraining = true
        return true
    }

    /// The next command to run, or nil when the queue is empty (draining then stops).
    mutating func next() -> FanCommand? {
        if resetPending {
            resetPending = false
            return .reset
        }
        if !setOrder.isEmpty {
            let fan = setOrder.removeFirst()
            return pendingSets.removeValue(forKey: fan)
        }
        isDraining = false
        return nil
    }
}
