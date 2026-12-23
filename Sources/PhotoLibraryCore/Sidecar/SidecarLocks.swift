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
    private var waiting = 0
    /// Virtual copies deleted since the launch. IDs are never reused.
    private var deleted: Set<PhotoID> = []
    /// For tests.
    var hasWaiters: Bool { condition.withLock { waiting > 0 } }

    func withLock<T>(_ id: PhotoID, _ body: () throws -> T) rethrows -> T {
        condition.withLock {
            waiting += 1
            while held.contains(id) { condition.wait() }
            waiting -= 1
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

    /// A write that waits meanwhile is refused by `refuseDeleted` afterwards.
    func recordDeletion(of id: PhotoID, removing: () throws -> Void) rethrows {
        try withLock(id) {
            try removing()
            condition.withLock { _ = deleted.insert(id) }
        }
    }

    /// Every write of an existing photo calls this with the sidecar it has just
    /// read, or a late change brings a deleted copy back. A sidecar that is
    /// there again was restored, for example from a backup.
    func refuseDeleted(_ id: PhotoID, existing: PhotoSidecar?) throws {
        if existing == nil, condition.withLock({ deleted.contains(id) }) { throw SidecarError.sourceMismatch }
    }
}
