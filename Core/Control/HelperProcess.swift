import Foundation

/// The outcome of one `smc-helper` run.
struct HelperRunResult {
    /// Exit status, or nil when the process didn't start or was killed after a timeout.
    var exitStatus: Int32?
    /// Everything the helper wrote to stdout (its protocol channel: JSON or a status line).
    var stdout: Data
    var timedOut: Bool
    var launchError: String?

    var succeeded: Bool { !timedOut && launchError == nil && exitStatus == 0 }

    /// One line for logs, e.g. "timed out after 45 s" or "exit 1".
    var failureDescription: String? {
        if let launchError { return "failed to launch: \(launchError)" }
        if timedOut { return "timed out" }
        if let exitStatus, exitStatus != 0 { return "exit \(exitStatus)" }
        return nil
    }
}

/// Runs the helper with a hard time limit, so a hung helper can never stall polling or the
/// fan-write queue (KNOWN_ISSUES P0-5). On timeout it sends SIGTERM, then SIGKILL after
/// `killGrace`. stdout is read while the process runs, so a full pipe can't block it.
/// The helper's stderr goes to the app's stderr and never into the stdout data
/// (CLAUDE.md invariant 6).
///
/// Blocking: call it off the main thread. Foundation-only so it can be unit-tested.
enum HelperProcess {
    /// Time limits. `set` covers the Apple Silicon unlock, which can take about 38 s;
    /// `reset` covers its own `Ftst` sequence (roughly 12 s worst case).
    static let statusTimeout: TimeInterval = 3
    static let setTimeout: TimeInterval = 45
    static let resetTimeout: TimeInterval = 30

    static func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        killGrace: TimeInterval = 1
    ) -> HelperRunResult {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments

        let stdoutPipe = Pipe()
        task.standardOutput = stdoutPipe
        task.standardError = FileHandle.standardError

        let exited = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in exited.signal() }

        let output = OutputBuffer()
        let readDone = DispatchSemaphore(value: 0)
        let reader = stdoutPipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            output.data = reader.readDataToEndOfFile()
            readDone.signal()
        }

        do {
            try task.run()
        } catch {
            // Nothing else holds the write end, so closing it ends the reader.
            try? stdoutPipe.fileHandleForWriting.close()
            readDone.wait()
            return HelperRunResult(exitStatus: nil, stdout: Data(), timedOut: false, launchError: "\(error)")
        }

        if exited.wait(timeout: .now() + timeout) == .timedOut {
            task.terminate()
            if exited.wait(timeout: .now() + killGrace) == .timedOut {
                kill(task.processIdentifier, SIGKILL)
                // A process stuck in the kernel may take a moment to die. Don't wait for
                // ever: the termination handler and the reader finish on their own later.
                _ = exited.wait(timeout: .now() + killGrace)
            }
            _ = readDone.wait(timeout: .now() + killGrace)
            return HelperRunResult(exitStatus: nil, stdout: Data(), timedOut: true, launchError: nil)
        }

        readDone.wait()
        return HelperRunResult(
            exitStatus: task.terminationStatus,
            stdout: output.data,
            timedOut: false,
            launchError: nil
        )
    }

    /// Holds the reader's result; the semaphore orders the write before the read.
    private final class OutputBuffer: @unchecked Sendable {
        var data = Data()
    }
}
