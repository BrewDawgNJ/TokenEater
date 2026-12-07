import Foundation

final class MockMuseCLIClient: MuseCLIClientProtocol, @unchecked Sendable {
    var executablePath: String? = "/opt/homebrew/bin/muse"
    var stubbedUsage: MuseUsageResponse = MuseFixtures.decode(MuseFixtures.subscribedJSON)
    var stubbedError: Error?
    var fetchCallCount = 0

    func fetchUsage() async throws -> MuseUsageResponse {
        fetchCallCount += 1
        if let stubbedError { throw stubbedError }
        return stubbedUsage
    }
}
