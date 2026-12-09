import Foundation

/// The privileged operations, shared by `smc-helper` and `fancontrold` so both validate and
/// act the same way (CLAUDE.md invariant 7). Every function talks to the SMC directly and
/// may block for tens of seconds (the Apple Silicon unlock): never call it on the main thread.
enum SMCService {
    /// Fan ids stay below 10, because SMC keys are four characters.
    static func fanCount(_ smc: SMC = .shared) -> Int {
        min(max(Int(smc.getValue("FNum", allowZero: true) ?? 0), 0), 10)
    }

    static let cpuKeys = [
        "TC0P", "TC0D", "TC0F", "TC1C", "TCAD", "TCBD",
        "Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0C", "Tp0g", "Tp0h", "Te0S"
    ]
    static let gpuKeys = ["TG0D", "TG0H", "TG0P", "Tg05", "Tg0j", "Tg0g", "Tg01", "Tg0c"]
    static let batteryKeys = ["TB0T", "TB1T", "TB2T", "Tw0P", "Ts0P", "Th0H"]

    /// Fans and temperatures. A missing or zero `FNum` (fanless Mac) gives no fans but still
    /// reports temperatures (KNOWN_ISSUES P1-5).
    static func status(_ smc: SMC = .shared) -> SystemStatusJSON {
        var fans: [FanJSON] = []
        for i in 0..<fanCount(smc) {
            // 0 RPM (a fan stopped at idle) and a 0 target are real values (P1-6).
            fans.append(FanJSON(
                id: i,
                name: smc.getStringValue("F\(i)ID") ?? "Fan \(i)",
                currentSpeed: Int(smc.getValue("F\(i)Ac", allowZero: true) ?? 0),
                minSpeed: Int(smc.getValue("F\(i)Mn", allowZero: true) ?? 0),
                maxSpeed: Int(smc.getValue("F\(i)Mx", allowZero: true) ?? 0),
                targetSpeed: Int(smc.getValue("F\(i)Tg", allowZero: true) ?? 0),
                mode: Int(smc.getValue(smc.fanModeKey(i)) ?? 0)
            ))
        }

        // Some Apple Silicon keys briefly report tiny non-zero values; ignore implausible ones.
        func valid(_ key: String) -> Double? {
            guard let value = smc.getValue(key), value.isFinite, value >= 10, value <= 115 else { return nil }
            return value
        }
        // CPU: the highest valid reading is conservative for thermal control.
        // GPU and battery: the first valid key.
        return SystemStatusJSON(
            fans: fans,
            cpuTemp: cpuKeys.compactMap(valid).max(),
            gpuTemp: gpuKeys.lazy.compactMap(valid).first,
            batteryTemp: batteryKeys.lazy.compactMap(valid).first
        )
    }

    enum Outcome: Equatable {
        case success(String)
        case failure(String)

        var message: String {
            switch self {
            case .success(let text), .failure(let text): return text
            }
        }
        var succeeded: Bool {
            if case .success = self { return true }
            return false
        }
    }

    /// Sets one fan: mode 0 = automatic, 1 = forced at `rpm`. Every argument is validated
    /// here, because any caller may be hostile (the helper is setuid root; the daemon checks
    /// its client's signature, but validates anyway).
    static func setFan(_ fanId: Int, mode: Int, rpm: Int?, smc: SMC = .shared) -> Outcome {
        let count = fanCount(smc)
        guard (0..<count).contains(fanId) else {
            return .failure("ERROR: Invalid fanId \(fanId); this Mac has \(count) fan(s)")
        }
        switch mode {
        case 0:
            return smc.setFanMode(fanId, mode: .automatic)
                ? .success("SUCCESS: Fan \(fanId) set to Automatic")
                : .failure("ERROR: Failed to set Fan \(fanId) to Automatic")
        case 1:
            guard let rpm else { return .failure("ERROR: Speed in RPM is required for manual mode") }
            guard rpm > 0 else { return .failure("ERROR: Speed must be a positive RPM value") }
            guard smc.setFanMode(fanId, mode: .forced) else {
                return .failure("ERROR: Failed to set Fan \(fanId) mode to Manual")
            }
            // setFanSpeed clamps to the fan's own min/max.
            return smc.setFanSpeed(fanId, speed: rpm)
                ? .success("SUCCESS: Fan \(fanId) set to Manual (\(rpm) RPM)")
                : .failure("ERROR: Failed to set Fan \(fanId) speed to \(rpm) RPM")
        default:
            return .failure("ERROR: Invalid mode. Use 0 for auto, 1 for manual.")
        }
    }

    /// Every fan back to the system controller (and `Ftst`=0 on Apple Silicon).
    static func reset(_ smc: SMC = .shared) -> Outcome {
        smc.resetFanControl()
            ? .success("SUCCESS: Reset fan controls")
            : .failure("ERROR: Failed to reset fan controls")
    }

    /// Whether any fan reports a forced mode (0 and 3 mean automatic).
    static func anyFanForced(_ smc: SMC = .shared) -> Bool {
        (0..<fanCount(smc)).contains { i in
            let mode = Int(smc.getValue(smc.fanModeKey(i)) ?? 0)
            return mode != 0 && mode != 3
        }
    }
}
