import SwiftUI
import AppKit
import ServiceManagement

// MARK: - View Model
class FanViewModel: ObservableObject {
    @Published var fans: [FanJSON] = []
    @Published var cpuTemp: Double? = nil
    @Published var gpuTemp: Double? = nil
    @Published var batteryTemp: Double? = nil
    @Published var tempHistory: [TempRecord] = []
    
    private var lastHistoryRecordTime: Date? = nil
    private let historyRetentionInterval: TimeInterval = 24 * 60 * 60
    private let historyStore = HistoryStore(
        fileURL: HistoryStore.defaultFileURL(bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.pair.FanControl")
    )
    /// Rule edits are saved 0.5 s after the last change, not on every slider tick (UI-15).
    private var pendingRulesSave: DispatchWorkItem? = nil
    
    @Published var isAuthorized: Bool = false
    @Published var linkedFans: Bool = false
    @Published var errorMessage: String? = nil
    @Published var isPollingActive: Bool = false
    @Published var isAutoStart: Bool = SMAppService.mainApp.status == .enabled
    /// Why the last login-item change failed, if it did (P1-14).
    @Published var autoStartError: String? = nil

    /// Who decides the fan speeds now (CLAUDE.md invariant 5). Shown in the window and menu.
    @Published private(set) var controlOwner: ControlOwner = .system {
        didSet { updateActivityAssertion() }
    }
    /// The last failed fan write, shown as a banner until a write succeeds (P1-1).
    @Published private(set) var fanCommandError: String? = nil
    /// A one-off explanation of an automatic change of control, such as rules paused by a
    /// manual action or fans released after sensor loss.
    @Published var controlNotice: String? = nil
    /// True while fan writes are queued or running, so the UI can show progress (UI-2).
    @Published private(set) var isApplyingFanCommand = false
    /// True when no valid temperature has arrived for a few seconds (P0-5).
    @Published private(set) var isSensorDataStale = false
    @Published var runInAccessoryMode: Bool = UserDefaults.standard.bool(forKey: "runInAccessoryMode") {
        didSet {
            UserDefaults.standard.set(runInAccessoryMode, forKey: "runInAccessoryMode")
            applyActivationPolicy()
        }
    }

    // Menu bar label contents. Fan speed defaults on to match the original label.
    @Published var menuBarShowsFanSpeed: Bool = UserDefaults.standard.object(forKey: "menuBarShowsFanSpeed") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(menuBarShowsFanSpeed, forKey: "menuBarShowsFanSpeed")
        }
    }
    @Published var menuBarShowsCPUTemp: Bool = UserDefaults.standard.bool(forKey: "menuBarShowsCPUTemp") {
        didSet {
            UserDefaults.standard.set(menuBarShowsCPUTemp, forKey: "menuBarShowsCPUTemp")
        }
    }
    @Published var menuBarShowsGPUTemp: Bool = UserDefaults.standard.bool(forKey: "menuBarShowsGPUTemp") {
        didSet {
            UserDefaults.standard.set(menuBarShowsGPUTemp, forKey: "menuBarShowsGPUTemp")
        }
    }
    @Published var menuBarShowsBatteryTemp: Bool = UserDefaults.standard.bool(forKey: "menuBarShowsBatteryTemp") {
        didSet {
            UserDefaults.standard.set(menuBarShowsBatteryTemp, forKey: "menuBarShowsBatteryTemp")
        }
    }

    /// Text shown next to the menu bar icon, or nil to show the icon alone.
    var menuBarTitle: String? {
        var parts: [String] = []

        if menuBarShowsFanSpeed, let firstFan = fans.first {
            parts.append(L10n.format("%d RPM", firstFan.currentSpeed))
        }

        func appendTemperature(_ label: String, _ value: Double?) {
            if let value {
                parts.append(L10n.format("%@ %.0f°", L10n.text(label), value))
            } else {
                parts.append(L10n.format("%@ --°", L10n.text(label)))
            }
        }

        if menuBarShowsCPUTemp { appendTemperature("CPU", cpuTemp) }
        if menuBarShowsGPUTemp { appendTemperature("GPU", gpuTemp) }
        if menuBarShowsBatteryTemp { appendTemperature("BAT", batteryTemp) }

        if parts.isEmpty {
            // Fan speed selected but no fan data yet: keep the original placeholder.
            return menuBarShowsFanSpeed ? L10n.text("Fan Control") : nil
        }
        return parts.joined(separator: "  ")
    }

    func applyActivationPolicy() {
        let policy: NSApplication.ActivationPolicy = runInAccessoryMode ? .accessory : .regular
        NSApplication.shared.setActivationPolicy(policy)
    }
    
    @Published var rules: [TriggerRule] = [] {
        didSet {
            scheduleRulesSave()
        }
    }
    @Published var isRulesEngineEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(isRulesEngineEnabled, forKey: "isRulesEngineEnabled")
            guard isRulesEngineEnabled != oldValue else { return }
            if isRulesEngineEnabled {
                // Rules take over from a manual setting: release the manual speeds first, so
                // fans don't stay forced while no rule demands cooling.
                if controlOwner == .manual {
                    manualTargets.removeAll()
                    releaseFans()
                }
                controlOwner = .rules
                controlNotice = nil
            } else {
                // A manual action pauses the rules and sends its own speeds right after, so
                // it skips the reset (which would otherwise drop those speeds' queue slot).
                if wasRuleApplied && !isHandingRulesToManual {
                    releaseFans()
                }
                ruleController.reset()
                if !isHandingRulesToManual {
                    controlOwner = .system
                }
            }
        }
    }
    @Published var maximumCommandRiseRatePercentPerSecond: Double = 6.0 {
        didSet {
            UserDefaults.standard.set(
                maximumCommandRiseRatePercentPerSecond,
                forKey: "maximumCommandRiseRatePercentPerSecond"
            )
        }
    }
    @Published var maximumCommandFallRatePercentPerSecond: Double = 3.0 {
        didSet {
            UserDefaults.standard.set(
                maximumCommandFallRatePercentPerSecond,
                forKey: "maximumCommandFallRatePercentPerSecond"
            )
        }
    }
    @Published var coolingTemperatureHysteresis: Double = 5.0 {
        didSet {
            UserDefaults.standard.set(coolingTemperatureHysteresis, forKey: "coolingTemperatureHysteresis")
        }
    }
    @Published var minimumCommandChangePercent: Double = 4.0 {
        didSet {
            UserDefaults.standard.set(minimumCommandChangePercent, forKey: "minimumCommandChangePercent")
        }
    }
    @Published var coolingConfirmationSeconds: Double = 8.0 {
        didSet {
            UserDefaults.standard.set(coolingConfirmationSeconds, forKey: "coolingConfirmationSeconds")
        }
    }
    /// The rules → command pipeline (hysteresis, latch, deadband, slew limit, release).
    private var ruleController = RuleController()
    private var wasRuleApplied: Bool { ruleController.isApplied }
    /// Fan writes run one at a time; only the latest pending command per fan is kept, and a
    /// reset drops pending sets (CLAUDE.md invariant 4). Accessed on the main thread only.
    private var fanCommands = FanCommandCoalescer()
    private let fanCommandQueue = DispatchQueue(label: "com.pair.FanControl.fan-commands", qos: .userInitiated)

    /// Sample validation per sensor; accepts a real level change instead of freezing (P0-2).
    private var cpuFilter = TemperatureFilter.dieTemperature()
    private var gpuFilter = TemperatureFilter.dieTemperature()
    private var batteryFilter = TemperatureFilter.batteryTemperature()
    /// Time since the last valid sample; forced fans are released after 10 s without one (P0-5).
    private var sensorWatchdog = SensorWatchdog(now: Date())
    private var didReleaseForSensorLoss = false

    /// RPM the user chose per fan while the owner is `.manual`; re-applied after wake.
    private var manualTargets: [Int: Int] = [:]
    /// Set while a manual action turns the rules engine off (see `isRulesEngineEnabled`).
    private var isHandingRulesToManual = false
    /// Consecutive failed fan writes; the rules engine is turned off after three.
    private var consecutiveWriteFailures = 0
    private var lastFailedCommandWasReset = false
    private let maximumConsecutiveWriteFailures = 3

    /// Between `willSleep` and the first valid sample after wake, nothing is written.
    private var isSuspendedForSleep = false
    /// On the first valid sample after launch or wake, release fans left forced by a crash,
    /// a failed reset, or a reset that didn't finish before sleep.
    private var needsForcedFanReconciliation = true
    private var needsManualRestoreAfterWake = false
    private var workspaceObservers: [NSObjectProtocol] = []

    private var isTerminating = false
    private var terminationCompletion: (() -> Void)? = nil

    /// Keeps App Nap from slowing the control loop while the app forces the fans (P0-3).
    private var controlActivity: NSObjectProtocol? = nil

    private var timer: Timer? = nil
    private var isAppActive = true
    private var isStatusUpdateInProgress = false
    
    private static let syncedFolderAuthorizationMessage =
        "Move Fan Control to Applications before authorizing. The helper tool can’t be configured in a folder synced by iCloud Drive or another cloud service."

    /// The privileged side in use: the daemon once approved, else the setuid helper once
    /// authorized, else nil (read-only: nothing can be forced).
    private(set) var backend: FanBackend? = nil
    private let daemonBackend = DaemonBackend()
    /// Registration state of the Phase 3 daemon, shown by the authorization card.
    @Published private(set) var daemonStatus: SMAppService.Status = .notRegistered
    private var authorizationCheckCountdown = 0
    /// Set while a lease renewal is in flight, so a slow daemon doesn't stack calls.
    private var isRenewingLease = false

    init() {
        checkAuthorization()
        loadRules()
        loadResponseSettings()
        loadHistory()
        observeSleepAndWake()
        startPolling()
    }

    deinit {
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }
    
    /// Picks the backend: the daemon when it is enabled, otherwise the setuid helper when it
    /// is authorized. Cheap; runs at launch and every few seconds while not authorized.
    func checkAuthorization() {
        let status = DaemonBackend.service.status
        if status != daemonStatus { daemonStatus = status }
        let helperPath = SetuidHelperBackend.bundledPath
        let newBackend: FanBackend?
        if status == .enabled {
            newBackend = daemonBackend
        } else if let current = backend as? SetuidHelperBackend, current.path == helperPath,
                  SetuidHelperBackend.isAuthorized(path: helperPath) {
            newBackend = current
        } else if SetuidHelperBackend.isAuthorized(path: helperPath) {
            newBackend = SetuidHelperBackend(path: helperPath)
        } else {
            newBackend = nil
        }
        // Switching backends while fans are forced would orphan them on the old one, so only
        // switch while nothing is in flight; the next check picks it up.
        // Moving from the helper to the daemon happens only while macOS owns the fans: the
        // daemon resets the fans when it starts, which would cut a manual or rules setting.
        let leavingHelperWhileForcing = backend is SetuidHelperBackend && newBackend != nil
            && controlOwner != .system
        if newBackend !== backend, !fanCommands.isDraining, !leavingHelperWhileForcing {
            backend = newBackend
            let authorized = newBackend != nil
            if authorized != isAuthorized { isAuthorized = authorized }
        }
    }

    /// Sets up privileged access: registers the daemon (macOS asks the user to approve it in
    /// System Settings ▸ Login Items), and falls back to the setuid helper when the daemon
    /// can't be registered (for example an ad hoc build).
    func authorize() {
        do {
            try DaemonBackend.service.register()
        } catch {
            FileHandle.standardError.write(Data("Fan Control: daemon registration failed: \(error)\n".utf8))
        }
        checkAuthorization()
        switch daemonStatus {
        case .enabled:
            errorMessage = nil
            updateStatus()
        case .requiresApproval:
            errorMessage = L10n.text("Allow Fan Control in System Settings › General › Login Items.")
            SMAppService.openSystemSettingsLoginItems()
        default:
            authorizeSetuidHelper()
        }
    }

    /// Legacy authorization: makes `smc-helper` setuid root through an administrator prompt.
    private func authorizeSetuidHelper() {
        let path = SetuidHelperBackend.bundledPath
        guard FileManager.default.fileExists(atPath: path) else {
            self.errorMessage = L10n.text("Helper tool ‘smc-helper’ not found. Please verify project compilation.")
            return
        }

        // Folders synced by iCloud Drive (such as Desktop and Documents) refuse ownership
        // changes even for root, so `chown root:wheel` would fail after the password prompt.
        // Say so before asking for the password.
        let helperURL = URL(fileURLWithPath: path)
        if (try? helperURL.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true {
            self.errorMessage = L10n.text(Self.syncedFolderAuthorizationMessage)
            return
        }

        // The path is embedded as an escaped AppleScript string and quoted for the
        // shell with `quoted form of`, so quotes or `$(...)` in the bundle path
        // cannot inject commands into this root shell. Only the setuid bit is
        // needed; setgid (`+s`) would also grant the wheel group.
        let appleScriptPath = path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScriptSource = """
        set helperPath to "\(appleScriptPath)"
        do shell script "chown root:wheel " & quoted form of helperPath & " && chmod u+s " & quoted form of helperPath with administrator privileges
        """
        
        guard let appleScript = NSAppleScript(source: appleScriptSource) else {
            self.errorMessage = L10n.text("Failed to compile authorization script.")
            return
        }
        
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary? = nil
            appleScript.executeAndReturnError(&error)
            
            DispatchQueue.main.async {
                if let err = error {
                    let desc = err[NSAppleScript.errorMessage] as? String ?? L10n.text("Authorization rejected or failed.")
                    if desc.contains("Read-only file system") {
                        self.errorMessage = L10n.text("Move Fan Control to Applications before authorizing. The helper tool can’t be configured on a read-only disk image.")
                    } else if desc.contains("chown") && desc.contains("Operation not permitted") {
                        // Other sync services (File Provider extensions) refuse it the same way.
                        self.errorMessage = L10n.text(Self.syncedFolderAuthorizationMessage)
                    } else {
                        self.errorMessage = desc
                    }
                    self.checkAuthorization()
                } else {
                    self.errorMessage = nil
                    self.checkAuthorization()
                    self.updateStatus()
                }
            }
        }
    }
    
    func startPolling() {
        timer?.invalidate()
        guard !isTerminating else { return }
        let interval = pollingInterval
        // Added in `.common` mode so the poll keeps running while a menu is open or a slider
        // is dragged (event-tracking mode); `scheduledTimer` only runs in default mode (P0-3).
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.pollTick()
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        pollTick()
    }

    func setAppActive(_ isActive: Bool) {
        isAppActive = isActive
    }

    private var pollingInterval: TimeInterval {
        // Thermal protection is independent of the window's visibility. The SMC is
        // sampled at the same one-second cadence whether the app is frontmost,
        // covered, or hidden, so automatic rules always have the same response time.
        1.0
    }

    /// One control-loop step. The watchdog runs even when the previous `get` hasn't
    /// returned, so a hung or failing helper still leads to releasing the fans.
    private func pollTick() {
        checkSensorWatchdog()
        if !isAuthorized || backend is SetuidHelperBackend {
            // Pick up an approval made in System Settings without a relaunch (also while the
            // setuid fallback is in use, so an approved daemon takes over).
            authorizationCheckCountdown -= 1
            if authorizationCheckCountdown <= 0 {
                authorizationCheckCountdown = 3
                checkAuthorization()
            }
        }
        renewLeaseIfNeeded()
        updateStatus()
    }

    /// The backend for reading status. Reads need no privileges, so before authorization the
    /// unprivileged helper still shows temperatures and fan speeds.
    private var statusBackend: FanBackend? {
        if let backend { return backend }
        let path = SetuidHelperBackend.bundledPath
        return FileManager.default.fileExists(atPath: path) ? SetuidHelperBackend(path: path) : nil
    }

    func updateStatus() {
        guard !isTerminating, let statusBackend, !isStatusUpdateInProgress else { return }
        isStatusUpdateInProgress = true

        DispatchQueue.global(qos: .userInitiated).async {
            // Each backend applies its own time limit, so a hung helper or daemon can't stop
            // polling (P0-5).
            let decoded = statusBackend.fetchStatus()
            DispatchQueue.main.async {
                self.isStatusUpdateInProgress = false
                guard let decoded, !self.isTerminating else { return }
                self.apply(decoded)
            }
        }
    }

    /// While the app forces fans through the daemon, renew its lease every poll. If the lease
    /// had already run out (the app was stalled for seconds), the daemon has handed the fans
    /// back, so the current setting is sent again.
    private func renewLeaseIfNeeded() {
        guard let backend, backend is DaemonBackend, !isRenewingLease, !isTerminating,
              !isSuspendedForSleep, controlOwner == .manual || wasRuleApplied else { return }
        isRenewingLease = true
        DispatchQueue.global(qos: .userInitiated).async {
            let active = backend.renewLease()
            DispatchQueue.main.async {
                self.isRenewingLease = false
                guard !active, !self.fanCommands.isDraining, !self.isTerminating else { return }
                self.resendAfterLeaseExpiry()
            }
        }
    }

    private func resendAfterLeaseExpiry() {
        switch controlOwner {
        case .manual:
            for (fanID, rpm) in manualTargets.sorted(by: { $0.key < $1.key }) {
                setFanMode(fanId: fanID, mode: 1, speed: rpm)
            }
        case .rules:
            // The next evaluation sends its command again.
            ruleController.forgetAppliedCommand()
        case .system:
            break
        }
    }

    /// Applies one status sample. Main thread.
    private func apply(_ status: SystemStatusJSON) {
        fans = status.fans
        cpuTemp = cpuFilter.accept(status.cpuTemp)
        gpuTemp = gpuFilter.accept(status.gpuTemp)
        batteryTemp = batteryFilter.accept(status.batteryTemp)
        isPollingActive = true

        // A sample counts as valid when at least one sensor reads within its bounds. On a Mac
        // with no fans there is nothing to protect, so the watchdog has no effect there.
        func isValid(_ value: Double?, _ bounds: ClosedRange<Double>) -> Bool {
            guard let value else { return false }
            return value.isFinite && bounds.contains(value)
        }
        let hasValidSample = isValid(status.cpuTemp, cpuFilter.bounds)
            || isValid(status.gpuTemp, gpuFilter.bounds)
            || isValid(status.batteryTemp, batteryFilter.bounds)
        if hasValidSample {
            sensorWatchdog.recordValidSample(at: Date())
            didReleaseForSensorLoss = false
            if isSensorDataStale { isSensorDataStale = false }
        }

        if isSuspendedForSleep {
            recordHistoryIfNeeded()
            return
        }
        if hasValidSample && needsManualRestoreAfterWake {
            needsManualRestoreAfterWake = false
            if controlOwner == .manual {
                for (fanID, rpm) in manualTargets.sorted(by: { $0.key < $1.key }) {
                    setFanMode(fanId: fanID, mode: 1, speed: rpm)
                }
            }
        }

        evaluateRules()
        reconcileForcedFansIfNeeded()
        recordHistoryIfNeeded()
    }

    /// The owner as shown. Without the authorized helper the app can't force anything, so
    /// macOS is in control whatever the rules engine's switch says.
    var displayedOwner: ControlOwner {
        isAuthorized ? controlOwner : .system
    }

    /// True when some fan may be under the app's control, so a release is worth sending.
    var fansMayBeForced: Bool {
        controlOwner == .manual
            || wasRuleApplied
            || isApplyingFanCommand
            || fans.contains { !FanMath.isAutomaticMode($0.mode) }
    }

    /// After launch or wake, fans reported as forced while the app isn't forcing them were
    /// left behind by a crash, a kill, or a reset that didn't finish. Hand them back once.
    private func reconcileForcedFansIfNeeded() {
        guard needsForcedFanReconciliation, !fans.isEmpty else { return }
        needsForcedFanReconciliation = false
        guard isAuthorized,
              controlOwner != .manual,
              !wasRuleApplied,
              !fanCommands.isDraining,
              fans.contains(where: { !FanMath.isAutomaticMode($0.mode) }) else { return }
        releaseFans()
    }

    private func checkSensorWatchdog() {
        guard !isSuspendedForSleep, !isTerminating else { return }
        let now = Date()
        let stale = sensorWatchdog.isStale(at: now)
        if stale != isSensorDataStale { isSensorDataStale = stale }

        guard sensorWatchdog.requiresRelease(at: now),
              !didReleaseForSensorLoss,
              controlOwner != .system,
              fansMayBeForced else { return }
        didReleaseForSensorLoss = true

        // Without readings the rules can't react to heat and a manual speed may no longer fit
        // the load, so macOS takes over (CLAUDE.md invariant 1). The rules engine stays on and
        // resumes when readings return; a manual setting ends.
        if controlOwner == .manual {
            manualTargets.removeAll()
            controlOwner = .system
        }
        ruleController.reset()
        releaseFans()
        controlNotice = L10n.text("Sensor data lost. Fans were returned to macOS.")
    }

    // MARK: - Sleep and wake (P0-6)

    private func observeSleepAndWake() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.systemWillSleep()
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.systemDidWake()
        })
    }

    private func systemWillSleep() {
        isSuspendedForSleep = true
        // Hand the fans to macOS for the sleep. The reset is queued behind at most one
        // running write. Whether it always lands before the system sleeps is a
        // hypothesis that needs hardware verification; the wake reconciliation below
        // releases fans that are still forced.
        if fansMayBeForced {
            releaseFans()
        }
        ruleController.reset()
    }

    private func systemDidWake() {
        isSuspendedForSleep = false
        cpuFilter.reset()
        gpuFilter.reset()
        batteryFilter.reset()
        sensorWatchdog.restart(at: Date())
        didReleaseForSensorLoss = false
        needsForcedFanReconciliation = true
        needsManualRestoreAfterWake = controlOwner == .manual
        updateStatus()
    }

    // MARK: - Termination (P0-1)

    /// Hands the fans back to macOS before the app quits.
    ///
    /// Returns false when nothing needs releasing, so the app can quit at once. Otherwise it
    /// queues a reset and calls `completion` on the main thread once the write queue is empty.
    /// The caller must also apply its own time limit.
    func prepareForTermination(completion: @escaping () -> Void) -> Bool {
        isTerminating = true
        flushPendingSaves()
        timer?.invalidate()
        timer = nil
        guard isAuthorized, fansMayBeForced else { return false }
        terminationCompletion = completion
        guard submitFanCommand(.reset) else {
            terminationCompletion = nil
            return false
        }
        return true
    }

    // MARK: - Fan writes

    func setFanMode(fanId: Int, mode: Int, speed: Int? = nil) {
        submitFanCommand(.set(fan: fanId, mode: mode, rpm: speed))
    }

    /// Queues a fan write. Call on the main thread. Returns false when the write was refused.
    @discardableResult
    private func submitFanCommand(_ command: FanCommand) -> Bool {
        if isTerminating, command != .reset { return false }
        guard isAuthorized, backend != nil else {
            fanCommandError = L10n.text("Authorize the helper before changing the fans.")
            return false
        }
        if fanCommands.submit(command) {
            isApplyingFanCommand = true
            runNextFanCommand()
        }
        return true
    }

    /// Runs queued fan writes one at a time on a serial queue.
    ///
    /// It deliberately does **not** refresh status when the queue empties: a refresh runs
    /// `evaluateRules`, which during a ramp computes a fresh sub-percent step and queues
    /// another write, so writes fed back into themselves as fast as the helper could run
    /// (387 per minute were measured). The one-second poll shows the result instead, so a
    /// rule ramp writes each fan at most once per poll.
    private func runNextFanCommand() {
        guard let command = fanCommands.next() else {
            fanCommandQueueDidEmpty()
            return
        }
        guard let backend else {
            fanCommandDidFinish(command, failure: L10n.text("Authorize the helper before changing the fans."), status: "")
            runNextFanCommand()
            return
        }
        fanCommandQueue.async {
            // Each backend has a time limit, so a hung call can't hold up the commands queued
            // behind it, above all a reset (P0-5).
            let result = backend.perform(command)
            DispatchQueue.main.async {
                self.fanCommandDidFinish(command, failure: result.failure, status: result.status)
                self.runNextFanCommand()
            }
        }
    }

    private func fanCommandQueueDidEmpty() {
        isApplyingFanCommand = false
        if let completion = terminationCompletion {
            terminationCompletion = nil
            completion()
        }
    }

    /// Surfaces a write result (CLAUDE.md invariant 5) and keeps a failed write from
    /// leaving fans in an unknown forced state.
    private func fanCommandDidFinish(_ command: FanCommand, failure: String?, status: String) {
        guard let failure else {
            // A successful reset says nothing about why a `set` failed, so only a successful
            // `set` clears a `set` failure (and the failure count).
            if command != .reset {
                consecutiveWriteFailures = 0
                fanCommandError = nil
            } else if lastFailedCommandWasReset {
                fanCommandError = nil
            }
            return
        }
        lastFailedCommandWasReset = command == .reset
        if command != .reset { consecutiveWriteFailures += 1 }
        let detail = status.isEmpty ? failure : "\(failure): \(status)"
        fanCommandError = L10n.format("Couldn’t change the fans (%@).", detail)

        guard command != .reset, !isTerminating else { return }
        // A failed `set` may have left the fan half-configured, so hand every fan back.
        if controlOwner == .manual {
            manualTargets.removeAll()
            controlOwner = .system
        }
        if isRulesEngineEnabled && consecutiveWriteFailures >= maximumConsecutiveWriteFailures {
            isRulesEngineEnabled = false  // sets the owner to macOS
            releaseFans()
            controlNotice = L10n.text("Rules were turned off after repeated fan write failures. Fans were returned to macOS.")
            return
        }
        // Let the rules engine retry from scratch on the next poll.
        ruleController.forgetAppliedCommand()
        releaseFans()
    }

    func dismissFanCommandError() {
        fanCommandError = nil
    }

    // MARK: - Manual control

    /// Manual actions need the authorized helper; say so instead of failing silently (UI-1).
    private func canWriteFans() -> Bool {
        guard isAuthorized else {
            fanCommandError = L10n.text("Authorize the helper before changing the fans.")
            return false
        }
        return true
    }

    /// Any manual action takes control from the rules engine (and from macOS).
    private func takeManualControl() {
        if isRulesEngineEnabled {
            isHandingRulesToManual = true
            isRulesEngineEnabled = false
            isHandingRulesToManual = false
            controlNotice = L10n.text("Rules paused while you control the fans manually.")
        }
        controlOwner = .manual
    }

    /// The RPM a fan starts at when it switches to Manual: its current target, or its actual
    /// speed when the target isn't meaningful (0 in Auto on Apple Silicon), within its range
    /// (P1-2, UI-3).
    static func manualStartSpeed(for fan: FanJSON) -> Int {
        FanMath.manualStartRPM(
            target: fan.targetSpeed,
            current: fan.currentSpeed,
            minimum: fan.minSpeed,
            maximum: fan.maxSpeed
        )
    }

    private func setManual(fan: FanJSON, rpm: Int) {
        manualTargets[fan.id] = rpm
        setFanMode(fanId: fan.id, mode: 1, speed: rpm)
    }

    private func setAutomatic(fan: FanJSON) {
        manualTargets.removeValue(forKey: fan.id)
        setFanMode(fanId: fan.id, mode: 0)
    }

    func changeFanMode(fanId: Int, mode: Int) {
        let targets = linkedFans ? fans : fans.filter { $0.id == fanId }
        guard !targets.isEmpty, canWriteFans() else { return }

        if FanMath.isAutomaticMode(mode) {
            for fan in targets { manualTargets.removeValue(forKey: fan.id) }
            if manualTargets.isEmpty {
                // The last manual fan went back to Auto: a full reset also ends the Apple
                // Silicon fan-test unlock (P1-4) and returns control to macOS.
                resetAll()
            } else {
                takeManualControl()
                for fan in targets { setAutomatic(fan: fan) }
            }
            return
        }

        takeManualControl()
        for fan in targets {
            setManual(fan: fan, rpm: Self.manualStartSpeed(for: fan))
        }
    }

    func changeFanSpeed(fanId: Int, speed: Int) {
        guard canWriteFans() else { return }
        takeManualControl()
        if linkedFans, let source = fans.first(where: { $0.id == fanId }) {
            for fan in fans {
                // Linked fans follow the same percentage of their own range, so a fan with a
                // wider range isn't capped at the other fan's maximum (P1-3).
                let linkedSpeed = fan.id == fanId
                    ? speed
                    : FanMath.rpm(
                        matching: speed,
                        sourceMinimum: source.minSpeed,
                        sourceMaximum: source.maxSpeed,
                        targetMinimum: fan.minSpeed,
                        targetMaximum: fan.maxSpeed
                    )
                setManual(fan: fan, rpm: linkedSpeed)
            }
        } else if let fan = fans.first(where: { $0.id == fanId }) {
            setManual(fan: fan, rpm: speed)
        }
    }

    /// The user's Reset: every fan back to macOS, and the rules engine off
    /// (CLAUDE.md invariant 1).
    func resetAll() {
        manualTargets.removeAll()
        if isRulesEngineEnabled {
            isRulesEngineEnabled = false
        }
        controlOwner = .system
        releaseFans()
    }

    /// Queues a reset without changing the owner.
    private func releaseFans() {
        guard isAuthorized else { return }
        submitFanCommand(.reset)
    }

    /// Manual preset: every fan at the same percentage of its own range (0…1).
    func setAllToPercentage(_ pct: Double) {
        guard !fans.isEmpty, canWriteFans() else { return }
        takeManualControl()
        for fan in fans {
            setManual(fan: fan, rpm: FanMath.rpm(forPercent: pct * 100, minimum: fan.minSpeed, maximum: fan.maxSpeed))
        }
    }

    /// Rules engine output: same mapping as the presets, without taking manual control.
    private func applyRulePercentage(_ pct: Double) {
        for fan in fans {
            let targetSpeed = FanMath.rpm(forPercent: pct * 100, minimum: fan.minSpeed, maximum: fan.maxSpeed)
            setFanMode(fanId: fan.id, mode: 1, speed: targetSpeed)
        }
    }

    private func scheduleRulesSave() {
        pendingRulesSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingRulesSave = nil
            self?.saveRules()
        }
        pendingRulesSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveRules() {
        if let encoded = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(encoded, forKey: "triggerRules")
        }
    }
    
    func loadRules() {
        isRulesEngineEnabled = UserDefaults.standard.bool(forKey: "isRulesEngineEnabled")
        let savedRules = UserDefaults.standard.data(forKey: "triggerRules")
        if let savedRules, let decoded = try? JSONDecoder().decode([TriggerRule].self, from: savedRules) {
            self.rules = decoded
        } else {
            // Setting the defaults below saves over `triggerRules`. Keep data this version
            // can't read, so a format problem never silently deletes the user's rules.
            if let savedRules {
                UserDefaults.standard.set(savedRules, forKey: "triggerRulesUnreadableBackup")
                FileHandle.standardError.write(Data("Fan Control: saved rules unreadable; kept in triggerRulesUnreadableBackup\n".utf8))
            }
            self.rules = [
                TriggerRule(isEnabled: false, sensor: .cpu, thresholdTemp: 75.0, targetSpeedPercent: 80.0),
                TriggerRule(isEnabled: false, sensor: .battery, thresholdTemp: 40.0, targetSpeedPercent: 60.0)
            ]
        }
    }

    private func loadResponseSettings() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "maximumCommandRiseRatePercentPerSecond") != nil {
            maximumCommandRiseRatePercentPerSecond = defaults.double(
                forKey: "maximumCommandRiseRatePercentPerSecond"
            )
        }
        if defaults.object(forKey: "maximumCommandFallRatePercentPerSecond") != nil {
            maximumCommandFallRatePercentPerSecond = defaults.double(
                forKey: "maximumCommandFallRatePercentPerSecond"
            )
        }
        if defaults.object(forKey: "coolingTemperatureHysteresis") != nil {
            coolingTemperatureHysteresis = defaults.double(forKey: "coolingTemperatureHysteresis")
        }
        if defaults.object(forKey: "minimumCommandChangePercent") != nil {
            minimumCommandChangePercent = defaults.double(forKey: "minimumCommandChangePercent")
        }
        if defaults.object(forKey: "coolingConfirmationSeconds") != nil {
            coolingConfirmationSeconds = defaults.double(forKey: "coolingConfirmationSeconds")
        }
    }

    private var responseSettings: ResponseSettings {
        ResponseSettings(
            maximumRiseRatePercentPerSecond: maximumCommandRiseRatePercentPerSecond,
            maximumFallRatePercentPerSecond: maximumCommandFallRatePercentPerSecond,
            coolingTemperatureHysteresis: coolingTemperatureHysteresis,
            minimumCommandChangePercent: minimumCommandChangePercent,
            coolingConfirmationSeconds: coolingConfirmationSeconds
        )
    }

    /// Runs the rules pipeline once (every poll) and sends its command. The logic lives in
    /// `RuleController` (Core/Control), where it is unit-tested.
    func evaluateRules() {
        guard isRulesEngineEnabled, isAuthorized, !isSuspendedForSleep, !isTerminating, !fans.isEmpty else { return }
        var temperatures: [TriggerRule.SensorType: Double] = [:]
        for sensor in TriggerRule.SensorType.allCases {
            temperatures[sensor] = getTempFor(sensor: sensor)
        }
        switch ruleController.evaluate(rules: rules, temperatures: temperatures, settings: responseSettings, now: Date()) {
        case .none:
            break
        case .apply(let percent):
            applyRulePercentage(percent / 100)
        case .release:
            releaseFans()
        }
    }

    func getTempFor(sensor: TriggerRule.SensorType) -> Double? {
        switch sensor {
        case .cpu: return cpuTemp
        case .gpu: return gpuTemp
        case .battery: return batteryTemp
        }
    }
    
    func toggleAutoStart(_ newValue: Bool) {
        let isEnabled = SMAppService.mainApp.status == .enabled
        guard newValue != isEnabled else {
            autoStartError = nil
            return
        }
        do {
            if newValue {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            autoStartError = nil
        } catch {
            autoStartError = L10n.format("Couldn’t change Open at Login: %@", error.localizedDescription)
        }
        if SMAppService.mainApp.status == .requiresApproval {
            autoStartError = L10n.text("Allow Fan Control in System Settings › General › Login Items.")
        }
        isAutoStart = SMAppService.mainApp.status == .enabled
    }

    // MARK: - App Nap (P0-3)

    private func updateActivityAssertion() {
        if controlOwner == .system {
            if let activity = controlActivity {
                ProcessInfo.processInfo.endActivity(activity)
                controlActivity = nil
            }
        } else if controlActivity == nil {
            controlActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "Fan Control is controlling the fans"
            )
        }
    }
    
    // MARK: - Temperature History Management
    /// Drops stored samples the live filter would have rejected (out of bounds, or an
    /// unconfirmed large fall), using the same `TemperatureFilter` so history can't latch.
    private func recordHistoryIfNeeded() {
        let now = Date()
        
        // Ensure we have at least one valid reading
        guard cpuTemp != nil || gpuTemp != nil || batteryTemp != nil else { return }
        
        if let lastTime = lastHistoryRecordTime {
            // Only record every 30 seconds to avoid bloating
            guard now.timeIntervalSince(lastTime) >= 30.0 else { return }
        }
        
        let record = TempRecord(
            timestamp: now,
            cpu: cpuTemp,
            gpu: gpuTemp,
            battery: batteryTemp,
            fanTargetPercent: highestFanTargetPercent()
        )
        tempHistory.append(record)
        lastHistoryRecordTime = now
        
        pruneHistory()
        saveHistory()
    }

    /// The history graph has one fan-target series. When fans differ, record the
    /// highest SMC target percentage so the trace remains conservative and useful
    /// for comparing thermal demand with the strongest commanded cooling response.
    private func highestFanTargetPercent() -> Double? {
        fans.compactMap { fan -> Double? in
            let range = fan.maxSpeed - fan.minSpeed
            guard range > 0 else { return nil }
            let percentage = 100.0 * Double(fan.targetSpeed - fan.minSpeed) / Double(range)
            return min(max(percentage, 0.0), 100.0)
        }
        .max()
    }
    
    private func pruneHistory() {
        let cutoff = Date().addingTimeInterval(-historyRetentionInterval)
        tempHistory.removeAll { $0.timestamp < cutoff }
    }
    
    private func saveHistory() {
        historyStore.save(tempHistory)
    }

    private func loadHistory() {
        let stored = historyStore.load(migratingFrom: .standard)
        tempHistory = HistoryStore.cleaned(stored, retention: historyRetentionInterval, now: Date())
        lastHistoryRecordTime = tempHistory.last?.timestamp
    }

    /// Writes pending rule and history saves before the app quits.
    func flushPendingSaves() {
        if pendingRulesSave != nil {
            pendingRulesSave?.cancel()
            pendingRulesSave = nil
            saveRules()
        }
        historyStore.flush()
    }
}
