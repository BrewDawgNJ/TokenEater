import Foundation

final class MockAntigravityUsageRepository: AntigravityUsageRepositoryProtocol, @unchecked Sendable {
    var isInstalled = true
    var stubbedUsage: AntigravityUsageResponse = AntigravityFixtures.decode(AntigravityFixtures.subscribedJSON)
    var stubbedError: Error?
    var onRefresh: (() async -> Void)?
    var refreshCallCount = 0

    func refreshUsage() async throws -> AntigravityUsageResponse {
        refreshCallCount += 1
        await onRefresh?()
        if let stubbedError { throw stubbedError }
        return stubbedUsage
    }
}
