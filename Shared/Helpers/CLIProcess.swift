import Foundation

/// Runs a provider's CLI (`muse usage --json`, `agy usage --json`) and returns
/// what it printed, with a minimal environment and a watchdog. Shared by the
/// providers TokenEater reads through their own CLI rather than an API, so the
/// launch, the pipe draining and the exit wait are written once.
enum CLIProcess {

    /// What one run produced. Separate from `Process` so each client's
    /// decoding and error mapping are testable without launching anything.
    struct Output: Equatable {
        let exitCode: Int32
        let stdout: Data
        let stderr: Data
    }

    enum Outcome: Equatable {
        case finished(Output)
        /// Still running at the watchdog: terminated.
        case timedOut
        /// `Process.run()` itself failed.
        case launchFailed(String)
    }

    /// The real home even in a sandboxed process, as `SharedFileService` does.
    static var realHomeDirectory: String {
        guard let pw = getpwuid(getuid()) else { return NSHomeDirectory() }
        return String(cString: pw.pointee.pw_dir)
    }

    /// - Parameter environment: added to the minimal one (`HOME`, a fixed
    ///   `PATH`, `NO_COLOR`, and `USER`, `LOGNAME`, `TMPDIR`, `LANG`,
    ///   `XDG_CONFIG_HOME`, `XDG_DATA_HOME` when set): a provider's switch that
    ///   stops its CLI updating itself, say.
    static func run(executable: String, arguments: [String], environment extra: [String: String],
                    timeout: TimeInterval) -> Outcome {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.environment = environment(extra)
        task.standardInput = FileHandle.nullDevice
        return run(task, timeout: timeout)
    }

    /// Keep the caller's command, environment and stdin intact. Only the
    /// exit notification, watchdog and output pipes are shared.
    static func run(_ task: Process, timeout: TimeInterval) -> Outcome {
        let stdout = Pipe()
        let stderr = Pipe()
        task.standardOutput = stdout
        task.standardError = stderr

        // The exit is signalled through `terminationHandler`, never
        // `waitUntilExit()`: that one spins the calling thread's run loop and,
        // on a dispatch worker thread, can miss the exit and sleep forever.
        // Each such miss cost a full watchdog timeout and leaked a thread.
        let done = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in done.signal() }

        do {
            try task.run()
        } catch {
            return .launchFailed(error.localizedDescription)
        }

        // Drain both pipes while the child runs, so a chatty child can never
        // fill a pipe buffer and block before exiting.
        let group = DispatchGroup()
        let collected = Collected()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            collected.setOut(stdout.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            collected.setErr(stderr.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }

        if done.wait(timeout: .now() + timeout) == .timedOut {
            task.terminate()
            return .timedOut
        }
        _ = group.wait(timeout: .now() + 2)
        return .finished(Output(exitCode: task.terminationStatus, stdout: collected.out, stderr: collected.err))
    }

    /// The two pipes' bytes, written from the drain threads and read once
    /// they are done (or given up on): locked, so a late reader never races.
    /// The minimal environment every CLI runs with: the real home, a PATH
    /// that finds Homebrew, no colour codes, the few inherited variables a
    /// CLI needs to find its own files, then the provider's `extra`.
    static func environment(_ extra: [String: String]) -> [String: String] {
        var environment: [String: String] = [
            "HOME": realHomeDirectory,
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "NO_COLOR": "1",
        ]
        let inherited = ProcessInfo.processInfo.environment
        for key in ["USER", "LOGNAME", "TMPDIR", "LANG", "XDG_CONFIG_HOME", "XDG_DATA_HOME"] {
            if let value = inherited[key] { environment[key] = value }
        }
        environment.merge(extra) { _, provider in provider }
        return environment
    }

    /// Runs a CLI that answers requests on stdin, like a JSON-RPC server
    /// (`agy acp`), which quits without answering when its input closes
    /// early. Writes `input`, keeps stdin open while reading stdout until
    /// `isDone` accepts what has arrived or `timeout` passes, then closes
    /// stdin, gives the child two seconds to leave and terminates it if it
    /// has not. Returns the stdout collected, nil if the launch failed.
    static func converse(executable: String, arguments: [String], environment extra: [String: String],
                         directory: String? = nil, input: Data, timeout: TimeInterval,
                         isDone: @escaping @Sendable (Data) -> Bool) -> (stdout: Data, completed: Bool)? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.environment = environment(extra)
        if let directory { task.currentDirectoryURL = URL(fileURLWithPath: directory) }
        let stdin = Pipe()
        let stdout = Pipe()
        task.standardInput = stdin
        task.standardOutput = stdout
        task.standardError = FileHandle.nullDevice

        let exited = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in exited.signal() }
        let answered = DispatchSemaphore(value: 0)
        let collected = Collected()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                answered.signal()
                return
            }
            if collected.appendOut(chunk, isDone: isDone) { answered.signal() }
        }

        do {
            try task.run()
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        stdin.fileHandleForWriting.write(input)

        let completed = answered.wait(timeout: .now() + timeout) == .success && collected.isDone
        try? stdin.fileHandleForWriting.close()
        if exited.wait(timeout: .now() + 2) == .timedOut {
            task.terminate()
            _ = exited.wait(timeout: .now() + 2)
        }
        stdout.fileHandleForReading.readabilityHandler = nil
        return (collected.out, completed)
    }

    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var outData = Data()
        private var errData = Data()
        var out: Data { lock.lock(); defer { lock.unlock() }; return outData }
        var err: Data { lock.lock(); defer { lock.unlock() }; return errData }
        func setOut(_ data: Data) { lock.lock(); outData = data; lock.unlock() }
        func setErr(_ data: Data) { lock.lock(); errData = data; lock.unlock() }

        private var done = false
        var isDone: Bool { lock.lock(); defer { lock.unlock() }; return done }

        /// Appends a chunk of stdout; true the first time `isDone` accepts
        /// what has arrived so far.
        func appendOut(_ data: Data, isDone check: (Data) -> Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            outData.append(data)
            guard !done, check(outData) else { return false }
            done = true
            return true
        }
    }
}
