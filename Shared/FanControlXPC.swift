import Foundation

/// Names shared by the app and `fancontrold`.
enum FanControlDaemon {
    /// launchd label and Mach service name.
    static let label = "com.pair.FanControl.daemon"
    /// File name in `Contents/Library/LaunchDaemons/`, for `SMAppService.daemon(plistName:)`.
    static let plistName = "com.pair.FanControl.daemon.plist"
    /// While a fan is forced, the app must renew its lease at least this often…
    static let leaseRenewalInterval: TimeInterval = 2
    /// …and the daemon grants at most this long before handing the fans back to macOS.
    static let maximumLease: TimeInterval = 5
}

/// The daemon's XPC interface. Every reply is called exactly once.
@objc protocol FanControlDaemonProtocol {
    /// The `SystemStatusJSON` encoded as JSON, or nil when the SMC can't be read.
    func status(reply: @escaping (Data?) -> Void)
    /// mode 0 = automatic, 1 = forced at `rpm` (pass 0 for automatic). Also renews the lease.
    func setFan(_ fanId: Int, mode: Int, rpm: Int, reply: @escaping (Bool, String) -> Void)
    /// Every fan back to macOS; ends the lease.
    func resetAll(reply: @escaping (Bool, String) -> Void)
    /// Keeps forced fans forced for `seconds` more (capped at `FanControlDaemon.maximumLease`).
    /// Replies false when no lease was active: the daemon has already handed the fans back
    /// (the lease ran out), so the app must re-send what it wants forced.
    func renewLease(seconds: Double, reply: @escaping (Bool) -> Void)
}
