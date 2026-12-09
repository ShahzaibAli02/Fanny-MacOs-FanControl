import Foundation

// The status the privileged side reports. Compiled into the app, the helper and the daemon,
// so the three can't drift apart. The JSON form is the helper's stdout protocol
// (CLAUDE.md invariant 6) and the daemon's XPC payload.

struct FanJSON: Codable, Identifiable, Equatable {
    let id: Int
    let name: String
    let currentSpeed: Int
    let minSpeed: Int
    let maxSpeed: Int
    let targetSpeed: Int
    let mode: Int
}

struct SystemStatusJSON: Codable, Equatable {
    let fans: [FanJSON]
    let cpuTemp: Double?
    let gpuTemp: Double?
    let batteryTemp: Double?
}
