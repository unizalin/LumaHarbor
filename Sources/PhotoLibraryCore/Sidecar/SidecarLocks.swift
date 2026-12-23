import Foundation

/// One lock per photo, for the sidecar that several parts of the app change.
///
/// Reading the file, changing a part of it and writing it back must happen
/// under the lock, or the last writer takes back what another one just saved.
/// A drive that does not answer only holds up photos that are written on it.
///
/// Inside `body`, never wait for an actor and never take a second lock.
final class SidecarLocks: @unchecked Sendable {
    private let condition = NSCondition()
    private var held: Set<PhotoID> = []

    func withLock<T>(_ id: PhotoID, _ body: () throws -> T) rethrows -> T {
        condition.withLock {
            while held.contains(id) { condition.wait() }
            held.insert(id)
        }
        defer {
            condition.withLock {
                held.remove(id)
                condition.broadcast()
            }
        }
        return try body()
    }
}
