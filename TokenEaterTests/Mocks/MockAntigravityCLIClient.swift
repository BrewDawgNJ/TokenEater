import Foundation

final class MockAntigravityCLIClient: AntigravityCLIClientProtocol, @unchecked Sendable {
    var executablePath: String? = "/opt/homebrew/bin/antigravity"
    var stubbedUsage: AntigravityUsageResponse = AntigravityFixtures.decode(AntigravityFixtures.subscribedJSON)
    var stubbedError: Error?
    var fetchCallCount = 0

    var stubbedTier: String? = "Google AI Ultra"
    var tierCallCount = 0

    func fetchTier() async throws -> String? {
        tierCallCount += 1
        return stubbedTier
    }

    func fetchUsage() async throws -> AntigravityUsageResponse {
        fetchCallCount += 1
        if let stubbedError { throw stubbedError }
        return stubbedUsage
    }
}
