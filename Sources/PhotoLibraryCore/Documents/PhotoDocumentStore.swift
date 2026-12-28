import CryptoKit
import Darwin
import Foundation
import os
import RawProcessingCore

/// Opens and persists single-photo documents outside a full library — the
/// iPad workflow where a user works on one RAW from Files or an external
/// drive without importing a whole folder.
///
/// App-copy imports follow copy → full-content verification → source
/// unchanged? → record commit (spec §8.1 / plan Task 4): the copy lands
/// under a private per-document directory first; only after its bytes are
/// proven identical to the source — byte for byte, not just sampled via
/// `FingerprintCalculator` — and the source is shown to still match the
/// snapshot taken before the copy began, is it moved to its final name and a
/// document record written. `workingFingerprint` is always computed from the
/// copy itself, and `sourceFingerprint` is set equal to it rather than being
/// re-read from the source a second time — see `PhotoDocument.sourceFingerprint`
/// for why that's the correct semantics, not a shortcut. A Swift error or
/// cancellation thrown anywhere in that sequence removes the partial copy
/// and its directory before rethrowing.
///
/// A hard process kill can still leave an orphaned, uncommitted copy on disk
/// between the rename and the record write. `loadDocument` never treats such
/// a copy as a document (there is no record for it), and
/// `reconcileOrphanedImports()` reclaims it. Both `importCopy` and
/// `reconcileOrphanedImports` hold the same root-level `flock` (see
/// `RootImportLock`) for their entire duration, which is what makes it safe
/// for a *different* `PhotoDocumentStore` instance — in this process or
/// another — to call either one against the same `rootURL` without racing:
/// the kernel, not any in-memory or time-based bookkeeping, is the
/// arbiter of "is an import still running here."
///
/// Sidecar reads/writes are delegated to `FileSidecarRepository` — the same
/// atomic-write, schema-gated, quarantine-on-corruption codec the full
/// library uses — so this store does not duplicate that format.
public actor PhotoDocumentStore {
    private static let documentsDirectoryName = "Documents"
    private static let recordsDirectoryName = "Records"
    private static let sidecarsDirectoryName = "Sidecars"
    private static let pendingLocksDirectoryName = "PendingLocks"
    private static let activePointerFilename = "ActiveDocument.json"
    private static let importingFilename = ".importing"
    /// Name of the root-level lock file. Not `private` so tests can acquire
    /// or contend for the same lock directly — the mutual-exclusion contract
    /// is defined entirely by this on-disk lock, not by any in-memory actor
    /// state, which is what lets a second store instance (or process)
    /// reason about it correctly. Lives directly under `rootURL`, alongside
    /// but outside `Documents/`, so it is never itself mistaken for an
    /// imported document by `reconcileOrphanedImports`.
    static let importLockFilename = ".photo-document-import.lock"
    /// Bound on how much of each file is held in memory at once while
    /// verifying a copy — the files being compared can be tens of megabytes.
    private static let verificationChunkByteCount = 1 << 20 // 1 MiB

    private let rootURL: URL
    private let fileManager: FileManager
    private let copyFile: @Sendable (URL, URL) throws -> Void
    private let checkCancellation: @Sendable () throws -> Void
    private let writeRecordData: @Sendable (Data, URL, FileManager) throws -> Void
    /// For the sidecars in the source folders. The library service writes
    /// ratings, flags and keywords to them, and this store writes edits.
    nonisolated let sidecarLocks = SidecarLocks()
    /// Set by the library service. Knows the rating, flag and keywords of an
    /// App copy after its damaged edit file has been set aside.
    nonisolated let libraryIndex = OSAllocatedUnfairLock<PhotoIndexStore?>(initialState: nil)

    /// Keeps a failed rebuild from being retried as a partial first save. The
    /// sidecar has the rating, flag and keywords from before the file was moved,
    /// because the library takes a missing file as none.
    private var pendingSidecarRecoveries: [UUID: (error: SidecarError, sidecar: PhotoSidecar)] = [:]
    /// In-memory lifecycle of every receipt `openInPlace`/`importCopy` has
    /// minted in *this* actor instance's lifetime. Backs
    /// `rollbackNewDocument(_:)`'s single-use, unforgeable-receipt
    /// contract — see `PhotoDocumentCreation`. This is a fast, in-process
    /// cache only: the durable source of truth for "was this creation ever
    /// finished?" across a process crash is the `.pending`/`.committed`
    /// state written into the record itself (see `PhotoDocumentRecord
    /// .lifecycleState`) and reconciled by `reconcileOrphanedImports
    /// (activePointer:)` on the next launch.
    private enum CreationState {
        case pending
        case finalized
        case rolledBack
    }
    private var creationStates: [UUID: CreationState] = [:]

    /// Per-document crash-released leases (see `PendingLock`) held by
    /// creations *this actor instance* minted, from the moment
    /// `openInPlace`/`importCopy` returns until `finalizeCreation(_:)`
    /// durably commits or `rollbackNewDocument(_:)` fully cleans up.
    /// Deliberately spans multiple actor method calls — unlike
    /// `RootImportLock`, which is acquired and released within a single
    /// call — because the caller (`PhotoDocumentEditor`) does real
    /// off-actor work (metadata decode, adjustments load, flushing the
    /// previously-open document) between minting a creation and finalizing
    /// or rolling it back, and a *different* store instance's
    /// `reconcileOrphanedImports` must not be able to delete the pending
    /// creation out from under that in-flight work. `PendingLock` is a
    /// class specifically so a value here, once dropped (receipt consumed,
    /// or this actor itself deallocated without ever finalizing — the
    /// closest a single test process can get to simulating another
    /// process's crash), closes its file descriptor and lets the kernel
    /// release the underlying `flock` on its own.
    private var pendingLeases: [UUID: PendingLock] = [:]

    /// Test-only: force-releases every per-document lease this instance is
    /// currently holding, without finalizing or rolling back the
    /// underlying creations. Simulates the *lease-release* side effect of
    /// a real process crash directly, rather than requiring a test to
    /// deallocate this whole actor instance and hope its `deinit` (and the
    /// cascading `PendingLock.deinit`s) has actually run before the "next
    /// launch" store instance it constructs afterward — in a `-Onone`
    /// debug build, a local variable's storage can validly stay alive
    /// until the end of its lexical scope for debuggability, not just its
    /// last textual use, so `someStore = nil` earlier in a test function
    /// is not a reliable way to force this. Not `private` for the same
    /// reason `importLockFilename` above isn't — this is a deliberate test
    /// seam, not a defect in the visibility gating everywhere else in this
    /// type.
    func releaseAllPendingLeasesForTesting() {
        for (_, lease) in pendingLeases { lease.release() }
        pendingLeases.removeAll()
    }

    public init(
        rootURL: URL,
        fileManager: FileManager = .default,
        copyFile: (@Sendable (URL, URL) throws -> Void)? = nil,
        checkCancellation: @escaping @Sendable () throws -> Void = { try Task.checkCancellation() },
        writeRecordData: (@Sendable (Data, URL, FileManager) throws -> Void)? = nil
    ) {
        self.rootURL = rootURL
        self.fileManager = fileManager
        self.copyFile = copyFile ?? { source, destination in
            try FileManager.default.copyItem(at: source, to: destination)
        }
        self.checkCancellation = checkCancellation
        self.writeRecordData = writeRecordData ?? { data, url, fileManager in
            try AtomicFileWriter.write(data, to: url, fileManager: fileManager)
        }
    }

    /// Opens `sourceURL` in place. The RAW is only ever read: adjustments are
    /// saved to a sidecar next to the document record, never back to the
    /// source file. Never creates anything under `Documents/`, so it neither
    /// needs nor takes the root import lock.
    ///
    /// Returns a `PhotoDocumentCreation`, not a bare `PhotoDocument` — see
    /// that type's documentation for why.
    public func openInPlace(_ sourceURL: URL, bookmarkData: Data?) throws -> PhotoDocumentCreation {
        let id = UUID()
        // Acquired before anything else, and held (via `pendingLeases`)
        // past this method's return — see that property's documentation.
        let lease = try PendingLock.acquire(at: pendingLockURL(for: id), fileManager: fileManager)
        do {
            // Single identity transaction, same shape as
            // `relinkInPlaceDocument`: `sourceURL` is opened exactly once;
            // both the sampled `FileFingerprint` and the full-content
            // digest come from that one file descriptor, and its identity
            // is `fstat`-ed both before the read starts and again right
            // after it finishes — a change to the file mid-read (even one
            // that never touches the path, e.g. an in-place write to the
            // same inode) throws rather than silently committing a
            // fingerprint/digest pair that describes bytes that no longer
            // exist.
            let (fingerprint, digest) = try fingerprintAndDigest(forFileAt: sourceURL)
            let document = PhotoDocument(
                id: id,
                storageMode: .inPlace,
                workingURL: sourceURL,
                sourceURL: sourceURL,
                sourceBookmarkData: bookmarkData,
                sourceFingerprint: fingerprint,
                workingFingerprint: fingerprint,
                contentDigestSHA256: digest
            )
            try writeRecord(document, lifecycleState: .pending)
            pendingLeases[id] = lease
            return mintCreation(for: document)
        } catch {
            lease.release()
            throw error
        }
    }

    /// Returns an existing committed in-place document for the same
    /// reachable source file, if one is already known to the store. Used by
    /// the multi-source library grid: tapping the same external RAW again
    /// must reopen the document whose sidecar holds the user's edits, not
    /// mint a new neutral document every time.
    ///
    /// Identity is deliberately stricter than just the path: the current
    /// file's sampled fingerprint and full-content digest must still match
    /// the record that would be reused. If the external RAW changed in
    /// place, this returns `nil` and the caller can create a fresh document
    /// rather than applying stale adjustments to different bytes.
    public func committedInPlaceDocument(
        matching sourceURL: URL, indexedPhotoID: PhotoID? = nil, includesUnbound: Bool = true
    ) throws -> PhotoDocument? {
        let matches = try matchingInPlaceDocuments(sourceURL).filter {
            $0.indexedPhotoID.map { $0 == indexedPhotoID } ?? includesUnbound
        }
        guard !matches.isEmpty else { return nil }

        return matches
            .map { document in
                // This lookup only ranks candidates. Let the actual open
                // surface corruption rather than moving a sidecar here.
                let sidecar = try? sidecarRepository(documentID: document.id, quarantinesCorruptSidecars: false)
                    .loadSidecar(for: PhotoID(document.id))
                return (
                    document: document,
                    hasSavedAdjustments: !(sidecar?.adjustments.isNeutral ?? true),
                    modifiedAt: sidecar?.modifiedAt
                )
            }
            .sorted { lhs, rhs in
                if lhs.hasSavedAdjustments != rhs.hasSavedAdjustments {
                    return lhs.hasSavedAdjustments && !rhs.hasSavedAdjustments
                }
                switch (lhs.modifiedAt, rhs.modifiedAt) {
                case let (left?, right?) where left != right:
                    return left > right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.document.id.uuidString < rhs.document.id.uuidString
                }
            }
            .first?
            .document
    }

    private func matchingInPlaceDocuments(_ sourceURL: URL, unboundOnly: Bool = false) throws -> [PhotoDocument] {
        let normalized = sourceURL.standardizedFileURL
        let candidates = try committedDocuments().documents.filter {
            (!unboundOnly || $0.indexedPhotoID == nil) &&
            $0.storageMode == .inPlace && ($0.sourceURL.standardizedFileURL == normalized
                || $0.workingURL.standardizedFileURL == normalized)
        }
        guard !candidates.isEmpty else { return [] }
        let (fingerprint, digest) = try fingerprintAndDigest(forFileAt: sourceURL)
        return candidates.filter {
            $0.sourceFingerprint == fingerprint && $0.workingFingerprint == fingerprint
                && ($0.contentDigestSHA256 == nil || $0.contentDigestSHA256 == digest)
        }
    }

    // Unindexed documents keep their local sidecars. Indexed documents use
    // the same portable repository as the library, with IndexedEdits as a
    // fallback when a portable write is denied.
    private var indexedEditsRepository: FileSidecarRepository {
        FileSidecarRepository(
            libraryRootURL: rootURL.appendingPathComponent("IndexedEdits", isDirectory: true),
            fileManager: fileManager,
            quarantinesCorruptSidecars: false
        )
    }

    private struct IndexedSource {
        let id: PhotoID
        let fingerprint: FileFingerprint
        let binding: IndexedSourceBinding
        let root: URL

        init(photo: PhotoAsset, root: URL) {
            id = photo.id
            fingerprint = photo.fingerprint
            binding = IndexedSourceBinding(relativePath: photo.relativePath, libraryID: photo.libraryID,
                                           variantOf: photo.variantOf)
            self.root = root
        }

        init(record: PhotoDocumentRecord, id: PhotoID, binding: IndexedSourceBinding) throws {
            // Recover the root from the resolved RAW URL so a moved mount
            // point does not give a bound document a second sidecar.
            let components = binding.relativePath.split(separator: "/").map(String.init)
            let url = record.workingURL.standardizedFileURL
            guard !components.isEmpty, url.pathComponents.suffix(components.count).elementsEqual(components) else {
                throw SidecarError.sourceMismatch
            }
            self.id = id
            fingerprint = record.workingFingerprint
            self.binding = binding
            root = components.reduce(url) { parent, _ in parent.deletingLastPathComponent() }
        }

        var url: URL { root.appendingPathComponent(binding.relativePath) }

        func validateRAW() throws {
            guard try FingerprintCalculator.fingerprint(forFileAt: url) == fingerprint else {
                throw SidecarError.sourceMismatch
            }
        }
    }

    fileprivate struct IndexedSourceBinding: Codable, Equatable {
        let relativePath: String
        let libraryID: LibraryID?
        let variantOf: PhotoID?
    }

    private struct IndexedSidecars {
        let repository: FileSidecarRepository
        let portable: PhotoSidecar?
        let local: PhotoSidecar?
    }

    private enum ReadOnlySourceKey: Hashable {
        case library(LibraryID)
        case legacyRoot(URL)
    }

    private let readOnlyNotices = AsyncStream<URL>.makeStream()
    private var reportedReadOnlySources: Set<ReadOnlySourceKey> = []

    /// Emits once per source per app session, after a successful local save.
    public nonisolated var indexedReadOnlySaveNotices: AsyncStream<URL> { readOnlyNotices.stream }

    private func readIndexedSidecars(for source: IndexedSource) throws -> IndexedSidecars {
        let portable = FileSidecarRepository(
            libraryRootURL: source.root, fileManager: fileManager, quarantinesCorruptSidecars: false
        )
        let local = indexedEditsRepository
        return IndexedSidecars(
            repository: portable,
            portable: try portable.loadSidecar(for: source.id, matching: source.fingerprint),
            local: local.isAvailable ? try local.loadSidecar(for: source.id, matching: source.fingerprint) : nil
        )
    }

    func indexedFallbackEditState(for photo: PhotoAsset, libraryRoot: URL) throws -> PhotoSidecar? {
        // The scanner just fingerprinted the RAW. With no local file it can
        // project the portable sidecar directly.
        guard fileManager.fileExists(atPath: indexedEditsRepository.sidecarURL(for: photo.id).path) else { return nil }
        let source = IndexedSource(photo: photo, root: libraryRoot)
        return try resolveIndexedEdits(for: source, copies: readIndexedSidecars(for: source), migrateDocuments: false)
    }

    func prepareIndexedEdits(for photo: PhotoAsset, libraryRoot: URL) throws -> PhotoSidecar {
        let source = IndexedSource(photo: photo, root: libraryRoot)
        try source.validateRAW()
        return try resolveIndexedEdits(for: source, copies: readIndexedSidecars(for: source))
    }

    /// Uses the same edit precedence as opening the photo, without writing
    /// back sidecars, migrating bindings, or quarantining source metadata.
    public func readIndexedAdjustments(for photo: PhotoAsset, libraryRoot: URL) throws -> PhotoAdjustments {
        let source = IndexedSource(photo: photo, root: libraryRoot)
        try source.validateRAW()
        return try resolveIndexedEdits(
            for: source, copies: readIndexedSidecars(for: source), allowsWriteback: false
        ).adjustments
    }

    private func resolveIndexedEdits(
        for source: IndexedSource, copies: IndexedSidecars, migrateDocuments: Bool = true,
        allowsWriteback: Bool = true
    ) throws -> PhotoSidecar {
        if let local = copies.local {
            if let portable = copies.portable,
               try !isNewer(local, in: indexedEditsRepository, than: portable, in: copies.repository) {
                return portable
            }
            guard allowsWriteback else { return local }
            let promoted = portableEdits(from: local, for: source, portable: copies.portable)
            do {
                try writePortable(promoted, for: source, copies: copies, backingUp: true)
            } catch let error as SidecarError where error.isReadOnlyWrite {
                return local
            }
            let localURL = indexedEditsRepository.sidecarURL(for: source.id)
            try fileManager.moveItem(at: localURL, to: backupURL(for: localURL))
            return promoted
        }

        if migrateDocuments, source.binding.variantOf == nil {
            let documents = try matchingInPlaceDocuments(source.url, unboundOnly: true)
            if !documents.isEmpty {
                return try resolveLegacyDocumentEdits(
                    documents, for: source, copies: copies, allowsWriteback: allowsWriteback
                )
            }
        }
        return try copies.portable
            ?? untouchedSidecar(for: source, in: copies.repository, movesDamagedManifest: allowsWriteback)
    }

    /// What a photo without any edit file has.
    private func untouchedSidecar(
        for source: IndexedSource, in repository: FileSidecarRepository, movesDamagedManifest: Bool
    ) throws -> PhotoSidecar {
        let manifest = try repository.loadManifest(quarantinesCorruption: movesDamagedManifest)
        let policy = manifest?.record(for: source.id)?.effectiveRawRenderingCompatibility
            ?? Self.defaultRawRenderingCompatibility(for: source.url)
        return PhotoSidecar(
            photoID: source.id, sourceRelativePath: source.binding.relativePath, sourceFingerprint: source.fingerprint,
            adjustments: .neutral(using: policy), modifiedAt: .distantPast, variantOf: source.binding.variantOf
        )
    }

    private func resolveLegacyDocumentEdits(
        _ documents: [PhotoDocument], for source: IndexedSource, copies: IndexedSidecars, allowsWriteback: Bool
    ) throws -> PhotoSidecar {
        var candidates: [(sidecar: PhotoSidecar, date: Date)] = []
        if let portable = copies.portable {
            candidates.append((portable, try modificationDate(of: portable, in: copies.repository)))
        }
        for document in documents {
            let repository = try sidecarRepository(documentID: document.id, quarantinesCorruptSidecars: false)
            guard let sidecar = try repository.loadSidecar(for: PhotoID(document.id), matching: source.fingerprint)
            else { continue }
            candidates.append((sidecar, try modificationDate(of: sidecar, in: repository)))
        }
        candidates.sort {
            $0.sidecar.modifiedAt == $1.sidecar.modifiedAt
                ? $0.date > $1.date : $0.sidecar.modifiedAt > $1.sidecar.modifiedAt
        }
        guard let winner = candidates.first?.sidecar else {
            return try resolveIndexedEdits(
                for: source, copies: copies, migrateDocuments: false, allowsWriteback: allowsWriteback
            )
        }
        guard allowsWriteback else { return winner }
        var ids: Set<UUID> = []
        var sidecar = portableEdits(from: winner, for: source, portable: copies.portable)
        sidecar.snapshots = candidates.flatMap { $0.sidecar.snapshots }.filter { ids.insert($0.id).inserted }
        if sidecar != copies.portable {
            try persistIndexedEdits(sidecar, for: source, copies: copies, backingUp: true)
        }
        for document in documents {
            _ = try writeIndexedBinding(document.id, to: source)
        }
        return sidecar
    }

    private func modificationDate(of sidecar: PhotoSidecar, in repository: FileSidecarRepository) throws -> Date {
        let attributes = try fileManager.attributesOfItem(atPath: repository.sidecarURL(for: sidecar.photoID).path)
        return attributes[.modificationDate] as? Date ?? sidecar.modifiedAt
    }

    private func isNewer(
        _ local: PhotoSidecar, in localRepository: FileSidecarRepository,
        than portable: PhotoSidecar, in portableRepository: FileSidecarRepository
    ) throws -> Bool {
        if local.modifiedAt != portable.modifiedAt { return local.modifiedAt > portable.modifiedAt }
        return try modificationDate(of: local, in: localRepository) > modificationDate(of: portable, in: portableRepository)
    }

    private func portableEdits(from sidecar: PhotoSidecar, for source: IndexedSource, portable: PhotoSidecar?) -> PhotoSidecar {
        var updated = sidecar
        updated.photoID = source.id
        updated.sourceRelativePath = source.binding.relativePath
        updated.variantOf = source.binding.variantOf
        // Curation has its own write path and always lives on the source.
        if let portable { updated.curation = portable.curation }
        return updated
    }

    private func backupURL(for url: URL) -> URL {
        url.appendingPathExtension(UUID().uuidString).appendingPathExtension("backup")
    }

    private func writePortable(
        _ sidecar: PhotoSidecar, for source: IndexedSource, copies: IndexedSidecars, backingUp: Bool
    ) throws {
        try sidecarLocks.withLock(source.id) {
            try writeLockedPortable(sidecar, for: source, copies: copies, backingUp: backingUp)
        }
    }

    private func writeLockedPortable(
        _ sidecar: PhotoSidecar, for source: IndexedSource, copies: IndexedSidecars, backingUp: Bool
    ) throws {
        let repository = copies.repository
        var sidecar = sidecar
        // A rating can have been written since `copies` was read.
        let latest = try repository.loadSidecar(for: source.id, matching: source.fingerprint)
        try sidecarLocks.refuseDeleted(source.id, existing: latest)
        if let latest { sidecar.curation = latest.curation }
        if copies.portable == nil || backingUp {
            // A first scan may have been read-only. Publish its identity
            // before the edit so a fresh Mac scan can discover that edit.
            let existing = try repository.loadManifest()
            if let libraryID = source.binding.libraryID, let existing, existing.libraryID != libraryID {
                throw SidecarError.sourceMismatch
            }
            if existing?.record(for: source.id) == nil {
                if source.binding.variantOf == nil, existing?.record(atRelativePath: source.binding.relativePath) != nil {
                    throw SidecarError.sourceMismatch
                }
                var manifest = existing ?? LibraryManifest(libraryID: source.binding.libraryID ?? LibraryID())
                manifest.upsert(PhotoRecord(
                    photoID: source.id, relativePath: source.binding.relativePath, fingerprint: source.fingerprint,
                    variantOf: source.binding.variantOf,
                    rawRenderingCompatibility: Self.defaultRawRenderingCompatibility(for: source.url)
                ))
                try repository.write(manifest: manifest)
            }
        }
        if backingUp, copies.portable != nil {
            let url = repository.sidecarURL(for: source.id)
            do {
                try AtomicFileWriter.write(try Data(contentsOf: url), to: backupURL(for: url), fileManager: fileManager)
            } catch let error as AtomicWriteError {
                throw SidecarError.write(error)
            }
        }
        try repository.write(sidecar: sidecar)
    }

    private func persistIndexedEdits(
        _ sidecar: PhotoSidecar, for source: IndexedSource, copies: IndexedSidecars,
        backingUp: Bool = false, keepPreviousFallback: Bool = false
    ) throws {
        do {
            try writePortable(sidecar, for: source, copies: copies, backingUp: backingUp)
        } catch let error as SidecarError where error.isReadOnlyWrite {
            if keepPreviousFallback {
                let url = indexedEditsRepository.sidecarURL(for: source.id)
                try AtomicFileWriter.write(try Data(contentsOf: url), to: backupURL(for: url), fileManager: fileManager)
            }
            try writeFallback(sidecar, for: source)
            reportReadOnlySave(of: source)
        }
    }

    /// Keeps edits on the iPad that the folder refused.
    private func writeFallback(_ sidecar: PhotoSidecar, for source: IndexedSource) throws {
        let local = indexedEditsRepository
        try fileManager.createDirectory(at: local.libraryRootURL, withIntermediateDirectories: true)
        try local.write(sidecar: sidecar)
    }

    private func reportReadOnlySave(of source: IndexedSource) {
        let root = source.root.standardizedFileURL
        let key = source.binding.libraryID.map(ReadOnlySourceKey.library) ?? .legacyRoot(root)
        if reportedReadOnlySources.insert(key).inserted { readOnlyNotices.continuation.yield(root) }
    }

    public func bindDocument(_ documentID: UUID, to photo: PhotoAsset, libraryRoot: URL) throws -> PhotoDocument {
        try writeIndexedBinding(documentID, to: IndexedSource(photo: photo, root: libraryRoot), migrateEdits: true)
    }

    private func writeIndexedBinding(
        _ documentID: UUID, to source: IndexedSource, migrateEdits: Bool = false
    ) throws -> PhotoDocument {
        var record = try loadRecord(id: documentID)
        guard record.storageMode == .inPlace,
              record.workingURL.standardizedFileURL.path == source.url.standardizedFileURL.path,
              record.workingFingerprint == source.fingerprint,
              record.indexedPhotoID == nil || record.indexedPhotoID == source.id else {
            throw SidecarError.sourceMismatch
        }
        if migrateEdits, record.indexedPhotoID == nil {
            try source.validateRAW()
            _ = try resolveIndexedEdits(for: source, copies: readIndexedSidecars(for: source))
        }
        if record.indexedPhotoID != source.id || record.indexedSourceBinding != source.binding {
            record.indexedPhotoID = source.id
            record.indexedSourceBinding = source.binding
            try writeRecordData(try SidecarCoding.encode(record), recordURL(for: documentID), fileManager)
        }
        return resolvedDocument(from: record)
    }

    private func indexedSource(for record: PhotoDocumentRecord, id: PhotoID) throws -> IndexedSource {
        if let binding = record.indexedSourceBinding {
            return try IndexedSource(record: record, id: id, binding: binding)
        }
        // Earlier builds persisted only the indexed ID. Its IndexedEdits
        // sidecar supplies the relative path until the document is rebound.
        guard indexedEditsRepository.isAvailable,
              let legacy = try indexedEditsRepository.loadSidecar(for: id, matching: record.workingFingerprint) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let binding = IndexedSourceBinding(relativePath: legacy.sourceRelativePath, libraryID: nil, variantOf: legacy.variantOf)
        let source = try IndexedSource(record: record, id: id, binding: binding)
        // Keep the recovered binding readable after promotion archives the
        // IndexedEdits file. Saving this record does not change either sidecar.
        var upgraded = record
        upgraded.indexedSourceBinding = binding
        try writeRecordData(try SidecarCoding.encode(upgraded), recordURL(for: record.id), fileManager)
        return source
    }

    func saveIndexedAdjustments(
        _ adjustments: PhotoAdjustments, for photo: PhotoAsset, libraryRoot: URL
    ) throws -> PhotoSidecar {
        try updateIndexedEdits(for: IndexedSource(photo: photo, root: libraryRoot)) {
            $0.updating(adjustments: adjustments)
        }
    }

    func saveIndexedSnapshots(
        _ snapshots: [EditSnapshot], for photo: PhotoAsset, libraryRoot: URL
    ) throws -> PhotoSidecar {
        try updateIndexedEdits(for: IndexedSource(photo: photo, root: libraryRoot)) {
            $0.updating(snapshots: snapshots, modifiedAt: Date())
        }
    }

    private func updateIndexedEdits(
        for source: IndexedSource, migrateDocuments: Bool = true, updating: (PhotoSidecar) -> PhotoSidecar
    ) throws -> PhotoSidecar {
        try source.validateRAW()
        let current = try resolveIndexedEdits(
            for: source, copies: readIndexedSidecars(for: source), migrateDocuments: migrateDocuments
        )
        let copies = try readIndexedSidecars(for: source)
        let updated = portableEdits(from: updating(current), for: source, portable: copies.portable)
        try persistIndexedEdits(
            updated, for: source, copies: copies, keepPreviousFallback: copies.local.map { $0 != current } ?? false
        )
        return updated
    }

    /// Moves the damaged edit files of a photo in a connected folder to
    /// `quarantine/`. Only for a caller that tells the user: until then the
    /// file has to stay in place.
    ///
    /// Returns the error that says so, or `nil` when nothing is damaged, for
    /// example because another save has replaced the file. Throws when a file
    /// cannot be moved, as in a read-only folder, or cannot be replaced. Every
    /// file is in its old place then.
    ///
    /// - Parameters:
    ///   - photo: As the index knows it. Its rating, flag and keywords go to
    ///     the new file, or the next scan would take their absence as a choice.
    ///   - state: The edits on screen, when the photo is open.
    public func setAsideDamagedEdits(
        of photo: PhotoAsset, libraryRoot: URL,
        replacingWith state: (adjustments: PhotoAdjustments, snapshots: [EditSnapshot])? = nil
    ) throws -> SidecarError? {
        let source = IndexedSource(photo: photo, root: libraryRoot)
        try source.validateRAW()
        let folder = FileSidecarRepository(libraryRootURL: libraryRoot, fileManager: fileManager)
        let fallback = FileSidecarRepository(
            libraryRootURL: indexedEditsRepository.libraryRootURL, fileManager: fileManager
        )
        return try sidecarLocks.withLock(source.id) {
            var moved: [(from: URL, to: URL, error: SidecarError)] = []
            func load(from repository: FileSidecarRepository) throws -> PhotoSidecar? {
                do {
                    return try repository.loadSidecar(for: source.id, matching: source.fingerprint)
                } catch let error as SidecarError {
                    guard case .corruptSidecar(_, let place?, _) = error else { throw error }
                    moved.append((repository.sidecarURL(for: source.id), URL(fileURLWithPath: place), error))
                    return nil
                }
            }
            do {
                let local = fallback.isAvailable ? try load(from: fallback) : nil
                let portable = try load(from: folder)
                guard let last = moved.last else { return nil }

                let curation = PhotoCuration(rating: photo.rating, flag: photo.flag, keywords: photo.keywords)
                // Without a sidecar, a virtual copy counts as deleted.
                let needsPlaceholder = portable == nil && (!curation.isNeutral || photo.variantOf != nil)
                guard state != nil || needsPlaceholder else { return last.error }
                var sidecar: PhotoSidecar
                if let portable {
                    sidecar = portable
                } else {
                    sidecar = try untouchedSidecar(for: source, in: folder, movesDamagedManifest: true)
                    sidecar.curation = curation
                }
                if let state {
                    sidecar = sidecar.updating(adjustments: state.adjustments).updating(snapshots: state.snapshots)
                } else {
                    // Older than any edits that the iPad still has.
                    sidecar.modifiedAt = Date(timeIntervalSince1970: 0)
                }
                let copies = IndexedSidecars(repository: folder, portable: portable, local: local)
                do {
                    try writeLockedPortable(sidecar, for: source, copies: copies, backingUp: false)
                } catch let error as SidecarError where error.isReadOnlyWrite && (state != nil || local == nil) {
                    try writeFallback(sidecar, for: source)
                    if state != nil { reportReadOnlySave(of: source) }
                }
                return last.error
            } catch {
                // As it was, so that the next attempt starts from the same place.
                for file in moved where !fileManager.fileExists(atPath: file.from.path) {
                    try? fileManager.moveItem(at: file.to, to: file.from)
                }
                throw error
            }
        }
    }

    /// Copies `sourceURL` into App storage. See the type documentation for
    /// the copy → verify → commit sequence and what happens if any step
    /// fails, the source changes mid-import, or the process is killed or the
    /// calling task cancelled. Cancellation is checked before the copy
    /// begins, right after it returns, on every chunk of the full-content
    /// comparison, right after that comparison passes, before the copy is
    /// moved to its final name, and before the record is committed — a
    /// cancellation caught at any of those points is cleaned up exactly like
    /// any other thrown error.
    ///
    /// Throws `PhotoDocumentError.importInProgress`, making no changes at
    /// all, if another import or a reconciliation pass already holds the
    /// root import lock.
    ///
    /// Returns a `PhotoDocumentCreation`, not a bare `PhotoDocument` — see
    /// that type's documentation for why.
    public func importCopy(of sourceURL: URL, bookmarkData: Data?) throws -> PhotoDocumentCreation {
        let id = UUID()
        // Acquired *before* the root import lock, and held (via
        // `pendingLeases`) past this method's return — see that
        // property's and `PendingLock`'s documentation for why this
        // ordering (lease, then root lock) is fixed everywhere both are
        // needed, to avoid a deadlock against `reconcileOrphanedImports`.
        let lease = try PendingLock.acquire(at: pendingLockURL(for: id), fileManager: fileManager)

        let lock: RootImportLock
        do {
            lock = try RootImportLock.acquire(at: importLockURL, fileManager: fileManager)
        } catch {
            lease.release()
            throw error
        }
        defer { lock.release() }

        let directory = documentsDirectoryURL.appendingPathComponent(id.uuidString, isDirectory: true)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

            let destination = directory.appendingPathComponent(sourceURL.lastPathComponent)
            let temporary = directory.appendingPathComponent(Self.importingFilename)

            let preCopySnapshot = try sourceSnapshot(at: sourceURL)
            try checkCancellation()
            try copyFile(sourceURL, temporary)
            try checkCancellation()

            // Computes the copy's full-content digest as a side effect of
            // the same byte-for-byte comparison already required to prove
            // the copy matches the source — see
            // `contentsAreIdenticalComputingDigest`.
            let (identical, digest) = try contentsAreIdenticalComputingDigest(sourceURL, temporary)
            guard identical, let digest else {
                throw PhotoDocumentError.copyVerificationFailed
            }
            try checkCancellation()

            // The source must still be the same file it was when the copy
            // started, or the copy just verified above may no longer
            // describe it. Checked once more, right after every byte has
            // been read from the source, rather than continuously — see
            // `SourceSnapshot`.
            let finalSnapshot = try sourceSnapshot(at: sourceURL)
            guard preCopySnapshot == finalSnapshot else {
                throw PhotoDocumentError.sourceModifiedDuringImport
            }

            // Computed once, from the copy itself — never re-read from the
            // source. `sourceFingerprint` is set equal to it deliberately:
            // the copy has just been proven byte-identical to the source as
            // of `finalSnapshot`, so a second, independent read of the
            // source here would only reopen the exact TOCTOU window
            // `finalSnapshot` exists to close, for a value guaranteed to
            // match anyway. See `PhotoDocument.sourceFingerprint`.
            let workingFingerprint = try FingerprintCalculator.fingerprint(forFileAt: temporary)
            let sourceFingerprint = workingFingerprint

            try checkCancellation()
            try fileManager.moveItem(at: temporary, to: destination)

            let document = PhotoDocument(
                id: id,
                storageMode: .appCopy,
                workingURL: destination,
                sourceURL: sourceURL,
                sourceBookmarkData: bookmarkData,
                sourceFingerprint: sourceFingerprint,
                workingFingerprint: workingFingerprint,
                contentDigestSHA256: digest
            )
            try checkCancellation()
            try writeRecord(document, lifecycleState: .pending)
            pendingLeases[id] = lease
            return mintCreation(for: document)
        } catch {
            // Best-effort: if this can't fully clean up (e.g. a permissions
            // problem), the directory is left behind. It is still safe from
            // `reconcileOrphanedImports()` mistaking it for something else,
            // since that call cannot even start until this method's `defer`
            // above has released the lock.
            try? fileManager.removeItem(at: directory)
            lease.release()
            throw error
        }
    }

    public func loadDocument(id: UUID) throws -> PhotoDocument {
        let record = try loadRecord(id: id)
        if record.storageMode == .appCopy, record.workingPathComponents == nil {
            return try migrateLegacyAppCopyRecordIfPossible(record)
        }
        return resolvedDocument(from: record)
    }

    /// Atomically rewrites a document's `sourceBookmarkData` — used to
    /// persist a refreshed bookmark after restoring an `.inPlace` document
    /// finds the saved one stale (macOS/iOS ask for the bookmark to be
    /// regenerated, but the old one still resolves for that one restore),
    /// when the bookmark still resolves to the *same* `workingURL`. Every
    /// other field of the record, including the working location, is left
    /// untouched. When a stale bookmark resolves to a *different* URL, use
    /// `updateInPlaceLocation(newURL:bookmarkData:documentID:)` instead — a
    /// bookmark refresh must never be persisted alongside a working URL
    /// that no longer matches where it actually resolves.
    public func updateSourceBookmark(_ bookmarkData: Data, documentID: UUID) throws {
        var record = try loadRecord(id: documentID)
        record.sourceBookmarkData = bookmarkData
        try writeRecordData(try SidecarCoding.encode(record), recordURL(for: documentID), fileManager)
    }

    /// Atomically moves an `.inPlace` document's persisted location to
    /// `newURL`, together with the bookmark that resolved to it — used when
    /// restoring finds the saved bookmark now resolves somewhere other than
    /// the last persisted `workingURL` (e.g. an external volume remounted
    /// under a new path). `workingURL` and `sourceURL` always move together
    /// for an `.inPlace` document, since they are the same file; this never
    /// leaves a fresh bookmark recorded alongside a stale working URL, or
    /// vice versa. Fingerprints are untouched — the file's *content*
    /// identity has not changed, only where it currently resolves.
    public func updateInPlaceLocation(
        newURL: URL,
        bookmarkData: Data,
        documentID: UUID,
        contentDigestSHA256: String? = nil
    ) throws {
        var record = try loadRecord(id: documentID)
        record.workingURL = newURL
        record.sourceURL = newURL
        record.sourceBookmarkData = bookmarkData
        if let contentDigestSHA256 {
            record.contentDigestSHA256 = contentDigestSHA256
        }
        try writeRecordData(try SidecarCoding.encode(record), recordURL(for: documentID), fileManager)
    }

    /// Re-links an existing `.inPlace` document to `candidateURL` — used
    /// when its bookmark can no longer be resolved (missing, or itself
    /// unreadable) and the user has picked what they believe is the same
    /// file again from Files. `resolvedBookmarkURL` is where a *fresh*
    /// bookmark minted from `candidateURL` (by the caller, immediately
    /// beforehand) actually resolves back to — passed in rather than
    /// re-resolved here because only the caller has the security-scoped
    /// bookmark machinery to do that.
    ///
    /// This is a single identity transaction, not a sequence of
    /// independent checks a swap could slip between:
    ///
    /// 1. `candidateURL` is opened exactly once. Every fact used below —
    ///    the full-content SHA-256, the legacy sampled-fingerprint
    ///    fallback, and the identity re-checked at the end — comes from
    ///    that one open file descriptor, via `fstat(2)`, never a second
    ///    independent open.
    /// 2. The digest is compared against `contentDigestSHA256` (full
    ///    guarantee) or, for a legacy record with none, the sampled
    ///    `sourceFingerprint` — but *only* when `candidateURL` is small
    ///    enough (`FingerprintCalculator.wholeFileThreshold`) that the
    ///    sample is actually a full-file hash; a larger legacy-record
    ///    candidate throws `RelinkError.legacyFullDigestUnavailable`
    ///    rather than accepting a guarantee weaker than the user has any
    ///    way to know about.
    /// 3. Immediately before commit, both `candidateURL` and
    ///    `resolvedBookmarkURL` are `stat(2)`-ed again and their device,
    ///    inode, size, modification time, and status-change time must all
    ///    match what was captured from the open descriptor in step 1 — a
    ///    swap of either path between the read and the commit, or a
    ///    bookmark that resolves to a different file than the one just
    ///    verified, is caught here.
    ///
    /// On any mismatch at any step, nothing is changed — the existing
    /// record, sidecar, bookmark and working `URL` are left completely
    /// untouched, so a caller can safely let the user try picking again.
    public func relinkInPlaceDocument(
        documentID: UUID,
        candidateURL: URL,
        bookmarkData: Data,
        resolvedBookmarkURL: URL
    ) throws -> PhotoDocument {
        let record = try loadRecord(id: documentID)
        guard record.storageMode == .inPlace else {
            throw RelinkError.notInPlace
        }

        let handle = try FileHandle(forReadingFrom: candidateURL)
        defer { try? handle.close() }
        let openedIdentity = try fileIdentity(fileDescriptor: handle.fileDescriptor)

        // A legacy record's sampled fingerprint is only a genuine
        // full-content guarantee when the whole file fits under
        // `wholeFileThreshold` -- `FingerprintCalculator` hashes the
        // entire file at that size, not just its edges. Accumulated from
        // the same read as the digest below, so there is still only one
        // open of `candidateURL`.
        let needsLegacyFallbackBuffer = record.contentDigestSHA256 == nil
            && openedIdentity.size <= FingerprintCalculator.wholeFileThreshold
        var legacyBuffer: Data? = needsLegacyFallbackBuffer ? Data() : nil

        var hasher = SHA256()
        while true {
            try checkCancellation()
            let chunk = try handle.read(upToCount: Self.verificationChunkByteCount) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            if legacyBuffer != nil { legacyBuffer!.append(chunk) }
        }
        let candidateDigest = Self.hexString(hasher.finalize())

        if let expectedDigest = record.contentDigestSHA256 {
            guard candidateDigest == expectedDigest else {
                throw RelinkError.contentMismatch
            }
        } else if let legacyBuffer {
            let candidateFingerprint = FingerprintCalculator.fingerprint(forData: legacyBuffer)
            guard candidateFingerprint == record.sourceFingerprint else {
                throw RelinkError.fingerprintMismatch
            }
        } else {
            // Legacy record, but too large for the sample to mean
            // anything -- refuse rather than silently under-verify.
            throw RelinkError.legacyFullDigestUnavailable
        }

        // Final identity re-check, right before commit: both the path the
        // user picked and where the fresh bookmark actually resolves must
        // still be the *exact* file (device + inode, not merely a
        // same-looking path) that was opened and hashed above, with
        // nothing about it changed since.
        try checkCancellation()
        let candidateRecheck = try fileIdentity(atPath: candidateURL.path)
        guard candidateRecheck == openedIdentity else {
            throw RelinkError.sourceModifiedDuringRelink
        }
        let resolvedRecheck = try fileIdentity(atPath: resolvedBookmarkURL.path)
        guard resolvedRecheck == openedIdentity else {
            throw RelinkError.bookmarkIdentityMismatch
        }

        try updateInPlaceLocation(
            newURL: candidateURL,
            bookmarkData: bookmarkData,
            documentID: documentID,
            contentDigestSHA256: candidateDigest
        )
        return try loadDocument(id: documentID)
    }

    /// Marks `creation` as kept: the document it produced has been shown to
    /// the user and must never be rolled back after this, even by a caller
    /// that (in error) still holds and reuses the same `PhotoDocumentCreation`
    /// value. Idempotent — finalizing an already-finalized or already-rolled-
    /// back creation does nothing.
    ///
    /// The in-memory receipt only transitions to `.finalized` — and the
    /// creation's per-document lease (see `pendingLeases`) is only
    /// released — *after* the record has been durably rewritten as
    /// `.committed` on disk. Nothing here uses `try?` to swallow that
    /// write: a failure at any step (loading the record, encoding it,
    /// writing it) is reported back as `.retryRequired` rather than
    /// silently treated as success, and the record, receipt, and lease are
    /// all left exactly as they were — safe, and necessary, to call again.
    /// A caller must retain the `PhotoDocumentCreation` and keep retrying
    /// (or eventually roll it back) rather than treating a returned
    /// creation as durably committed on its own; see `PhotoDocumentEditor
    /// .retryFinalizeIfNeeded()`.
    ///
    /// This is what makes the commit crash-durable rather than only living
    /// in this actor's memory: if the process is killed before this call
    /// ever runs (or while its write is in flight), the record stays
    /// `.pending` and the lease stays held (kernel-released automatically
    /// on process death). The *next* launch's `reconcileOrphanedImports
    /// (activePointer:)` finds it, sees whether it matches the durably
    /// persisted active document pointer (moved to it *before* finalize is
    /// even attempted — see `PhotoDocumentEditor.openFreshSelection`), and
    /// promotes or rolls it back accordingly.
    @discardableResult
    public func finalizeCreation(_ creation: PhotoDocumentCreation) -> PhotoDocumentFinalizeOutcome {
        switch creationStates[creation.receipt] {
        case .none:
            return .unknownReceipt
        case .finalized:
            return .alreadyFinalized
        case .rolledBack:
            return .alreadyRolledBack
        case .some(.pending):
            break
        }

        guard var record = try? loadRecord(id: creation.document.id) else {
            return .retryRequired
        }
        record.lifecycleState = .committed
        guard let encoded = try? SidecarCoding.encode(record) else {
            return .retryRequired
        }
        do {
            try writeRecordData(encoded, recordURL(for: creation.document.id), fileManager)
        } catch {
            return .retryRequired
        }

        creationStates[creation.receipt] = .finalized
        pendingLeases.removeValue(forKey: creation.document.id)?.release()
        return .committed
    }

    /// Removes a document this store itself created but that never
    /// finished being shown to the user — e.g. `importCopy`/`openInPlace`
    /// committed successfully, but reading the working file's metadata
    /// right afterward failed.
    ///
    /// Takes the `PhotoDocumentCreation` `openInPlace`/`importCopy` handed
    /// back, not a bare `PhotoDocument` — a caller cannot construct or
    /// otherwise obtain a `PhotoDocumentCreation` for a document it did not
    /// just create (there is no public initializer, and `loadDocument`
    /// returns a plain `PhotoDocument`), so this can never be pointed at
    /// existing user data by accident or misuse. It is also single-use: the
    /// receipt is consumed on the first call, whether that call is this one
    /// or `finalizeCreation(_:)`, so a stale or reused value can never
    /// trigger a second, unintended deletion.
    ///
    /// Removes only what this store wrote for the creation: its record and
    /// sidecar always, and its App-storage copy in `.appCopy` mode only.
    /// Never touches `sourceURL` — an `.inPlace` document's `workingURL`
    /// *is* the external RAW, so rolling one back only removes the record
    /// and sidecar this store created, never the file itself.
    ///
    /// Restoring an *existing* document that then fails to open must never
    /// call this; there is nothing here to roll back, and doing so would
    /// delete real user data — which is exactly what the receipt contract
    /// above prevents even if a caller tried.
    ///
    /// For `.appCopy`, every step — copy, record, sidecar — waits until the
    /// root import lock is actually held before touching anything: a failed
    /// lock acquisition deletes nothing and does not consume the receipt,
    /// so there is never a half state where the record is gone but the copy
    /// (or vice versa) is still on disk. The receipt itself is consumed
    /// only once every applicable step has actually succeeded; if any step
    /// fails, the receipt stays valid and the outcome is `.retryRequired`,
    /// so a caller (or a later `reconcileOrphanedImports(activePointer:)`
    /// pass, via the record's still-`.pending` on-disk state) can safely
    /// retry without risking a double-delete or a lost cleanup.
    @discardableResult
    public func rollbackNewDocument(_ creation: PhotoDocumentCreation) -> PhotoDocumentRollbackReport {
        switch creationStates[creation.receipt] {
        case .none:
            // Should be impossible given the receipt contract (no public
            // initializer, single-use), but never touch disk for a receipt
            // this instance doesn't recognize at all.
            return PhotoDocumentRollbackReport(
                outcome: .unknownReceipt, lock: .notApplicable, record: .notApplicable, sidecar: .notApplicable, copy: .notApplicable
            )
        case .finalized:
            return PhotoDocumentRollbackReport(
                outcome: .alreadyFinalized, lock: .notApplicable, record: .notApplicable, sidecar: .notApplicable, copy: .notApplicable
            )
        case .rolledBack:
            return PhotoDocumentRollbackReport(
                outcome: .alreadyRolledBack, lock: .notApplicable, record: .notApplicable, sidecar: .notApplicable, copy: .notApplicable
            )
        case .some(.pending):
            break
        }

        let document = creation.document
        let recordURL = recordURL(for: document.id)
        let sidecarURL = sidecarsDirectoryURL(documentID: document.id)

        guard document.storageMode == .appCopy else {
            // `.inPlace` never touches `Documents/` or the root lock: only
            // the record and sidecar this store itself wrote are at stake.
            // The record is deleted *last* — see the type documentation on
            // why record-last ordering matters: as long as the record is
            // still on disk (`.pending`), a crash between any two steps
            // here still leaves something for a retry, or a later
            // `reconcileOrphanedImports`, to find and finish.
            let sidecarResult: PhotoDocumentRollbackReport.StepResult = removeAndVerifyGone(at: sidecarURL)
            let recordResult: PhotoDocumentRollbackReport.StepResult =
                sidecarResult == .succeeded ? removeAndVerifyGone(at: recordURL) : .failed

            let cleaned = recordResult == .succeeded && sidecarResult == .succeeded
            if cleaned {
                creationStates[creation.receipt] = .rolledBack
                pendingLeases.removeValue(forKey: document.id)?.release()
            }
            return PhotoDocumentRollbackReport(
                outcome: cleaned ? .cleaned : .retryRequired,
                lock: .notApplicable, record: recordResult, sidecar: sidecarResult, copy: .notApplicable
            )
        }

        guard let lock = try? RootImportLock.acquire(at: importLockURL, fileManager: fileManager) else {
            // Nothing attempted, nothing deleted, receipt still valid.
            return PhotoDocumentRollbackReport(
                outcome: .retryRequired, lock: .failed, record: .notApplicable, sidecar: .notApplicable, copy: .notApplicable
            )
        }
        defer { lock.release() }

        // Deletion order is copy -> sidecar -> record, record always last:
        // as long as the record survives, its still-`.pending` state is
        // what lets a retry (this call again, or a later
        // `reconcileOrphanedImports`) find and finish an interrupted
        // rollback, rather than leaving an orphaned copy or sidecar with
        // nothing left pointing at it. Each step only proceeds if every
        // step before it actually succeeded.
        let copyDirectory = documentsDirectoryURL.appendingPathComponent(document.id.uuidString, isDirectory: true)
        let copyResult: PhotoDocumentRollbackReport.StepResult = removeAndVerifyGone(at: copyDirectory)
        let sidecarResult: PhotoDocumentRollbackReport.StepResult =
            copyResult == .succeeded ? removeAndVerifyGone(at: sidecarURL) : .failed
        let recordResult: PhotoDocumentRollbackReport.StepResult =
            (copyResult == .succeeded && sidecarResult == .succeeded) ? removeAndVerifyGone(at: recordURL) : .failed

        let cleaned = copyResult == .succeeded && sidecarResult == .succeeded && recordResult == .succeeded
        if cleaned {
            creationStates[creation.receipt] = .rolledBack
            pendingLeases.removeValue(forKey: document.id)?.release()
        }
        return PhotoDocumentRollbackReport(
            outcome: cleaned ? .cleaned : .retryRequired,
            lock: .succeeded, record: recordResult, sidecar: sidecarResult, copy: copyResult
        )
    }

    /// Best-effort removal, reporting whether the path is actually gone
    /// afterward rather than whether `removeItem` itself threw — a
    /// permissions error midway through a directory removal can leave
    /// something behind even though `removeItem` returned normally for the
    /// top-level call, and this is what every rollback/reconciliation step
    /// treats as ground truth.
    private func removeAndVerifyGone(at url: URL) -> PhotoDocumentRollbackReport.StepResult {
        try? fileManager.removeItem(at: url)
        return fileManager.fileExists(atPath: url.path) ? .failed : .succeeded
    }

    private func mintCreation(for document: PhotoDocument) -> PhotoDocumentCreation {
        let receipt = UUID()
        creationStates[receipt] = .pending
        return PhotoDocumentCreation(document: document, receipt: receipt)
    }

    private func loadRecord(id: UUID) throws -> PhotoDocumentRecord {
        let url = recordURL(for: id)
        guard fileManager.fileExists(atPath: url.path) else {
            throw PhotoDocumentError.documentNotFound(id)
        }
        return try SidecarCoding.decode(PhotoDocumentRecord.self, from: Data(contentsOf: url))
    }

    private nonisolated var sidecarsRootDirectoryURL: URL {
        rootURL.appendingPathComponent(Self.sidecarsDirectoryName, isDirectory: true)
    }

    private nonisolated func sidecarsDirectoryURL(documentID: UUID) -> URL {
        sidecarsRootDirectoryURL.appendingPathComponent(documentID.uuidString, isDirectory: true)
    }

    /// The currently saved adjustments for a document, or its persisted
    /// baseline when no sidecar has been written yet. Schema-too-new or corrupt sidecars throw
    /// rather than being silently overwritten — `FileSidecarRepository`
    /// enforces that.
    public func loadAdjustments(documentID: UUID) throws -> PhotoAdjustments {
        try loadEditState(documentID: documentID).adjustments
    }

    /// Reads the edits of an App copy for a place that cannot tell the user
    /// about a damaged file, such as a thumbnail. The file stays in place, so
    /// that opening the photo still tells the user.
    public func readAppCopyAdjustments(documentID: UUID) throws -> PhotoAdjustments {
        let record = try loadRecord(id: documentID)
        guard record.storageMode == .appCopy else { throw SidecarError.sourceMismatch }
        let unedited = PhotoAdjustments.neutral(using: record.effectiveRawRenderingCompatibility)
        do {
            _ = try fileManager.attributesOfItem(atPath: sidecarsDirectoryURL(documentID: documentID).path)
        } catch CocoaError.fileReadNoSuchFile {
            return unedited // The first opening or edit creates the folder.
        }
        return try appCopySidecar(documentID: documentID)?.adjustments ?? unedited
    }

    public func loadSnapshots(documentID: UUID) throws -> [EditSnapshot] {
        try loadEditState(documentID: documentID).snapshots
    }

    /// Opens both parts of the edit state from a single sidecar read.
    public func loadEditState(
        documentID: UUID
    ) throws -> (adjustments: PhotoAdjustments, snapshots: [EditSnapshot]) {
        let record = try loadRecord(id: documentID)
        if let id = record.indexedPhotoID {
            let source = try indexedSource(for: record, id: id)
            try source.validateRAW()
            let sidecar = try resolveIndexedEdits(
                for: source, copies: readIndexedSidecars(for: source), migrateDocuments: false
            )
            return (sidecar.adjustments, sidecar.snapshots)
        }
        let repository = try sidecarRepository(documentID: documentID)
        do {
            if let sidecar = try repository.loadSidecar(for: PhotoID(documentID)) {
                return (sidecar.adjustments, sidecar.snapshots)
            }
        } catch let error as SidecarError {
            // The library takes a missing file as no rating, flag or keywords.
            if case .corruptSidecar(_, .some, _) = error,
               let sidecar = try? newAppCopySidecar(for: loadDocument(id: documentID)), !sidecar.curation.isNeutral {
                try? repository.write(sidecar: sidecar)
            }
            throw error
        }
        return (.neutral(using: record.effectiveRawRenderingCompatibility), [])
    }

    /// Without edits, but with the rating, flag and keywords that the library shows.
    private func newAppCopySidecar(for document: PhotoDocument) throws -> PhotoSidecar {
        let id = PhotoID(document.id)
        var sidecar = PhotoSidecar(
            photoID: id,
            sourceRelativePath: document.workingURL.lastPathComponent,
            sourceFingerprint: document.workingFingerprint,
            adjustments: .neutral(using: try loadRecord(id: document.id).effectiveRawRenderingCompatibility)
        )
        if let photo = try? libraryIndex.withLock({ $0 })?.photo(id: id) {
            sidecar.curation = PhotoCuration(rating: photo.rating, flag: photo.flag, keywords: photo.keywords)
        }
        return sidecar
    }

    /// A read-only snapshot for rebuilding the App-copy index. Sidecar writes
    /// are atomic, so the reader sees one committed revision.
    nonisolated func appCopySidecar(documentID: UUID) throws -> PhotoSidecar? {
        let repository = FileSidecarRepository(
            libraryRootURL: sidecarsDirectoryURL(documentID: documentID),
            fileManager: fileManager,
            quarantinesCorruptSidecars: false
        )
        return try repository.loadSidecar(for: PhotoID(documentID))
    }

    func updateAppCopyCuration(
        of photo: PhotoAsset, _ transform: @Sendable (inout PhotoCuration) -> Void
    ) throws {
        let document = try loadDocument(id: photo.id.rawValue)
        guard document.storageMode == .appCopy, document.workingFingerprint == photo.fingerprint else {
            throw SidecarError.sourceMismatch
        }
        try saveEditState(documentID: document.id, adjustments: nil, snapshots: nil) { existing in
            var curation = existing.curation
            transform(&curation)
            return existing.updating(curation: curation)
        }
    }

    /// Supplies the current snapshots when a damaged sidecar must be rebuilt.
    public func saveAdjustments(
        _ adjustments: PhotoAdjustments,
        documentID: UUID,
        snapshotsForRecovery: [EditSnapshot]? = nil
    ) throws {
        try saveEditState(documentID: documentID, adjustments: adjustments, snapshots: snapshotsForRecovery) {
            $0.updating(adjustments: adjustments)
        }
    }

    /// Replaces the snapshots, including an empty list after the last deletion.
    /// Supplies the current adjustments when a damaged sidecar must be rebuilt.
    public func saveSnapshots(
        _ snapshots: [EditSnapshot],
        documentID: UUID,
        adjustmentsForRecovery: PhotoAdjustments? = nil
    ) throws {
        try saveEditState(documentID: documentID, adjustments: adjustmentsForRecovery, snapshots: snapshots) {
            $0.updating(snapshots: snapshots)
        }
    }

    private func saveEditState(
        documentID: UUID,
        adjustments: PhotoAdjustments?,
        snapshots: [EditSnapshot]?,
        updating: (PhotoSidecar) -> PhotoSidecar
    ) throws {
        let document = try loadDocument(id: documentID)
        if let id = document.indexedPhotoID {
            let source = try indexedSource(for: loadRecord(id: documentID), id: id)
            _ = try updateIndexedEdits(for: source, migrateDocuments: false) { saved in
                var sidecar = updating(saved)
                sidecar.modifiedAt = Date()
                return sidecar
            }
            return
        }
        let photoID = PhotoID(documentID)
        // A partial caller cannot reconstruct what was in the damaged file.
        let repository = try sidecarRepository(
            documentID: documentID,
            quarantinesCorruptSidecars: adjustments != nil && snapshots != nil
        )
        do {
            if let existing = try repository.loadSidecar(for: photoID) {
                try repository.write(sidecar: updating(existing))
                pendingSidecarRecoveries.removeValue(forKey: documentID)
                return
            }
        } catch let error as SidecarError {
            guard case .corruptSidecar(_, .some, _) = error else { throw error }
            pendingSidecarRecoveries[documentID] = (error, try newAppCopySidecar(for: document))
        }

        if let (quarantine, sidecar) = pendingSidecarRecoveries[documentID] {
            guard let adjustments, let snapshots else { throw quarantine }
            do {
                try repository.write(sidecar: sidecar.updating(adjustments: adjustments).updating(snapshots: snapshots))
            } catch {
                if case .corruptSidecar(_, let quarantinedAt, let reason) = quarantine {
                    throw SidecarError.corruptSidecar(
                        photoID: photoID,
                        quarantinedAt: quarantinedAt,
                        reason: "\(reason) Rebuilding the sidecar failed: \(error)"
                    )
                }
                throw error
            }
            pendingSidecarRecoveries.removeValue(forKey: documentID)
            // Keep the editor open for the quarantine alert. A retry
            // updates the recovered file through the normal save path.
            throw quarantine
        }

        try repository.write(sidecar: updating(newAppCopySidecar(for: document)))
    }

    /// Reclaims two different traces a process kill can leave behind, both
    /// under the same root import lock `importCopy` requires before it can
    /// even create a `Documents/<id>` directory — so an import genuinely in
    /// progress, on this store instance, another instance, or another
    /// process, cannot have anything removed out from under it, and no new
    /// import can start while this call holds the lock. There is no timeout
    /// anywhere in either pass; a large RAW over a slow connection taking
    /// far longer than any fixed threshold is not treated as abandoned,
    /// because nothing here measures elapsed time.
    ///
    /// **Pass 1** removes both kinds of orphan a kill can leave with no
    /// record ever pointing at them at all: `Documents/<id>` directories
    /// (a kill between an app-copy landing at its final name and the
    /// record ever being written) and `Sidecars/<id>` directories (a kill
    /// between `saveAdjustments` writing one and the record that would
    /// reference it existing). Neither determination depends on the active
    /// pointer, so this pass always runs regardless of `activePointer`'s
    /// state. A `Sidecars/` entry whose name isn't a well-formed UUID is
    /// left completely untouched and reported in
    /// `PhotoDocumentReconciliationReport.ignoredSidecarEntries` — it may
    /// not even be this store's data, and this pass's job is reclaiming
    /// known orphans, not guessing about the unknown.
    ///
    /// **Pass 2** resolves every record still marked `.pending` — a kill
    /// between the record being written and `finalizeCreation(_:)`
    /// completing. `activePointer` (the durably persisted active-document
    /// pointer — see `loadActiveDocumentPointer()`) is what decides each
    /// one's fate: a pending record whose id matches `.active(id)` survived
    /// far enough to be the document the user was actually handed off to,
    /// so it is *promoted* to `.committed` rather than deleted. If
    /// `activePointer` is `.corrupt`, this entire pass is skipped and
    /// `PhotoDocumentReconciliationReport.activePointerWasUnreadable` is
    /// `true` — acting on *any* pending record while the pointer's own
    /// content cannot be trusted risks rolling back the very document the
    /// user was mid-handoff to. Otherwise, every pending record that
    /// doesn't match `.active(id)` never finished being shown to anyone and
    /// is rolled back exactly like a same-session `rollbackNewDocument(_:)`
    /// would — record and sidecar always, and its `Documents/` copy for
    /// `.appCopy`; an `.inPlace` record's rollback never touches the
    /// external RAW, since `workingURL` *is* that RAW. A record already
    /// `.committed` (including every legacy record written before this
    /// field existed) is never touched by this pass.
    ///
    /// Throws `PhotoDocumentError.importInProgress`, changing nothing, if
    /// the lock is already held elsewhere. A directory-listing failure in
    /// either pass propagates rather than being treated as "empty" — an
    /// unreadable `Documents/`, `Sidecars/`, or `Records/` is not the same
    /// as an empty one, and must not be silently reconciled as if nothing
    /// were there. Individual per-entry failures within either pass are
    /// instead collected in `PhotoDocumentReconciliationReport.failures`
    /// (fixed, path-free diagnostics — never `NSError.localizedDescription`,
    /// which can carry an absolute path) rather than aborting the whole
    /// call; whatever could not be resolved is left in place for a later
    /// call to retry.
    @discardableResult
    public func reconcileOrphanedImports(activePointer: ActiveDocumentPointer) throws -> PhotoDocumentReconciliationReport {
        var removedOrphanIDs: [UUID] = []
        var removedOrphanSidecarIDs: [UUID] = []
        var ignoredSidecarEntries: [String] = []
        var failures: [UUID: String] = [:]

        // PASS 1 needs the root lock: enumerating and removing entries
        // under `Documents/` races with `importCopy` creating a new one
        // there. Acquired and released just for this pass — pass 2 below
        // acquires its own per-record lease *first* and only takes the
        // root lock afterward (for an `.appCopy` rollback's copy
        // directory), never the other way around, so the two passes never
        // contend with each other over lock order.
        do {
            let lock = try RootImportLock.acquire(at: importLockURL, fileManager: fileManager)
            defer { lock.release() }
            if fileManager.fileExists(atPath: documentsDirectoryURL.path) {
                let entries = try fileManager.contentsOfDirectory(at: documentsDirectoryURL, includingPropertiesForKeys: nil)
                for entry in entries {
                    guard let id = UUID(uuidString: entry.lastPathComponent) else { continue }
                    guard !fileManager.fileExists(atPath: recordURL(for: id).path) else { continue }
                    do {
                        try fileManager.removeItem(at: entry)
                        removedOrphanIDs.append(id)
                    } catch {
                        failures[id] = Self.orphanCopyRemovalFailureMessage
                    }
                }
            }
            if fileManager.fileExists(atPath: sidecarsRootDirectoryURL.path) {
                let entries = try fileManager.contentsOfDirectory(at: sidecarsRootDirectoryURL, includingPropertiesForKeys: nil)
                for entry in entries {
                    guard let id = UUID(uuidString: entry.lastPathComponent) else {
                        // Not even a well-formed UUID -- never delete
                        // something this pass cannot positively identify
                        // as its own orphan. Only the entry's own name is
                        // recorded, never a full path.
                        ignoredSidecarEntries.append(entry.lastPathComponent)
                        continue
                    }
                    guard !fileManager.fileExists(atPath: recordURL(for: id).path) else { continue }
                    do {
                        try fileManager.removeItem(at: entry)
                        removedOrphanSidecarIDs.append(id)
                    } catch {
                        failures[id] = Self.orphanSidecarRemovalFailureMessage
                    }
                }
            }
        }

        // PASS 2 resolves every record still marked `.pending`. Skipped
        // entirely if the active pointer itself is unreadable -- see the
        // type documentation above for why.
        var promotedPendingIDs: [UUID] = []
        var rolledBackPendingIDs: [UUID] = []
        var activePointerWasUnreadable = false

        if case .corrupt = activePointer {
            activePointerWasUnreadable = true
        } else if fileManager.fileExists(atPath: recordsDirectoryURL.path) {
            let activeDocumentID: UUID? = {
                if case .active(let id) = activePointer { return id }
                return nil
            }()

            let recordFiles = try fileManager.contentsOfDirectory(at: recordsDirectoryURL, includingPropertiesForKeys: nil)
            for recordFile in recordFiles {
                guard recordFile.pathExtension == "json",
                      let filenameID = UUID(uuidString: recordFile.deletingPathExtension().lastPathComponent) else { continue }
                guard let record = try? SidecarCoding.decode(PhotoDocumentRecord.self, from: Data(contentsOf: recordFile)) else {
                    // Corrupt/unreadable: not this pass's job to repair --
                    // `loadDocument` surfaces this loudly if actually opened.
                    continue
                }
                guard record.effectiveLifecycleState == .pending else { continue }

                guard let lease = try? PendingLock.acquire(at: pendingLockURL(for: filenameID), fileManager: fileManager) else {
                    continue
                }
                defer { lease.release() }

                // Re-read now that the lease is held: between listing
                // `Records/` above and acquiring it, the record could have
                // been finalized, or already rolled back and removed.
                guard let freshRecord = try? SidecarCoding.decode(PhotoDocumentRecord.self, from: Data(contentsOf: recordFile)),
                      freshRecord.effectiveLifecycleState == .pending else {
                    continue
                }

                if let activeDocumentID, filenameID == activeDocumentID {
                    if let reason = validationFailureForPromotion(filenameID: filenameID, record: freshRecord) {
                        // Never promote a record this pass can't actually
                        // verify — left as `.pending` and surfaced as a
                        // quarantined diagnostic, not silently counted as
                        // a successful pass.
                        failures[filenameID] = reason
                        continue
                    }
                    var promoted = freshRecord
                    promoted.lifecycleState = .committed
                    do {
                        try writeRecordData(try SidecarCoding.encode(promoted), recordFile, fileManager)
                        promotedPendingIDs.append(filenameID)
                    } catch {
                        failures[filenameID] = Self.promotionWriteFailureMessage
                    }
                    continue
                }

                // Roll back, record deleted last — same ordering and same
                // reasoning as `rollbackNewDocument`: as long as the
                // record survives on disk, a later pass can always finish
                // an interrupted rollback.
                let sidecarURL = sidecarsDirectoryURL(documentID: filenameID)
                var sidecarResult: PhotoDocumentRollbackReport.StepResult = .notApplicable
                var copyResult: PhotoDocumentRollbackReport.StepResult = .notApplicable

                if freshRecord.storageMode == .appCopy {
                    guard let rootLock = try? RootImportLock.acquire(at: importLockURL, fileManager: fileManager) else {
                        failures[filenameID] = Self.rollbackFailureMessage
                        continue
                    }
                    defer { rootLock.release() }
                    let copyDirectory = documentsDirectoryURL.appendingPathComponent(filenameID.uuidString, isDirectory: true)
                    copyResult = removeAndVerifyGone(at: copyDirectory)
                    sidecarResult = copyResult == .succeeded ? removeAndVerifyGone(at: sidecarURL) : .failed
                } else {
                    sidecarResult = removeAndVerifyGone(at: sidecarURL)
                }

                let priorStepsOK = (copyResult == .notApplicable || copyResult == .succeeded) && sidecarResult == .succeeded
                let recordResult: PhotoDocumentRollbackReport.StepResult =
                    priorStepsOK ? removeAndVerifyGone(at: recordFile) : .failed

                if priorStepsOK && recordResult == .succeeded {
                    rolledBackPendingIDs.append(filenameID)
                } else {
                    failures[filenameID] = Self.rollbackFailureMessage
                }
            }
        }

        return PhotoDocumentReconciliationReport(
            removedOrphanIDs: removedOrphanIDs,
            removedOrphanSidecarIDs: removedOrphanSidecarIDs,
            ignoredSidecarEntries: ignoredSidecarEntries,
            promotedPendingIDs: promotedPendingIDs,
            rolledBackPendingIDs: rolledBackPendingIDs,
            failures: failures,
            activePointerWasUnreadable: activePointerWasUnreadable
        )
    }

    /// Fixed, path-free diagnostics for `PhotoDocumentReconciliationReport
    /// .failures` — deliberately never `(error as NSError)
    /// .localizedDescription`, which can embed the exact absolute path
    /// that failed (e.g. `NSCocoaErrorDomain` "couldn't be removed because
    /// you don't have permission to access <path>") straight into
    /// diagnostics a UI might display or a log might persist.
    private static let orphanCopyRemovalFailureMessage = "Could not remove an orphaned import."
    private static let orphanSidecarRemovalFailureMessage = "Could not remove an orphaned sidecar."
    private static let promotionWriteFailureMessage = "Could not finish confirming an interrupted import."
    private static let rollbackFailureMessage = "Could not fully roll back an interrupted import."

    /// Guards against promoting a `.pending` record to `.committed` that
    /// this pass cannot actually verify — see the type documentation on
    /// `PhotoDocumentReconciliationReport.failures`. Deliberately a
    /// lightweight, structural check (filename/id agreement, storage-mode
    /// shape, an app-copy's working file actually existing, a present
    /// digest at least being well-formed) rather than a full re-hash of
    /// the working file: the whole point of `contentDigestSHA256` is to be
    /// computed once, at creation time, not re-paid on every launch.
    private func validationFailureForPromotion(filenameID: UUID, record: PhotoDocumentRecord) -> String? {
        guard record.id == filenameID else {
            return "Record id does not match its filename."
        }
        if let digest = record.contentDigestSHA256 {
            guard digest.count == 64, digest.allSatisfy(\.isHexDigit) else {
                return "Stored content digest is malformed."
            }
        }
        switch record.storageMode {
        case .appCopy:
            let workingURL: URL
            if let components = record.workingPathComponents, !components.isEmpty {
                workingURL = components.reduce(rootURL) { $0.appendingPathComponent($1) }
            } else {
                workingURL = record.workingURL
            }
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: workingURL.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                return "App-copy working file is missing or is not a regular file."
            }
            // Existence and shape alone don't prove the bytes are still
            // what this record claims -- silent disk corruption in the
            // untouched middle of a large working copy would pass both
            // checks above. When a digest was recorded, re-hash the
            // working file and require an exact match before promoting;
            // a legacy record with no digest at all falls back to the
            // existence/shape check only, same as before.
            if let expectedDigest = record.contentDigestSHA256 {
                guard let actualDigest = try? fullContentDigest(forFileAt: workingURL), actualDigest == expectedDigest else {
                    return "App-copy working file content does not match its stored digest."
                }
            }
        case .inPlace:
            // The working file is external to the store; its presence and
            // content are neither something this pass can nor should
            // verify -- relink already carries that guarantee for the
            // in-place path.
            break
        }
        return nil
    }

    // MARK: - Committed document listing

    /// Every committed, currently-readable document this store knows about
    /// (Task 4) — used to project App copies into the multi-source library
    /// via `PhotoLibraryService.refreshAppStorageProjection(reading:)`. Both
    /// storage modes are included; the caller decides what to do with each
    /// (the app-storage projection itself only ever keeps the `.appCopy`
    /// ones — see that method).
    ///
    /// Enumerates `Records/*.json`, the same directory
    /// `reconcileOrphanedImports(activePointer:)` reads in its own pass 2,
    /// with the same lenient per-entry handling: a record this pass cannot
    /// decode, or whose committed working file is missing, is reported in
    /// `PhotoDocumentListing.failures` rather than aborting the whole
    /// listing or being silently dropped. A `.pending` record — still
    /// mid-import, or interrupted mid-import — is neither promoted nor
    /// deleted here: it is simply skipped, exactly as
    /// `reconcileOrphanedImports`'s own documentation already establishes
    /// for "don't touch a creation this pass didn't itself start." Only
    /// that dedicated reconciliation pass, gated on the durable
    /// active-document pointer, is ever allowed to promote or roll one
    /// back.
    ///
    /// This is a plain read: unlike `reconcileOrphanedImports`, it never
    /// acquires the root import lock or any per-document lease — nothing
    /// here mutates a record, and every record write elsewhere in this
    /// store goes through `AtomicFileWriter`, so a reader here only ever
    /// sees a complete, previously-committed write, never a partial one.
    ///
    /// Returned in stable ascending `UUID` order, not filesystem
    /// enumeration order, so a caller diffing two consecutive calls (or two
    /// different store instances pointed at the same `rootURL`) sees a
    /// deterministic sequence rather than one at the mercy of directory
    /// listing order.
    ///
    /// Throws only if `Records/` itself cannot be enumerated (mirroring
    /// `reconcileOrphanedImports`'s own directory-listing behavior) — a
    /// missing `Records/` directory is treated as "no documents yet," not
    /// an error.
    public func committedDocuments() throws -> PhotoDocumentListing {
        guard fileManager.fileExists(atPath: recordsDirectoryURL.path) else {
            return PhotoDocumentListing(documents: [], failures: [:])
        }

        var documents: [PhotoDocument] = []
        var failures: [UUID: String] = [:]

        let recordFiles = try fileManager.contentsOfDirectory(at: recordsDirectoryURL, includingPropertiesForKeys: nil)
        for recordFile in recordFiles {
            guard recordFile.pathExtension == "json",
                  let filenameID = UUID(uuidString: recordFile.deletingPathExtension().lastPathComponent) else { continue }

            guard let record = try? SidecarCoding.decode(PhotoDocumentRecord.self, from: Data(contentsOf: recordFile)),
                  record.id == filenameID else {
                failures[filenameID] = Self.corruptRecordFailureMessage
                continue
            }

            // Never promoted, never deleted here -- see the documentation
            // above.
            guard record.effectiveLifecycleState == .committed else { continue }

            let resolved: PhotoDocument
            if record.storageMode == .appCopy, record.workingPathComponents == nil {
                guard let migrated = try? migrateLegacyAppCopyRecordIfPossible(record) else {
                    failures[filenameID] = Self.corruptRecordFailureMessage
                    continue
                }
                resolved = migrated
            } else {
                resolved = resolvedDocument(from: record)
            }

            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: resolved.workingURL.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                failures[filenameID] = Self.missingWorkingFileFailureMessage
                continue
            }

            documents.append(resolved)
        }

        documents.sort { $0.id.uuidString < $1.id.uuidString }
        return PhotoDocumentListing(documents: documents, failures: failures)
    }

    /// Fixed, path-free diagnostics for `committedDocuments()` — same
    /// reasoning as `orphanCopyRemovalFailureMessage` and friends above:
    /// never `(error as NSError).localizedDescription`, which can embed an
    /// absolute path.
    private static let corruptRecordFailureMessage = "This document's record could not be read."
    private static let missingWorkingFileFailureMessage = "This document's working file is missing."

    // MARK: - Active document pointer

    /// Reads the durably persisted active-document pointer — in the same
    /// durability domain (an atomic file under `rootURL`, via the same
    /// `writeRecordData`/`AtomicFileWriter` path every record uses) as
    /// document records themselves, rather than `UserDefaults`. Never
    /// throws — every outcome, including "unreadable" and "malformed", is
    /// represented in `ActiveDocumentPointer` itself, since a caller (most
    /// importantly `reconcileOrphanedImports(activePointer:)`) has to
    /// react differently to "no active document" than to "cannot currently
    /// tell what the active document is."
    public func loadActiveDocumentPointer() -> ActiveDocumentPointer {
        guard fileManager.fileExists(atPath: activePointerURL.path) else {
            return .missing
        }
        guard let data = try? Data(contentsOf: activePointerURL) else {
            return .corrupt
        }
        guard let record = try? SidecarCoding.decode(ActivePointerRecord.self, from: data) else {
            return .corrupt
        }
        if let id = record.documentID {
            return .active(id)
        }
        return .noActiveDocument
    }

    /// Convenience for callers (restore) that only ever care about "is
    /// there a document to restore" — `.missing`, `.noActiveDocument`, and
    /// `.corrupt` are all equally "nothing to restore" from that single
    /// caller's point of view, and restore never deletes anything on its
    /// own regardless of which one it was, so collapsing them here is
    /// safe. `reconcileOrphanedImports`, which *can* delete things, uses
    /// `loadActiveDocumentPointer()` directly instead and must not use
    /// this.
    public func loadActiveDocumentID() -> UUID? {
        if case .active(let id) = loadActiveDocumentPointer() {
            return id
        }
        return nil
    }

    /// Durably writes the active-document pointer. Throws — rather than
    /// swallowing a write failure — because a pointer write that silently
    /// failed must never be treated by a caller as though the hand-off it
    /// represents actually became durable; see `PhotoDocumentEditor
    /// .openFreshSelection` and `.closeCurrentDocument` for how each
    /// caller reacts to that.
    public func saveActiveDocumentID(_ id: UUID?) throws {
        let record = ActivePointerRecord(documentID: id)
        try writeRecordData(try SidecarCoding.encode(record), activePointerURL, fileManager)
    }

    // MARK: - Private

    private var documentsDirectoryURL: URL {
        rootURL.appendingPathComponent(Self.documentsDirectoryName, isDirectory: true)
    }

    private var recordsDirectoryURL: URL {
        rootURL.appendingPathComponent(Self.recordsDirectoryName, isDirectory: true)
    }

    private var importLockURL: URL {
        rootURL.appendingPathComponent(Self.importLockFilename)
    }

    private var activePointerURL: URL {
        rootURL.appendingPathComponent(Self.activePointerFilename)
    }

    private func pendingLockURL(for id: UUID) -> URL {
        rootURL
            .appendingPathComponent(Self.pendingLocksDirectoryName, isDirectory: true)
            .appendingPathComponent("\(id.uuidString).lock")
    }

    private func recordURL(for id: UUID) -> URL {
        recordsDirectoryURL.appendingPathComponent("\(id.uuidString).json")
    }

    /// Writes a brand-new record. `lifecycleState` is always explicit here
    /// (never inherited from an existing record, since there isn't one
    /// yet) — every call site creating a document for the first time must
    /// say `.pending`; only `finalizeCreation(_:)` and the reconciliation
    /// promotion path may write `.committed`.
    private func writeRecord(_ document: PhotoDocument, lifecycleState: PhotoDocumentRecord.LifecycleState) throws {
        let record = PhotoDocumentRecord(
            id: document.id,
            storageMode: document.storageMode,
            workingPathComponents: relativeWorkingPathComponents(for: document),
            workingURL: document.workingURL,
            sourceURL: document.sourceURL,
            sourceBookmarkData: document.sourceBookmarkData,
            sourceFingerprint: document.sourceFingerprint,
            workingFingerprint: document.workingFingerprint,
            lifecycleState: lifecycleState,
            contentDigestSHA256: document.contentDigestSHA256,
            rawRenderingCompatibility: Self.defaultRawRenderingCompatibility(for: document.workingURL)
        )
        try writeRecordData(try SidecarCoding.encode(record), recordURL(for: document.id), fileManager)
    }

    /// An app-copy's working file lives entirely inside `rootURL`, so its
    /// location is stored as path components relative to it — appended with
    /// `appendingPathComponent` on both write and read, so spaces and
    /// Unicode in the original filename never round-trip through manual
    /// percent-encoding. Resolving against the store's *current* `rootURL`
    /// at read time, rather than trusting the absolute path recorded at
    /// write time, is what lets a document survive its enclosing App
    /// container moving. `.inPlace` documents have nothing to relocate — the
    /// working file *is* the external source — so they keep only the
    /// absolute `workingURL`.
    private func relativeWorkingPathComponents(for document: PhotoDocument) -> [String]? {
        guard document.storageMode == .appCopy else { return nil }
        return [Self.documentsDirectoryName, document.id.uuidString, document.workingURL.lastPathComponent]
    }

    private static func defaultRawRenderingCompatibility(for url: URL) -> RawRenderingCompatibility {
        CoreImageRawDecoder.candidateFileExtensions.contains(url.pathExtension.lowercased())
            ? .adobeProcess2012V1
            : .native
    }

    private func resolvedDocument(from record: PhotoDocumentRecord) -> PhotoDocument {
        let workingURL: URL
        if let components = record.workingPathComponents, !components.isEmpty {
            workingURL = components.reduce(rootURL) { $0.appendingPathComponent($1) }
        } else {
            // Either an `.inPlace` document, or an app-copy record that could
            // not be migrated (see `migrateLegacyAppCopyRecordIfPossible`) —
            // both resolve from the absolute path they were written with.
            workingURL = record.workingURL
        }
        return PhotoDocument(
            id: record.id,
            storageMode: record.storageMode,
            workingURL: workingURL,
            sourceURL: record.sourceURL,
            sourceBookmarkData: record.sourceBookmarkData,
            sourceFingerprint: record.sourceFingerprint,
            workingFingerprint: record.workingFingerprint,
            contentDigestSHA256: record.contentDigestSHA256,
            indexedPhotoID: record.indexedPhotoID
        )
    }

    /// Upgrades an app-copy record written before `workingPathComponents`
    /// existed. The legacy `workingURL` is an absolute path that may no
    /// longer exist if the App container has since moved — but its
    /// filename, combined with the record's own id, is enough to rebuild the
    /// path an app-copy of this document would live at under the *current*
    /// `rootURL`. If a file actually exists there, this atomically rewrites
    /// the record with the new relative form (never touching the RAW or the
    /// app copy itself) so future loads skip this step. If nothing exists
    /// there, the record is left as-is and this falls back to the legacy
    /// absolute path, exactly as before migration support existed.
    private func migrateLegacyAppCopyRecordIfPossible(_ record: PhotoDocumentRecord) throws -> PhotoDocument {
        let candidateComponents = [
            Self.documentsDirectoryName,
            record.id.uuidString,
            record.workingURL.lastPathComponent
        ]
        let candidateURL = candidateComponents.reduce(rootURL) { $0.appendingPathComponent($1) }
        guard fileManager.fileExists(atPath: candidateURL.path) else {
            return resolvedDocument(from: record)
        }
        var migratedRecord = record
        migratedRecord.workingPathComponents = candidateComponents
        try writeRecordData(try SidecarCoding.encode(migratedRecord), recordURL(for: record.id), fileManager)
        return resolvedDocument(from: migratedRecord)
    }

    private func sidecarRepository(
        documentID: UUID,
        quarantinesCorruptSidecars: Bool = true
    ) throws -> FileSidecarRepository {
        let libraryRoot = sidecarsDirectoryURL(documentID: documentID)
        try fileManager.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
        return FileSidecarRepository(
            libraryRootURL: libraryRoot,
            fileManager: fileManager,
            quarantinesCorruptSidecars: quarantinesCorruptSidecars
        )
    }

    /// Streams both files start to finish, comparing their bytes exactly
    /// (never holding more than one chunk of each in memory at a time) and
    /// accumulating a SHA-256 over them as it goes. Returns that digest
    /// only when the files are identical — computing it during the same
    /// pass `importCopy` already has to make for verification, rather than
    /// paying for a second full read of the copy just to hash it.
    ///
    /// This is deliberately independent of `FingerprintCalculator`: that
    /// type only samples the first and last `edgeChunkByteCount` of a file
    /// above `wholeFileThreshold` to give photos a cheap, stable identity —
    /// it is not, and must not be used as, a copy checksum or a relink
    /// proof, since damage anywhere in the untouched middle of a large RAW
    /// is invisible to it.
    private func contentsAreIdenticalComputingDigest(_ first: URL, _ second: URL) throws -> (identical: Bool, digest: String?) {
        let firstHandle = try FileHandle(forReadingFrom: first)
        defer { try? firstHandle.close() }
        let secondHandle = try FileHandle(forReadingFrom: second)
        defer { try? secondHandle.close() }

        var hasher = SHA256()
        while true {
            try checkCancellation()
            let firstChunk = try firstHandle.read(upToCount: Self.verificationChunkByteCount) ?? Data()
            let secondChunk = try secondHandle.read(upToCount: Self.verificationChunkByteCount) ?? Data()
            guard firstChunk == secondChunk else { return (false, nil) }
            if firstChunk.isEmpty {
                return (true, Self.hexString(hasher.finalize()))
            }
            hasher.update(data: firstChunk)
        }
    }

    /// Streams a single file start to finish and returns its full-content
    /// SHA-256, never holding more than one chunk in memory — the basis
    /// for `PhotoDocument.contentDigestSHA256`. See
    /// `contentsAreIdenticalComputingDigest` for why this is intentionally
    /// separate from, and stronger than, `FingerprintCalculator`.
    private func fullContentDigest(forFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try checkCancellation()
            let chunk = try handle.read(upToCount: Self.verificationChunkByteCount) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return Self.hexString(hasher.finalize())
    }

    /// Computes both a `FileFingerprint` (`FingerprintCalculator`'s
    /// sampled-or-whole-file algorithm, byte-for-byte compatible with it)
    /// and a full-content digest from a *single* open of `url` — used by
    /// `openInPlace`, where re-opening the source a second time to compute
    /// each independently would double both the I/O and the TOCTOU window.
    ///
    /// The file's identity (`fstat`) is captured the moment it's opened
    /// and re-checked the moment the read finishes; any difference — a
    /// write landing on this exact file while it's being read, not merely
    /// the path being replaced — throws `PhotoDocumentError
    /// .sourceModifiedDuringImport` rather than returning a
    /// fingerprint/digest pair for bytes that may no longer describe what
    /// is actually there.
    private func fingerprintAndDigest(forFileAt url: URL) throws -> (fingerprint: FileFingerprint, digest: String) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let openedIdentity = try fileIdentity(fileDescriptor: handle.fileDescriptor)
        let fileSize = openedIdentity.size

        var digestHasher = SHA256()
        var fingerprintHasher = SHA256()
        fingerprintHasher.update(data: FingerprintCalculator.header(fileSize: fileSize))

        if fileSize <= FingerprintCalculator.wholeFileThreshold {
            // Small file: every byte goes into both hashers, identically
            // to how `fullContentDigest` and `FingerprintCalculator` would
            // each treat it independently.
            while true {
                try checkCancellation()
                let chunk = try handle.read(upToCount: Self.verificationChunkByteCount) ?? Data()
                if chunk.isEmpty { break }
                digestHasher.update(data: chunk)
                fingerprintHasher.update(data: chunk)
            }
        } else {
            // Large file: the digest still needs every byte, but the
            // fingerprint only samples the first and last
            // `edgeChunkByteCount`. The head is captured directly from
            // the first chunk; the tail is tracked as a rolling buffer
            // (bounded at `edgeChunkByteCount`) updated as each chunk
            // streams past, rather than seeking back after the fact —
            // this is still a single sequential pass over the file.
            var isFirstChunk = true
            var tailBuffer = Data()
            while true {
                try checkCancellation()
                let chunk = try handle.read(upToCount: Self.verificationChunkByteCount) ?? Data()
                if chunk.isEmpty { break }
                digestHasher.update(data: chunk)
                if isFirstChunk {
                    fingerprintHasher.update(data: chunk.prefix(FingerprintCalculator.edgeChunkByteCount))
                    isFirstChunk = false
                }
                tailBuffer.append(chunk)
                if tailBuffer.count > FingerprintCalculator.edgeChunkByteCount {
                    tailBuffer.removeFirst(tailBuffer.count - FingerprintCalculator.edgeChunkByteCount)
                }
            }
            fingerprintHasher.update(data: tailBuffer.suffix(FingerprintCalculator.edgeChunkByteCount))
        }

        try checkCancellation()
        let closingIdentity = try fileIdentity(fileDescriptor: handle.fileDescriptor)
        guard closingIdentity == openedIdentity else {
            throw PhotoDocumentError.sourceModifiedDuringImport
        }
        let closingPathIdentity: FileIdentity
        do {
            closingPathIdentity = try fileIdentity(atPath: url.path)
        } catch {
            throw PhotoDocumentError.sourceModifiedDuringImport
        }
        guard closingPathIdentity == openedIdentity else {
            throw PhotoDocumentError.sourceModifiedDuringImport
        }

        let fingerprint = FileFingerprint(fileSize: fileSize, edgeDigest: FingerprintCalculator.hexString(fingerprintHasher.finalize()))
        let digest = Self.hexString(digestHasher.finalize())
        return (fingerprint, digest)
    }

    private static func hexString(_ digest: SHA256Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// A file's kernel-level identity — device and inode, not merely a path
    /// — plus size and both timestamps `stat(2)` reports. Two `URL`s that
    /// resolve to the same `(device, inode)` are, by definition, the exact
    /// same file on disk regardless of what path either was reached
    /// through; a path alone can never prove that (it could have been
    /// unlinked and a different file created at the same location). Used
    /// by `relinkInPlaceDocument` to prove the file it hashed is still the
    /// same file at both `candidateURL` and wherever the fresh bookmark
    /// resolved to, right up to the moment of commit.
    private struct FileIdentity: Equatable {
        let device: Int32
        let inode: UInt64
        let size: Int64
        let modificationSeconds: Int
        let modificationNanoseconds: Int
        let statusChangeSeconds: Int
        let statusChangeNanoseconds: Int

        init(_ status: stat) {
            device = status.st_dev
            inode = UInt64(status.st_ino)
            size = Int64(status.st_size)
            modificationSeconds = status.st_mtimespec.tv_sec
            modificationNanoseconds = status.st_mtimespec.tv_nsec
            statusChangeSeconds = status.st_ctimespec.tv_sec
            statusChangeNanoseconds = status.st_ctimespec.tv_nsec
        }
    }

    /// `fstat(2)` on an already-open file descriptor — the identity of
    /// exactly the bytes that descriptor reads, immune to the path it was
    /// opened through being replaced afterward.
    private func fileIdentity(fileDescriptor: Int32) throws -> FileIdentity {
        var status = stat()
        guard fstat(fileDescriptor, &status) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return FileIdentity(status)
    }

    /// `stat(2)` on a path — re-checked immediately before a commit to
    /// prove the path still resolves to the exact same file (by device and
    /// inode, not merely by name) as whatever was actually opened and
    /// hashed earlier in the same call.
    private func fileIdentity(atPath path: String) throws -> FileIdentity {
        var status = stat()
        guard stat(path, &status) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return FileIdentity(status)
    }

    /// A cheap, best-effort description of a source file's identity, used to
    /// detect a write landing on it during an import. Deliberately not a
    /// full re-read: that's what `contentsAreIdentical` already does, at the
    /// cost this exists to avoid paying twice.
    private struct SourceSnapshot: Equatable {
        let fileSize: Int64
        let modificationDate: Date?
        let resourceIdentifierDescription: String?
    }

    private func sourceSnapshot(at url: URL) throws -> SourceSnapshot {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modificationDate = attributes[.modificationDate] as? Date
        let resourceIdentifierDescription = (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))
            .flatMap(\.fileResourceIdentifier)
            .map { String(describing: $0) }
        return SourceSnapshot(
            fileSize: fileSize,
            modificationDate: modificationDate,
            resourceIdentifierDescription: resourceIdentifierDescription
        )
    }
}

