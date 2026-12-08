import Foundation

final class MockAntigravityCLIClient: AntigravityCLIClientProtocol, @unchecked Sendable {
    var executablePath: String? = "/opt/homebrew/bin/antigravity"
    var stubbedUsage: AntigravityUsageResponse = AntigravityFixtures.decode(AntigravityFixtures.subscribedJSON)
    var stubbedError: Error?
    var fetchCallCount = 0

    func fetchUsage() async throws -> AntigravityUsageResponse {
        fetchCallCount += 1
        if let stubbedError { throw stubbedError }
        return stubbedUsage
    }
}
