import Foundation

/// Who decides the fan speeds right now (CLAUDE.md invariant 5; KNOWN_ISSUES P1-8).
///
/// - `system`: macOS's own thermal controller; the app forces nothing.
/// - `manual`: the user picked a mode or speed; the rules engine is off.
/// - `rules`: the rules engine is on. It forces the fans only while a rule demands cooling and
///   hands them back to macOS in between.
enum ControlOwner: String, Equatable {
    case system
    case manual
    case rules
}
