import Foundation

/// Why asking the Muse CLI for usage failed. Distinct cases on purpose, like
/// `KeychainRead`: "not installed", "logged out" and "timed out" each want a
/// different sentence, and collapsing them would make one look like another.
enum MuseCLIError: Error, Equatable {
    /// No `muse` executable where `MuseCLIClient` looks.
    case notInstalled
    /// The CLI answered "not logged in: run `muse login` first".
    case notLoggedIn
    /// The CLI did not exit within the watchdog.
    case timedOut
    /// `Process.run()` itself failed.
    case launchFailed(String)
    /// Any other non-zero exit, with the first line the CLI printed.
    case failed(exitCode: Int32, message: String)
    /// Exit 0 but the output was not the JSON object `--json` promises.
    case unreadableOutput

    var diagnosticDescription: String {
        switch self {
        case .notInstalled: return "muse not installed"
        case .notLoggedIn: return "muse not logged in"
        case .timedOut: return "muse usage timed out"
        case .launchFailed(let message): return "launch failed: \(message)"
        case .failed(let code, let message): return "exit \(code): \(message)"
        case .unreadableOutput: return "unreadable output"
        }
    }
}

protocol MuseCLIClientProtocol: Sendable {
    /// The executable that would run, or nil when Muse is not installed.
    /// Checks the filesystem only: never launches anything.
    var executablePath: String? { get }

    /// Runs `muse usage --json` and decodes its answer.
    func fetchUsage() async throws -> MuseUsageResponse
}
