import Foundation
import os.log

/// Asks the Muse CLI for the subscription allowance: `muse usage --json`.
///
/// Muse keeps its Meta login in the macOS Keychain and refreshes it itself,
/// so TokenEater deliberately does not read it: the CLI is the only party that
/// touches the credential, and the only thing TokenEater sees is the reduced
/// JSON (percentages, reset stamps, tier id). No token, email or account id
/// ever reaches this process, which is also why there is no Muse
/// equivalent of `TokenProvider` or `CodexAuthReader`.
///
/// The command makes one network request of its own ("no model turn": it
/// spends nothing from the allowance it reports).
final class MuseCLIClient: MuseCLIClientProtocol, @unchecked Sendable {

    // MARK: - Nested Types

    /// What one run of the executable produced (see `CLIProcess.Output`).
    typealias RunOutput = CLIProcess.Output

    typealias Runner = @Sendable (_ executable: String, _ arguments: [String], _ timeout: TimeInterval) throws -> RunOutput

    // MARK: - Type Properties

    /// Where the CLI is installed, in the order a login shell would find them:
    /// the Homebrew cask's link (Apple silicon, then Intel), then the launcher
    /// Muse's own installer puts in `~/.local/bin`. A GUI app inherits no
    /// shell PATH, so this list is the lookup.
    static func defaultCandidates(home: String = realHomeDirectory) -> [String] {
        [
            "/opt/homebrew/bin/muse",
            "/usr/local/bin/muse",
            home + "/.local/bin/muse",
        ]
    }

    /// The real home even in a sandboxed process, as `SharedFileService` does.
    static var realHomeDirectory: String { CLIProcess.realHomeDirectory }

    /// The marker the CLI prints, on exit 1, when there is no login.
    static let notLoggedInMarker = "not logged in"

    static let timeout: TimeInterval = 20

    /// Where Muse keeps its login record (`$XDG_CONFIG_HOME/muse`, else
    /// `~/.config/muse`). Only its existence is ever checked.
    static func authFilePath(home: String = realHomeDirectory,
                             environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let config = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.config"
        return config + "/muse/auth.json"
    }

    /// Installed and logged in, judged without launching anything: an
    /// executable exists and so does Muse's login file. What the first-launch
    /// auto-enable probe uses, like Codex's `auth.json` check.
    static func looksLoggedIn(fileManager: FileManager = .default) -> Bool {
        let installed = defaultCandidates().contains { fileManager.isExecutableFile(atPath: $0) }
        return installed && fileManager.fileExists(atPath: authFilePath())
    }

    private static let logger = Logger(subsystem: "com.tokeneater.app", category: "MuseCLIClient")

    // MARK: - Private Properties

    private let candidates: [String]
    private let isExecutable: @Sendable (String) -> Bool
    private let runner: Runner

    // MARK: - Initializers

    init(
        candidates: [String] = MuseCLIClient.defaultCandidates(),
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        runner: @escaping Runner = { try MuseCLIClient.runProcess(executable: $0, arguments: $1, timeout: $2) }
    ) {
        self.candidates = candidates
        self.isExecutable = isExecutable
        self.runner = runner
    }

    // MARK: - MuseCLIClientProtocol

    var executablePath: String? {
        candidates.first(where: isExecutable)
    }

    func fetchUsage() async throws -> MuseUsageResponse {
        guard let executable = executablePath else { throw MuseCLIError.notInstalled }
        let runner = self.runner
        let output: RunOutput = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    continuation.resume(returning: try runner(executable, ["usage", "--json"], Self.timeout))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        try Task.checkCancellation()
        return try Self.decode(output)
    }

    // MARK: - Type Methods

    /// Maps one run to a payload or a typed failure. Pure.
    static func decode(_ output: RunOutput) throws -> MuseUsageResponse {
        let message = firstLine(of: output.stderr) ?? firstLine(of: output.stdout) ?? ""
        guard output.exitCode == 0 else {
            if message.localizedCaseInsensitiveContains(notLoggedInMarker) {
                throw MuseCLIError.notLoggedIn
            }
            throw MuseCLIError.failed(exitCode: output.exitCode, message: message)
        }
        // The JSON is the last non-empty stdout line: tolerate a stray notice
        // (an update banner, say) printed before it.
        let lines = String(decoding: output.stdout, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let json = lines.last(where: { $0.hasPrefix("{") }),
              let decoded = try? JSONDecoder().decode(MuseUsageResponse.self, from: Data(json.utf8)) else {
            throw MuseCLIError.unreadableOutput
        }
        return decoded
    }

    private static func firstLine(of data: Data) -> String? {
        String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// Launches the executable through `CLIProcess` (minimal environment,
    /// watchdog, exit through `terminationHandler`).
    ///
    /// `MUSE_NO_AUTO_UPDATE=1` keeps a poll from ever downloading a new Muse
    /// build: the `~/.local/bin` launcher checks for updates on start unless
    /// told not to, and an update is the user's call, not a menu bar app's.
    static func runProcess(executable: String, arguments: [String], timeout: TimeInterval) throws -> RunOutput {
        switch CLIProcess.run(executable: executable, arguments: arguments,
                              environment: ["MUSE_NO_AUTO_UPDATE": "1"], timeout: timeout) {
        case .finished(let output):
            return output
        case .timedOut:
            logger.info("muse usage timed out after \(Int(timeout))s")
            throw MuseCLIError.timedOut
        case .launchFailed(let message):
            logger.info("muse launch failed: \(message, privacy: .public)")
            throw MuseCLIError.launchFailed(message)
        }
    }
}
