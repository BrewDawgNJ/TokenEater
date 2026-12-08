import Foundation

/// Asks the Antigravity CLI for usage, then persists it for the widget. Same two-step
/// shape as `CodexUsageRepository`, so the store never touches the shared file
/// directly. Only a payload that carries a quota is written: an empty
/// answer ("no usage yet") must not erase the last numbers the widget shows.
final class AntigravityUsageRepository: AntigravityUsageRepositoryProtocol, @unchecked Sendable {

    // MARK: - Private Properties

    private let client: AntigravityCLIClientProtocol
    private let sharedFileService: AntigravitySharedFileServiceProtocol

    // MARK: - Initializers

    init(
        client: AntigravityCLIClientProtocol = AntigravityCLIClient(),
        sharedFileService: AntigravitySharedFileServiceProtocol = AntigravitySharedFileService()
    ) {
        self.client = client
        self.sharedFileService = sharedFileService
    }

    // MARK: - AntigravityUsageRepositoryProtocol

    var isInstalled: Bool { client.executablePath != nil }

    func refreshUsage() async throws -> AntigravityUsageResponse {
        let usage = try await client.fetchUsage()
        try Task.checkCancellation()
        if usage.hasQuota {
            sharedFileService.updateAfterSync(
                usage: CachedAntigravityUsage(usage: usage, fetchDate: Date()),
                syncDate: Date()
            )
        }
        return usage
    }

    func fetchTier() async throws -> String? {
        try await client.fetchTier()
    }
}
