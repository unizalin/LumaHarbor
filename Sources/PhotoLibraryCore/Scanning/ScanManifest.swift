import Foundation

/// The manifest of one running scan, with lookups so that identifying a file
/// does not search every record.
///
/// Without recovered records, decisions and record order are exactly those of
/// `RelinkResolver.resolve` and `LibraryManifest.upsert`; `ScanManifestTests`
/// compares them.
///
/// A class, so that inspecting a file off the actor does not keep a copy alive
/// that the next `upsert` would have to duplicate. The lock covers inspections
/// that a timeout abandoned, which may still be reading.
final class ScanManifest: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: LibraryManifest
    private var lookup: Lookup?
    /// Photos that only the index knows, because the scan that found them never
    /// wrote the manifest. A path alone never identifies one of these: unlike a
    /// manifest record it can come from another folder, so the content must match.
    private var recovered: [FileFingerprint: [PhotoRecord]]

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

    /// `recovered` must not repeat a photo of `manifest`, or a file: a path
    /// together with its content.
    init(_ manifest: LibraryManifest, recovered: [PhotoRecord] = []) {
        storage = manifest
        self.recovered = Dictionary(grouping: recovered, by: \.fingerprint)
    }

    var manifest: LibraryManifest { lock.withLock { storage } }

    /// Also keeps recovered photos that a complete scan did not find, as a
    /// manifest keeps the records of missing files. One that could not be read
    /// this time gets its identity back later.
    var manifestAfterCompleteScan: LibraryManifest {
        lock.withLock {
            guard recovered.values.contains(where: { !$0.isEmpty }) else { return storage }
            var result = storage
            var paths = Set(storage.photos.filter { $0.variantOf == nil }.map(\.relativePath))
            let missing = recovered.values.joined().sorted {
                ($0.lastSeenAt, $0.photoID.description) > ($1.lastSeenAt, $1.photoID.description)
            }
            for record in missing where paths.insert(record.relativePath).inserted {
                result.photos.append(record)
            }
            if result.photos.count > storage.photos.count {
                result.photos.sort { $0.relativePath < $1.relativePath }
            }
            return result
        }
    }

    func resolve(relativePath: String, fingerprint: FileFingerprint) -> RelinkDecision {
        lock.withLock {
            let known = resolveInManifest(relativePath: relativePath, fingerprint: fingerprint)
            guard let matches = recovered[fingerprint], !matches.isEmpty else { return known }
            var candidates = matches.map(\.photoID)
            switch known {
            case .unchanged, .contentChanged: return known
            case .moved(let photoID, _): candidates.append(photoID)
            case .ambiguous(let photoIDs): candidates += photoIDs
            case .new: break
            }
            if let samePath = matches.first(where: { $0.relativePath == relativePath }) {
                return .unchanged(samePath.photoID)
            }
            // Photos found earlier in this scan count too. Otherwise the file
            // would take over the only one that is already in the manifest.
            guard candidates.count == 1 else {
                return .ambiguous(candidates.sorted { $0.description < $1.description })
            }
            return .moved(matches[0].photoID, previousRelativePath: matches[0].relativePath)
        }
    }

    private func resolveInManifest(relativePath: String, fingerprint: FileFingerprint) -> RelinkDecision {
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

    func record(for photoID: PhotoID) -> PhotoRecord? {
        lock.withLock { index(of: photoID).map { storage.photos[$0] } }
    }

    /// Where a photo was last seen, also when only the index knows it.
    func relativePath(of photoID: PhotoID) -> String? {
        lock.withLock {
            index(of: photoID).map { storage.photos[$0].relativePath }
                ?? recovered.values.joined().first { $0.photoID == photoID }?.relativePath
        }
    }

    func upsert(_ record: PhotoRecord) {
        lock.withLock {
            // Recorded with the content it was matched by.
            recovered[record.fingerprint]?.removeAll { $0.photoID == record.photoID }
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
