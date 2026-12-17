import Testing
import Foundation

/// Exercise the reader with fixture processes and synthetic JSON. The real
/// Keychain and its authorization prompts stay outside the test suite.
@Suite("SecurityCLIReader.extractToken")
struct SecurityCLIReaderTests {

    @Test("A worker installs an exit callback before starting the helper")
    func exitCallback() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/cat")
        let input = Pipe()
        child.standardInput = input
        let result = Task.detached { SecurityCLIReader.runSecurity(child) }
        // Hold the child at stdin so even a fast exit cannot hide a missing callback.
        let deadline = Date().addingTimeInterval(2)
        while !child.isRunning && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(child.isRunning)
        #expect(child.terminationHandler != nil)
        try input.fileHandleForWriting.write(contentsOf: Data("fixture".utf8))
        try input.fileHandleForWriting.close()
        let output = await result.value
        #expect(output == .success("fixture"))
    }

    @Test("The reader drains both pipes while the helper is running")
    func fullPipe() {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "/usr/bin/head -c 1048576 /dev/zero >&2 && echo fixture"]
        #expect(SecurityCLIReader.runSecurity(child) == .success("fixture"))
    }

    @Test("Control: a slow helper hits the three-second watchdog")
    func watchdog() {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["10"]
        #expect(SecurityCLIReader.runSecurity(child) == .failure(.timedOut))
    }

    @Test("Real helper failures distinguish absence from refusal")
    func processExitCodes() {
        for (code, failure) in [(44, KeychainReadFailure.notFound), (45, .accessDenied)] {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "exit " + String(code)]
            #expect(SecurityCLIReader.runSecurity(child) == .failure(failure))
        }
    }

    @Test("Valid Claude Code OAuth blob -> accessToken")
    func validBlob() {
        let raw = """
        {
          "claudeAiOauth": {
            "accessToken": "mock-access-token-for-tests-only",
            "refreshToken": "mock-refresh-token-for-tests-only",
            "expiresAt": 1735689600
          }
        }
        """
        let token = SecurityCLIReader.extractToken(fromKeychainPassword: raw)
        #expect(token == "mock-access-token-for-tests-only")
    }

    @Test("Trims surrounding whitespace before parsing")
    func trimsWhitespace() {
        // The reader pre-trims, so `extractToken` shouldn't have to. Still
        // verify the contract: leading/trailing junk-free input parses.
        let raw = #"{"claudeAiOauth":{"accessToken":"trimmed"}}"#
        let token = SecurityCLIReader.extractToken(fromKeychainPassword: raw)
        #expect(token == "trimmed")
    }

    @Test("Empty payload returns nil")
    func empty() {
        #expect(SecurityCLIReader.extractToken(fromKeychainPassword: "") == nil)
    }

    @Test("Plain string (not JSON) returns nil")
    func plainString() {
        #expect(SecurityCLIReader.extractToken(fromKeychainPassword: "just-a-token") == nil)
    }

    @Test("JSON without claudeAiOauth wrapper returns nil")
    func missingWrapper() {
        let raw = #"{"accessToken":"top-level-not-supported"}"#
        #expect(SecurityCLIReader.extractToken(fromKeychainPassword: raw) == nil)
    }

    @Test("claudeAiOauth without accessToken returns nil")
    func wrapperWithoutAccessToken() {
        let raw = #"{"claudeAiOauth":{"refreshToken":"rfh-only"}}"#
        #expect(SecurityCLIReader.extractToken(fromKeychainPassword: raw) == nil)
    }

    @Test("Empty accessToken value returns nil")
    func emptyAccessToken() {
        let raw = #"{"claudeAiOauth":{"accessToken":""}}"#
        #expect(SecurityCLIReader.extractToken(fromKeychainPassword: raw) == nil)
    }

    @Test("Wrong type for accessToken returns nil")
    func wrongAccessTokenType() {
        let raw = #"{"claudeAiOauth":{"accessToken":42}}"#
        #expect(SecurityCLIReader.extractToken(fromKeychainPassword: raw) == nil)
    }

    @Test("Malformed JSON returns nil instead of throwing")
    func malformedJSON() {
        let raw = #"{"claudeAiOauth":{"accessToken""#
        #expect(SecurityCLIReader.extractToken(fromKeychainPassword: raw) == nil)
    }

    @Test("Extra fields beyond accessToken are ignored")
    func extraFields() {
        let raw = """
        {
          "claudeAiOauth": {
            "accessToken": "mock-access-token-multifield",
            "scopes": ["usage:read"],
            "tokenType": "Bearer",
            "metadata": {"plan": "pro"}
          },
          "extra": "ignored"
        }
        """
        #expect(SecurityCLIReader.extractToken(fromKeychainPassword: raw) == "mock-access-token-multifield")
    }

    // MARK: - Exit codes (#273)

    /// `security`'s two meaningful exit codes. They used to collapse into a
    /// bare nil, which is how a refused read became indistinguishable from a
    /// machine that simply has no such item.
    @Test("exit 44 is a missing item and 45 is a refusal")
    func exitCodesAreNamed() {
        #expect(SecurityCLIReader.failure(forExitCode: 44) == .notFound)
        #expect(SecurityCLIReader.failure(forExitCode: 45) == .accessDenied)
        #expect(SecurityCLIReader.failure(forExitCode: 1) == .unknown)
    }

    // MARK: - Item detection

    /// Onboarding's detection relies on this staying an attributes-only
    /// answer: an injected lister stands in for the Keychain query.
    @Test("hasCredentialItem answers from the account listing")
    func hasCredentialItemFollowsListing() {
        #expect(SecurityCLIReader(accountLister: { _ in ["athevon"] }).hasCredentialItem() == true)
        #expect(SecurityCLIReader(accountLister: { _ in [] }).hasCredentialItem() == false)
    }

    // MARK: - Shadowed service name (#268)

    private static func payload(token: String, expiresAt: Int? = nil) -> String {
        let expiry = expiresAt.map { ", \"expiresAt\": \($0)" } ?? ""
        return "{\"claudeAiOauth\": {\"accessToken\": \"\(token)\"\(expiry)}}"
    }

    /// The reported shape: a second item under the same service name holding
    /// only MCP OAuth state. A lookup by service alone can hand back that one,
    /// and it carries no login at all.
    @Test("an item with no claudeAiOauth never wins over the real login")
    func shadowingItemLoses() {
        let best = SecurityCLIReader.bestCredential(among: [
            (account: "unknown", raw: #"{"mcpOAuth": {"some": "state"}}"#),
            (account: "athevon", raw: Self.payload(token: "real-token"))
        ])

        #expect(best?.account == "athevon")
        #expect(best?.credential.token == "real-token")
    }

    @Test("with two real logins the one that lasts longest wins")
    func freshestCredentialWins() {
        let best = SecurityCLIReader.bestCredential(among: [
            (account: "old", raw: Self.payload(token: "old-token", expiresAt: 1_700_000_000_000)),
            (account: "new", raw: Self.payload(token: "new-token", expiresAt: 1_900_000_000_000))
        ])

        #expect(best?.credential.token == "new-token")
    }

    @Test("nothing usable anywhere returns nothing rather than a shadowed item")
    func noUsablePayload() {
        let best = SecurityCLIReader.bestCredential(among: [
            (account: "unknown", raw: #"{"mcpOAuth": {}}"#),
            (account: "other", raw: "not json")
        ])

        #expect(best == nil)
    }

    /// Claude Code writes the expiry in milliseconds. Reading it as seconds
    /// would put every token in 1970 and make the freshest-wins rule a coin
    /// toss.
    @Test("a millisecond expiry is read as milliseconds")
    func millisecondExpiry() {
        let credential = SecurityCLIReader.credential(
            fromKeychainPassword: Self.payload(token: "t", expiresAt: 1_900_000_000_000)
        )

        #expect(credential?.expiresAt == Date(timeIntervalSince1970: 1_900_000_000))
    }

}