/// A root-level exclusive advisory lock (`flock`) that makes `importCopy`
/// and `reconcileOrphanedImports` mutually exclusive across *every*
/// `PhotoDocumentStore` instance pointed at the same `rootURL` — including
/// instances in other processes. This is what an actor alone cannot provide:
/// actor isolation only protects one instance in one process, but the same
/// store `rootURL` can legitimately be opened by more than one instance (an
/// app relaunch, a second window, a background extension).
///
/// `flock` is a kernel-held lock tied to the open file description: it is
/// released automatically if the holding process crashes or is killed,
/// which is what lets `reconcileOrphanedImports` safely reclaim storage left
/// behind by a killed import without any timeout — a lock that's still held
/// means the holder (or its process) is still alive, or the kernel would
/// already have released it.
///
/// Acquisition is non-blocking (`LOCK_NB`). If another holder already has
/// the lock, this throws `PhotoDocumentError.importInProgress` immediately
/// rather than blocking the calling thread — blocking here would risk
/// starving Swift's cooperative executor, since actor methods run on threads
/// drawn from that same limited pool.
private struct RootImportLock {
    private let fileDescriptor: Int32

    static func acquire(at url: URL, fileManager: FileManager) throws -> RootImportLock {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let fileDescriptor = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fileDescriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        guard flock(fileDescriptor, LOCK_EX | LOCK_NB) == 0 else {
            let capturedErrno = errno
            close(fileDescriptor)
            if capturedErrno == EWOULDBLOCK {
                throw PhotoDocumentError.importInProgress
            }
            throw POSIXError(POSIXErrorCode(rawValue: capturedErrno) ?? .EIO)
        }

        return RootImportLock(fileDescriptor: fileDescriptor)
    }

