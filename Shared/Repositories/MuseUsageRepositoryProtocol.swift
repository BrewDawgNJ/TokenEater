import Foundation

protocol MuseUsageRepositoryProtocol {
    /// Whether a `muse` executable exists. Filesystem only, never launches it.
    var isInstalled: Bool { get }
    func refreshUsage() async throws -> MuseUsageResponse
}
