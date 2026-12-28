import Foundation
import Localization
import OSLog
import RawProcessingCore

public struct LibraryScanResult: Sendable, Equatable {
    public var libraryID: LibraryID
    public var indexedCount: Int
    public var failedCount: Int
    public var ambiguousCount: Int
    public var movedCount: Int
    public var wasCancelled: Bool
    /// Set when the manifest could not be persisted — a read-only drive, for
    /// instance. The local index is still usable; the portable copy just didn't
    /// get updated.
    public var manifestWriteFailure: String?
    /// The failing error's own `recoverySuggestion`, when it has one. Callers
    /// showing `manifestWriteFailure` to the user should prefer this over any
    /// generic advice of their own — "unlock the drive" is correct for a
    /// read-only volume but actively wrong for e.g. insufficient disk space,
    /// and the two are indistinguishable from `manifestWriteFailure`'s plain
    /// text alone.
    public var manifestWriteRecoverySuggestion: String?
    public var completedAt: Date
    /// Photos the index did not have before. Empty for the first scan of a folder.
    public var addedPhotoIDs: [PhotoID]
    /// Files left for later because they may still be copied.
    public var arrivingCount: Int

    public init(
        libraryID: LibraryID,
        indexedCount: Int,
        failedCount: Int,
        ambiguousCount: Int,
        movedCount: Int,
        wasCancelled: Bool,
        manifestWriteFailure: String? = nil,
        manifestWriteRecoverySuggestion: String? = nil,
        completedAt: Date,
        addedPhotoIDs: [PhotoID] = [],
        arrivingCount: Int = 0
    ) {
        self.libraryID = libraryID
        self.indexedCount = indexedCount
        self.failedCount = failedCount
        self.ambiguousCount = ambiguousCount
        self.movedCount = movedCount
        self.wasCancelled = wasCancelled
        self.manifestWriteFailure = manifestWriteFailure
        self.manifestWriteRecoverySuggestion = manifestWriteRecoverySuggestion
        self.completedAt = completedAt
        self.addedPhotoIDs = addedPhotoIDs
        self.arrivingCount = arrivingCount
    }
}

public enum LibraryScanEvent: Sendable {
    case started(LibraryID)
    /// A page of freshly indexed photos, for incremental display (spec §6.1).
    case photosIndexed([PhotoAsset])
    case photoFailed(relativePath: String, reason: String)
    case finished(LibraryScanResult)
    case failed(LibraryError)
}

public enum LibraryError: Error, Equatable, Sendable {
    case bookmark(BookmarkError)
    case sidecar(SidecarError)
    case offline(path: String)
    case notFound(LibraryID)
    case indexUnavailable(String)
    /// Spec §13.9: resetting the local index closes the live SQLite connection,
    /// which an active scan is still writing through.
    case resetRefusedWhileScanning
    case resetFailed(String)
    /// Spec §7: the folder being added is a reliably-detected ancestor or
    /// descendant of an already-known source. Rejected before any bookmark,
    /// in-memory, index, manifest, or source mutation, so nothing needs to be
    /// rolled back.
    case overlappingSource
    /// Spec §7 step 3: the folder being added shares only a bounded root
    /// fingerprint with an existing source — never a manifest `LibraryID` or
    /// a bookmark-resolved resource identifier. Never auto-relinked or
    /// auto-reused; the caller must ask the user to confirm before either
    /// adding it as new or reusing the named library.
    case ambiguousSource(LibraryID)
    /// Spec §7: the folder being added has a confirmed manifest `LibraryID`
    /// that disagrees with an already-known source's confirmed manifest
    /// `LibraryID`, even though other evidence (path, resource identifier)
    /// suggests they might be the same physical folder. A confirmed
    /// disagreement is never downgraded to a silent reuse.
    case manifestConflict(LibraryID)
    /// Spec §7: `relink(libraryID:to:)` was pointed at a folder that doesn't
    /// confirm as the same source being relinked. The bookmark, index and
    /// access scope for `libraryID` are left completely untouched.
    case relinkTargetMismatch(LibraryID)
    /// `removeLibrary` removed the authoritative bookmark but then failed to
    /// remove the rebuildable index rows, and the attempted bookmark rollback
    /// also failed. The actor's in-memory state and access scope are left
    /// untouched for this run, and callers must treat the removal as
    /// unresolved rather than successful.
    case removeLibraryRollbackFailed(
        libraryID: LibraryID,
        indexFailure: String,
        rollbackFailure: String
    )
    /// Phase 3 Task 3.5: `deleteVirtualCopy(_:)` refuses to run against a
    /// `PhotoAsset` that isn't itself a virtual copy (`variantOf == nil`) --
    /// this is never a "delete the original photo" operation.
    case notAVirtualCopy(PhotoID)
    /// A pending local registry transaction could not be rolled back. The
    /// journal remains in Application Support and all registry mutations stay
    /// blocked until a later recovery attempt succeeds.
    case registryRecoveryRequired
}

/// Safe, structured reason a remembered source could not be restored. These
/// values deliberately carry no paths or underlying error strings, so callers
/// can present them without exposing private filesystem details.
public enum LibraryRestoreDiagnostic: Equatable, Sendable {
    case authorizationFailure
    case manifestConflict
    case manifestMissing
    case corruptManifest
    case unsupportedManifest
    case manifestUnavailable
    case persistenceFailure
}

extension LibraryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .bookmark(let error): return error.errorDescription
        case .sidecar(let error): return error.errorDescription
        case .offline: return L10n.t("The drive holding this library isn't connected.")
        case .notFound: return L10n.t("That photo folder is no longer in your library list.")
        case .indexUnavailable(let message):
            return "\(L10n.t("The local index is unavailable.")) \(message)"
        case .resetRefusedWhileScanning:
            return L10n.t("The local index can't be reset while a scan is in progress.")
        case .resetFailed(let message):
            return "\(L10n.t("The local index couldn't be reset.")) \(message)"
        case .overlappingSource:
            return L10n.t("This folder overlaps a photo library you already added.")
        case .ambiguousSource:
            return L10n.t("LumaHarbor can't confirm whether this is a source you already added.")
        case .manifestConflict:
            return L10n.t("This folder's saved identity doesn't match a library you already added.")
        case .relinkTargetMismatch:
            return L10n.t("This folder doesn't match the library you're reconnecting.")
        case .removeLibraryRollbackFailed:
            return L10n.t("The photo folder couldn't be removed cleanly.")
        case .registryRecoveryRequired:
            return L10n.t("LumaHarbor couldn't safely recover a pending library change.")
        case .notAVirtualCopy:
            return L10n.t("This photo isn't a virtual copy.")
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .bookmark(let error): return error.recoverySuggestion
        case .sidecar(let error): return error.recoverySuggestion
        case .offline: return L10n.t("Reconnect the drive, then try again.")
        case .notFound: return L10n.t("Add the folder again.")
        case .indexUnavailable: return L10n.t("Quit and reopen LumaHarbor to rebuild the index.")
        case .resetRefusedWhileScanning:
            return L10n.t("Wait for the current scan to finish, then try again.")
        case .resetFailed: return L10n.t("Quit and reopen LumaHarbor, then try again.")
        case .overlappingSource:
            return L10n.t("Choose a folder that doesn't contain, or sit inside, an existing library.")
        case .ambiguousSource:
            return L10n.t("Confirm whether this is the same source, then try again.")
        case .manifestConflict:
            return L10n.t("Choose a different folder, or confirm which library this one belongs to.")
        case .relinkTargetMismatch:
            return L10n.t("Choose the folder that holds this exact library, then try again.")
        case .removeLibraryRollbackFailed:
            return L10n.t("Quit and reopen LumaHarbor, then check whether the folder still appears before trying again.")
        case .registryRecoveryRequired:
            return L10n.t("Quit and reopen LumaHarbor, then try again.")
        case .notAVirtualCopy:
            return nil
        }
    }
}