    func release() {
        flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
    }
}

/// A per-document exclusive advisory lock (`flock`) at
/// `PendingLocks/<documentID>.lock`, held for the entire time one specific
/// document's creation is pending — from the moment `openInPlace`/
/// `importCopy` returns until `finalizeCreation(_:)` durably commits it or
/// `rollbackNewDocument(_:)` fully cleans it up (see `pendingLeases`).
///
/// This closes the crash window `RootImportLock` alone cannot: the root
/// lock is released the instant `importCopy` returns, but the calling
/// controller (`PhotoDocumentEditor`) still has real work left — decoding
/// metadata, loading adjustments, flushing whatever document was open
/// before — before it can show the new one and finalize it. A *different*
/// `PhotoDocumentStore` instance's `reconcileOrphanedImports`, running at
/// exactly that moment (another process's launch, most plausibly), must
/// not mistake that in-flight document for an orphan and delete it out
/// from under the first instance. Acquiring this lease non-blockingly
/// before touching a pending record is how reconciliation tells "still
/// being worked on by something alive" apart from "genuinely abandoned."
///
/// A class, not a struct: dropping the last reference to one — whether via
/// an explicit `release()`, or because the actor holding it in
/// `pendingLeases` is deallocated without ever finalizing or rolling back
/// (the closest one process can get to simulating a *different* process
/// dying) — closes the file descriptor, and the kernel releases the
/// underlying `flock` on its own. `release()` is idempotent so it is safe
/// to call explicitly and still let `deinit` run afterward.
///
/// **Lock ordering.** Whenever both this lease and `RootImportLock` are
/// needed together, this lease is always acquired *first* — see
/// `importCopy`, `rollbackNewDocument`, and
/// `reconcileOrphanedImports(activePointer:)`. `openInPlace` never
/// needs the root lock at all. Following this order everywhere rules out
/// the deadlock a mixed order would risk (one caller holding the lease and
/// waiting on the root lock, another holding the root lock and waiting on
/// the lease) — moot in practice today since every acquisition here is
/// non-blocking (`LOCK_NB`) and simply fails outright rather than
/// deadlocking, but the fixed order keeps that true even if a future
/// caller were to switch to a blocking acquisition.
private final class PendingLock {
    private let fileDescriptor: Int32
    private var released = false

