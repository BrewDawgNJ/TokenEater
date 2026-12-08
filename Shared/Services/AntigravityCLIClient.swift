import Foundation
import Security
import os.log

/// Asks the Antigravity CLI (`agy`, Google) for its quota: `agy usage --json`.
///
/// agy keeps its Google login in `~/.gemini` and refreshes it itself, so
/// TokenEater deliberately does not read it: the CLI is the only party that
/// touches the credential, and the only thing TokenEater sees is the reduced
/// JSON (remaining fractions, reset stamps, group names). No token, email or
/// account id ever reaches this process.
///
/// The command asks Google for the quota; it runs no model turn, so it spends
/// nothing from what it reports.
final class AntigravityCLIClient: AntigravityCLIClientProtocol, @unchecked Sendable {

    // MARK: - Nested Types

    /// What one run of the executable produced (see `CLIProcess.Output`).
    typealias RunOutput = CLIProcess.Output

    typealias Runner = @Sendable (_ executable: String, _ arguments: [String], _ timeout: TimeInterval) throws -> RunOutput

    // MARK: - Type Properties

    /// Where the CLI is installed, in the order a login shell would find them:
    /// a Homebrew link (Apple silicon, then Intel), then `~/.local/bin`, where
    /// agy's own installer puts it. A GUI app inherits no shell PATH, so this
    /// list is the lookup.
    static func defaultCandidates(home: String = realHomeDirectory) -> [String] {
        [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            home + "/.local/bin/agy",
        ]
    }

    /// `--log-file /dev/null`: agy otherwise writes a new log file on every
    /// run, one per poll. Global flags go before the subcommand.
    static let arguments = ["--log-file", "/dev/null", "usage", "--json"]

    /// Keeps a poll from ever updating agy: every run otherwise starts agy's
    /// background updater, and an update is the user's call, not a menu bar
    /// app's. agy honours the exact value `true` only: with `1` its log still
    /// shows the updater running (checked on 1.5.26).
    static let environment = ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]

    /// The real home even in a sandboxed process, as `SharedFileService` does.
    static var realHomeDirectory: String { CLIProcess.realHomeDirectory }

    /// The marker the CLI prints, on exit 1, when there is no login ("Error:
    /// Please sign in to view account usage. Launch the CLI without arguments
    /// to sign in.").
    static let notLoggedInMarker = "sign in"

    static let timeout: TimeInterval = 20

    /// The file older agy installs kept their login in
    /// (`~/.gemini/jetski-standalone-oauth-token`; Jetski is Antigravity's
    /// internal name). Only its existence is ever checked. `TokenFileMonitor`
    /// watches it; a Keychain sign-in shows up at the next poll instead.
    static func authFilePath(home: String = realHomeDirectory) -> String {
        home + "/.gemini/jetski-standalone-oauth-token"
    }

    /// Where agy 1.5.26 keeps its login: a generic password, service
    /// "gemini", account "antigravity".
    static let keychainService = "gemini"
    static let keychainAccount = "antigravity"

    /// Whether agy's Keychain login exists. Attributes only: the query never
    /// asks for the item's data, so it reads no secret and raises no prompt,
    /// like `SecurityCLIReader.hasCredentialItem()` for Claude.
    static func hasKeychainLogin() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    /// Installed and signed in, judged without launching anything: an
    /// executable exists, and so does agy's Keychain login or its older
    /// login file. What the first-launch auto-enable probe uses.
    static func looksLoggedIn(fileManager: FileManager = .default) -> Bool {
        let installed = defaultCandidates().contains { fileManager.isExecutableFile(atPath: $0) }
        guard installed else { return false }
        return fileManager.fileExists(atPath: authFilePath()) || hasKeychainLogin()
    }

    private static let logger = Logger(subsystem: "com.tokeneater.app", category: "AntigravityCLIClient")

    // MARK: - Private Properties

    private let candidates: [String]
    private let isExecutable: @Sendable (String) -> Bool
    private let runner: Runner

    // MARK: - Initializers

    init(
        candidates: [String] = AntigravityCLIClient.defaultCandidates(),
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        runner: @escaping Runner = { try AntigravityCLIClient.runProcess(executable: $0, arguments: $1, timeout: $2) }
    ) {
        self.candidates = candidates
        self.isExecutable = isExecutable
        self.runner = runner
    }

    // MARK: - AntigravityCLIClientProtocol

    var executablePath: String? {
        candidates.first(where: isExecutable)
    }

    func fetchUsage() async throws -> AntigravityUsageResponse {
        guard let executable = executablePath else { throw AntigravityCLIError.notInstalled }
        let runner = self.runner
        let output: RunOutput = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    continuation.resume(returning: try runner(executable, Self.arguments, Self.timeout))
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
    static func decode(_ output: RunOutput) throws -> AntigravityUsageResponse {
        let message = firstLine(of: output.stderr) ?? firstLine(of: output.stdout) ?? ""
        guard output.exitCode == 0 else {
            if message.localizedCaseInsensitiveContains(notLoggedInMarker) {
                throw AntigravityCLIError.notLoggedIn
            }
            throw AntigravityCLIError.failed(exitCode: output.exitCode, message: message)
        }
        // The JSON is the last non-empty stdout line: tolerate a stray notice
        // (an update banner, say) printed before it.
        let lines = String(decoding: output.stdout, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let json = lines.last(where: { $0.hasPrefix("{") }),
              let decoded = try? JSONDecoder().decode(AntigravityUsageResponse.self, from: Data(json.utf8)) else {
            throw AntigravityCLIError.unreadableOutput
        }
        // Exit 0 with a status other than SUCCESS is still a failure.
        guard decoded.isSuccess else {
            throw AntigravityCLIError.failed(exitCode: 0, message: decoded.status ?? "")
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
    /// watchdog, exit through `terminationHandler`), with `environment`.
    static func runProcess(executable: String, arguments: [String], timeout: TimeInterval) throws -> RunOutput {
        switch CLIProcess.run(executable: executable, arguments: arguments,
                              environment: environment, timeout: timeout) {
        case .finished(let output):
            return output
        case .timedOut:
            logger.info("agy usage timed out after \(Int(timeout))s")
            throw AntigravityCLIError.timedOut
        case .launchFailed(let message):
            logger.info("agy launch failed: \(message, privacy: .public)")
            throw AntigravityCLIError.launchFailed(message)
        }
    }
}
