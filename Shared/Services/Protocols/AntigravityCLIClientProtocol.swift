import Foundation

/// Why asking the Antigravity CLI for usage failed. Distinct cases on purpose, like
/// `KeychainRead`: "not installed", "logged out" and "timed out" each want a
/// different sentence, and collapsing them would make one look like another.
enum AntigravityCLIError: Error, Equatable {
    /// No `agy` executable where `AntigravityCLIClient` looks.
    case notInstalled
    /// The CLI answered "Please sign in to view account usage".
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
        case .notInstalled: return "agy not installed"
        case .notLoggedIn: return "agy not signed in"
        case .timedOut: return "agy usage timed out"
        case .launchFailed(let message): return "launch failed: \(message)"
        case .failed(let code, let message): return "exit \(code): \(message)"
        case .unreadableOutput: return "unreadable output"
        }
    }
}

protocol AntigravityCLIClientProtocol: Sendable {
    /// The executable that would run, or nil when the Antigravity CLI is not installed.
    /// Checks the filesystem only: never launches anything.
    var executablePath: String? { get }

    /// Runs `agy usage --json` and decodes its answer.
    func fetchUsage() async throws -> AntigravityUsageResponse

    /// The account's tier as agy names it ("Google AI Ultra"), nil when agy
    /// names none. Opens and deletes an ACP session; call it rarely.
    func fetchTier() async throws -> String?
}