/// Ties folder access, scanning, the index and sidecars together.
///
/// An actor because everything it touches — the SQLite handle, the security
/// scopes, the in-memory library table — is shared mutable state that the UI and
/// background scans both reach for.
public actor PhotoLibraryService {
    private static let removalLogger = Logger(subsystem: "org.lumaharbor.LumaHarbor", category: "LibraryRemoval")
    private static let inPlaceLabelIOQueue = DispatchQueue(label: "org.lumaharbor.in-place-label", qos: .userInitiated)

    private let locations: ApplicationSupportLocations
    private let bookmarkStore: any BookmarkStoring
    private let registryTransactionStore: any RegistryTransactionStoring
    /// Replaceable so `resetRebuildableLocalData()` can swap in a fresh SQLite
    /// connection after closing this one, instead of the two ever being open
    /// on the same file at once.
    private var index: PhotoIndexStore
    private let decoder: any RawDecoding
    private let scanner: FolderScanner
    private let indexedEditStore: PhotoDocumentStore?
    private var lastAppCopyProjection: Task<AppCopyProjection, Error>?
    /// Shared with the document store, which writes edits to the same files on iPad.
    private let sidecarLocks: SidecarLocks
    private let makeLabelFileCoordinator: @Sendable () -> NSFileCoordinator
    private var pendingInPlaceLabelOperation: Task<Void, Never>?
    /// Counts both the current in-place label I/O and tasks queued behind it.
    /// The count is actor-isolated so reset's synchronous preflight observes
    /// every operation before it can close the index.
    private var pendingInPlaceLabelOperationCount = 0

    /// Held for the app's lifetime: dropping a `FolderAccessHandle` releases
    /// the security scope, so these must outlive every read of the folder.
    private var access: [LibraryID: any FolderAccessHandle] = [:]
    private var libraries: [LibraryID: LibraryFolder] = [:]
    private var restoreDiagnostics: [LibraryID: LibraryRestoreDiagnostic] = [:]
    /// Seam over resolving bookmarks/granting access (spec §7): the real
    /// implementation is `SystemFolderAccessResolver`; tests inject a fake
    /// so offline/needsAuthorization/stale-refresh/scope-pairing behaviour
    /// is verifiable deterministically, without a real removable volume.
    private let folderAccessResolver: any FolderAccessResolving
    private let resourceIdentityResolver: any ResourceIdentityResolving
    private let bookmarkDataCreator: any BookmarkDataCreating
    /// Schedules `scanLibraries`' per-source scans across a fixed two-slot
    /// budget (spec §9). Self-contained and not test-injectable: its own
    /// behavior is covered directly by `MultiSourceScanCoordinatorTests`.
    let scanCoordinator = MultiSourceScanCoordinator()

    /// How long one file's fingerprint+decode inspection may run before it's
    /// treated as an unresponsive provider (an unreachable, cloud-backed
    /// Files folder that never answers a read) rather than a slow one.
    static let providerRequestTimeout: Duration = .seconds(30)
    /// Seam over waiting out that timeout: production really waits; a test
    /// substitutes a sleep that resolves immediately (while still recording
    /// what duration it was asked to wait), so the 30-second path is provable
    /// without an actual 30-second wait.
    private let providerTimeoutSleep: @Sendable (Duration) async throws -> Void
    /// How many files are read side by side. Scans that run together share it.
    private let filesReadAtOnce: Int
    /// A drive that takes longer for one file gets them one after the other.
    /// Side by side, healthy files could run into `providerRequestTimeout`.
    static let slowFileRead: Duration = .seconds(2)

    /// How many `performScan` calls are currently running, across every
    /// library. Incremented at the top of `performScan` and decremented via
    /// `defer`, so every exit path — cancellation, early failure, normal
    /// completion — accounts for itself.
    private var activeScanCount = 0
    private var runningScans: [LibraryID: Int] = [:]
    /// What the last complete scan of a folder found, to notice later changes.
    private var folderListings: [LibraryID: FolderListing] = [:]
    /// New photos since the last complete scan. A stopped scan leaves them here,
    /// and the next complete one reports them.
    private var unreportedPhotoIDs: [LibraryID: Set<PhotoID>] = [:]

    /// The scan each library is currently running. Anything older that comes
    /// back late is a ghost and must not write (addendum §3.5).
    private var currentScanGeneration: [LibraryID: UInt64] = [:]
    private var scanGenerationCounter: UInt64 = 0
    // A scan already in flight must never overwrite a newer local label.
    private var colorLabelWritesDuringScan: [LibraryID: Set<PhotoID>] = [:]
    /// The same for curation and the edit badge. Each value is dropped when the
    /// scan reads the photo, so what is left is newer than the scan's own read.
    private var projectionsDuringScan: [LibraryID: [PhotoID: NewerProjection]] = [:]

    private struct NewerProjection {
        var curation: PhotoCuration?
        var editState: (hasEdits: Bool, lastEditAt: Date?)?
    }

    private func noteProjectionDuringScan(of id: PhotoID, _ update: (inout NewerProjection) -> Void) {
        for libraryID in Array(projectionsDuringScan.keys) {
            update(&projectionsDuringScan[libraryID, default: [:]][id, default: NewerProjection()])
        }
    }

    private func applyProjectionDuringScan(to asset: inout PhotoAsset) {
        guard let newer = projectionsDuringScan[asset.libraryID]?[asset.id] else { return }
        if let curation = newer.curation {
            asset.rating = curation.rating
            asset.flag = curation.flag
            asset.keywords = curation.keywords
            asset.curationMigrationPending = false
        }
        if let editState = newer.editState {
            asset.hasEdits = editState.hasEdits
            asset.lastEditAt = editState.lastEditAt
        }
    }

    /// Virtual copies made or deleted while a library is being scanned. The
    /// scan works from what it read at its start and must not undo these. The
    /// list stays until the manifest has them, also when no scan is running.
    private struct CopyChanges {
        private(set) var added: [PhotoRecord] = []
        private(set) var deleted: Set<PhotoID> = []
        /// The original of each deleted copy. Copies made from it move there.
        private(set) var originals: [PhotoID: PhotoID] = [:]

        mutating func add(_ record: PhotoRecord) { added.append(record) }

        mutating func delete(_ id: PhotoID, original: PhotoID?) {
            added.removeAll { $0.photoID == id }
            deleted.insert(id)
            originals[id] = original
        }

        func parent(_ id: PhotoID?) -> PhotoID? { id.map { originals[$0] ?? $0 } }

        /// Changes copy records only. For originals the scan is right.
        /// `stored` is the manifest as it is on disk now: a copy can also be
        /// recorded by the document store or by another device.
        func apply(to manifest: inout LibraryManifest, stored: LibraryManifest?) {
            let replaced = deleted.union(added.map(\.photoID))
            manifest.photos.removeAll { replaced.contains($0.photoID) }
            let known = replaced.union(manifest.photos.map(\.photoID))
            let copies = added + (stored?.photos.filter { $0.variantOf != nil && !known.contains($0.photoID) } ?? [])
            if !copies.isEmpty {
                manifest.photos += copies
                manifest.photos.sort { $0.relativePath < $1.relativePath }
            }
            guard !originals.isEmpty else { return }
            for position in manifest.photos.indices {
                manifest.photos[position].variantOf = parent(manifest.photos[position].variantOf)
            }
        }

        /// What `stored` does not show yet, or `nil` when it shows everything.
        func missing(from stored: LibraryManifest) -> CopyChanges? {
            let rest = CopyChanges(
                // The document store records a copy without its name.
                added: added.filter { copy in
                    stored.record(for: copy.photoID).map { $0.variantName != copy.variantName } ?? true
                },
                deleted: deleted.intersection(stored.photos.map(\.photoID)),
                originals: originals.filter { copy in stored.photos.contains { $0.variantOf == copy.key } }
            )
            return rest.added.isEmpty && rest.deleted.isEmpty && rest.originals.isEmpty ? nil : rest
        }
    }
    private var copyChangesDuringScan: [LibraryID: CopyChanges] = [:]

    /// For a scan that ended. Without a manifest to compare with, all is kept.
    private func dropStoredCopyChanges(of libraryID: LibraryID, in repository: FileSidecarRepository) {
        guard let changes = copyChangesDuringScan[libraryID] else { return }
        if changes.added.isEmpty, changes.deleted.isEmpty, changes.originals.isEmpty {
            copyChangesDuringScan[libraryID] = nil
        } else if let stored = try? repository.loadManifest(quarantinesCorruption: false) {
            copyChangesDuringScan[libraryID] = changes.missing(from: stored)
        }
    }

    private func wasDeletedDuringScan(_ photo: PhotoAsset) -> Bool {
        copyChangesDuringScan[photo.libraryID]?.deleted.contains(photo.id) == true
    }

    private func scanStampsURL(for id: LibraryID) -> URL {
        locations.scanStampsURL.appendingPathComponent("\(id).plist")
    }

    private func isCurrentScan(libraryID: LibraryID, generation: UInt64) -> Bool {
        currentScanGeneration[libraryID] == generation
    }

    public init(
        locations: ApplicationSupportLocations,
        bookmarkStore: (any BookmarkStoring)? = nil,
        decoder: any RawDecoding = CoreImageRawDecoder(),
        scanner: FolderScanner = FolderScanner(),
        folderAccessResolver: any FolderAccessResolving = SystemFolderAccessResolver(),
        resourceIdentityResolver: any ResourceIdentityResolving = SystemResourceIdentityResolver(),
        indexedEditStore: PhotoDocumentStore? = nil
    ) throws {
        try self.init(
            locations: locations,
            bookmarkStore: bookmarkStore,
            decoder: decoder,
            scanner: scanner,
            folderAccessResolver: folderAccessResolver,
            resourceIdentityResolver: resourceIdentityResolver,
            bookmarkDataCreator: SystemBookmarkDataCreator(),
            registryTransactionStore: nil,
            indexedEditStore: indexedEditStore
        )
    }

    init(
        locations: ApplicationSupportLocations,
        bookmarkStore: (any BookmarkStoring)? = nil,
        decoder: any RawDecoding = CoreImageRawDecoder(),
        scanner: FolderScanner = FolderScanner(),
        folderAccessResolver: any FolderAccessResolving = SystemFolderAccessResolver(),
        resourceIdentityResolver: any ResourceIdentityResolving = SystemResourceIdentityResolver(),
        bookmarkDataCreator: any BookmarkDataCreating = SystemBookmarkDataCreator(),
        registryTransactionStore: (any RegistryTransactionStoring)?,
        indexedEditStore: PhotoDocumentStore? = nil,
        providerTimeoutSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        // Two cores stay free for the picture on the screen.
        filesReadAtOnce: Int = min(6, max(1, ProcessInfo.processInfo.activeProcessorCount - 2)),
        makeLabelFileCoordinator: @escaping @Sendable () -> NSFileCoordinator = { NSFileCoordinator() }
    ) throws {
        try locations.createDirectories()
        self.locations = locations
        self.bookmarkStore = bookmarkStore
            ?? FileBookmarkStore(directoryURL: locations.bookmarksDirectoryURL)
        self.registryTransactionStore = registryTransactionStore
            ?? FileRegistryTransactionStore(directoryURL: locations.registryTransactionsDirectoryURL)
        let index = try PhotoIndexStore(databaseURL: locations.databaseURL)
        self.index = index
        indexedEditStore?.libraryIndex.withLock { $0 = index }
        self.decoder = decoder
        self.scanner = scanner
        self.indexedEditStore = indexedEditStore
        self.sidecarLocks = indexedEditStore?.sidecarLocks ?? SidecarLocks()
        self.folderAccessResolver = folderAccessResolver
        self.resourceIdentityResolver = resourceIdentityResolver
        self.bookmarkDataCreator = bookmarkDataCreator
        self.providerTimeoutSleep = providerTimeoutSleep
        self.filesReadAtOnce = filesReadAtOnce
        self.makeLabelFileCoordinator = makeLabelFileCoordinator
    }

    public var indexStore: PhotoIndexStore { index }

    // MARK: - Libraries

    public func knownLibraries() -> [LibraryFolder] {
        libraries.values.sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
    }

    public func library(id: LibraryID) -> LibraryFolder? {
        libraries[id]
    }

    public func restoreDiagnostic(for libraryID: LibraryID) -> LibraryRestoreDiagnostic? {
        restoreDiagnostics[libraryID]
    }

    /// Registers a folder the user just picked. The open panel has already
    /// granted access, so this only has to remember it (spec §7).
    ///
    /// The whole decision is a strictly read-only, order-independent
    /// preflight (spec §7): every currently-known library's relationship to
    /// the candidate is collected up front — nothing is mutated while doing
    /// so — before any bookmark, index, in-memory or source mutation
    /// happens. A reliably-detected exact match focuses the existing source
    /// instead of duplicating it. A reliably-detected parent/child overlap
    /// or a confirmed manifest conflict is rejected. Uncertain matches
    /// require confirmation before adding as new. Confirmation cannot
    /// override a confirmed match, overlap, or manifest conflict.
    @discardableResult
    public func addLibrary(
        at url: URL,
        displayName: String? = nil,
        sourceKind: LibrarySourceKind = .externalFolder,
        confirmAmbiguousSource: LibraryID? = nil
    ) throws -> LibraryFolder {
        try recoverPendingRegistryTransaction()
        let repository = FileSidecarRepository(libraryRootURL: url)
        let confirmedManifestID = try Self.requireConfirmedManifestID(
            from: repository.probeManifest(), path: url.path
        )
        let candidateIdentity = LibrarySourceIdentity.resolve(
            url: url,
            confirmedManifestLibraryID: confirmedManifestID,
            resourceIdentityResolver: resourceIdentityResolver
        )

        switch try preflightDecision(for: candidateIdentity, confirmAmbiguousSource: confirmAmbiguousSource) {
        case .reject(let error):
            throw error
        case .focus(let existing):
            return try focusExistingLibrary(
                existing, at: url, displayName: displayName,
                candidateIdentity: candidateIdentity, repository: repository
            )
        case .addNew:
            return try createNewLibrary(
                at: url, displayName: displayName, sourceKind: sourceKind,
                confirmedManifestID: confirmedManifestID,
                candidateIdentity: candidateIdentity, repository: repository
            )
        }
    }

    private enum PreflightOutcome {
        case addNew
        case focus(LibraryFolder)
        case reject(LibraryError)
    }

    /// Compares `candidate` against *every* currently-known library, then
    /// decides using a fixed precedence over the whole collected set (spec
    /// §7): nothing is decided — or mutated — while iterating, and the
    /// specific error/outcome returned does not depend on `Dictionary`
    /// iteration order, only on the (order-independent) set of
    /// relationships found. Precedence, strongest first: any `.conflict`;
    /// any `.ancestor`/`.descendant` overlap; any `.ambiguous`; more than one
    /// `.same` match (itself a data inconsistency, treated as ambiguous);
    /// exactly one `.same` match focuses it; otherwise every relationship is
    /// `.distinct` and a fresh library is added.
    /// A confirmed retry may proceed if the same uncertain match remains
    /// first and there is no confirmed match, conflict, or overlap.
    ///
    /// Propagates a `bookmarkStore.load` failure for any known library
    /// rather than treating a lookup failure as "no identity" (spec §7):
    /// an I/O or decode error must fail the whole preflight closed, never
    /// silently read as `.distinct`.
    private func preflightDecision(
        for candidate: LibrarySourceIdentity,
        confirmAmbiguousSource: LibraryID?
    ) throws -> PreflightOutcome {
        struct Match {
            let library: LibraryFolder
            let relationship: SourceRelationship
        }

        var matches: [Match] = []
        for existing in libraries.values {
            let relationship = try identity(for: existing).relationship(to: candidate)
            matches.append(Match(library: existing, relationship: relationship))
        }
        // Stable, content-derived order so the specific error/library
        // reported never depends on `Dictionary`'s iteration order.
        matches.sort { $0.library.id.description < $1.library.id.description }

        if let conflict = matches.first(where: { $0.relationship == .conflict }) {
            return .reject(.manifestConflict(conflict.library.id))
        }
        if matches.contains(where: { $0.relationship == .ancestor || $0.relationship == .descendant }) {
            return .reject(.overlappingSource)
        }
        let sameMatches = matches.filter { $0.relationship == .same }.map(\.library)
        if confirmAmbiguousSource != nil, let same = sameMatches.first {
            return .reject(.manifestConflict(same.id))
        }
        if let ambiguous = matches.first(where: { $0.relationship == .ambiguous }),
           ambiguous.library.id != confirmAmbiguousSource {
            return .reject(.ambiguousSource(ambiguous.library.id))
        }
        switch sameMatches.count {
        case 0: return .addNew
        case 1: return .focus(sameMatches[0])
        default:
            // Two different known libraries both confirm as the same
            // candidate: a data inconsistency, not a safe auto-pick between
            // them (spec §7).
            return .reject(.ambiguousSource(sameMatches[0].id))
        }
    }

    /// Classifies a read-only manifest probe into either a confirmed
    /// manifest `LibraryID` (or `nil` for a folder that simply has none yet)
    /// or a thrown, safe error — corrupt/unsupported-schema/unavailable must
    /// abort the add/focus/relink outright, never be silently treated as
    /// "no manifest" (spec §7).
    private static func requireConfirmedManifestID(
        from probe: ManifestProbeResult,
        path: String
    ) throws -> LibraryID? {
        switch probe {
        case .absent:
            return nil
        case .valid(let manifest):
            return manifest.libraryID
        case .corrupt(let reason):
            throw LibraryError.sidecar(.corruptManifest(quarantinedAt: nil, reason: reason))
        case .unsupportedSchema(let found, let supported):
            throw LibraryError.sidecar(.unsupportedSchemaVersion(found: found, supported: supported))
        case .unavailable:
            throw LibraryError.offline(path: path)
        }
    }

    private enum RestoreManifestValidation {
        case accepted(confirmedID: LibraryID?, requiresBackfill: Bool)
        case blocked(LibraryRestoreDiagnostic)
    }

    private static func validateManifestForRestore(
        persisted: LibraryID?,
        ownLibraryID: LibraryID,
        probe: ManifestProbeResult
    ) -> RestoreManifestValidation {
        switch probe {
        case .valid(let manifest):
            if let persisted {
                return persisted == manifest.libraryID
                    ? .accepted(confirmedID: persisted, requiresBackfill: false)
                    : .blocked(.manifestConflict)
            }
            return manifest.libraryID == ownLibraryID
                ? .accepted(confirmedID: ownLibraryID, requiresBackfill: true)
                : .blocked(.manifestConflict)
        case .absent:
            return persisted == nil
                ? .accepted(confirmedID: nil, requiresBackfill: false)
                : .blocked(.manifestMissing)
        case .corrupt:
            return .blocked(.corruptManifest)
        case .unsupportedSchema:
            return .blocked(.unsupportedManifest)
        case .unavailable:
            return .blocked(.manifestUnavailable)
        }
    }

    private func makeBookmarkData(for url: URL) throws -> Data {
        do {
            return try bookmarkDataCreator.makeBookmarkData(for: url)
        } catch let error as BookmarkError {
            throw LibraryError.bookmark(error)
        }
    }

    /// Mints a brand-new `LibraryFolder` for a candidate the preflight found
    /// no relationship to any known library for.
    ///
    /// Guards against a `LibraryID` collision before any mutation (spec §7):
    /// even though the preflight found nothing matching, a drifted or
    /// corrupted confirmed-ID record could in principle let two different
    /// physical folders both claim the same `LibraryID` — this never
    /// silently overwrites an existing `libraries` entry or bookmark record,
    /// it rejects.
    ///
    /// Otherwise staged so a mid-way failure can never leave
    /// `access`/`libraries` pointing at a source the persistent stores don't
    /// agree on: for a folder with no manifest yet, the manifest is written
    /// *before* anything is persisted, so a successful write and the
    /// confirmed ID it establishes land in the exact same bookmark save —
    /// never a separate best-effort backfill that could leave the disk
    /// manifest and the local registry disagreeing. The bookmark is written
    /// first, the index second — an index failure rolls the just-written
    /// bookmark back out — and only once both stores agree does this touch
    /// the security scope or in-memory state at all.
    private func createNewLibrary(
        at url: URL,
        displayName: String?,
        sourceKind: LibrarySourceKind,
        confirmedManifestID: LibraryID?,
        candidateIdentity: LibrarySourceIdentity,
        repository: FileSidecarRepository
    ) throws -> LibraryFolder {
        let libraryID = confirmedManifestID ?? LibraryID()

        guard libraries[libraryID] == nil else {
            throw LibraryError.manifestConflict(libraryID)
        }
        guard try bookmarkStore.load(libraryID: libraryID) == nil else {
            throw LibraryError.manifestConflict(libraryID)
        }
        guard try index.library(id: libraryID) == nil,
              try index.photoCount(inLibrary: libraryID) == 0 else {
            throw LibraryError.manifestConflict(libraryID)
        }

        let bookmarkData = try makeBookmarkData(for: url)

        var confirmedID = confirmedManifestID
        if confirmedID == nil, repository.isWritable,
           (try? repository.write(manifest: LibraryManifest(libraryID: libraryID))) != nil {
            confirmedID = libraryID
        }

        let folder = LibraryFolder(
            id: libraryID,
            displayName: displayName ?? url.lastPathComponent,
            rootURL: url,
            sourceKind: sourceKind,
            connectionState: repository.isWritable ? .ready : .readOnly,
            scanState: .idle
        )

        let storedBookmark = StoredBookmark(
            libraryID: libraryID,
            displayName: folder.displayName,
            lastKnownPath: url.path,
            bookmarkData: bookmarkData,
            sourceKind: sourceKind,
            scanState: .idle,
            confirmedManifestLibraryID: confirmedID,
            resourceIdentifier: candidateIdentity.resourceIdentifier,
            volumeIdentifier: candidateIdentity.volumeIdentifier,
            rootFingerprint: candidateIdentity.rootFingerprint
        )

        try applyRegistryTransaction(
            kind: .freshAdd,
            previousBookmark: nil,
            intendedBookmark: storedBookmark,
            previousLibrary: nil,
            intendedLibrary: folder
        )

        // COMMIT: only now touch the security scope and in-memory state,
        // now that both persistent stores agree.
        access[libraryID] = folderAccessResolver.grant(url: url)
        libraries[libraryID] = folder
        restoreDiagnostics.removeValue(forKey: libraryID)

        return folder
    }

    /// Re-points an already-known library at the exact folder the user just
    /// picked again, rather than minting a second `LibraryFolder` for the
    /// same physical location (spec §7). Shared by `addLibrary`'s `.same`
    /// branch and by `relink`; `displayName` is preserved when none is
    /// supplied, instead of being derived from the URL.
    ///
    /// The baseline read must fail closed, not be swallowed into "no
    /// previous bookmark" — that would make a later rollback *delete* a
    /// perfectly good existing record instead of restoring it (spec §7).
    /// Otherwise it uses the same durable rollback-to-old-state journal as
    /// `createNewLibrary`. A mid-way failure never touches actor memory or
    /// access. If rollback cannot finish, the journal stays in Application
    /// Support, a safe `.registryRecoveryRequired` error is returned, and a
    /// later same-session or restart recovery deterministically restores the
    /// old bookmark/index snapshot before any other registry mutation runs.
    private func focusExistingLibrary(
        _ existing: LibraryFolder,
        at url: URL,
        displayName: String?,
        candidateIdentity: LibrarySourceIdentity,
        repository: FileSidecarRepository,
        transactionKind: RegistryTransactionKind = .focus
    ) throws -> LibraryFolder {
        let previousStoredBookmark = try bookmarkStore.load(libraryID: existing.id)

        let bookmarkData = try makeBookmarkData(for: url)

        var folder = existing
        folder.rootURL = url
        folder.lastKnownPath = url.path
        folder.connectionState = repository.isWritable ? .ready : .readOnly
        if let displayName {
            folder.displayName = displayName
        }

        let newStoredBookmark = StoredBookmark(
            libraryID: existing.id,
            displayName: folder.displayName,
            lastKnownPath: url.path,
            bookmarkData: bookmarkData,
            sourceKind: existing.sourceKind,
            scanState: folder.scanState,
            confirmedManifestLibraryID: candidateIdentity.confirmedManifestLibraryID,
            resourceIdentifier: candidateIdentity.resourceIdentifier,
            volumeIdentifier: candidateIdentity.volumeIdentifier,
            rootFingerprint: candidateIdentity.rootFingerprint
        )

        let previousLibrary = try index.library(id: existing.id) ?? existing
        try applyRegistryTransaction(
            kind: transactionKind,
            previousBookmark: previousStoredBookmark,
            intendedBookmark: newStoredBookmark,
            previousLibrary: previousLibrary,
            intendedLibrary: folder
        )

        access[existing.id]?.stop()
        access[existing.id] = folderAccessResolver.grant(url: url)
        libraries[existing.id] = folder
        restoreDiagnostics.removeValue(forKey: existing.id)

        return folder
    }

    /// Explicit retry hook for UI/startup code after a safe
    /// `.registryRecoveryRequired` failure. Every mutating public entry point
    /// also invokes the same recovery automatically before doing any work.
    public func recoverPendingRegistryChanges() throws {
        try recoverPendingRegistryTransaction()
    }

    private func applyRegistryTransaction(
        kind: RegistryTransactionKind,
        previousBookmark: StoredBookmark?,
        intendedBookmark: StoredBookmark,
        previousLibrary: LibraryFolder?,
        intendedLibrary: LibraryFolder
    ) throws {
        try recoverPendingRegistryTransaction()

        let record = RegistryTransactionRecord(
            transactionID: UUID(),
            libraryID: intendedBookmark.libraryID,
            kind: kind,
            previousBookmark: previousBookmark,
            intendedBookmark: intendedBookmark,
            previousLibrary: previousLibrary.map(LibraryFolderSnapshot.init),
            intendedLibrary: LibraryFolderSnapshot(intendedLibrary)
        )
        try record.validate()

        // PREPARE: no bookmark/index mutation is legal before this durable
        // record exists.
        try registryTransactionStore.save(record)

        do {
            try bookmarkStore.save(intendedBookmark)
            try index.upsert(library: intendedLibrary)
            // Commit point. Actor memory/access is updated by the caller only
            // after this non-rebuildable record has durably disappeared.
            try registryTransactionStore.remove()
        } catch let operationError {
            do {
                try rollbackRegistryTransaction(record)
                try registryTransactionStore.remove()
            } catch {
                throw LibraryError.registryRecoveryRequired
            }
            throw operationError
        }
    }

    private func recoverPendingRegistryTransaction() throws {
        let pending: RegistryTransactionRecord?
        do {
            pending = try registryTransactionStore.load()
        } catch {
            throw LibraryError.registryRecoveryRequired
        }
        guard let pending else { return }

        do {
            try pending.validate()
            try rollbackRegistryTransaction(pending)
            try registryTransactionStore.remove()
        } catch {
            throw LibraryError.registryRecoveryRequired
        }
    }

    /// Idempotent rollback-to-old-state. Both stores are attempted even when
    /// the first one fails, so a later retry can finish whichever half still
    /// differs. The journal is cleared only by the caller after both succeed.
    private func rollbackRegistryTransaction(_ record: RegistryTransactionRecord) throws {
        try record.validate()
        var firstError: Error?

        do {
            if let previousBookmark = record.previousBookmark {
                try bookmarkStore.save(previousBookmark)
            } else {
                try bookmarkStore.remove(libraryID: record.libraryID)
            }
        } catch {
            firstError = error
        }

        do {
            if let previousLibrary = record.previousLibrary {
                try index.upsert(library: previousLibrary.folder)
            } else {
                switch record.kind {
                case .freshAdd:
                    // The collision gate proved the ID had no pre-existing
                    // rows, so everything written by this failed add is an
                    // orphan and may be removed together.
                    try index.removeLibrary(id: record.libraryID)
                case .focus, .relink, .restoreRefresh:
                    // Existing-source rollback must preserve exact photo rows
                    // even when the old index happened to lack its library
                    // metadata row.
                    try index.removeLibraryMetadata(id: record.libraryID)
                }
            }
        } catch {
            if firstError == nil { firstError = error }
        }

        if let firstError { throw firstError }
    }

    /// The identity a currently-known library presents for overlap/reuse
    /// comparison (spec §7): its confirmed manifest `LibraryID` (if any) and
    /// resource/volume identity are read from its persisted bookmark record,
    /// never assumed from its own in-memory `LibraryID` — so an offline or
    /// never-manifested source compares only on evidence that's actually
    /// been confirmed. Live path/volume data is added only while the source
    /// is actually reachable right now. A stale path only helps check for
    /// potential overlap with a candidate backed by a different resource ID.
    ///
    /// Throws on a bookmark-store I/O or decode failure rather than
    /// swallowing it (spec §7): a lookup that fails is not the same as a
    /// source with no identity, and treating it as `.distinct` would let a
    /// transient read glitch silently defeat overlap/conflict detection.
    private func identity(for folder: LibraryFolder) throws -> LibrarySourceIdentity {
        let stored = try bookmarkStore.load(libraryID: folder.id)
        var resourceIdentifier = stored?.resourceIdentifier
        var volumeIdentifier = stored?.volumeIdentifier
        var canonicalLivePath: String?
        var caseSensitivity: PathCaseSensitivity = .unknown

        if folder.isOnline {
            let live = LibrarySourceIdentity.resolve(
                url: folder.rootURL,
                confirmedManifestLibraryID: stored?.confirmedManifestLibraryID,
                resourceIdentityResolver: resourceIdentityResolver
            )
            resourceIdentifier = resourceIdentifier ?? live.resourceIdentifier
            volumeIdentifier = volumeIdentifier ?? live.volumeIdentifier
            canonicalLivePath = live.canonicalLivePath
            caseSensitivity = live.canonicalLivePathCaseSensitivity
        }

        return LibrarySourceIdentity(
            confirmedManifestLibraryID: stored?.confirmedManifestLibraryID,
            resourceIdentifier: resourceIdentifier,
            volumeIdentifier: volumeIdentifier,
            rootFingerprint: stored?.rootFingerprint,
            canonicalLivePath: canonicalLivePath,
            canonicalLivePathCaseSensitivity: caseSensitivity,
            lastKnownPath: stored.map {
                URL(fileURLWithPath: $0.lastKnownPath, isDirectory: true).standardizedFileURL.path
            }
        )
    }

    /// Restores every remembered folder at launch (spec §7).
    ///
    /// A bookmark that no longer resolves is reported as offline rather than
    /// dropped — the user's edits are on that drive, and guessing at another
    /// path is explicitly forbidden.
    @discardableResult
    public func restoreLibraries() throws -> [LibraryFolder] {
        try recoverPendingRegistryTransaction()
        let stored = try bookmarkStore.loadAll()

        let storedIDs = Set(stored.map(\.libraryID))
        for libraryID in Array(libraries.keys) where !storedIDs.contains(libraryID) {
            access.removeValue(forKey: libraryID)?.stop()
            libraries.removeValue(forKey: libraryID)
            restoreDiagnostics.removeValue(forKey: libraryID)
        }
        return try restore(stored)
    }

    /// Tries the folders that could not be opened at launch again, and returns
    /// the ones that are back. Called whenever the user returns to the app.
    ///
    /// Folders that are connected are left alone, and so are those that were
    /// refused because their identity did not match: only the user can decide
    /// about these.
    @discardableResult
    public func reconnectReturnedLibraries() throws -> [LibraryFolder] {
        let candidates = Set(libraries.values.filter { folder in
            guard folder.sourceKind != .appStorage, access[folder.id] == nil else { return false }
            switch restoreDiagnostics[folder.id] {
            case nil, .authorizationFailure?: break
            default: return false
            }
            #if os(macOS)
            // Resolving a bookmark can try to mount a network drive. That is
            // fine at launch, but not each time the app comes to the front.
            return FileManager.default.fileExists(atPath: folder.lastKnownPath)
            #else
            return true
            #endif
        }.map(\.id))
        guard !candidates.isEmpty else { return [] }
        try recoverPendingRegistryTransaction()
        // One that fails must not hide the others: they are connected now and
        // would not be returned again.
        return try bookmarkStore.loadAll().filter { candidates.contains($0.libraryID) }
            .flatMap { (try? restore([$0])) ?? [] }
            .filter(\.isOnline)
    }

    private func restore(_ bookmarks: [StoredBookmark]) throws -> [LibraryFolder] {
        var restored: [LibraryFolder] = []
        for bookmark in bookmarks {
            var folder = LibraryFolder(
                id: bookmark.libraryID,
                displayName: bookmark.displayName,
                rootURL: URL(fileURLWithPath: bookmark.lastKnownPath, isDirectory: true),
                lastKnownPath: bookmark.lastKnownPath,
                sourceKind: bookmark.sourceKind,
                connectionState: .needsAuthorization,
                scanState: bookmark.scanState.normalizedForRestore
            )
            let persistedFolder = folder

            let stagedAccess: any FolderAccessHandle
            do {
                stagedAccess = try folderAccessResolver.resolve(bookmarkData: bookmark.bookmarkData)
            } catch {
                folder.connectionState = .needsAuthorization
                folder = try commitDisconnectedRestore(
                    folder: folder,
                    diagnostic: .authorizationFailure,
                    stagedAccess: nil
                )
                restored.append(folder)
                continue
            }

            guard stagedAccess.isReachable else {
                folder.connectionState = .offline
                folder = try commitDisconnectedRestore(
                    folder: folder,
                    diagnostic: nil,
                    stagedAccess: stagedAccess
                )
                restored.append(folder)
                continue
            }

            let repository = FileSidecarRepository(libraryRootURL: stagedAccess.url)
            folder.rootURL = stagedAccess.url
            folder.lastKnownPath = stagedAccess.url.path

            let validation = Self.validateManifestForRestore(
                persisted: bookmark.confirmedManifestLibraryID,
                ownLibraryID: bookmark.libraryID,
                probe: repository.probeManifest()
            )
            guard case .accepted(let confirmedID, let requiresBackfill) = validation else {
                guard case .blocked(let diagnostic) = validation else { preconditionFailure() }
                folder.connectionState = .needsAuthorization
                folder = try commitDisconnectedRestore(
                    folder: folder,
                    diagnostic: diagnostic,
                    stagedAccess: stagedAccess
                )
                restored.append(folder)
                continue
            }

            var updatedBookmark = bookmark
            var requiresSave = requiresBackfill
            updatedBookmark.confirmedManifestLibraryID = confirmedID

            if stagedAccess.isStale {
                do {
                    let refreshed = try makeBookmarkData(for: stagedAccess.url)
                    let refreshedIdentity = LibrarySourceIdentity.resolve(
                        url: stagedAccess.url,
                        confirmedManifestLibraryID: confirmedID,
                        resourceIdentityResolver: resourceIdentityResolver
                    )
                    updatedBookmark.bookmarkData = refreshed
                    updatedBookmark.lastKnownPath = stagedAccess.url.path
                    updatedBookmark.resourceIdentifier = refreshedIdentity.resourceIdentifier
                    updatedBookmark.volumeIdentifier = refreshedIdentity.volumeIdentifier
                    updatedBookmark.rootFingerprint = refreshedIdentity.rootFingerprint
                    requiresSave = true
                } catch {
                    // `folder` was already re-pointed at the newly resolved
                    // (uncommitted) root above, and no registry transaction
                    // was ever prepared for this failure to roll back. Rebuild
                    // the blocked result from the last known-good durable
                    // projection so the uncommitted root can never reach
                    // SQLite or actor-visible state.
                    let priorProjection: LibraryFolder?
                    do {
                        priorProjection = try index.library(id: folder.id)
                    } catch {
                        // The service cannot safely construct a blocked
                        // projection either. The staged B handle must not be
                        // leaked, but the old A actor/access state, bookmark,
                        // SQLite and diagnostic must be left completely
                        // untouched -- there is nothing safe to commit, so
                        // this propagates rather than inventing a result.
                        stagedAccess.stop()
                        throw error
                    }
                    folder = priorProjection ?? persistedFolder
                    folder.connectionState = .needsAuthorization
                    folder = try commitDisconnectedRestore(
                        folder: folder,
                        diagnostic: .persistenceFailure,
                        stagedAccess: stagedAccess,
                        persistLibraryProjection: false
                    )
                    restored.append(folder)
                    continue
                }
            }

            folder.connectionState = repository.isWritable ? .ready : .readOnly
            var previousLibrary: LibraryFolder?
            do {
                previousLibrary = try index.library(id: folder.id)
                try populateRestoreProjection(&folder)
                if requiresSave {
                    try applyRegistryTransaction(
                        kind: .restoreRefresh,
                        previousBookmark: bookmark,
                        intendedBookmark: updatedBookmark,
                        previousLibrary: previousLibrary,
                        intendedLibrary: folder
                    )
                } else {
                    try index.upsert(library: folder)
                }
            } catch LibraryError.registryRecoveryRequired {
                stagedAccess.stop()
                throw LibraryError.registryRecoveryRequired
            } catch {
                if requiresSave {
                    // The journal already restored the old bookmark/index.
                    // Keep the disconnected in-memory diagnostic, but base it
                    // on the old projection and do not persist the uncommitted
                    // resolved URL back over that rollback result.
                    folder = previousLibrary ?? persistedFolder
                    folder.connectionState = .needsAuthorization
                    folder = try commitDisconnectedRestore(
                        folder: folder,
                        diagnostic: .persistenceFailure,
                        stagedAccess: stagedAccess,
                        persistLibraryProjection: false
                    )
                    restored.append(folder)
                    continue
                } else {
                    stagedAccess.stop()
                    throw error
                }
            }

            let oldAccess = access.updateValue(stagedAccess, forKey: folder.id)
            libraries[folder.id] = folder
            restoreDiagnostics.removeValue(forKey: folder.id)
            oldAccess?.stop()
            restored.append(folder)
        }

        return restored
    }

    private func populateRestoreProjection(_ folder: inout LibraryFolder) throws {
        folder.photoCount = try index.photoCount(inLibrary: folder.id)
        if let indexed = try index.library(id: folder.id) {
            folder.lastScanAt = indexed.lastScanAt
        }
    }

    /// Every throwing step (the projection re-read and, when requested, the
    /// index upsert) must finish before anything nonthrowing is committed.
    /// `stagedAccess` was never inserted into `access`, so stopping it on
    /// failure only releases a resource this call never published — it does
    /// not touch durable or actor-visible state. If either throwing step
    /// fails, the existing `access`/`libraries`/`restoreDiagnostics` entries
    /// for this library are left completely untouched, matching whatever was
    /// last durably committed.
    private func commitDisconnectedRestore(
        folder initialFolder: LibraryFolder,
        diagnostic: LibraryRestoreDiagnostic?,
        stagedAccess: (any FolderAccessHandle)?,
        persistLibraryProjection: Bool = true
    ) throws -> LibraryFolder {
        var folder = initialFolder
        do {
            try populateRestoreProjection(&folder)
            if persistLibraryProjection {
                try index.upsert(library: folder)
            }
        } catch {
            stagedAccess?.stop()
            throw error
        }

        stagedAccess?.stop()
        access.removeValue(forKey: folder.id)?.stop()
        libraries[folder.id] = folder
        if let diagnostic {
            restoreDiagnostics[folder.id] = diagnostic
        } else {
            restoreDiagnostics.removeValue(forKey: folder.id)
        }
        return folder
    }

    /// Re-points a library at a folder the user picked again after the
    /// bookmark went stale. The `LibraryID` is preserved, so every sidecar
    /// still matches.
    ///
    /// Runs the exact same read-only, order-independent identity preflight
    /// as `addLibrary` (spec §7): the new target must confirm as `.same` as
    /// the library being relinked — never merely `.distinct`,
    /// `.ancestor`/`.descendant`, `.conflict`, or `.ambiguous` — and must not
    /// overlap, match or conflict with any *other* known library either.
    /// Nothing is mutated until every check passes.
    @discardableResult
    public func relink(libraryID: LibraryID, to url: URL) throws -> LibraryFolder {
        try recoverPendingRegistryTransaction()
        guard let target = libraries[libraryID] else {
            throw LibraryError.notFound(libraryID)
        }

        let repository = FileSidecarRepository(libraryRootURL: url)
        let confirmedManifestID = try Self.requireConfirmedManifestID(
            from: repository.probeManifest(), path: url.path
        )
        let candidateIdentity = LibrarySourceIdentity.resolve(
            url: url,
            confirmedManifestLibraryID: confirmedManifestID,
            resourceIdentityResolver: resourceIdentityResolver
        )

        let targetRelationship = try identity(for: target).relationship(to: candidateIdentity)
        guard targetRelationship == .same else {
            switch targetRelationship {
            case .ambiguous:
                throw LibraryError.ambiguousSource(libraryID)
            default:
                throw LibraryError.relinkTargetMismatch(libraryID)
            }
        }

        // Collected then decided with a fixed precedence, exactly like
        // `preflightDecision` (spec §7): the specific rejection reported
        // for the "other known libraries" check must not depend on
        // `Dictionary` iteration order either.
        var otherRelationships: [(other: LibraryFolder, relationship: SourceRelationship)] = []
        for other in libraries.values where other.id != libraryID {
            otherRelationships.append((other, try identity(for: other).relationship(to: candidateIdentity)))
        }
        otherRelationships.sort { $0.other.id.description < $1.other.id.description }

        if otherRelationships.contains(where: {
            $0.relationship == .same || $0.relationship == .ancestor || $0.relationship == .descendant
        }) {
            throw LibraryError.overlappingSource
        }
        if let ambiguous = otherRelationships.first(where: {
            $0.relationship == .conflict || $0.relationship == .ambiguous
        }) {
            throw LibraryError.ambiguousSource(ambiguous.other.id)
        }

        return try focusExistingLibrary(
            target, at: url, displayName: nil,
            candidateIdentity: candidateIdentity, repository: repository,
            transactionKind: .relink
        )
    }

    /// Removes the local bookmark and index before attempting to clean up an
    /// empty portable manifest. Cleanup failures do not affect local removal.
    public func removeLibrary(id: LibraryID) throws {
        try recoverPendingRegistryTransaction()

        let previousStoredBookmark = try bookmarkStore.load(libraryID: id)
        try bookmarkStore.remove(libraryID: id)
        do {
            try index.removeLibrary(id: id)
        } catch let indexError {
            if let previousStoredBookmark {
                do {
                    try bookmarkStore.save(previousStoredBookmark)
                } catch let rollbackError {
                    throw LibraryError.removeLibraryRollbackFailed(
                        libraryID: id,
                        indexFailure: Self.describePersistenceFailure(indexError),
                        rollbackFailure: Self.describePersistenceFailure(rollbackError)
                    )
                }
            }
            throw indexError
        }

        // A scan that still holds a manifest snapshot must not write it back
        // after the library has been removed.
        currentScanGeneration[id] = nil
        copyChangesDuringScan[id] = nil
        folderListings[id] = nil
        unreportedPhotoIDs[id] = nil
        try? FileManager.default.removeItem(at: scanStampsURL(for: id))
        if let library = libraries[id], library.sourceKind != .appStorage {
            if library.isOnline, access[id] != nil {
                do {
                    let repository = FileSidecarRepository(libraryRootURL: library.rootURL)
                    try repository.removeEmptyManifestContainer(matching: id)
                } catch {
                    let failure = error as NSError
                    Self.removalLogger.warning(
                        "Empty manifest cleanup failed (\(failure.domain, privacy: .public):\(failure.code))."
                    )
                }
            } else {
                Self.removalLogger.warning("Empty manifest cleanup skipped because the source is unavailable.")
            }
        }

        access[id]?.stop()
        access[id] = nil
        libraries[id] = nil
        restoreDiagnostics[id] = nil
    }

    private static func describePersistenceFailure(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }

    /// Re-checks whether the drive is plugged in and writable (spec §10).
    @discardableResult
    public func refreshAvailability(libraryID: LibraryID) throws -> LibraryFolder {
        try recoverPendingRegistryTransaction()
        guard var folder = libraries[libraryID] else {
            throw LibraryError.notFound(libraryID)
        }
        if restoreDiagnostics[libraryID] != nil || access[libraryID] == nil {
            folder.connectionState = restoreDiagnostics[libraryID] != nil
                ? .needsAuthorization
                : .offline
            libraries[libraryID] = folder
            try index.upsert(library: folder)
            return folder
        }
        let repository = FileSidecarRepository(libraryRootURL: folder.rootURL)
        folder.connectionState = !repository.isAvailable
            ? .offline
            : (repository.isWritable ? .ready : .readOnly)
        libraries[libraryID] = folder
        try index.setLibraryAvailability(
            id: libraryID,
            isOnline: folder.isOnline,
            isWritable: folder.isWritable
        )
        return folder
    }

    public func photos(inLibrary libraryID: LibraryID) throws -> [PhotoAsset] {
        try index.photos(inLibrary: libraryID)
    }

    public func sourceURL(for photo: PhotoAsset) -> URL? {
        guard let folder = libraries[photo.libraryID] else { return nil }
        return photo.url(inLibraryRootedAt: folder.rootURL)
    }

    // The local edit files use indexed IDs. Keep a copy of the scan
    // identities even if the source cannot persist a portable manifest.
    private func localIdentityRepository(for libraryID: LibraryID) -> FileSidecarRepository? {
        guard indexedEditStore != nil, libraryID != .appStorage else { return nil }
        return FileSidecarRepository(
            libraryRootURL: locations.baseURL.appendingPathComponent("IndexedLibraryIdentity", isDirectory: true)
                .appendingPathComponent(libraryID.description, isDirectory: true)
        )
    }

    /// Resolves a Files open or restores an already bound original or copy.
    public func indexedAsset(at url: URL, boundTo id: PhotoID?) throws -> LibraryOpenAsset? {
        try recoverPendingRegistryTransaction()
        let path = url.standardizedFileURL.pathComponents
        for folder in libraries.values where folder.isOnline && folder.sourceKind != .appStorage {
            let root = folder.rootURL.standardizedFileURL.pathComponents
            guard path.count > root.count, path.starts(with: root) else { continue }
            let relative = path.dropFirst(root.count).joined(separator: "/")
            let photo: PhotoAsset?
            if let id {
                photo = try index.photo(id: id)
            } else {
                photo = try index.original(in: folder.id, relativePath: relative)
            }
            if let photo, photo.libraryID == folder.id, photo.relativePath == relative {
                return .external(url: url, scopeURL: folder.rootURL, sourceKind: folder.sourceKind, photo: photo)
            }
        }
        return nil
    }

    public func projectDocumentEditState(_ adjustments: PhotoAdjustments, for id: PhotoID, at date: Date = Date()) {
        let hasEdits = !adjustments.isNeutral
        let lastEditAt = hasEdits ? date : nil
        noteProjectionDuringScan(of: id) { $0.editState = (hasEdits, lastEditAt) }
        try? index.setEditState(for: id, hasEdits: hasEdits, lastEditAt: lastEditAt)
    }

    // MARK: - App-storage projection

    /// Projects every currently-committed App-copy `PhotoDocument` into the
    /// synthetic `.appStorage` library (Task 4), so it shows up through the
    /// same paged, multi-source index (Task 1's `LibraryScope.appStorage`,
    /// which selects `WHERE library.source_kind = 'appStorage'`) as every
    /// other source. `documents` is the caller's own up-to-date listing —
    /// typically `PhotoDocumentStore.committedDocuments().documents` —
    /// since this actor does not itself hold a `PhotoDocumentStore`
    /// instance; the two are independent components composed by the caller.
    ///
    /// This projection is local and rebuildable, exactly like the rest of
    /// `PhotoIndexStore`: it is never the authority on a document's
    /// identity, content or editability — `PhotoDocumentStore`'s own
    /// committed records remain that. Opening an App copy for editing goes
    /// through `PhotoDocumentEditor.openLibraryAsset(.appCopy(documentID:))`
    /// directly against the store, never through this projection —
    /// `sourceURL(for:)` must never be relied on for a projected App copy;
    /// see `appStorageRelativePath(for:)` for why.
    ///
    /// Idempotent and safe to call repeatedly (e.g. every launch, or
    /// whenever the committed set changes): every call re-derives the whole
    /// `.appStorage` projection from `documents` and prunes any previously
    /// projected row for a document no longer present in it (removed,
    /// rolled back, or no longer committed) — the same "re-seen vs. pruned"
    /// pattern a folder scan already uses to drop rows for files that
    /// disappeared, applied here to committed documents instead of files on
    /// a scanned drive.
    ///
    /// Only `.appCopy` documents are projected. An `.inPlace` document's
    /// working file is an external RAW that, if it happens to live inside
    /// an already-indexed external source, is already projected through
    /// that source's own scan; this is not a second, competing path for it.
    ///
    /// Returns whether a list that was loaded before this call is out of date.
    @discardableResult
    func refreshAppStorageProjection(from documents: [PhotoDocument]) async throws -> Bool {
        try await finish(projectAppCopies(of: documents))
    }

    /// Reads the documents and projects them. Calls can overlap: each one
    /// starts to read after the one before it was projected, so an older list
    /// never replaces a newer one.
    @discardableResult
    public func refreshAppStorageProjection(
        reading documents: @escaping @Sendable () async throws -> [PhotoDocument]
    ) async throws -> Bool {
        let previous = lastAppCopyProjection
        let projection = Task {
            _ = await previous?.result
            return try await projectAppCopies(of: documents())
        }
        lastAppCopyProjection = projection
        return try await finish(projection.value)
    }

    private struct AppCopyProjection {
        let documents: [PhotoDocument]
        let withoutDetails: Set<PhotoID>
        let changesLists: Bool
    }

    /// Compares without a suspension. Changes that others save while the
    /// details are read update the list themselves.
    private func projectAppCopies(of documents: [PhotoDocument]) throws -> AppCopyProjection {
        let appCopies = documents.filter { $0.storageMode == .appCopy }
        let before = try index.photos(inLibrary: .appStorage)
        try projectAppCopies(appCopies, replacing: before)
        let after = try index.photos(inLibrary: .appStorage)
        return AppCopyProjection(
            documents: appCopies,
            withoutDetails: Set(after.lazy.filter { $0.metadata == RawMetadata() }.map(\.id)),
            changesLists: try Self.listed(after) != Self.listed(before)
                || Self.editOrder(after) != Self.editOrder(before)
                || movesPastOtherEdits(from: before, to: after)
        )
    }

    private func finish(_ projection: AppCopyProjection) async -> Bool {
        let hasNewDetails = await readMissingAppCopyMetadata(of: projection.documents, missing: projection.withoutDetails)
        return hasNewDetails || projection.changesLists
    }

    /// What a list shows and filters by. `lastSeenAt` changes with every call.
    /// The editor and the edit file date the same edit slightly differently.
    private static func listed(_ photos: [PhotoAsset]) -> [PhotoID: PhotoAsset] {
        Dictionary(uniqueKeysWithValues: photos.map { photo in
            var photo = photo
            photo.lastSeenAt = .distantPast
            photo.lastEditAt = nil
            return (photo.id, photo)
        })
    }

    /// The order in "Recently edited". The exact dates do not show.
    private static func editOrder(_ photos: [PhotoAsset]) -> [PhotoID] {
        let edited = photos.filter { $0.lastEditAt != nil }
        return edited.sorted { first, second in
            guard let firstDate = first.lastEditAt, let secondDate = second.lastEditAt, firstDate != secondDate else {
                return first.id.description < second.id.description
            }
            return firstDate > secondDate
        }.map(\.id)
    }

    /// "Recently edited" also holds photos of other sources.
    private func movesPastOtherEdits(from before: [PhotoAsset], to after: [PhotoAsset]) throws -> Bool {
        let known = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        return try after.contains { photo in
            guard let new = photo.lastEditAt, let old = known[photo.id]?.lastEditAt, new != old else { return false }
            return try index.hasEdits(from: min(new, old), through: max(new, old), outside: .appStorage)
        }
    }

    /// Reads capture time, camera and lens once for each file. Returns whether
    /// it saved any. What it cannot read or save waits for the next call.
    private func readMissingAppCopyMetadata(of documents: [PhotoDocument], missing: Set<PhotoID>) async -> Bool {
        let decoder = decoder
        var hasNewDetails = false
        for document in documents where missing.contains(PhotoID(document.id)) {
            guard !Task.isCancelled else { break }
            let id = PhotoID(document.id)
            // An overlapping call may have read this file already.
            guard (try? index.photo(id: id))?.metadata == RawMetadata() else { continue }
            let url = document.workingURL
            guard let read = try? await runOffActor(priority: .utility, { try decoder.readMetadata(at: url) }),
                  read != RawMetadata(),
                  var photo = try? index.photo(id: id),
                  photo.fingerprint == document.workingFingerprint else { continue }
            photo.metadata = read
            if (try? index.upsert(photo: photo)) != nil { hasNewDetails = true }
        }
        return hasNewDetails
    }

    private func projectAppCopies(_ appCopies: [PhotoDocument], replacing before: [PhotoAsset]) throws {
        let known = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        let projectedAt = Date()

        if libraries[.appStorage] == nil {
            let folder = LibraryFolder(
                id: .appStorage,
                displayName: L10n.t("App Copies"),
                rootURL: Self.appStorageProjectionRootURL,
                sourceKind: .appStorage,
                connectionState: .ready,
                scanState: .idle
            )
            try index.upsert(library: folder)
            libraries[.appStorage] = folder
        }

        var curations: [PhotoID: PhotoCuration] = [:]
        let assets = appCopies.map { document in
            var asset = PhotoAsset(
                id: PhotoID(document.id),
                libraryID: .appStorage,
                relativePath: Self.appStorageRelativePath(for: document),
                fingerprint: document.workingFingerprint,
                status: .ready,
                lastSeenAt: projectedAt
            )
            let last = known[asset.id].flatMap { $0.fingerprint == asset.fingerprint ? $0 : nil }
            if let last { asset.metadata = last.metadata }
            if let store = indexedEditStore,
               case .success(let saved) = Result(catching: { try store.appCopySidecar(documentID: document.id) }) {
                curations[asset.id] = saved?.curation ?? .neutral
                asset.hasEdits = saved.map { !$0.adjustments.isNeutral } ?? false
                asset.lastEditAt = asset.hasEdits ? saved?.modifiedAt : nil
            } else if let last {
                // Edits that cannot be read are not absent. Keep the last mark.
                asset.hasEdits = last.hasEdits
                asset.lastEditAt = last.lastEditAt
            }
            return asset
        }
        try index.upsert(photos: assets)
        for (offset, document) in appCopies.enumerated() {
            let sidecar = PhotoLabelSidecar(rawURL: document.workingURL)
            projectColorLabel(for: assets[offset].id, read: Self.inspectColorLabel(sidecar))
            let id = assets[offset].id
            if let curation = curations[id], known[id].map(Self.curation(of:)) != curation {
                try projectAppCopyCuration(curation, for: id)
            }
        }
        // Anything not just re-seen above (a document rolled back, removed,
        // or no longer committed since the last call) still carries an
        // older `lastSeenAt` and is pruned here -- never something newer
        // than `projectedAt` itself, since every row this call just wrote
        // shares that exact timestamp.
        try index.removePhotos(inLibrary: .appStorage, notSeenSince: projectedAt)

        if var folder = libraries[.appStorage] {
            folder.photoCount = try index.photoCount(inLibrary: .appStorage)
            libraries[.appStorage] = folder
            try index.upsert(library: folder)
        }
    }

    private static func curation(of photo: PhotoAsset) -> PhotoCuration {
        PhotoCuration(rating: photo.rating, flag: photo.flag, keywords: photo.keywords)
    }

    private func projectAppCopyCuration(_ curation: PhotoCuration, for id: PhotoID) throws {
        try index.setRating(curation.rating, for: id)
        try index.setFlag(curation.flag, for: id)
        try index.setKeywords(curation.keywords.map(\.displayValue), for: id)
    }

    /// Root every projected App-copy `PhotoAsset.relativePath` is expressed
    /// relative to. A fixed, synthetic, absolute-looking placeholder —
    /// deliberately never a real filesystem location (not `/`, not
    /// `PhotoDocumentStore`'s own `rootURL`, which this actor never even
    /// holds a reference to) — because `folder.rootURL
    /// .appendingPathComponent(relativePath)` is not meant to resolve to
    /// anything real; see `appStorageRelativePath(for:)` for why.
    /// `URL(fileURLWithPath:)` with a relative string would resolve against
    /// this *process's* current working directory, which is itself not
    /// something to leak here, so this is written as an already-absolute
    /// path literal instead.
    private static let appStorageProjectionRootURL = URL(fileURLWithPath: "/LumaHarborAppStorage", isDirectory: true)

    /// A stable, non-private, synthetic `relativePath` for a projected App
    /// copy: `"<document id>/<filename>"`. Deliberately never derived from
    /// `document.workingURL`'s real path components (the user's home
    /// directory, Application Support, `PhotoDocumentStore`'s own
    /// `Documents/<id>` layout).
    ///
    /// `relativePath` is not an internal-only field — `PhotoIndexStore`'s
    /// page, folder and filename-search queries all read it directly, and
    /// it is meant to eventually reach a library browser UI. Storing a
    /// document's real absolute path in it would leak local, private path
    /// fragments (e.g. `Users/<name>/Library/Application Support/...`)
    /// into a place a UI or a future export could surface, and would seed
    /// a fake `Users`/`<name>`/... folder-tree node out of what are really
    /// just this device's own directory names, not user-meaningful
    /// folders. The document's own UUID is already a stable identifier
    /// that reveals nothing about the local filesystem; paired with just
    /// the filename, this keeps same-named files from different documents
    /// distinct without carrying any of that.
    ///
    /// This value is not meant to be resolved back into a real file
    /// location — `sourceURL(for:)` must never be relied on for a
    /// projected App copy. Opening one always goes through
    /// `PhotoDocumentEditor.openLibraryAsset(.appCopy(documentID:))` →
    /// `PhotoDocumentStore.loadDocument(id:)`, which reads the real
    /// `workingURL` from the store's own durable record — never reverse-
    /// derived from this projected index path.
    private static func appStorageRelativePath(for document: PhotoDocument) -> String {
        "\(document.id.uuidString)/\(document.workingURL.lastPathComponent)"
    }

    // MARK: - Rebuildable local data

    /// Deletes and recreates the local SQLite index and thumbnail/preview
    /// caches, leaving bookmarks and portable sidecars untouched (spec §13.9).
    ///
    /// This is the only supported way to do it: closing the connection here,
    /// before the file is unlinked, is what prevents the disk I/O error that
    /// comes from a second connection opening the same path while this actor
    /// still holds the first one.
    public func resetRebuildableLocalData() throws {
        try recoverPendingRegistryTransaction()
        guard activeScanCount == 0 else {
            throw LibraryError.resetRefusedWhileScanning
        }

        guard pendingInPlaceLabelOperationCount == 0 else {
            throw LibraryError.resetFailed("An in-place color-label operation is still pending.")
        }
        do {
            guard try !index.hasInPlaceColorLabelOverrides() else {
                throw LibraryError.resetFailed("An in-place color-label override is still present.")
            }
        } catch let error as LibraryError {
            throw error
        } catch {
            // The preflight must fail closed. Keep the original connection and
            // all rebuildable data intact when the protection query fails.
            throw LibraryError.resetFailed("The in-place color-label state could not be checked safely.")
        }

        index.close()

        do {
            try locations.removeRebuildableData()
            try locations.createDirectories()
            let freshIndex = try PhotoIndexStore(databaseURL: locations.databaseURL)
            // This index has not seen a scan, so the photos of the next one are
            // not new.
            for id in libraries.keys { libraries[id]?.lastScanAt = nil }
            for folder in libraries.values { try freshIndex.upsert(library: folder) }
            index = freshIndex
            indexedEditStore?.libraryIndex.withLock { $0 = freshIndex }
            folderListings.removeAll()
            unreportedPhotoIDs.removeAll()
        } catch {
            // The old connection is already closed and must not be mistaken for
            // usable. Leaving it as `index` here still surfaces every
            // subsequent index call as a thrown error rather than silently
            // succeeding; quitting and reopening the app runs `init` again and
            // recreates the index from scratch.
            throw LibraryError.resetFailed(
                (error as? LocalizedError)?.errorDescription
                    ?? (error as NSError).localizedDescription
            )
        }
    }

    // MARK: - Scanning

    /// Streams a full folder scan.
    ///
    /// Rebuilding a deleted SQLite database is the same code path: the manifest
    /// on the SSD supplies the `PhotoID`s, so photos keep their edits (spec §13.9).
    ///
    /// - Parameter leavesArrivingFiles: Leaves out files that may still be
    ///   copied into the folder, so that they do not show up as damaged. The
    ///   result says how many there were.
    public nonisolated func scan(libraryID: LibraryID, leavesArrivingFiles: Bool = false) -> LibraryScanSequence {
        LibraryScanSequence(service: self, libraryID: libraryID, leavesArrivingFiles: leavesArrivingFiles)
    }

    /// Whether a scan of this folder would find something new. It opens no
    /// photo and writes nothing.
    public func folderChange(libraryID: LibraryID) async -> LibraryFolderChange {
        guard runningScans[libraryID] == nil else { return .settling }
        guard let folder = libraries[libraryID], folder.isOnline else { return .unavailable }
        guard folder.lastScanAt != nil else { return .changed }
        let last = folderListings[libraryID]
        let url = scanStampsURL(for: libraryID)
        let environment = ScanStampStore.currentEnvironment(decoder: decoder.identifier)
        let scanner = scanner
        // A drive can take long to answer, so nothing here waits on the actor.
        let look = try? await runOffActor(priority: .utility) { () -> (FolderListing?, LibraryFolderChange) in
            guard FileSidecarRepository(libraryRootURL: folder.rootURL).isAvailable else { return (nil, .unavailable) }
            let listing = last ?? FolderListing(files: ScanStampStore(url: url, environment: environment).knownStamps)
            return (listing, try listing.change(in: folder.rootURL, scanner: scanner))
        }
        // The listing is out of date when a scan, or a new index, came meanwhile.
        guard let (listing, change) = look, runningScans[libraryID] == nil,
              libraries[libraryID]?.lastScanAt == folder.lastScanAt, folderListings[libraryID] == last
        else { return .settling }
        if let listing { folderListings[libraryID] = listing }
        // A scan that stopped halfway found photos that nobody was told about.
        return change == .none && unreportedPhotoIDs[libraryID] != nil ? .changed : change
    }

    /// Which of these photos the folder still has.
    public func existingPhotos(among ids: Set<PhotoID>, inLibrary libraryID: LibraryID) -> Set<PhotoID> {
        (try? index.existingPhotos(among: ids, inLibrary: libraryID)) ?? ids
    }

    /// Runs bounded, coordinated scans across every listed source at once
    /// (spec §9): at most two scan concurrently, and the rest queue behind
    /// them. `selectedLibraryID`, when present, is scheduled ahead of the
    /// other queued sources -- but never interrupts a scan already running,
    /// so an in-flight batch is never rudely cut off.
    ///
    /// Each source's events flow through the exact same acknowledged,
    /// bounded `scan(libraryID:)` pipeline a single-source scan already
    /// uses -- including its existing generation validation and prune/
    /// `lastScanAt` safety, both left completely untouched. `onEvent` is
    /// awaited for every event before the next one is requested, so
    /// backpressure reaches the directory cursor exactly as it does for one
    /// source; this method never buffers events of its own.
    ///
    /// `libraryIDs` is de-duplicated up front -- a repeated entry is only
    /// ever scanned once, and only ever delivers one `.started`/`.finished`
    /// pair -- then ordered with the selected source (if present) first,
    /// followed by every other requested source in its original order, and
    /// registered with `scanCoordinator.runBatch(_:)` as a single atomic
    /// batch rather than one `run(...)` call per source inside a
    /// `TaskGroup`. That distinction matters: a `TaskGroup`'s child tasks
    /// give no guarantee about which one actually reaches the coordinator
    /// actor first, so spawning one concurrent child per source could let
    /// two `.normal` sources win both scan slots before a `.selected` one
    /// ever registers, even though this array puts it first. `runBatch(_:)`
    /// registers the whole ordered batch in one non-suspending pass before
    /// anything is allowed to start, so selected-source priority holds
    /// regardless of how the coordinator's own internal tasks get scheduled
    /// afterward.
    ///
    /// Returns once every listed source's scan has finished, failed, or been
    /// cancelled.
    public nonisolated func scanLibraries(
        _ libraryIDs: [LibraryID],
        selectedLibraryID: LibraryID?,
        onEvent: @escaping @Sendable (LibraryID, LibraryScanEvent) async -> Void
    ) async {
        guard !libraryIDs.isEmpty else { return }

        var orderedIDs: [LibraryID] = []
        var seenIDs: Set<LibraryID> = []
        if let selectedLibraryID, libraryIDs.contains(selectedLibraryID) {
            orderedIDs.append(selectedLibraryID)
            seenIDs.insert(selectedLibraryID)
        }
        for libraryID in libraryIDs where seenIDs.insert(libraryID).inserted {
            orderedIDs.append(libraryID)
        }

        let entries = orderedIDs.map { libraryID in
            (
                libraryID: libraryID,
                priority: (libraryID == selectedLibraryID)
                    ? MultiSourceScanCoordinator.ScanPriority.selected
                    : MultiSourceScanCoordinator.ScanPriority.normal,
                operation: { @Sendable () async -> Void in
                    for await event in self.scan(libraryID: libraryID) {
                        await onEvent(libraryID, event)
                    }
                }
            )
        }
        await scanCoordinator.runBatch(entries)
    }

    /// Runs one scan against an acknowledging emitter.
    ///
    /// Every `send` below suspends until the UI has taken the event, so the
    /// service cannot inspect the next batch while the previous one is still on
    /// screen-side. That is what carries backpressure all the way from the view
    /// model back to the directory cursor (bounded-pipeline spec §3.4).
    func performScan(
        libraryID: LibraryID,
        leavesArrivingFiles: Bool = false,
        emitter: AcknowledgedAsyncChannel<LibraryScanEvent>
    ) async {
        activeScanCount += 1
        runningScans[libraryID, default: 0] += 1
        defer {
            activeScanCount -= 1
            runningScans[libraryID] = runningScans[libraryID].flatMap { $0 > 1 ? $0 - 1 : nil }
        }

        // Delivery suspends until the consumer takes the event. The return
        // value matters: a `false` means nobody received it, and carrying on
        // from there means doing real work — opening the manifest, walking the
        // drive — for an audience that has already left.
        @discardableResult
        func emit(_ event: LibraryScanEvent) async -> Bool {
            do {
                try await emitter.send(event)
                return true
            } catch {
                return false
            }
        }

        do {
            try recoverPendingRegistryTransaction()
        } catch {
            await emit(.failed(.registryRecoveryRequired))
            return
        }

        guard let folder = libraries[libraryID] else {
            await emit(.failed(.notFound(libraryID)))
            return
        }
        guard folder.isOnline else {
            await emit(.failed(.offline(path: folder.lastKnownPath)))
            return
        }

        // A scan tells nobody about a damaged edit file. It stays in place, so
        // that opening the photo still does.
        let repository = FileSidecarRepository(
            libraryRootURL: folder.rootURL, fileManager: .default, quarantinesCorruptSidecars: false
        )
        guard repository.isAvailable else {
            await emit(.failed(.offline(path: folder.rootURL.path)))
            return
        }

        // Addendum §3.5: the UI cancels a scan and starts another immediately.
        // A non-cooperative inspection from the old run can come back *after*
        // the new one finished, still holding the manifest snapshot it read at
        // its own start — writing that back would roll the newer scan's work
        // backwards. Claiming the token here is what makes the older run
        // recognise it has been replaced.
        scanGenerationCounter += 1
        let generation = scanGenerationCounter
        // Changes that an earlier scan did not write are kept.
        copyChangesDuringScan[libraryID] = copyChangesDuringScan[libraryID] ?? CopyChanges()
        currentScanGeneration[libraryID] = generation
        colorLabelWritesDuringScan[libraryID] = []
        projectionsDuringScan[libraryID] = [:]
        defer {
            if isCurrentScan(libraryID: libraryID, generation: generation) {
                dropStoredCopyChanges(of: libraryID, in: repository)
                colorLabelWritesDuringScan.removeValue(forKey: libraryID)
                projectionsDuringScan.removeValue(forKey: libraryID)
            }
        }

        // If `.started` never lands the consumer is already gone, so there is
        // nothing to gain from reading the manifest or starting the walk.
        guard await emit(.started(libraryID)) else { return }
        let scanStartedAt = Date()
        // The library may have been removed, or this scan replaced, while the
        // event was being delivered.
        if isCurrentScan(libraryID: libraryID, generation: generation) {
            try? await runOffActor(priority: .utility) { repository.removeAbandonedTemporaryFiles() }
        }

        let localIdentity = localIdentityRepository(for: libraryID)
        let localManifest: LibraryManifest?
        let portable: (manifest: LibraryManifest?, damage: SidecarError?)
        do {
            // The local copy goes first: a refusal must come before a damaged
            // portable manifest is moved into quarantine.
            localManifest = try localIdentity.flatMap { repository in
                repository.isAvailable ? try Self.manifestForScan(in: repository).manifest : nil
            }
            portable = try Self.manifestForScan(in: repository)
        } catch {
            // Continuing would give every photo a new ID and disconnect it
            // from its edits. Nothing has been written yet.
            let failure = error as? SidecarError ?? .libraryUnavailable(path: folder.rootURL.path)
            await emit(.failed(repository.isAvailable ? .sidecar(failure) : .offline(path: folder.rootURL.path)))
            return
        }
        // A damaged manifest has already been quarantined; rebuilding from
        // the files still on disk is better than refusing to scan.
        if let damage = portable.damage {
            guard await emit(.failed(.sidecar(damage))) else { return }
        }
        var manifest = portable.manifest ?? localManifest ?? LibraryManifest(libraryID: libraryID)
        if let localManifest {
            let ids = Set(manifest.photos.map(\.photoID))
            let paths = Set(manifest.photos.filter { $0.variantOf == nil }.map(\.relativePath))
            manifest.photos += localManifest.photos.filter {
                $0.variantOf == nil && !ids.contains($0.photoID) && !paths.contains($0.relativePath)
            }
        }
        _ = manifest.migrateRawRenderingCompatibilityIfNeeded()
        copyChangesDuringScan[libraryID]?.apply(to: &manifest, stored: nil)

        // Curation sidecar v3 migration (professional editing completion
        // spec §6.1, plan gap G1): one bulk read per scan, not one query per
        // file, of "what SQLite currently thinks" every photo's rating/flag/
        // keywords are. `CurationMigration.decide` compares this against
        // each photo's own sidecar. A newly rebuilt index returns an empty
        // snapshot normally. A thrown read error is different: fail this scan
        // instead of treating unknown data as empty and risking a neutral
        // projection over the last known state.
        let curationSnapshot: [PhotoID: PhotoCuration]
        let recovered: [PhotoRecord]
        let indexedIDs: Set<PhotoID>
        do {
            curationSnapshot = try index.curationSnapshot(inLibrary: libraryID)
            let rows = try index.originalIdentities(inLibrary: libraryID)
            indexedIDs = Set(rows.lazy.map(\.photoID))
            recovered = Self.recordsMissing(
                from: manifest, in: rows,
                curation: curationSnapshot, repository: repository
            )
        } catch {
            await emit(.failed(.indexUnavailable((error as NSError).localizedDescription)))
            // The scan sequence contract exposes an explicit terminal result
            // after a started run. This run has no trustworthy curation
            // baseline, so finish it as cancelled rather than letting the
            // consumer interpret the failure as a clean completion.
            await emit(.finished(LibraryScanResult(
                libraryID: libraryID,
                indexedCount: 0,
                failedCount: 0,
                ambiguousCount: 0,
                movedCount: 0,
                wasCancelled: true,
                completedAt: Date()
            )))
            return
        }
        let decoderDescriptor = DecoderDescriptor(decoder.identifier)
        let scanManifest = ScanManifest(manifest, recovered: recovered)
        let stampsURL = scanStampsURL(for: libraryID)
        let environment = ScanStampStore.currentEnvironment(decoder: decoder.identifier)
        // Takes a while for a large library, so other work goes on meanwhile.
        let stamps = await Task.detached(priority: .utility) {
            ScanStampStore(url: stampsURL, environment: environment)
        }.value

        // Phase 3 Task 3.5: a snapshot, taken once, of every virtual copy
        // record this manifest already knows about -- see
        // `reconciledCopies(of:...)` for why the scan loop below needs it.
        let copyRecordsByParent = Self.copyRecordsByParent(
            manifest.photos.filter { $0.variantOf != nil },
            originals: manifest.photos.filter { $0.variantOf == nil } + recovered
        )

        var indexed = 0
        var failed = 0
        var ambiguous = 0
        var moved = 0
        var cancelled = false
        var unreadPaths: [String] = []
        // The first file shows whether the drive is fast enough for more.
        var isDriveFast: Bool?
        var arriving: [String: FolderListing.ArrivingFile] = [:]
        // Nothing is new in the first scan, or when the index is built again.
        let marksAdded = folder.lastScanAt != nil

        // Breaking out of this loop releases the folder-scan iterator, whose
        // `deinit` cancels the walk. Equally, while this loop is suspended in
        // `emit` it is not calling the folder iterator's `next()`, so the
        // cursor stops advancing — that is the backpressure chain reaching the
        // directory.
        for await event in scanner.scan(root: folder.rootURL) {
            let consumerGone = await emitter.isCancelled
            if Task.isCancelled
                || consumerGone
                || !isCurrentScan(libraryID: libraryID, generation: generation) {
                cancelled = true
                break
            }

            switch event {
            case .started:
                continue

            case .fileFailed(let relativePath, let reason):
                failed += 1
                unreadPaths.append(relativePath)
                await emit(.photoFailed(relativePath: relativePath, reason: reason))

            case .discovered(let files):
                var batch: [PhotoAsset] = []
                var inspectedLabels: [PhotoID: ColorLabelInspection] = [:]
                batch.reserveCapacity(files.count)
                var started = files.startIndex
                var readings: [Task<EndedReading, Never>] = []
                defer { readings.forEach { $0.cancel() } }

                for file in files {
                    let consumerLeft = await emitter.isCancelled
                    if Task.isCancelled || consumerLeft { cancelled = true; break }

                    let atOnce = isDriveFast == true ? max(1, filesReadAtOnce / activeScanCount) : 1
                    while started < files.endIndex, readings.count < atOnce {
                        let next = files[started]
                        // Downloads would share the connection, but each file
                        // has the same limit of time. So one after the other.
                        if !readings.isEmpty, next.mustBeDownloaded || files[started - 1].mustBeDownloaded { break }
                        started += 1
                        readings.append(Task { [decoder] in
                            let result = await self.withProviderTimeout {
                                Self.read(next, stamps: stamps, decoder: decoder)
                            }
                            return EndedReading(result: result, endedAt: Date())
                        })
                    }
                    // Files are read side by side, but each one gets its
                    // identity in the order of the walk, after those before it.
                    let reading = await Self.value(of: readings)
                    readings.removeFirst()
                    let outcome = await self.identify(
                        reading.result, of: file, manifest: scanManifest, root: folder.rootURL, libraryID: libraryID
                    )
                    // Hung reads keep their threads. One at a time leaves the
                    // most for everything else.
                    if case .timedOut = outcome {
                        isDriveFast = false
                    } else if !file.mustBeDownloaded, case .success(let read) = reading.result, let duration = read.duration {
                        isDriveFast = isDriveFast != false && duration < Self.slowFileRead
                    }

                    // The file may have changed while it waited for its turn,
                    // so what counts is its age when it was read.
                    if leavesArrivingFiles, let stamp = stamps.seen(at: file.relativePath), Self.mayBeArriving(outcome),
                       stamp.isArriving(opened: Self.hasOpened(outcome), now: reading.endedAt) {
                        arriving[file.relativePath] = .init(stamp: stamp, opened: Self.hasOpened(outcome))
                        unreadPaths.append(file.relativePath)
                        stamps.forget(file.relativePath)
                        continue
                    }

                    switch outcome {
                    case .cancelled:
                        // Addendum §3.5: giving up is not a damaged photo. A
                        // non-cooperative decoder is allowed to finish the files
                        // it already started, but the results are dropped and the
                        // next file is never begun.
                        cancelled = true
                    case .failure, .timedOut:
                        failed += 1
                        unreadPaths.append(file.relativePath)
                        await emit(.photoFailed(relativePath: file.relativePath, reason: outcome.failureReason))
                    case .success(let photo):
                        // Only now: a scan that stops leaves no trace of the
                        // files behind the one it came to.
                        if case .success(let read) = reading.result, let checked = read.checked {
                            stamps.record(checked, at: file.relativePath, now: reading.endedAt)
                        }
                        let asset = photo.asset
                        if case .ambiguous = photo.decision { ambiguous += 1 }
                        if case .moved = photo.decision { moved += 1 }
                        scanManifest.upsert(photo.record)
                        batch.append(asset)
                        inspectedLabels[asset.id] = photo.label
                        indexed += 1
                        // Phase 3 Task 3.5: bring any virtual copy of this
                        // photo back into the index too -- it was never
                        // discovered by the walk above (see
                        // `reconciledCopies(of:...)`'s own doc comment).
                        let copies = Self.reconciledCopies(
                            of: asset, recordsByParent: copyRecordsByParent, repository: repository
                        )
                        for copy in copies {
                            if copy.needsRecord { scanManifest.upsert(copy.record) }
                            batch.append(copy.asset)
                        }
                    }

                    if cancelled { break }
                }

                if !batch.isEmpty {
                    for offset in batch.indices {
                        guard !Task.isCancelled,
                              isCurrentScan(libraryID: libraryID, generation: generation) else { break }
                        let asset = batch[offset]
                        if wasDeletedDuringScan(asset) { continue }
                        projectionsDuringScan[libraryID]?[asset.id]?.editState = nil
                        let resolved: Result<PhotoSidecar?, Error>
                        do {
                            resolved = .success(try await indexedEditStore?.indexedFallbackEditState(
                                for: asset, libraryRoot: folder.rootURL
                            ))
                        } catch {
                            resolved = .failure(error)
                        }
                        if wasDeletedDuringScan(asset) { continue }
                        guard !Task.isCancelled,
                              isCurrentScan(libraryID: libraryID, generation: generation) else { break }
                        projectionsDuringScan[libraryID]?[asset.id]?.curation = nil
                        Self.hydrateCurationAndEditState(
                            asset: &batch[offset],
                            existingSQLiteCuration: curationSnapshot[asset.id],
                            lastIndexed: try? index.photo(id: asset.id),
                            repository: repository,
                            decoder: decoderDescriptor,
                            indexedFallback: resolved,
                            locks: sidecarLocks
                        )
                    }
                    // Bounded-pipeline spec §3.4: a batch that wasn't inspected
                    // all the way through never reaches the index. `cancelled`
                    // is set the moment an inspection is abandoned, so it is
                    // what tells a half-inspected batch from a whole one — and
                    // a cancel can also land in the gap between the last
                    // inspection and this commit, which the other three checks
                    // cover. Batches already committed before this point stay;
                    // only the current, incomplete one is dropped.
                    let consumerHasLeft = await emitter.isCancelled
                    guard !cancelled,
                          !Task.isCancelled,
                          !consumerHasLeft,
                          isCurrentScan(libraryID: libraryID, generation: generation) else {
                        cancelled = true
                        break
                    }
                    batch.removeAll(where: wasDeletedDuringScan)
                    if let changes = copyChangesDuringScan[libraryID] {
                        for offset in batch.indices { batch[offset].variantOf = changes.parent(batch[offset].variantOf) }
                    }
                    do {
                        // `emitter.isCancelled` suspended the actor. A
                        // registry mutation may have failed and left a journal
                        // while this scan was reentrant, so recovery must be
                        // rechecked immediately before this synchronous write.
                        try recoverPendingRegistryTransaction()
                        for offset in batch.indices { applyProjectionDuringScan(to: &batch[offset]) }
                        try index.upsert(photos: batch)
                        if marksAdded {
                            for photo in batch where !photo.isVirtualCopy && !indexedIDs.contains(photo.id) {
                                unreportedPhotoIDs[libraryID, default: []].insert(photo.id)
                            }
                        }
                        // Must run after the batch upsert above: `photo_keyword`
                        // has a foreign key onto `photo.photo_id` (enforced,
                        // `SQLiteDatabase` turns `PRAGMA foreign_keys` on), so
                        // projecting curation for a row that doesn't exist in
                        // `photo` yet -- e.g. every photo during an index
                        // rebuild -- would fail this insert outright.
                        for offset in batch.indices {
                            projectCuration(of: batch[offset])
                            let photo = batch[offset]
                            let read: ColorLabelInspection
                            if colorLabelWritesDuringScan[libraryID]?.contains(photo.id) == true {
                                read = .unavailable
                            } else {
                                read = inspectedLabels[photo.id]
                                    ?? Self.inspectColorLabel(Self.labelSidecar(for: photo, in: folder))
                            }
                            batch[offset].colorLabel = projectColorLabel(for: photo.id, read: read)
                        }
                        await emit(.photosIndexed(batch))
                    } catch LibraryError.registryRecoveryRequired {
                        await emit(.failed(.registryRecoveryRequired))
                        return
                    } catch {
                        await emit(.failed(
                            .indexUnavailable((error as NSError).localizedDescription)
                        ))
                        // A batch that failed to persist leaves this scan's
                        // "which photos are still there" picture incomplete
                        // for at least those photos -- never safe grounds for
                        // the differential prune below, or for stamping
                        // `lastScanAt`/the manifest's success timestamp as if
                        // this run finished cleanly. Folding it into
                        // `cancelled` reuses the exact same "don't trust an
                        // incomplete picture" gate a genuine cancellation
                        // already relies on, rather than inventing a second,
                        // parallel one.
                        cancelled = true
                    }
                }

            case .finished:
                continue
            }
        }

        let hasStopped = await emitter.isCancelled || Task.isCancelled
        // A drive that is gone ends the walk early, without an error.
        let isComplete = !cancelled && !hasStopped && failed == 0 && arriving.isEmpty && repository.isAvailable
        let checkedFiles = await Task.detached(priority: .utility) { stamps.contents(isComplete: isComplete) }.value

        // The loop can end for reasons that never set `cancelled`: the walk
        // finished normally while the consumer was already gone, or the folder
        // channel returned nil because this task was cancelled. Merge every
        // reason here — this is the last gate before anything is treated as a
        // completed scan.
        let taskWasCancelled = Task.isCancelled
        let consumerHasGone = await emitter.isCancelled
        if taskWasCancelled || consumerHasGone { cancelled = true }

        let isSuperseded = !isCurrentScan(libraryID: libraryID, generation: generation)
        // Here, so that a removed library does not get its file back.
        if isSuperseded { cancelled = true } else { checkedFiles.map(stamps.write) }

        guard !isSuperseded else {
            // Everything below writes state derived from a snapshot taken before
            // the newer scan existed. A superseded run therefore touches
            // nothing at all — not the index, not the manifest, not the folder
            // record — and only reports that it stopped.
            await emit(.finished(LibraryScanResult(
                libraryID: libraryID,
                indexedCount: indexed,
                failedCount: failed,
                ambiguousCount: ambiguous,
                movedCount: moved,
                wasCancelled: true,
                manifestWriteFailure: nil,
                manifestWriteRecoverySuggestion: nil,
                completedAt: Date()
            )))
            return
        }

        // A `FileManager.DirectoryEnumerator` can't tell "ran out of files"
        // from "the drive disappeared mid-walk" -- both just stop yielding
        // items, so `cancelled` alone never catches this. Re-checking here,
        // once, right before anything destructive runs, is what does: a
        // source that vanished partway through a scan must be reported as
        // offline -- exactly like the guard at the top of this function that
        // refuses to even start a scan on an already-offline source -- and
        // must never be mistaken for "every file this run didn't re-see is
        // actually gone".
        if !cancelled, !repository.isAvailable {
            await emit(.failed(.offline(path: folder.rootURL.path)))
            return
        }

        // The scan loop and cancellation checks contain multiple suspension
        // points. Keep the final index/manifest/memory commit in one actor-
        // isolated synchronous region, preceded by a fresh recovery gate.
        do {
            try recoverPendingRegistryTransaction()
        } catch {
            await emit(.failed(.registryRecoveryRequired))
            return
        }

        // Drop rows for files that disappeared from the drive. A file or folder
        // that could not be read is still there.
        if !cancelled {
            try? index.removePhotos(
                inLibrary: libraryID, notSeenSince: scanStartedAt, keeping: unreadPaths
            )
        }

        var added: Set<PhotoID> = []
        folderListings[libraryID] = cancelled ? nil : FolderListing(files: stamps.seen, arriving: arriving)
        if !cancelled {
            if let found = unreportedPhotoIDs.removeValue(forKey: libraryID), marksAdded {
                added = existingPhotos(among: found, inLibrary: libraryID)
            }
        }

        var manifestFailure: String?
        var manifestFailureRecoverySuggestion: String?
        // A cancelled scan did not check every path, and its index rows stay.
        manifest = cancelled ? scanManifest.manifest : scanManifest.manifestAfterCompleteScan
        manifest.lastSuccessfulScanAt = cancelled ? manifest.lastSuccessfulScanAt : Date()
        copyChangesDuringScan[libraryID]?.apply(
            to: &manifest, stored: try? repository.loadManifest(quarantinesCorruption: false)
        )
        do {
            try repository.write(manifest: manifest)
            copyChangesDuringScan[libraryID] = nil
        } catch {
            // Spec §10: a read-only drive stays browsable. The portable copy is
            // stale, but nothing is lost and the user is told why.
            manifestFailure = (error as? LocalizedError)?.errorDescription
                ?? (error as NSError).localizedDescription
            manifestFailureRecoverySuggestion = (error as? LocalizedError)?.recoverySuggestion
        }

        if let localIdentity {
            do {
                try FileManager.default.createDirectory(at: localIdentity.libraryRootURL, withIntermediateDirectories: true)
                try localIdentity.write(manifest: manifest)
            } catch {
                // The normal scan result already reports portable write
                // failures. Keep the last known local copy if this one fails.
            }
        }

        if var updated = libraries[libraryID] {
            // Addendum §3.5: `lastScanAt` means "a full scan finished". The UI
            // uses `nil` to decide a folder still needs its first scan, so
            // stamping it here after a cancel would quietly skip that scan
            // forever. Cancelled runs keep whatever was there before.
            if !cancelled {
                updated.lastScanAt = Date()
            }
            updated.photoCount = (try? index.photoCount(inLibrary: libraryID)) ?? indexed
            // The scan only got this far because the source was reachable
            // (checked before it started), so writability is the only thing
            // that can have changed.
            updated.connectionState = repository.isWritable ? .ready : .readOnly
            libraries[libraryID] = updated
            try? index.upsert(library: updated)
        }

        let wasTold = await emit(.finished(LibraryScanResult(
            libraryID: libraryID,
            indexedCount: indexed,
            failedCount: failed,
            ambiguousCount: ambiguous,
            movedCount: moved,
            wasCancelled: cancelled,
            manifestWriteFailure: manifestFailure,
            manifestWriteRecoverySuggestion: manifestFailureRecoverySuggestion,
            completedAt: Date(),
            addedPhotoIDs: Array(added),
            arrivingCount: arriving.count
        )))
        // Whoever asked for this scan has left, so the next one tells.
        if !wasTold, !added.isEmpty, libraries[libraryID] != nil {
            unreportedPhotoIDs[libraryID, default: []].formUnion(added)
        }
    }

    /// The manifest a scan starts from. `nil` means that no manifest exists,
    /// or that it was damaged. Throws when a manifest exists, or may exist,
    /// but this build cannot use it.
    private static func manifestForScan(
        in repository: FileSidecarRepository
    ) throws -> (manifest: LibraryManifest?, damage: SidecarError?) {
        do {
            if let manifest = try repository.loadManifest() { return (manifest, nil) }
        } catch let error as SidecarError {
            guard case .corruptManifest = error else { throw error }
            return (nil, error)
        }
        // `loadManifest` also returns `nil` when the management folder cannot
        // be searched or the drive has just gone. Only a proven absence counts.
        guard repository.probeManifest() == .absent else {
            throw SidecarError.libraryUnavailable(path: repository.libraryRootURL.path)
        }
        return (nil, nil)
    }

    /// Photos that an earlier scan put in the index, where the user may have
    /// edited them, but that never reached the manifest because the scan was
    /// interrupted. Without them the next scan gives the files new IDs.
    static func recordsMissing(
        from manifest: LibraryManifest,
        in rows: [PhotoIndexStore.OriginalIdentity],
        curation: [PhotoID: PhotoCuration],
        repository: FileSidecarRepository
    ) -> [PhotoRecord] {
        struct File: Hashable {
            var path: String
            var fingerprint: FileFingerprint
        }
        let ids = Set(manifest.photos.map(\.photoID))
        // Other content at a known path is a photo whose place was taken.
        let files = Set(manifest.photos.filter { $0.variantOf == nil }.map {
            File(path: $0.relativePath, fingerprint: $0.fingerprint)
        })
        let missing = rows.filter {
            !ids.contains($0.photoID) && !files.contains(File(path: $0.relativePath, fingerprint: $0.fingerprint))
        }

        // Several interrupted scans can have left one file with several IDs.
        // Keep the one that has the user's work, otherwise the latest.
        let candidates = Dictionary(grouping: missing) { File(path: $0.relativePath, fingerprint: $0.fingerprint) }
        let withSidecar = candidates.count == missing.count
            ? [] : Set((try? repository.storedSidecarIDs()) ?? [])
        func hasWork(_ row: PhotoIndexStore.OriginalIdentity) -> Bool {
            row.hasEdits || withSidecar.contains(row.photoID) || curation[row.photoID]?.isNeutral == false
        }
        return candidates.values.compactMap { rows in
            rows.max {
                let left = hasWork($0), right = hasWork($1)
                guard left == right else { return right }
                return ($0.lastSeenAt, $0.photoID.description) < ($1.lastSeenAt, $1.photoID.description)
            }
        }.map {
            PhotoRecord(
                photoID: $0.photoID, relativePath: $0.relativePath, fingerprint: $0.fingerprint,
                lastSeenAt: $0.lastSeenAt,
                rawRenderingCompatibility: defaultRawRenderingCompatibility(
                    for: URL(fileURLWithPath: $0.relativePath)
                )
            )
        }
    }

    private enum Inspection<Value: Sendable>: Sendable {
        case success(Value)
        case failure(reason: String)
        case timedOut
        /// The caller gave up. Explicitly not a `failure`: a cancelled scan must
        /// never leave the user looking at photos marked damaged (addendum §3.5).
        case cancelled

        var failureReason: String {
            if case .failure(let reason) = self { return reason }
            return PhotoLibraryService.providerTimeoutMessage
        }
    }

    /// What one file says about itself. Finding it out needs no other photo.
    private struct FileReading: Sendable {
        let fingerprint: FileFingerprint
        var metadata = RawMetadata()
        var status = PhotoStatus.ready
        var failureReason: String?
        let label: ColorLabelInspection
        /// For the next scan. Only of a file that opened and stayed the same.
        var checked: ScanStampStore.CheckedFile?
        /// How long the drive and the decoder took, without the wait for a
        /// thread. `nil` when the last scan already knew the file.
        var duration: Duration?
    }

    private struct EndedReading: Sendable {
        let result: Inspection<FileReading>
        let endedAt: Date
    }

    private struct InspectedPhoto: Sendable {
        let asset: PhotoAsset
        let record: PhotoRecord
        let decision: RelinkDecision
        let label: ColorLabelInspection
    }

    /// A safe, path-free reason for a per-file inspection that never
    /// answered. Never mentions the file itself -- `.photoFailed(relativePath:reason:)`
    /// already carries that separately.
    private static var providerTimeoutMessage: String {
        L10n.t("LumaHarbor gave up waiting for this file to respond.")
    }

    /// Bridges three independent signals -- the inspection finishing, the
    /// timeout elapsing, and the caller of `withProviderTimeout` itself being
    /// cancelled -- into one single-resolution `CheckedContinuation`.
    ///
    /// The single-resolution shape matches `MultiSourceScanCoordinator`'s
    /// own `CompletionBox`: whichever signal calls `resolve(_:)` first wins,
    /// and every later call is silently dropped, so a slow loser can never
    /// overwrite an already-reported result. `cancel()` additionally
    /// forwards real cancellation into `inspectTask` via `Task.cancel()` --
    /// which the `runOffActor` call in `offActor` observes, so a
    /// *cooperative* decoder still notices and stops promptly -- while
    /// resolving immediately with `.cancelled` itself, so `withProviderTimeout`
    /// never blocks its own return on how long that decoder actually takes
    /// to notice. A *non-cooperative* decoder is simply left running,
    /// forgotten, exactly like the timeout path already treats one
    /// (addendum §3.5): whatever it eventually reports arrives after this
    /// box has already resolved, and is dropped by the same guard.
    ///
    /// (Codex pre-landing review, Task 8 round: an earlier version raced the
    /// inspection and the timeout as two unstructured `Task { }`s with no
    /// cancellation bridge at all, so cancelling the scan never interrupted
    /// whichever file was currently mid-inspection. A structured `TaskGroup`
    /// was tried next, but a `TaskGroup` cannot resolve and return before
    /// *every* child finishes -- which reintroduced exactly the "block on a
    /// non-cooperative provider" stall this timeout exists to prevent, and
    /// deadlocked `testNonCooperativeInspectionDiscardsItsResultAndStopsThere`.
    /// This `withTaskCancellationHandler`-based bridge is what actually
    /// satisfies both constraints: prompt cancellation response, and never
    /// waiting on the loser.)
    private final class InspectionRace<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Inspection<Value>, Never>?
        private var inspectTask: Task<Void, Never>?
        private var timeoutTask: Task<Void, Never>?
        private var isCancelled = false

        func start(
            continuation: CheckedContinuation<Inspection<Value>, Never>,
            inspect: @escaping @Sendable () async -> Inspection<Value>,
            timeout: @escaping @Sendable () async -> Inspection<Value>?
        ) {
            lock.lock()
            let isTooLate = isCancelled
            if !isTooLate { self.continuation = continuation }
            lock.unlock()
            guard !isTooLate else { return continuation.resume(returning: .cancelled) }

            let task = Task { [weak self] in
                let outcome = await inspect()
                self?.resolve(outcome)
            }

            // Storing `inspectTask` and reading `isCancelled` inside the
            // *same* critical section is what closes a race a two-lock
            // version of this had: `cancel()` (which can run concurrently,
            // from `onCancel`, on a different thread) also reads/writes
            // both of these under this same lock, so whichever of `cancel()`
            // or this section runs first, the other sees a fully consistent
            // picture -- never "`inspectTask` not stored yet" paired with
            // "the earlier snapshot said not cancelled." The just-created
            // task is therefore always cancelled exactly once, from
            // whichever side notices first, with no window in between.
            lock.lock()
            inspectTask = task
            let cancelledNow = isCancelled
            lock.unlock()

            if cancelledNow {
                // `cancel()` came since the check above -- stop the
                // inspection immediately rather than letting it run
                // needlessly, and resolve now since that `cancel()` may have
                // found `inspectTask` still nil and been unable to do either
                // of these itself.
                task.cancel()
                resolve(.cancelled)
                return
            }

            let timer = Task { [weak self] in
                guard let outcome = await timeout() else { return }
                self?.resolve(outcome)
            }
            // The inspection may already have won. Otherwise `resolve` ends
            // the timer, so that no timer outlives its file.
            lock.lock()
            let isResolved = self.continuation == nil
            if !isResolved { timeoutTask = timer }
            lock.unlock()
            if isResolved { timer.cancel() }
        }

        func cancel() {
            lock.lock()
            isCancelled = true
            let task = inspectTask
            lock.unlock()
            task?.cancel()
            resolve(.cancelled)
        }

        func resolve(_ value: Inspection<Value>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            let timer = timeoutTask
            timeoutTask = nil
            let task = inspectTask
            lock.unlock()
            timer?.cancel()
            // After a timeout it may still wait for a thread.
            task?.cancel()
            pending?.resume(returning: value)
        }
    }

    /// Races one file's fingerprint+decode inspection against a fixed
    /// provider timeout: an unresponsive, cloud-backed Files folder that
    /// never answers a read must not stall the rest of the scan.
    ///
    /// A timeout is reported as an ordinary `.failure`, the same outcome a
    /// fingerprint I/O error already produces: no `PhotoAsset` is added to
    /// this scan's batch and the manifest keeps whatever record it already
    /// had for this path, so a *later* scan -- a fresh generation, not a
    /// retry loop inside this one -- picks the file up completely fresh. This
    /// call never retries on its own: one timeout is exactly one
    /// `.photoFailed` event, and the scan moves straight on to the next file.
    private func withProviderTimeout<Value: Sendable>(
        _ work: @escaping @Sendable () -> Inspection<Value>
    ) async -> Inspection<Value> {
        let sleep = providerTimeoutSleep
        let race = InspectionRace<Value>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Inspection<Value>, Never>) in
                race.start(
                    continuation: continuation,
                    inspect: { await Self.offActor(work) },
                    timeout: {
                        do {
                            try await sleep(Self.providerRequestTimeout)
                        } catch {
                            // The sleep itself was cancelled -- the
                            // inspection side already won, or the caller was
                            // cancelled and `onCancel` below already
                            // resolved this race. Nothing to report.
                            return nil
                        }
                        return .timedOut
                    }
                )
            }
        } onCancel: {
            race.cancel()
        }
    }

    /// Runs off the actor so hashing and EXIF reads stay off the main thread
    /// (spec §11), via `runOffActor` rather than a bare `Task.detached` so the
    /// caller's cancellation actually reaches the work. A decoder that refuses
    /// to notice is allowed to finish this one file — the checkpoint after it
    /// returns is what stops the result being used.
    private static func offActor<Value: Sendable>(
        _ work: @escaping @Sendable () -> Inspection<Value>
    ) async -> Inspection<Value> {
        let outcome: Inspection<Value>
        do {
            outcome = try await runOffActor(priority: .utility) { () -> Inspection<Value> in
                try Task.checkCancellation()
                return work()
            }
        } catch {
            return .cancelled
        }

        // The uncooperative case: the work came back with a perfectly good
        // answer for a scan nobody is waiting for any more.
        if Task.isCancelled { return .cancelled }
        return outcome
    }

    /// The first result. The reads behind it end with the caller too.
    private static func value(of readings: [Task<EndedReading, Never>]) async -> EndedReading {
        await withTaskCancellationHandler {
            await readings[0].value
        } onCancel: {
            readings.forEach { $0.cancel() }
        }
    }

    /// Fingerprint, metadata and colour label of one file.
    private static func read(
        _ file: ScannedFile, stamps: ScanStampStore, decoder: any RawDecoding
    ) -> Inspection<FileReading> {
        let url = file.url
        let start = ContinuousClock.now
        let stamp = ScanStamp(of: url)
        // Here, because a read that times out returns nothing.
        if let stamp { stamps.see(stamp, at: file.relativePath) }
        let known = stamp.flatMap { stamps.file(at: file.relativePath, stamp: $0) }
        let fingerprint: FileFingerprint
        do {
            fingerprint = try known?.fingerprint ?? FingerprintCalculator.fingerprint(forFileAt: url)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .failure(
                reason: (error as? LocalizedError)?.errorDescription
                    ?? (error as NSError).localizedDescription
            )
        }

        var reading = FileReading(fingerprint: fingerprint, label: inspectColorLabel(PhotoLabelSidecar(rawURL: url)))
        do {
            if let known {
                reading.metadata = known.metadata
                reading.checked = known
            } else {
                reading.metadata = try decoder.readMetadata(at: url)
                if !decoder.supportsFile(at: url) {
                    reading.status = .unsupported
                    reading.failureReason = RawDecodingError
                        .unsupportedFormat(path: url.path).errorDescription
                } else if let stamp, stamp == ScanStamp(of: url) {
                    reading.checked = .init(stamp: stamp, fingerprint: fingerprint, metadata: reading.metadata)
                }
            }
        } catch RawDecodingError.cancelled {
            return .cancelled
        } catch is CancellationError {
            return .cancelled
        } catch let error as RawDecodingError {
            // Spec §10: flag the single photo, let the scan continue.
            switch error {
            case .unsupportedFormat:
                reading.status = .unsupported
            default:
                reading.status = .failed
            }
            reading.failureReason = error.errorDescription
        } catch {
            reading.status = .failed
            reading.failureReason = (error as NSError).localizedDescription
        }
        if known == nil { reading.duration = start.duration(to: .now) }
        return .success(reading)
    }

    /// Finds out which photo a file is. This depends on the files before it,
    /// so it has to happen in the order of the walk.
    private func identify(
        _ reading: Inspection<FileReading>, of file: ScannedFile, manifest: ScanManifest, root: URL, libraryID: LibraryID
    ) async -> Inspection<InspectedPhoto> {
        let read: FileReading
        switch reading {
        case .success(let value): read = value
        case .failure(let reason): return .failure(reason: reason)
        case .timedOut: return .timedOut
        case .cancelled: return .cancelled
        }

        var decision = manifest.resolve(relativePath: file.relativePath, fingerprint: read.fingerprint)
        switch decision {
        case .unchanged, .contentChanged, .new:
            break
        case .moved, .ambiguous:
            // Looks at other files on the drive.
            let found = decision
            let confirmed = await withProviderTimeout { () -> Inspection<RelinkDecision> in
                .success(DuplicateFileCheck.confirm(
                    found, for: file, fingerprint: read.fingerprint, manifest: manifest, root: root
                ))
            }
            switch confirmed {
            case .success(let value): decision = value
            case .failure(let reason): return .failure(reason: reason)
            case .timedOut: return .timedOut
            case .cancelled: return .cancelled
            }
        }

        let photoID: PhotoID
        var status = read.status
        var needsConfirmation = false
        switch decision {
        case .unchanged(let id), .contentChanged(let id), .moved(let id, _):
            photoID = id
        case .ambiguous:
            // Spec §8.1: never merge on a fingerprint tie. A fresh identity
            // keeps this file's future edits from landing on someone else's
            // photo; the UI asks the user to confirm.
            photoID = PhotoID()
            if status == .ready { status = .needsConfirmation }
            needsConfirmation = true
        case .new:
            photoID = PhotoID()
        }

        let now = Date()
        return .success(InspectedPhoto(
            asset: PhotoAsset(
                id: photoID,
                libraryID: libraryID,
                relativePath: file.relativePath,
                fingerprint: read.fingerprint,
                metadata: read.metadata,
                status: status,
                failureReason: read.failureReason,
                lastSeenAt: now
            ),
            record: PhotoRecord(
                photoID: photoID,
                relativePath: file.relativePath,
                fingerprint: read.fingerprint,
                lastSeenAt: now,
                needsConfirmation: needsConfirmation,
                rawRenderingCompatibility: manifest.record(for: photoID)?
                    .effectiveRawRenderingCompatibility ?? Self.defaultRawRenderingCompatibility(for: file.url)
            ),
            decision: decision,
            label: read.label
        ))
    }

    /// A photo that is known with this content was not copied just now.
    private static func mayBeArriving(_ outcome: Inspection<InspectedPhoto>) -> Bool {
        switch outcome {
        case .cancelled: return false
        case .failure, .timedOut: return true
        case .success(let photo):
            switch photo.decision {
            case .unchanged, .moved: return false
            case .contentChanged, .ambiguous, .new: return true
            }
        }
    }

    private static func hasOpened(_ outcome: Inspection<InspectedPhoto>) -> Bool {
        if case .success(let photo) = outcome { return photo.asset.status == .ready || photo.asset.status == .needsConfirmation }
        return false
    }

    private static func defaultRawRenderingCompatibility(for url: URL) -> RawRenderingCompatibility {
        CoreImageRawDecoder.candidateFileExtensions.contains(url.pathExtension.lowercased())
            ? .adobeProcess2012V1
            : .native
    }

    /// Explicitly projects a scan-hydrated asset's resolved curation into
    /// SQLite (spec §8.1: sidecar authoritative, SQLite a rebuildable
    /// projection). This does not rely on `upsertPhoto`'s own `INSERT`
    /// values: `photo_keyword` is a separate table that a batch
    /// `upsert(photos:)` never touches at all, and `rating`/`flag` are
    /// intentionally excluded from `upsertPhoto`'s own `ON CONFLICT` `SET`
    /// clause so an unrelated rescan can never clobber a value only
    /// `setRating`/`setFlag`/`setKeywords` should change. Every failure here
    /// is best-effort by design, same as `saveAdjustments`'s own
    /// `index.setEditState` call: the sidecar write already succeeded (or
    /// intentionally didn't happen), so a SQLite failure here must never be
    /// surfaced as a lost edit.
    private func projectCuration(of asset: PhotoAsset) {
        try? index.setRating(asset.rating, for: asset.id)
        try? index.setFlag(asset.flag, for: asset.id)
        try? index.setKeywords(asset.keywords.map(\.displayValue), for: asset.id)
        try? index.setCurationMigrationPending(asset.curationMigrationPending, for: asset.id)
    }

    /// Reconstructs a scanned photo's edit-state columns and curation from
    /// its sidecar, and runs the curation migration state machine (plan gap
    /// G1) against `existingSQLiteCuration` -- the current SQLite row's
    /// rating/flag/keywords, taken from a `curationSnapshot` computed once
    /// per scan, or `nil` for a photo with no prior row. `lastIndexed` is that
    /// row now, and is only read when the sidecar cannot be.
    ///
    /// Edit-state reconstruction is unchanged from before this plan: the
    /// sidecar is authoritative, SQLite is a rebuildable projection of it
    /// (spec §8.1). A neutral or absent sidecar maps to `(false, nil)`; a
    /// non-neutral one carries its own `modifiedAt` forward as `lastEditAt`,
    /// matching what `saveAdjustments` would have projected at save time.
    ///
    /// Curation resolution never throws and never leaves the caller with
    /// stale/lost values: `CurationMigration.decide` picks exactly one of
    /// three outcomes, and only `.migrate` attempts a sidecar write. If that
    /// write fails (offline, read-only, out of space, or the write races a
    /// cancel), the asset keeps `existingSQLiteCuration`'s old values and is
    /// marked `curationMigrationPending` so the next scan retries the exact
    /// same decision from scratch -- see the plan's G1 table for why no
    /// separate retry queue is needed.
    private static func hydrateCurationAndEditState(
        asset: inout PhotoAsset,
        existingSQLiteCuration: PhotoCuration?,
        lastIndexed: @autoclosure () -> PhotoAsset?,
        repository: FileSidecarRepository,
        decoder: DecoderDescriptor,
        indexedFallback: Result<PhotoSidecar?, Error>,
        locks: SidecarLocks
    ) {
        let existingSidecar: PhotoSidecar?
        let editSidecar: PhotoSidecar?
        do {
            let fallback = try indexedFallback.get()
            existingSidecar = try repository.loadSidecar(for: asset.id, matching: asset.fingerprint)
            editSidecar = fallback ?? existingSidecar
        } catch {
            // A newer-schema sidecar must remain byte-for-byte untouched, and
            // a corrupt/unavailable one must not be treated as absent. Keep the
            // last known projection visible and mark it for a later retry.
            let last = lastIndexed()
            let fallback = last.map {
                PhotoCuration(rating: $0.rating, flag: $0.flag, keywords: $0.keywords)
            } ?? existingSQLiteCuration ?? .neutral
            // Edits of a replaced file belong to its previous content.
            let keepsEdits = last?.fingerprint == asset.fingerprint
            asset.hasEdits = keepsEdits && last?.hasEdits == true
            asset.lastEditAt = asset.hasEdits ? last?.lastEditAt : nil
            asset.rating = fallback.rating
            asset.flag = fallback.flag
            asset.keywords = fallback.keywords
            asset.curationMigrationPending = true
            return
        }
        let hasEdits = editSidecar.map { !$0.adjustments.isNeutral } ?? false
        asset.hasEdits = hasEdits
        asset.lastEditAt = hasEdits ? editSidecar?.modifiedAt : nil

        let decision = CurationMigration.decide(
            existingSidecar: existingSidecar,
            existingSQLiteCuration: existingSQLiteCuration,
            photoID: asset.id,
            sourceRelativePath: asset.relativePath,
            sourceFingerprint: asset.fingerprint,
            decoder: decoder,
            now: Date()
        )
        let (id, fingerprint) = (asset.id, asset.fingerprint)
        switch decision {
        case .sidecarAuthoritative(let curation), .unchanged(let curation):
            asset.rating = curation.rating
            asset.flag = curation.flag
            asset.keywords = curation.keywords
            asset.curationMigrationPending = false
        case .migrate(var sidecar, let curation):
            func write() throws {
                // Only an edit can have been saved since the sidecar was read
                // above: ratings are written by this actor, and nothing here
                // suspends. If that changes, read the rating again as well.
                let latest = try repository.loadSidecar(for: id, matching: fingerprint)
                try locks.refuseDeleted(id, existing: latest)
                if let latest {
                    if latest.modifiedAt > (editSidecar?.modifiedAt ?? .distantPast) {
                        asset.hasEdits = !latest.adjustments.isNeutral
                        asset.lastEditAt = asset.hasEdits ? latest.modifiedAt : nil
                    }
                    sidecar = latest
                    sidecar.schemaVersion = PhotoSidecar.currentSchemaVersion
                    sidecar.curation = curation
                }
                try repository.write(sidecar: sidecar)
            }
            if (try? locks.withLock(id, write)) != nil {
                asset.rating = curation.rating
                asset.flag = curation.flag
                asset.keywords = curation.keywords
                asset.curationMigrationPending = false
            } else {
                let fallback = existingSQLiteCuration ?? .neutral
                asset.rating = fallback.rating
                asset.flag = fallback.flag
                asset.keywords = fallback.keywords
                asset.curationMigrationPending = true
            }
        }
    }

    /// Copy records by the photo they are shown under: normally the one they
    /// were made from. When that photo no longer exists, because it was itself
    /// a copy and was deleted, the original of the same file takes its place.
    private static func copyRecordsByParent(
        _ copies: [PhotoRecord], originals: [PhotoRecord]
    ) -> [PhotoID: [PhotoRecord]] {
        let known = Set(copies.map(\.photoID)).union(originals.map(\.photoID))
        var result: [PhotoID: [PhotoRecord]] = [:]
        var orphans: [PhotoRecord] = []
        for copy in copies {
            guard let parent = copy.variantOf else { continue }
            if known.contains(parent) { result[parent, default: []].append(copy) } else { orphans.append(copy) }
        }
        guard !orphans.isEmpty else { return result }
        let byContent = Dictionary(grouping: originals, by: \.fingerprint)
        let byPath = Dictionary(originals.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
        for orphan in orphans {
            let matches = byContent[orphan.fingerprint] ?? []
            // Duplicates of a file are told apart by their path only.
            // If the file of the original was replaced, only the path is left,
            // and another photo can have the content.
            guard let original = matches.first(where: { $0.relativePath == orphan.relativePath })
                    ?? byPath[orphan.relativePath]
                    ?? (matches.count == 1 ? matches[0] : nil) else { continue }
            result[original.photoID, default: []].append(orphan)
        }
        return result
    }

    private struct ReconciledCopy {
        var asset: PhotoAsset
        var record: PhotoRecord
        /// The manifest does not say this yet.
        var needsRecord: Bool
    }

    /// Phase 3 Task 3.5: a virtual copy is never independently discovered
    /// by the scanner's own file walk (it shares its original's
    /// `relativePath`, so no second file ever triggers `withProviderTimeout`
    /// for it) -- its own index row must instead be reconciled back in
    /// from `library.json`'s own persisted record whenever the photo it was
    /// duplicated from is itself successfully scanned. This is
    /// what makes `resetRebuildableLocalData()` + rescan (spec §13.9,
    /// "identities come from library.json, so edits survive the rebuild")
    /// actually true for a copy too, not just an original -- without this,
    /// deleting the local SQLite index permanently drops every virtual copy
    /// from the app (though its sidecar and manifest record stay behind,
    /// orphaned, on disk).
    ///
    /// Every generation is walked, since `createVirtualCopy(of:)` allows a
    /// copy of a copy. When one in the middle was deleted, the copies made
    /// from it move to the original.
    ///
    /// A copy follows its original to a new path as long as the content is
    /// the same. If the file was replaced, the copy keeps its own frozen
    /// `relativePath`/`fingerprint`: its edits belong to the earlier content.
    /// `metadata`/`status` have no equivalent in `library.json` at all
    /// (only `PhotoIndexStore` ever carried them), so the freshly
    /// rescanned original's own values are reused -- correct because both
    /// describe the same underlying RAW file's bytes.
    private static func reconciledCopies(
        of original: PhotoAsset, recordsByParent: [PhotoID: [PhotoRecord]], repository: FileSidecarRepository
    ) -> [ReconciledCopy] {
        guard recordsByParent[original.id] != nil else { return [] }
        var result: [ReconciledCopy] = []
        // A damaged manifest can repeat an ID.
        var visited: Set<PhotoID> = [original.id]

        func visit(_ parent: PhotoID, parentIsDeleted: Bool) {
            for stored in recordsByParent[parent] ?? [] where visited.insert(stored.photoID).inserted {
                // A copy's own sidecar (never its manifest record) is what
                // makes it real (spec §8.1). `deleteVirtualCopy(_:)` removes
                // the sidecar as its correctness gate but only best-effort
                // cleans up the matching manifest record afterward -- the same
                // tolerance `createVirtualCopy`'s own manifest write already
                // has. Skipping a record with no loadable sidecar here is what
                // stops a copy that failed exactly that manifest cleanup from
                // being silently resurrected into the index by a later rescan.
                // One that cannot be read now still exists, so the copies made
                // from it stay its own.
                var isDeleted = false
                var isReadable = false
                do {
                    isReadable = try repository.loadSidecar(for: stored.photoID) != nil
                    isDeleted = !isReadable
                } catch {}
                if isReadable {
                    var record = stored
                    if parentIsDeleted || stored.variantOf != parent { record.variantOf = original.id }
                    if stored.fingerprint == original.fingerprint { record.relativePath = original.relativePath }
                    result.append(ReconciledCopy(
                        asset: PhotoAsset(
                            id: record.photoID,
                            libraryID: original.libraryID,
                            relativePath: record.relativePath,
                            fingerprint: record.fingerprint,
                            metadata: original.metadata,
                            status: original.status,
                            lastSeenAt: Date(),
                            variantOf: record.variantOf,
                            variantName: record.variantName
                        ),
                        record: record,
                        needsRecord: record != stored
                    ))
                }
                visit(stored.photoID, parentIsDeleted: isDeleted)
            }
        }
        visit(original.id, parentIsDeleted: false)
        return result
    }

    // MARK: - Edits

    private func verifyIndexedRAW(_ photo: PhotoAsset, in folder: LibraryFolder) throws {
        guard photo.libraryID != .appStorage else { return }
        let url = photo.url(inLibraryRootedAt: folder.rootURL)
        guard try FingerprintCalculator.fingerprint(forFileAt: url) == photo.fingerprint else {
            throw SidecarError.sourceMismatch
        }
    }

    /// Reads a photo's saved adjustments, or neutral when it has never been
    /// edited. Corrupt or newer-schema sidecars throw so the UI can explain.
    public func adjustments(for photo: PhotoAsset) async throws -> PhotoAdjustments {
        try recoverPendingRegistryTransaction()
        guard let folder = libraries[photo.libraryID] else {
            throw LibraryError.notFound(photo.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        if let indexedEditStore, photo.libraryID != .appStorage {
            let sidecar = try await indexedEditStore.prepareIndexedEdits(for: photo, libraryRoot: folder.rootURL)
            projectDocumentEditState(sidecar.adjustments, for: photo.id, at: sidecar.modifiedAt)
            return sidecar.adjustments
        }
        return try savedAdjustments(for: photo, in: folder, movesDamagedFiles: true)
    }

    /// The adjustments that opening the photo will find, or `nil` when it has
    /// something to report.
    public func undamagedAdjustments(for photo: PhotoAsset) -> PhotoAdjustments? {
        try? readAdjustments(for: photo)
    }

    /// Reads like `adjustments(for:)` on the Mac, for a place that cannot tell
    /// the user about a damaged file, such as a thumbnail. This read changes
    /// nothing on the disk: a damaged file stays in place, so that opening the
    /// photo still tells the user. The iPad reads through `PhotoDocumentStore`.
    public func readAdjustments(for photo: PhotoAsset) throws -> PhotoAdjustments {
        guard indexedEditStore == nil, let folder = libraries[photo.libraryID] else {
            throw LibraryError.notFound(photo.libraryID)
        }
        guard folder.isOnline else { throw LibraryError.offline(path: folder.lastKnownPath) }
        return try savedAdjustments(for: photo, in: folder, movesDamagedFiles: false)
    }

    private func savedAdjustments(
        for photo: PhotoAsset, in folder: LibraryFolder, movesDamagedFiles: Bool
    ) throws -> PhotoAdjustments {
        do {
            try verifyIndexedRAW(photo, in: folder)
            let repository = FileSidecarRepository(
                libraryRootURL: folder.rootURL, fileManager: .default, quarantinesCorruptSidecars: movesDamagedFiles
            )
            if let sidecar = try repository.loadSidecar(for: photo.id, matching: photo.fingerprint) {
                return sidecar.adjustments
            }
            let policy = try repository.loadManifest(quarantinesCorruption: movesDamagedFiles)?
                .record(for: photo.id)?
                .effectiveRawRenderingCompatibility ?? .native
            return .neutral(using: policy)
        } catch let error as SidecarError {
            throw LibraryError.sidecar(error)
        }
    }

    /// The rating, flag and keywords for a new sidecar of a photo that has
    /// none, for example because a damaged one was set aside. A neutral value
    /// would count as the user's choice, and the next scan would show it.
    private func indexedCuration(of photo: PhotoAsset) -> PhotoCuration {
        Self.curation(of: (try? index.photo(id: photo.id)) ?? photo)
    }

    /// Persists adjustments to the portable sidecar. An iPad document store
    /// provides a device-local fallback for denied writes.
    public func saveAdjustments(
        _ adjustments: PhotoAdjustments,
        for photo: PhotoAsset
    ) async throws {
        try recoverPendingRegistryTransaction()
        guard let folder = libraries[photo.libraryID] else {
            throw LibraryError.notFound(photo.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        if let indexedEditStore, photo.libraryID != .appStorage {
            let sidecar = try await indexedEditStore.saveIndexedAdjustments(
                adjustments, for: photo, libraryRoot: folder.rootURL
            )
            projectDocumentEditState(sidecar.adjustments, for: photo.id, at: sidecar.modifiedAt)
            return
        }
        try verifyIndexedRAW(photo, in: folder)
        let repository = FileSidecarRepository(libraryRootURL: folder.rootURL)
        do {
            // Only a confirmed missing sidecar may start from neutral. Read
            // errors, corruption, and newer schemas must propagate so this
            // older build cannot replace edits it does not understand.
            let existing = try repository.loadSidecar(for: photo.id, matching: photo.fingerprint)
            try sidecarLocks.refuseDeleted(photo.id, existing: existing)
            let now = Date()
            let sidecar = PhotoSidecar(
                photoID: photo.id,
                sourceRelativePath: photo.relativePath,
                sourceFingerprint: photo.fingerprint,
                decoder: DecoderDescriptor(decoder.identifier),
                adjustments: adjustments,
                // Preserve whatever curation already exists (spec §6.1): an
                // adjustment save is unrelated to rating/flag/keywords, and
                // must never silently reset them to neutral.
                curation: existing?.curation ?? indexedCuration(of: photo),
                snapshots: existing?.snapshots ?? [],
                createdAt: existing?.createdAt ?? now,
                modifiedAt: now,
                variantOf: photo.variantOf ?? existing?.variantOf
            )
            try repository.write(sidecar: sidecar)
            // Best-effort by design (spec §8.1): the sidecar write above is
            // what makes the save real, and SQLite is only a rebuildable
            // projection of it. A failure here must never turn a
            // successfully persisted sidecar into an apparently-unsaved
            // photo, so this doesn't throw and doesn't get folded into the
            // `catch` below.
            projectDocumentEditState(adjustments, for: photo.id, at: sidecar.modifiedAt)
        } catch let error as SidecarError {
            throw LibraryError.sidecar(error)
        }
    }

    // MARK: - Curation

    private static func labelSidecar(for photo: PhotoAsset, in folder: LibraryFolder) -> PhotoLabelSidecar {
        if photo.isVirtualCopy {
            let edits = FileSidecarRepository(libraryRootURL: folder.rootURL)
            return PhotoLabelSidecar(rawURL: edits.sidecarURL(for: photo.id))
        }
        return PhotoLabelSidecar(rawURL: photo.url(inLibraryRootedAt: folder.rootURL))
    }

    private enum ColorLabelInspection: Sendable {
        case value(PhotoColorLabel?)
        case unavailable
    }

    private static func inspectColorLabel(_ sidecar: PhotoLabelSidecar) -> ColorLabelInspection {
        do {
            return .value(try sidecar.read())
        } catch {
            return .unavailable
        }
    }

    @discardableResult
    private func projectColorLabel(for id: PhotoID, read: ColorLabelInspection) -> PhotoColorLabel? {
        if case .value(let label) = read {
            do {
                try index.setColorLabel(label, for: id)
                return label
            } catch {
                // The index can retry the projection on the next scan.
            }
        }
        // Keep the last good projection if the sidecar is unavailable or
        // a newer local edit superseded the scan.
        return (try? index.photo(id: id))?.colorLabel
    }

    public func setColorLabel(_ label: PhotoColorLabel?, for photo: PhotoAsset) async throws {
        if photo.libraryID == .appStorage {
            let document = try await labelDocument(id: photo.id.rawValue)
            guard document.storageMode == .appCopy, document.workingFingerprint == photo.fingerprint else {
                throw SidecarError.sourceMismatch
            }
            _ = try await saveColorLabel(label, for: document)
        } else {
            try recoverPendingRegistryTransaction()
            try saveColorLabel(label, for: photo)
        }
    }

    public func colorLabel(forDocumentID id: UUID) async throws -> PhotoColorLabel? {
        let document = try await labelDocument(id: id)
        if let photo = try boundLabelPhoto(for: document) {
            do { return try validatedLabelSidecar(for: photo).read() }
            catch { return photo.colorLabel }
        }
        if document.storageMode == .inPlace {
            let makeCoordinator = makeLabelFileCoordinator
            return try await withOrderedInPlaceLabelAccess { service in
                if let localLabel = try service.index.inPlaceColorLabel(for: document) { return localLabel }
                return try? await Self.runInPlaceLabelIO {
                    try PhotoLabelSidecar(rawURL: document.workingURL, coordinatesAccess: true,
                                          makeCoordinator: makeCoordinator).read()
                }
            }
        }
        return try? PhotoLabelSidecar(rawURL: document.workingURL).read()
    }

    @discardableResult
    public func setColorLabel(
        _ label: PhotoColorLabel?, forDocumentID id: UUID
    ) async throws -> PhotoDocumentColorLabelDestination {
        let document = try await labelDocument(id: id)
        return try await saveColorLabel(label, for: document)
    }

    private func labelDocument(id: UUID) async throws -> PhotoDocument {
        guard let indexedEditStore else { throw SidecarError.sourceMismatch }
        let document = try await indexedEditStore.loadDocument(id: id)
        try recoverPendingRegistryTransaction()
        return document
    }

    private func boundLabelPhoto(for document: PhotoDocument) throws -> PhotoAsset? {
        guard let id = document.indexedPhotoID else { return nil }
        guard let asset = try index.photo(id: id), asset.fingerprint == document.workingFingerprint else {
            throw SidecarError.sourceMismatch
        }
        return asset
    }

    private func saveColorLabel(
        _ label: PhotoColorLabel?, for document: PhotoDocument
    ) async throws -> PhotoDocumentColorLabelDestination {
        if let photo = try boundLabelPhoto(for: document) {
            try saveColorLabel(label, for: photo)
            return .sidecar
        }
        switch document.storageMode {
        case .appCopy:
            try Self.verifyLabelDocumentFingerprint(document)
            try PhotoLabelSidecar(rawURL: document.workingURL).write(label)
            try index.setColorLabel(label, for: PhotoID(document.id))
            return .sidecar
        case .inPlace:
            let makeCoordinator = makeLabelFileCoordinator
            return try await withOrderedInPlaceLabelAccess { service in
                let destination: PhotoDocumentColorLabelDestination = try await Self.runInPlaceLabelIO {
                    try Self.verifyLabelDocumentFingerprint(document)
                    do {
                        try PhotoLabelSidecar(rawURL: document.workingURL, coordinatesAccess: true,
                                              makeCoordinator: makeCoordinator).write(label)
                        return .sidecar
                    } catch {
                        // A RAW grant can still deny access to its neighboring XMP.
                        return .libraryIndex
                    }
                }
                switch destination {
                case .sidecar: try service.index.removeInPlaceColorLabel(for: document)
                case .libraryIndex: try service.index.setInPlaceColorLabel(label, for: document)
                }
                return destination
            }
        }
    }

    private static func verifyLabelDocumentFingerprint(_ document: PhotoDocument) throws {
        guard try FingerprintCalculator.fingerprint(forFileAt: document.workingURL) == document.workingFingerprint else {
            throw SidecarError.sourceMismatch
        }
    }

    // Serialize the XMP and index changes together, including across document
    // IDs that refer to the same RAW. A later read must see the final override.
    private func withOrderedInPlaceLabelAccess<T: Sendable>(
        _ operation: @escaping @Sendable (isolated PhotoLibraryService) async throws -> T
    ) async throws -> T {
        let previous = pendingInPlaceLabelOperation
        pendingInPlaceLabelOperationCount += 1
        return try await withCheckedThrowingContinuation { continuation in
            pendingInPlaceLabelOperation = Task {
                await previous?.value
                do {
                    let result = try await operation(self)
                    self.finishInPlaceLabelOperation()
                    continuation.resume(returning: result)
                } catch {
                    self.finishInPlaceLabelOperation()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func finishInPlaceLabelOperation() {
        pendingInPlaceLabelOperationCount -= 1
        if pendingInPlaceLabelOperationCount == 0 {
            pendingInPlaceLabelOperation = nil
        }
    }

    private static func runInPlaceLabelIO<T: Sendable>(
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            inPlaceLabelIOQueue.async {
                continuation.resume(with: Result(catching: operation))
            }
        }
    }

    private func saveColorLabel(_ label: PhotoColorLabel?, for photo: PhotoAsset) throws {
        try validatedLabelSidecar(for: photo).write(label)
        colorLabelWritesDuringScan[photo.libraryID]?.insert(photo.id)
        try index.setColorLabel(label, for: photo.id)
    }

    private func validatedLabelSidecar(for requestedPhoto: PhotoAsset) throws -> PhotoLabelSidecar {
        guard let folder = libraries[requestedPhoto.libraryID] else {
            throw LibraryError.notFound(requestedPhoto.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        guard let photo = try index.photo(id: requestedPhoto.id),
              photo.libraryID == requestedPhoto.libraryID,
              photo.fingerprint == requestedPhoto.fingerprint else {
            throw SidecarError.sourceMismatch
        }
        try verifyIndexedRAW(photo, in: folder)
        return Self.labelSidecar(for: photo, in: folder)
    }

    /// Reads a photo's curation from its sidecar -- never from SQLite, which
    /// is only a rebuildable projection (spec §6.1 rule 1).
    public func curation(for photo: PhotoAsset) throws -> PhotoCuration {
        if photo.libraryID == .appStorage, let indexedEditStore {
            do {
                return try indexedEditStore.appCopySidecar(documentID: photo.id.rawValue)?.curation ?? .neutral
            } catch let error as SidecarError {
                throw LibraryError.sidecar(error)
            }
        }
        try recoverPendingRegistryTransaction()
        guard let folder = libraries[photo.libraryID] else {
            throw LibraryError.notFound(photo.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        let repository = FileSidecarRepository(libraryRootURL: folder.rootURL)
        do {
            return try repository.loadSidecar(for: photo.id)?.curation ?? .neutral
        } catch let error as SidecarError {
            throw LibraryError.sidecar(error)
        }
    }

    /// App copies keep their curation in the document's own edit file.
    private func updateCuration(
        for photo: PhotoAsset,
        transform: @escaping @Sendable (inout PhotoCuration) -> Void
    ) async throws {
        guard photo.libraryID == .appStorage, let indexedEditStore else {
            return try mutateCuration(for: photo, transform: transform)
        }
        try await indexedEditStore.updateAppCopyCuration(of: photo, transform)
        // The change is saved. The index only copies it, and the next refresh
        // repairs the copy. Another change may have been saved since, so read
        // what is there now.
        if let saved = try? indexedEditStore.appCopySidecar(documentID: photo.id.rawValue) {
            try? projectAppCopyCuration(saved.curation, for: photo.id)
        }
    }

    /// Sidecar-first curation mutation shared by `setRating`/`setFlag`/
    /// `setKeywords` (spec §6.1 rule 5): load the existing sidecar (or start
    /// from neutral), apply `transform`, write atomically, then best-effort
    /// project the result into SQLite -- exactly the same tolerance
    /// `saveAdjustments`'s own `index.setEditState` call already has. A
    /// curation-only mutation never touches `adjustments`/`modifiedAt`'s own
    /// "last edit" meaning used elsewhere (see `PhotoAsset.lastEditAt`).
    private func mutateCuration(
        for photo: PhotoAsset,
        transform: (inout PhotoCuration) -> Void
    ) throws {
        try recoverPendingRegistryTransaction()
        guard let folder = libraries[photo.libraryID] else {
            throw LibraryError.notFound(photo.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        try verifyIndexedRAW(photo, in: folder)
        let repository = FileSidecarRepository(libraryRootURL: folder.rootURL)

        do {
            let curation = try sidecarLocks.withLock(photo.id) {
                let existing = try repository.loadSidecar(for: photo.id, matching: photo.fingerprint)
                try sidecarLocks.refuseDeleted(photo.id, existing: existing)
                var curation = existing?.curation ?? indexedCuration(of: photo)
                transform(&curation)
                let now = Date()
                let sidecar = PhotoSidecar(
                    photoID: photo.id,
                    sourceRelativePath: photo.relativePath,
                    sourceFingerprint: photo.fingerprint,
                    decoder: DecoderDescriptor(decoder.identifier),
                    adjustments: existing?.adjustments ?? .neutral,
                    curation: curation,
                    snapshots: existing?.snapshots ?? [],
                    createdAt: existing?.createdAt ?? now,
                    modifiedAt: existing?.modifiedAt ?? now,
                    variantOf: photo.variantOf ?? existing?.variantOf
                )
                try repository.write(sidecar: sidecar)
                return curation
            }
            noteProjectionDuringScan(of: photo.id) { $0.curation = curation }
            try? index.setRating(curation.rating, for: photo.id)
            try? index.setFlag(curation.flag, for: photo.id)
            try? index.setKeywords(curation.keywords.map(\.displayValue), for: photo.id)
            try? index.setCurationMigrationPending(false, for: photo.id)
        } catch let error as SidecarError {
            throw LibraryError.sidecar(error)
        }
    }

    // MARK: - Snapshots

    /// Reads a photo's snapshots from its sidecar (spec §6.6).
    public func snapshots(for photo: PhotoAsset) async throws -> [EditSnapshot] {
        try recoverPendingRegistryTransaction()
        guard let folder = libraries[photo.libraryID] else {
            throw LibraryError.notFound(photo.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        if let indexedEditStore, photo.libraryID != .appStorage {
            let sidecar = try await indexedEditStore.prepareIndexedEdits(for: photo, libraryRoot: folder.rootURL)
            projectDocumentEditState(sidecar.adjustments, for: photo.id, at: sidecar.modifiedAt)
            return sidecar.snapshots
        }
        try verifyIndexedRAW(photo, in: folder)
        let repository = FileSidecarRepository(libraryRootURL: folder.rootURL)
        do {
            return try repository.loadSidecar(for: photo.id, matching: photo.fingerprint)?.snapshots ?? []
        } catch let error as SidecarError {
            throw LibraryError.sidecar(error)
        }
    }

    /// Persists snapshots to the sidecar while preserving existing adjustments and curation.
    public func saveSnapshots(_ snapshots: [EditSnapshot], for photo: PhotoAsset) async throws {
        try recoverPendingRegistryTransaction()
        guard let folder = libraries[photo.libraryID] else {
            throw LibraryError.notFound(photo.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        if let indexedEditStore, photo.libraryID != .appStorage {
            let sidecar = try await indexedEditStore.saveIndexedSnapshots(
                snapshots, for: photo, libraryRoot: folder.rootURL
            )
            projectDocumentEditState(sidecar.adjustments, for: photo.id, at: sidecar.modifiedAt)
            return
        }
        try verifyIndexedRAW(photo, in: folder)
        let repository = FileSidecarRepository(libraryRootURL: folder.rootURL)

        do {
            let existing = try repository.loadSidecar(for: photo.id, matching: photo.fingerprint)
            try sidecarLocks.refuseDeleted(photo.id, existing: existing)
            let now = Date()
            let sidecar = PhotoSidecar(
                photoID: photo.id,
                sourceRelativePath: photo.relativePath,
                sourceFingerprint: photo.fingerprint,
                decoder: DecoderDescriptor(decoder.identifier),
                adjustments: existing?.adjustments ?? .neutral,
                curation: existing?.curation ?? indexedCuration(of: photo),
                snapshots: snapshots,
                createdAt: existing?.createdAt ?? now,
                modifiedAt: existing?.modifiedAt ?? now,
                variantOf: photo.variantOf ?? existing?.variantOf
            )
            try repository.write(sidecar: sidecar)
        } catch let error as SidecarError {
            throw LibraryError.sidecar(error)
        }
    }

    public func setRating(_ rating: Int, for photo: PhotoAsset) async throws {
        guard (0...5).contains(rating) else { throw LibraryQueryError.invalidRating(rating) }
        try await updateCuration(for: photo) { $0.rating = rating }
    }

    public func setFlag(_ flag: PhotoFlag, for photo: PhotoAsset) async throws {
        try await updateCuration(for: photo) { $0.flag = flag }
    }

    public func setKeywords(_ inputs: [String], for photo: PhotoAsset) async throws {
        let keywords = try Self.validatedKeywords(inputs)
        try await updateCuration(for: photo) {
            $0 = PhotoCuration(rating: $0.rating, flag: $0.flag, keywords: keywords)
        }
    }

    /// Keeps the photo's own keywords and returns the whole new set.
    @discardableResult
    public func addKeywords(_ inputs: [String], for photo: PhotoAsset) async throws -> [PhotoKeyword] {
        let added = try Self.validatedKeywords(inputs)
        var result: [PhotoKeyword] = []
        try await updateCuration(for: photo) {
            $0 = PhotoCuration(rating: $0.rating, flag: $0.flag, keywords: $0.keywords + added)
            result = $0.keywords
        }
        return result
    }

    private static func validatedKeywords(_ inputs: [String]) throws -> [PhotoKeyword] {
        try inputs.map {
            guard let keyword = PhotoKeyword.make(from: $0) else { throw LibraryQueryError.invalidKeyword }
            return keyword
        }
    }

    // MARK: - Virtual copies

    /// Creates a new, independently-editable "virtual copy" of `photo`
    /// (Phase 3 Task 3.5): a fresh `PhotoID` sharing `photo`'s own
    /// `relativePath`/`fingerprint`/`metadata` -- the same underlying RAW
    /// file, never duplicated on disk -- starting from a copy of `photo`'s
    /// own current adjustments (ordinary "duplicate" semantics: identical
    /// now, independent from this point on). Works whether `photo` is
    /// itself an original or another virtual copy; either way the new
    /// copy's `variantOf` points at `photo.id` directly, never chased back
    /// to some "root" original -- Task 3.5's scope has no concept of nested
    /// copy trees, only a flat original/copy relationship.
    @discardableResult
    public func createVirtualCopy(
        of photo: PhotoAsset,
        named name: String? = nil
    ) async throws -> PhotoAsset {
        try recoverPendingRegistryTransaction()
        guard let folder = libraries[photo.libraryID] else {
            throw LibraryError.notFound(photo.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        let repository = FileSidecarRepository(libraryRootURL: folder.rootURL)

        let copyID = PhotoID()
        let now = Date()
        var copy = PhotoAsset(
            id: copyID,
            libraryID: photo.libraryID,
            relativePath: photo.relativePath,
            fingerprint: photo.fingerprint,
            metadata: photo.metadata,
            status: photo.status,
            lastSeenAt: now,
            variantOf: photo.id,
            variantName: name
        )

        let sourceAdjustments = try await adjustments(for: photo)
        try recoverPendingRegistryTransaction()
        guard libraries[photo.libraryID]?.rootURL == folder.rootURL else {
            throw LibraryError.notFound(photo.libraryID)
        }
        do {
            let sidecar = PhotoSidecar(
                photoID: copyID,
                sourceRelativePath: photo.relativePath,
                sourceFingerprint: photo.fingerprint,
                decoder: DecoderDescriptor(decoder.identifier),
                adjustments: sourceAdjustments,
                createdAt: now,
                modifiedAt: now,
                variantOf: photo.id
            )
            try repository.write(sidecar: sidecar)
            copy.hasEdits = !sourceAdjustments.isNeutral
            copy.lastEditAt = copy.hasEdits ? now : nil
        } catch let error as SidecarError {
            throw LibraryError.sidecar(error)
        }

        // Best-effort, matching every scan's own tolerance for a manifest
        // write failing on a read-only drive (spec §10): the sidecar above
        // is what makes the copy real. A running scan writes the record again
        // at its end. Without a scan nothing repeats a failed write: the copy
        // then stays usable here, but an index rebuild will not find it.
        let record = PhotoRecord(
            photoID: copyID,
            relativePath: photo.relativePath,
            fingerprint: photo.fingerprint,
            lastSeenAt: now,
            variantOf: photo.id,
            variantName: name,
            rawRenderingCompatibility: sourceAdjustments.rawRenderingCompatibility
        )
        copyChangesDuringScan[photo.libraryID]?.add(record)
        if var manifest = try? repository.loadManifest() {
            manifest.upsert(record)
            try? repository.write(manifest: manifest)
        }

        try index.upsert(photo: copy)
        return copy
    }

    /// Deletes `copy` -- its own sidecar and index row only. Never touches
    /// the shared RAW file, or the manifest record, sidecar or index row of
    /// the original or any other virtual copy (Phase 3 Task 3.5). Refuses
    /// anything that isn't itself a virtual copy: this is not a "delete the
    /// original photo" operation.
    public func deleteVirtualCopy(_ copy: PhotoAsset) throws {
        guard copy.variantOf != nil else {
            throw LibraryError.notAVirtualCopy(copy.id)
        }
        try recoverPendingRegistryTransaction()
        guard let folder = libraries[copy.libraryID] else {
            throw LibraryError.notFound(copy.libraryID)
        }
        guard folder.isOnline else {
            throw LibraryError.offline(path: folder.lastKnownPath)
        }
        let repository = FileSidecarRepository(libraryRootURL: folder.rootURL)

        // The sidecar is this copy's only authoritative record (spec §8.1)
        // -- removing it is what makes the deletion real, so it's the one
        // step allowed to throw and leave everything else untouched.
        do {
            try sidecarLocks.recordDeletion(of: copy.id) { try repository.removeSidecar(for: copy.id) }
        } catch let error as SidecarError {
            throw LibraryError.sidecar(error)
        }

        // Copies made from this one move to the original. If a failed write
        // keeps the old parent, the next scan repairs it.
        let original = original(of: copy)
        copyChangesDuringScan[copy.libraryID]?.delete(copy.id, original: original)
        Self.labelSidecar(for: copy, in: folder).removeVirtualCopyPacket()

        // Best-effort, same reasoning as createVirtualCopy's own manifest
        // write: the sidecar is already gone, so the deletion already
        // succeeded from the user's point of view; a stale manifest entry
        // self-heals on the next successful write.
        if var manifest = try? repository.loadManifest() {
            manifest.remove(photoID: copy.id)
            if let original {
                for var child in manifest.photos where child.variantOf == copy.id {
                    child.variantOf = original
                    manifest.upsert(child)
                }
            }
            try? repository.write(manifest: manifest)
        }
        if activeScanCount == 0 { dropStoredCopyChanges(of: copy.libraryID, in: repository) }

        try index.removePhotos(ids: [copy.id])
        if let original {
            try? index.moveVirtualCopies(of: copy.id, to: original, in: copy.libraryID)
        }
    }

    /// The photo at the top of the copies `copy` was made from.
    private func original(of copy: PhotoAsset) -> PhotoID? {
        var visited: Set<PhotoID> = [copy.id]
        // `copy` can be older than the deletion of the copy it was made from.
        var parent = (try? index.photo(id: copy.id))?.variantOf ?? copy.variantOf
        while let id = parent, visited.insert(id).inserted {
            guard let photo = try? index.photo(id: id) else { return nil }
            guard let next = photo.variantOf else { return id }
            parent = next
        }
        return nil
    }
}
