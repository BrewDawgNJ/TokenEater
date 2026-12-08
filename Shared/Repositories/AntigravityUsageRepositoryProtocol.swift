import Foundation

protocol AntigravityUsageRepositoryProtocol {
    /// Whether a `antigravity` executable exists. Filesystem only, never launches it.
    var isInstalled: Bool { get }
    func refreshUsage() async throws -> AntigravityUsageResponse
    /// The account's tier as agy names it, nil when it names none. Opens and
    /// deletes an ACP session (`AntigravityCLIClient.fetchTier()`).
    func fetchTier() async throws -> String?
}
