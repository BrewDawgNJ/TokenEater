import Foundation

/// Asks the Muse CLI for usage, then persists it for the widget. Same two-step
/// shape as `CodexUsageRepository`, so the store never touches the shared file
/// directly. Only a payload that carries an allowance is written: an empty
/// answer ("no usage yet") must not erase the last numbers the widget shows.
final class MuseUsageRepository: MuseUsageRepositoryProtocol, @unchecked Sendable {

    // MARK: - Private Properties

    private let client: MuseCLIClientProtocol
    private let sharedFileService: MuseSharedFileServiceProtocol

    // MARK: - Initializers

    init(
        client: MuseCLIClientProtocol = MuseCLIClient(),
        sharedFileService: MuseSharedFileServiceProtocol = MuseSharedFileService()
    ) {
        self.client = client
        self.sharedFileService = sharedFileService
    }

    // MARK: - MuseUsageRepositoryProtocol

    var isInstalled: Bool { client.executablePath != nil }

    func refreshUsage() async throws -> MuseUsageResponse {
        let usage = try await client.fetchUsage()
        try Task.checkCancellation()
        if usage.allowance != nil {
            sharedFileService.updateAfterSync(
                usage: CachedMuseUsage(usage: usage, fetchDate: Date()),
                syncDate: Date()
            )
        }
        return usage
    }
}
