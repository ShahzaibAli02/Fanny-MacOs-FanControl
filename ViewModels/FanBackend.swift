import Foundation
import ServiceManagement

/// The privileged side the app talks to: the Phase 3 daemon when it is approved, otherwise
/// the legacy setuid helper. Every method blocks and has a time limit; call them off the
/// main thread (CLAUDE.md §7).
protocol FanBackend: AnyObject {
    /// Shown in diagnostics.
    var name: String { get }
    /// One status sample, or nil when it couldn't be read in time.
    func fetchStatus() -> SystemStatusJSON?
    /// Runs a fan write. `failure` is nil on success; `status` is the backend's message.
    func perform(_ command: FanCommand) -> (failure: String?, status: String)
    /// Keeps forced fans forced. Returns false when the backend had already handed them back
    /// (the daemon's lease ran out), so the app must re-send what it wants forced.
    func renewLease() -> Bool
}

// MARK: - Setuid helper (legacy)

/// `Contents/MacOS/smc-helper`, made setuid root by "Authorize". Spawned once per call with a
/// time limit (`HelperProcess`); stdout carries only the protocol (invariant 6).
final class SetuidHelperBackend: FanBackend {
    let name = "smc-helper"
    let path: String

    init(path: String) {
        self.path = path
    }

    static var bundledPath: String {
        let bundleHelper = Bundle.main.bundlePath + "/Contents/MacOS/smc-helper"
        if FileManager.default.fileExists(atPath: bundleHelper) {
            return bundleHelper
        }
        return FileManager.default.currentDirectoryPath + "/smc-helper"
    }

    /// Whether the helper exists and is setuid root.
    static func isAuthorized(path: String) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return false }
        let owner = attributes[.ownerAccountID] as? Int ?? -1
        let permissions = attributes[.posixPermissions] as? Int ?? 0
        return owner == 0 && permissions & 0o4000 != 0
    }

    func fetchStatus() -> SystemStatusJSON? {
        let result = HelperProcess.run(executable: path, arguments: ["get"], timeout: HelperProcess.statusTimeout)
        if let failure = result.failureDescription {
            FileHandle.standardError.write(Data("smc-helper get \(failure)\n".utf8))
        }
        guard result.succeeded else { return nil }
        return try? JSONDecoder().decode(SystemStatusJSON.self, from: result.stdout)
    }

    func perform(_ command: FanCommand) -> (failure: String?, status: String) {
        let timeout = command == .reset ? HelperProcess.resetTimeout : HelperProcess.setTimeout
        let result = HelperProcess.run(executable: path, arguments: command.helperArguments, timeout: timeout)
        let status = String(decoding: result.stdout, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let failure = result.failureDescription {
            FileHandle.standardError.write(Data("smc-helper \(command.helperArguments.joined(separator: " ")) \(failure) \(status)\n".utf8))
        }
        return (result.failureDescription, status)
    }

    /// The helper has no lease: forced fans stay forced until the app releases them.
    func renewLease() -> Bool { true }
}

// MARK: - Daemon (Phase 3)

/// `fancontrold`, registered with `SMAppService.daemon` and reached over XPC. It releases the
/// fans by itself when the lease runs out or this connection closes, so a crash or `kill -9`
/// no longer leaves them forced.
final class DaemonBackend: FanBackend {
    let name = "fancontrold"
    private let lock = NSLock()
    private var connection: NSXPCConnection?

    static var service: SMAppService {
        SMAppService.daemon(plistName: FanControlDaemon.plistName)
    }

    private func proxy(onError: @escaping (Error) -> Void) -> FanControlDaemonProtocol? {
        lock.lock()
        defer { lock.unlock() }
        if connection == nil {
            let connection = NSXPCConnection(machServiceName: FanControlDaemon.label, options: .privileged)
            connection.remoteObjectInterface = NSXPCInterface(with: FanControlDaemonProtocol.self)
            connection.invalidationHandler = { [weak self] in
                self?.lock.lock()
                self?.connection = nil
                self?.lock.unlock()
            }
            connection.resume()
            self.connection = connection
        }
        return connection?.remoteObjectProxyWithErrorHandler(onError) as? FanControlDaemonProtocol
    }

    /// Runs one XPC call and waits for its reply, at most `timeout`.
    private func call<T>(
        timeout: TimeInterval,
        fallback: T,
        _ body: (FanControlDaemonProtocol, @escaping (T) -> Void) -> Void
    ) -> (value: T, failure: String?) {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ReplyBox<T>(fallback)
        guard let proxy = proxy(onError: { error in
            box.fail(error.localizedDescription)
            semaphore.signal()
        }) else {
            return (fallback, "no connection to fancontrold")
        }
        body(proxy) { value in
            box.set(value)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            return (fallback, "timed out after \(Int(timeout)) s")
        }
        return box.result
    }

    func fetchStatus() -> SystemStatusJSON? {
        let (data, failure) = call(timeout: HelperProcess.statusTimeout, fallback: Data?.none) { proxy, reply in
            proxy.status { reply($0) }
        }
        if let failure { FileHandle.standardError.write(Data("fancontrold status \(failure)\n".utf8)) }
        guard let data else { return nil }
        return try? JSONDecoder().decode(SystemStatusJSON.self, from: data)
    }

    func perform(_ command: FanCommand) -> (failure: String?, status: String) {
        let timeout = command == .reset ? HelperProcess.resetTimeout : HelperProcess.setTimeout
        let (result, failure) = call(timeout: timeout, fallback: (false, "")) { proxy, reply in
            switch command {
            case let .set(fan, mode, rpm):
                proxy.setFan(fan, mode: mode, rpm: rpm ?? 0) { reply(($0, $1)) }
            case .reset:
                proxy.resetAll { reply(($0, $1)) }
            }
        }
        if let failure { return (failure, "") }
        return (result.0 ? nil : "failed", result.1)
    }

    func renewLease() -> Bool {
        let (active, failure) = call(timeout: 2, fallback: false) { proxy, reply in
            proxy.renewLease(seconds: FanControlDaemon.maximumLease) { reply($0) }
        }
        if let failure { FileHandle.standardError.write(Data("fancontrold renewLease \(failure)\n".utf8)) }
        return active
    }
}

/// Holds an XPC reply or error until the waiting thread reads it.
private final class ReplyBox<T> {
    private let lock = NSLock()
    private var value: T
    private var failure: String?

    init(_ fallback: T) { value = fallback }

    func set(_ newValue: T) {
        lock.lock(); value = newValue; lock.unlock()
    }

    func fail(_ message: String) {
        lock.lock(); failure = message; lock.unlock()
    }

    var result: (value: T, failure: String?) {
        lock.lock(); defer { lock.unlock() }
        return (value, failure)
    }
}
