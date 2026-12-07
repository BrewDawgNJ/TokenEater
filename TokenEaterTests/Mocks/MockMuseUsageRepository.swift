import Foundation

final class MockMuseUsageRepository: MuseUsageRepositoryProtocol, @unchecked Sendable {
    var isInstalled = true
    var stubbedUsage: MuseUsageResponse = MuseFixtures.decode(MuseFixtures.subscribedJSON)
    var stubbedError: Error?
    var onRefresh: (() async -> Void)?
    var refreshCallCount = 0

    func refreshUsage() async throws -> MuseUsageResponse {
        refreshCallCount += 1
        await onRefresh?()
        if let stubbedError { throw stubbedError }
        return stubbedUsage
    }
}