    private init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    static func acquire(at url: URL, fileManager: FileManager) throws -> PendingLock {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let fileDescriptor = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fileDescriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        guard flock(fileDescriptor, LOCK_EX | LOCK_NB) == 0 else {
            let capturedErrno = errno
            close(fileDescriptor)
            if capturedErrno == EWOULDBLOCK {
                throw PendingLockError.heldElsewhere
            }
            throw POSIXError(POSIXErrorCode(rawValue: capturedErrno) ?? .EIO)
        }

        return PendingLock(fileDescriptor: fileDescriptor)
    }

    func release() {
        guard !released else { return }
        released = true
        flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
    }

    deinit { release() }
}

/// Not `PhotoDocumentError` deliberately: whether a per-document lease is
/// held elsewhere is an internal detail of how `reconcileOrphanedImports`
/// decides what is safe to touch, never something a public API caller
/// needs to distinguish or handle — every caller either doesn't observe it
/// (`openInPlace`/`importCopy`, where contention on a *brand-new* random
/// UUID cannot actually happen) or treats it identically to "skip this
/// record" (`reconcileOrphanedImports`, via `try?`).
private enum PendingLockError: Error {
    case heldElsewhere
}

/// On-disk shape of the durably persisted active-document pointer — see
/// `PhotoDocumentStore.loadActiveDocumentID()`/`saveActiveDocumentID(_:)`.
private struct ActivePointerRecord: Codable {
    var documentID: UUID?
}

