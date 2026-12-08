import Foundation

final class MockAntigravityUsageRepository: AntigravityUsageRepositoryProtocol, @unchecked Sendable {
    var isInstalled = true
    var stubbedUsage: AntigravityUsageResponse = AntigravityFixtures.decode(AntigravityFixtures.subscribedJSON)
    var stubbedError: Error?
    var onRefresh: (() async -> Void)?
    var refreshCallCount = 0

    var stubbedTier: String? = "Google AI Ultra"
    var stubbedTierError: Error?
    var tierCallCount = 0

    func fetchTier() async throws -> String? {
        tierCallCount += 1
        if let stubbedTierError { throw stubbedTierError }
        return stubbedTier
    }

    func refreshUsage() async throws -> AntigravityUsageResponse {
        refreshCallCount += 1
        await onRefresh?()
        if let stubbedError { throw stubbedError }
        return stubbedUsage
    }
}
