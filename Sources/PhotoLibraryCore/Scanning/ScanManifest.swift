import Foundation

/// The manifest of one running scan, with lookups so that identifying a file
/// does not search every record.
///
/// Decisions and record order are exactly those of `RelinkResolver.resolve`
/// and `LibraryManifest.upsert`; `ScanManifestTests` compares them.
///
/// A class, so that inspecting a file off the actor does not keep a copy alive
/// that the next `upsert` would have to duplicate. The lock covers inspections
/// that a timeout abandoned, which may still be reading.
final class ScanManifest: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: LibraryManifest
    private var lookup: Lookup?

    /// Valid only while `storage.photos` is sorted by path.
    private struct Lookup {
        /// Path of every record, `nil` when the loaded manifest repeats an ID.
        /// The first of the repeated records must win, so those are searched for.
        var pathByID: [PhotoID: String]?
        /// Virtual copies are left out: a scanned file is never matched to one.
        var originalsByFingerprint: [FileFingerprint: [Original]] = [:]

        struct Original {
            var photoID: PhotoID
            var relativePath: String
        }

        init(_ photos: [PhotoRecord]) {
            let paths = Dictionary(photos.map { ($0.photoID, $0.relativePath) }, uniquingKeysWith: { first, _ in first })
            pathByID = paths.count == photos.count ? paths : nil
            for photo in photos { insert(photo) }
        }

        mutating func insert(_ record: PhotoRecord) {
            pathByID?[record.photoID] = record.relativePath
            guard record.variantOf == nil else { return }
            originalsByFingerprint[record.fingerprint, default: []]
                .append(Original(photoID: record.photoID, relativePath: record.relativePath))
        }

        mutating func remove(_ record: PhotoRecord) {
            guard record.variantOf == nil,
                  let index = originalsByFingerprint[record.fingerprint]?.firstIndex(where: {
                      $0.photoID == record.photoID && $0.relativePath == record.relativePath
                  }) else { return }
            originalsByFingerprint[record.fingerprint]?.remove(at: index)
        }
    }

    init(_ manifest: LibraryManifest) {
        storage = manifest
    }

    var manifest: LibraryManifest { lock.withLock { storage } }

    func resolve(relativePath: String, fingerprint: FileFingerprint) -> RelinkDecision {
        lock.withLock {
            guard let lookup else {
                return RelinkResolver.resolve(
                    relativePath: relativePath, fingerprint: fingerprint, against: storage.photos
                )
            }
            var index = lowerBound(of: relativePath)
            while index < storage.photos.count, storage.photos[index].relativePath == relativePath {
                let record = storage.photos[index]
                if record.variantOf == nil {
                    return record.fingerprint == fingerprint
                        ? .unchanged(record.photoID)
                        : .contentChanged(record.photoID)
                }
                index += 1
            }
            let matches = lookup.originalsByFingerprint[fingerprint] ?? []
            if matches.count > 1 {
                return .ambiguous(matches.map(\.photoID).sorted { $0.description < $1.description })
            }
            return matches.first.map { .moved($0.photoID, previousRelativePath: $0.relativePath) } ?? .new
        }
    }

    func record(for photoID: PhotoID) -> PhotoRecord? {
        lock.withLock { index(of: photoID).map { storage.photos[$0] } }
    }

    func upsert(_ record: PhotoRecord) {
        lock.withLock {
            // The loaded manifest can be in any order; the first upsert sorts it.
            guard lookup != nil else {
                storage.upsert(record)
                lookup = Lookup(storage.photos)
                return
            }
            guard let index = index(of: record.photoID) else {
                storage.photos.insert(record, at: upperBound(of: record.relativePath))
                lookup?.insert(record)
                return
            }
            let previous = storage.photos[index]
            lookup?.remove(previous)
            lookup?.insert(record)
            if previous.relativePath == record.relativePath {
                storage.photos[index] = record
            } else {
                // Where a stable sort puts it: records with the same path keep
                // their side of the one that moved.
                let movesDown = previous.relativePath < record.relativePath
                storage.photos.remove(at: index)
                storage.photos.insert(
                    record,
                    at: movesDown ? lowerBound(of: record.relativePath) : upperBound(of: record.relativePath)
                )
            }
        }
    }

    // MARK: - Positions, called with the lock held

    private func index(of photoID: PhotoID) -> Int? {
        guard let paths = lookup?.pathByID else {
            return storage.photos.firstIndex { $0.photoID == photoID }
        }
        guard let path = paths[photoID] else { return nil }
        return storage.photos[lowerBound(of: path)...].firstIndex { $0.photoID == photoID }
    }

    private func lowerBound(of path: String) -> Int {
        partitionPoint { $0.relativePath < path }
    }

    private func upperBound(of path: String) -> Int {
        partitionPoint { !(path < $0.relativePath) }
    }

    private func partitionPoint(_ isBefore: (PhotoRecord) -> Bool) -> Int {
        var low = 0, high = storage.photos.count
        while low < high {
            let middle = (low + high) / 2
            if isBefore(storage.photos[middle]) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