/// On-disk shape of a document record. Kept separate from the public
/// `PhotoDocument` so the working location can be stored in a form that
/// survives the store's `rootURL` moving, while callers of `PhotoDocument`
/// itself always see a resolved, directly usable `workingURL`.
///
/// `workingPathComponents` is new; its absence (as in every record written
/// before this type existed) is not an error — `workingURL` is always
/// populated and used as the fallback, and an absent app-copy
/// `workingPathComponents` is opportunistically migrated by `loadDocument`.
private struct PhotoDocumentRecord: Codable {
    /// Whether a creation has finished being handed off to the user
    /// (`.committed`) or might still be interrupted mid-handoff
    /// (`.pending`). Backs crash-durable creation tracking — see
    /// `reconcileOrphanedImports(activePointer:)`.
    enum LifecycleState: String, Codable {
        case pending
        case committed
    }

    var id: UUID
    var storageMode: PhotoDocumentStorageMode
    var workingPathComponents: [String]?
    var workingURL: URL
    var sourceURL: URL
    var sourceBookmarkData: Data?
    var sourceFingerprint: FileFingerprint
    var workingFingerprint: FileFingerprint
    /// Absent (`nil`) in every record written before crash-durable
    /// creation tracking existed. Treated as `.committed` for backward
    /// compatibility: those records were always written by a single,
    /// synchronous commit step with no separate pending phase a crash
    /// could land in the middle of.
    var lifecycleState: LifecycleState?
    /// Absent (`nil`) in every record written before full-content digests
    /// existed. See `PhotoDocument.contentDigestSHA256` and
    /// `relinkInPlaceDocument`'s legacy fallback.
    var contentDigestSHA256: String?
    /// Absent in records written before the versioned RAW baseline existed.
    /// It remains optional on disk so the read path can preserve the historic
    /// native policy until that record is rewritten.
    var rawRenderingCompatibility: RawRenderingCompatibility?
    var indexedPhotoID: PhotoID?
    var indexedSourceBinding: PhotoDocumentStore.IndexedSourceBinding?

