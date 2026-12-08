import Foundation

protocol AntigravityUsageRepositoryProtocol {
    /// Whether a `antigravity` executable exists. Filesystem only, never launches it.
    var isInstalled: Bool { get }
    func refreshUsage() async throws -> AntigravityUsageResponse
}
