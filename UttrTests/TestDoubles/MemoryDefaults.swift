import Foundation

/// Keeps what is written in memory, so tests leave no preference files behind.
/// Covers only the calls the account code makes.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    override func string(forKey defaultName: String) -> String? {
        lock.withLock { values[defaultName] as? String }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { values[defaultName] = value }
    }

    override func removeObject(forKey defaultName: String) {
        lock.withLock { values[defaultName] = nil }
    }
}