    var effectiveLifecycleState: LifecycleState { lifecycleState ?? .committed }
    var effectiveRawRenderingCompatibility: RawRenderingCompatibility {
        rawRenderingCompatibility ?? .native
    }
}

/// Result of a `reconcileOrphanedImports()` pass.
public struct PhotoDocumentReconciliationReport: Equatable, Sendable {
    /// `Documents/` directories found with no record at all, and removed.
    public let removedOrphanIDs: [UUID]
    /// `Sidecars/<uuid>` directories found with no record at all, and
    /// removed — the sidecar-side counterpart to `removedOrphanIDs`. A kill
    /// between `saveAdjustments` writing a sidecar and the record that
    /// would reference it existing can leave one of these behind.
    public let removedOrphanSidecarIDs: [UUID]
    /// `Sidecars/` entries whose name isn't even a well-formed UUID —
    /// too malformed to safely treat as an orphan (it may not be this
    /// store's data at all) and left completely untouched. Contains only
    /// each entry's own directory name, never a full path.
    public let ignoredSidecarEntries: [String]
    /// Pending records that matched the remembered active document and
    /// were promoted to `.committed` — the app survived far enough to hand
    /// this document off to the user before being killed.
    public let promotedPendingIDs: [UUID]
    /// Pending records that did *not* match the active document (or there
    /// was none) and were rolled back — record, sidecar, and (for
    /// `.appCopy`) its `Documents/` copy.
    public let rolledBackPendingIDs: [UUID]
    /// Entries that could not be fully resolved, keyed by id, with a
    /// fixed, path-free diagnostic description. Left in place for a later
    /// call to retry.
    public let failures: [UUID: String]
    /// `true` when the active-document pointer itself could not be read or
    /// decoded (`ActiveDocumentPointer.corrupt`). When this is `true`,
    /// pass 2 (every pending record) was skipped entirely — promoting or
    /// rolling back *anything* while the pointer's own content can't be
    /// trusted risks acting on the wrong document. Orphan copy/sidecar
    /// directories with no record at all (`removedOrphanIDs`/
    /// `removedOrphanSidecarIDs`) are unaffected, since that determination
    /// never depended on the pointer.
    public let activePointerWasUnreadable: Bool

