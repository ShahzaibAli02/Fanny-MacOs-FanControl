//
//  fancontrold: the privileged fan-control daemon (Phase 3).
//
//  Registered by the app with SMAppService.daemon and started by launchd on demand. It owns
//  the SMC for writes and keeps the fans safe without the app's help (CLAUDE.md invariant 1):
//    - on start, it hands every fan back to macOS (a crash or reboot never leaves them forced);
//    - while a fan is forced, the app must renew a lease; when the lease runs out (app hung,
//      crashed, or killed with -9) or the app's connection closes, it resets the fans.
//  Only a client signed with the requirement in the daemon's Info.plist may connect.
//  Diagnostics go to stderr (launchd sends them to the unified log).
//

import Foundation

func daemonLog(_ message: String) {
    FileHandle.standardError.write(Data("fancontrold: \(message)\n".utf8))
}

/// Serializes every SMC access and holds the lease state. All members run on `queue`.
final class FanController {
    let queue = DispatchQueue(label: "com.pair.FanControl.daemon.smc")
    /// Status reads use their own queue and SMC connection, so a slow write (the Apple Silicon
    /// unlock can take about 38 s) never starves the app of fresh samples.
    private let readQueue = DispatchQueue(label: "com.pair.FanControl.daemon.read")
    private lazy var readSMC = SMC()
    private var leaseExpiry: Date? = nil
    /// Set when the fans must go back to macOS but the last reset failed; retried every second.
    private var releasePending = false
    private var timer: DispatchSourceTimer? = nil

    func start() {
        queue.async {
            // Whatever an earlier run left behind, start from macOS control.
            if SMCService.anyFanForced() {
                daemonLog("fans forced at start; resetting: \(SMCService.reset().message)")
            }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            timer.setEventHandler { [weak self] in self?.checkLease() }
            timer.resume()
            self.timer = timer
        }
    }

    private func extendLease(_ seconds: Double) {
        let granted = min(max(seconds.isFinite ? seconds : 0, 0), FanControlDaemon.maximumLease)
        leaseExpiry = Date().addingTimeInterval(granted)
    }

    private func checkLease() {
        if let expiry = leaseExpiry, Date() >= expiry {
            leaseExpiry = nil
            releasePending = true
            daemonLog("lease expired; returning fans to macOS")
        }
        if releasePending { releaseFans() }
    }

    /// Resets the fans; on failure keeps `releasePending` so the timer tries again.
    @discardableResult
    private func releaseFans() -> SMCService.Outcome {
        let outcome = SMCService.reset()
        releasePending = !outcome.succeeded
        if !outcome.succeeded { daemonLog("reset failed, will retry: \(outcome.message)") }
        return outcome
    }

    func status() -> Data? {
        readQueue.sync { try? JSONEncoder().encode(SMCService.status(readSMC)) }
    }

    func setFan(_ fanId: Int, mode: Int, rpm: Int) -> SMCService.Outcome {
        queue.sync {
            let outcome = SMCService.setFan(fanId, mode: mode, rpm: mode == 1 ? rpm : nil)
            if mode == 1 {
                // The app is forcing again: a new lease supersedes a pending release.
                releasePending = false
                extendLease(FanControlDaemon.maximumLease)
            } else if !SMCService.anyFanForced() {
                leaseExpiry = nil
            }
            return outcome
        }
    }

    func reset() -> SMCService.Outcome {
        queue.sync {
            leaseExpiry = nil
            return releaseFans()
        }
    }

    /// Returns whether a lease was active. Never starts forcing anything.
    func renewLease(_ seconds: Double) -> Bool {
        queue.sync {
            guard leaseExpiry != nil else { return false }
            extendLease(seconds)
            return true
        }
    }

    /// The app's connection closed (quit, crash, kill): release whatever it forced.
    func clientDisconnected() {
        queue.async {
            guard self.leaseExpiry != nil || SMCService.anyFanForced() else { return }
            self.leaseExpiry = nil
            daemonLog("client disconnected; returning fans to macOS")
            self.releaseFans()
        }
    }
}

final class DaemonService: NSObject, FanControlDaemonProtocol {
    let controller: FanController
    init(controller: FanController) { self.controller = controller }

    func status(reply: @escaping (Data?) -> Void) {
        reply(controller.status())
    }

    func setFan(_ fanId: Int, mode: Int, rpm: Int, reply: @escaping (Bool, String) -> Void) {
        let outcome = controller.setFan(fanId, mode: mode, rpm: rpm)
        reply(outcome.succeeded, outcome.message)
    }

    func resetAll(reply: @escaping (Bool, String) -> Void) {
        let outcome = controller.reset()
        reply(outcome.succeeded, outcome.message)
    }

    func renewLease(seconds: Double, reply: @escaping (Bool) -> Void) {
        reply(controller.renewLease(seconds))
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    let controller: FanController
    /// Code-signing requirement for clients, from the daemon's Info.plist (`FCClientRequirement`).
    let clientRequirement: String?
    private var connectionCount = 0

    init(controller: FanController, clientRequirement: String?) {
        self.controller = controller
        self.clientRequirement = clientRequirement
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let requirement = clientRequirement, !requirement.isEmpty else {
            daemonLog("no client requirement configured; refusing connection")
            return false
        }
        // The system checks the client's signature against the requirement before any message
        // is delivered, and invalidates the connection if it doesn't match.
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: FanControlDaemonProtocol.self)
        connection.exportedObject = DaemonService(controller: controller)
        let controller = self.controller
        connection.invalidationHandler = { controller.clientDisconnected() }
        connection.interruptionHandler = { controller.clientDisconnected() }
        connection.resume()
        return true
    }
}

let controller = FanController()
controller.start()
let requirement = Bundle.main.object(forInfoDictionaryKey: "FCClientRequirement") as? String
let delegate = ListenerDelegate(controller: controller, clientRequirement: requirement)
let listener = NSXPCListener(machServiceName: FanControlDaemon.label)
listener.delegate = delegate
listener.resume()
daemonLog("listening on \(FanControlDaemon.label)")
dispatchMain()