    public init(
        removedOrphanIDs: [UUID],
        removedOrphanSidecarIDs: [UUID] = [],
        ignoredSidecarEntries: [String] = [],
        promotedPendingIDs: [UUID] = [],
        rolledBackPendingIDs: [UUID] = [],
        failures: [UUID: String],
        activePointerWasUnreadable: Bool = false
    ) {
        self.removedOrphanIDs = removedOrphanIDs
        self.removedOrphanSidecarIDs = removedOrphanSidecarIDs
        self.ignoredSidecarEntries = ignoredSidecarEntries
        self.promotedPendingIDs = promotedPendingIDs
        self.rolledBackPendingIDs = rolledBackPendingIDs
        self.failures = failures
        self.activePointerWasUnreadable = activePointerWasUnreadable
    }
}

/// Result of `PhotoDocumentStore.committedDocuments()`.
public struct PhotoDocumentListing: Equatable, Sendable {
    /// Every committed document whose record decoded cleanly and whose
    /// working file was confirmed present, in stable ascending `UUID`
    /// order.
    public let documents: [PhotoDocument]
    /// Committed-looking records that could not be read back, keyed by the
    /// `UUID` their filename names, with a fixed, path-free diagnostic —
    /// never `(error as NSError).localizedDescription`, which can embed an
    /// absolute path. A `.pending` record is never reported here: it is
    /// simply absent from both `documents` and `failures`, exactly as
    /// `reconcileOrphanedImports(activePointer:)` alone is responsible for
    /// promoting or rolling it back.
    public let failures: [UUID: String]

    public init(documents: [PhotoDocument], failures: [UUID: String]) {
        self.documents = documents
        self.failures = failures
    }
}
