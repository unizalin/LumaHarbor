import AdjustmentUI
import Combine
import EditorCore
import Foundation
import Localization
import PhotoLibraryCore
import PresetCore
import RawProcessingCore

/// Main-actor bridge between the iPad selection model and the shared batch
/// adjustment engine. The engine remains an actor and owns all per-target
/// load/merge/save sequencing; this type only freezes the current selection,
/// forwards editor gesture hooks, and updates the visible edit badges.
@MainActor
final class PadBatchAdjustmentCoordinator: ObservableObject {
    @Published private(set) var lastTransaction: BatchAdjustmentTransaction?
    @Published private(set) var isSyncing = false
    /// The open photo while the grid's list does not contain it.
    @Published private var unlistedPhoto: PhotoAsset?
    /// The latest lookup of `unlistedPhoto`.
    private var unlistedPhotoLookup = 0

    private let library: PadLibraryModel
    private let libraryService: PhotoLibraryService
    private let documentStore: PhotoDocumentStore
    private let service: BatchAdjustmentSyncService
    private weak var editor: PadEditorModel?
    private var isUndoing = false

    private struct TargetUnavailable: Error {}

    init(library: PadLibraryModel, libraryService: PhotoLibraryService, documentStore: PhotoDocumentStore) {
        self.library = library
        self.libraryService = libraryService
        self.documentStore = documentStore
        let cameraWhiteBalance = CameraWhiteBalanceReader()
        self.service = BatchAdjustmentSyncService(
            loadAdjustments: { id in
                let asset = try await Self.indexedPhoto(id, libraryService: libraryService)
                return try await Self.load(asset, libraryService: libraryService, documentStore: documentStore)
            },
            saveAdjustments: { adjustments, id in
                let asset = try await Self.indexedPhoto(id, libraryService: libraryService)
                if asset.libraryID == .appStorage {
                    try await documentStore.saveAdjustments(adjustments, documentID: asset.id.rawValue)
                    // For photos that the grid's list does not contain, too.
                    await libraryService.projectDocumentEditState(adjustments, for: id)
                } else {
                    try await libraryService.saveAdjustments(adjustments, for: asset)
                }
            },
            cameraKelvin: { id in
                guard let asset = try? await Self.indexedPhoto(id, libraryService: libraryService) else { return nil }
                let url = asset.libraryID == .appStorage
                    ? try? await documentStore.loadDocument(id: asset.id.rawValue).workingURL
                    : await libraryService.sourceURL(for: asset)
                guard let url else { return nil }
                return await cameraWhiteBalance.baseline(at: url)?.temperatureKelvin
            }
        )
    }

    func attach(editor: PadEditorModel) {
        self.editor = editor
    }

    var sourcePhotoID: PhotoID? {
        guard let document = editor?.document else { return nil }
        return document.indexedPhotoID ?? (document.storageMode == .appCopy ? PhotoID(document.id) : nil)
    }

    private var gesture: BatchAdjustmentSyncService.Gesture?
    /// The open photo and selection the latest batch gesture started with.
    private var gestureOrigin: (source: PhotoID, selection: Set<PhotoID>)?
    private var pendingBatchOperation: Task<Void, Never>?

    func beginGesture(baseline: PhotoAdjustments) {
        gesture = nil
        gestureOrigin = nil
        let photoIDs = library.photosEditedTogether(with: sourcePhotoID)
        guard !isSyncing, let sourcePhotoID, !photoIDs.isEmpty else { return }
        gesture = .init(sourcePhotoID: sourcePhotoID, targetPhotoIDs: photoIDs, sourceBaseline: baseline)
        gestureOrigin = (sourcePhotoID, photoIDs)
    }

    /// A drag that goes on after a long pause is a new batch step, but only
    /// for the photos it started with.
    func resumeGesture(baseline: PhotoAdjustments) {
        guard let origin = gestureOrigin, origin.source == sourcePhotoID,
              origin.selection == library.selectedPhotoIDs else {
            gestureOrigin = nil
            return
        }
        beginGesture(baseline: baseline)
    }

    func endGesture(after: PhotoAdjustments, isReset: Bool) {
        guard let gesture else { return }
        self.gesture = nil
        guard let editor, sourcePhotoID == gesture.sourcePhotoID, !gesture.targetPhotoIDs.isEmpty,
              !AdjustmentPatch.modifiedFields(in: after, comparedTo: gesture.sourceBaseline).isEmpty else { return }

        let id = UUID()
        let previous = pendingBatchOperation
        let commit = Task { [weak self] () -> BatchAdjustmentTransaction? in
            await previous?.value
            guard let self else { return nil }
            var transaction = await service.commitGesture(gesture, sourceAfter: after, isReset: isReset)
            transaction.id = id
            lastTransaction = transaction
            await refreshSuccessfulTargets(in: transaction)
            return transaction
        }
        pendingBatchOperation = Task { _ = await commit.value }
        editor.editor.registerBatchUndo(id: id) { [weak self] in
            guard let self else { return }
            let previous = pendingBatchOperation
            pendingBatchOperation = Task { [weak self] in
                await previous?.value
                guard let self, let transaction = await commit.value else { return }
                let summary = await revertBatch(transaction)
                if summary.failed > 0 || summary.skipped > 0 {
                    self.editor?.alert = EditorAlert(
                        title: L10n.t("Undo Batch Sync"), message: Self.undoSummaryMessage(summary)
                    )
                }
            }
        }
    }

    func waitForPendingAutomaticSync() async {
        await pendingBatchOperation?.value
    }

    func syncSettings(
        groups: Set<AdjustmentSyncGroup>,
        sourceID: PhotoID,
        targetIDs: Set<PhotoID>
    ) async -> BatchAdjustmentTransaction? {
        let targets = targetIDs.subtracting([sourceID])
        guard !groups.isEmpty, !targets.isEmpty, !isSyncing else { return nil }
        isSyncing = true
        defer { isSyncing = false }
        let editorValues = sourcePhotoID == sourceID ? editor?.editor.adjustments : nil
        await waitForPendingAutomaticSync()

        let adjustments: PhotoAdjustments
        if let editorValues {
            adjustments = editorValues
        } else {
            do {
                let asset = try await Self.indexedPhoto(sourceID, libraryService: libraryService)
                adjustments = try await Self.load(asset, libraryService: libraryService, documentStore: documentStore)
            } catch {
                library.alert = EditorAlert(
                    title: L10n.t("Sync Settings"), message: L10n.t("Couldn't open this photo")
                )
                return nil
            }
        }
        let clipboard = PadAdjustmentClipboard.copying(from: adjustments, groups: groups)
        let transaction = await service.syncPatch(
            clipboard.patch,
            sourcePhotoID: sourceID,
            targetPhotoIDs: targets,
            brushMasks: clipboard.brushMasks,
            geometry: clipboard.geometry,
            localAdjustments: clipboard.localAdjustments
        )
        if transaction.results.values.contains(.success) { lastTransaction = transaction }
        await refreshSuccessfulTargets(in: transaction)
        return transaction
    }

    /// The library's own record of a photo. `EditorSession.photo` is not one:
    /// for a folder photo it has the ID of the document.
    func libraryPhoto(_ id: PhotoID?) -> PhotoAsset? {
        library.photos.first { $0.id == id } ?? (unlistedPhoto?.id == id ? unlistedPhoto : nil)
    }

    /// Lets `libraryPhoto` answer for a photo that is missing from the grid's
    /// list, because of a filter or because its page is not loaded.
    func loadUnlistedPhoto(_ id: PhotoID?) async {
        guard id == sourcePhotoID else { return }
        unlistedPhotoLookup += 1
        let lookup = unlistedPhotoLookup
        var photo: PhotoAsset?
        if let id, !library.photos.contains(where: { $0.id == id }) {
            photo = try? await Self.indexedPhoto(id, libraryService: libraryService)
        }
        // Another photo can be open by now, or a later save has newer values.
        guard lookup == unlistedPhotoLookup, id == sourcePhotoID, photo != unlistedPhoto else { return }
        unlistedPhoto = photo
    }

    /// Persists curation fields sidecar-first through `PhotoLibraryService`
    /// (spec §6.1 rule 1: the sidecar, not `PhotoIndexStore`, is
    /// authoritative). These methods do not touch RAW files.
    func setRating(_ rating: Int, for photoID: PhotoID) async -> Bool {
        guard let asset = libraryPhoto(photoID) else { return false }
        do {
            try await ratePhoto(rating, for: asset)
            await loadUnlistedPhoto(photoID)
            return true
        } catch {
            return false
        }
    }

    func ratePhoto(_ rating: Int, for photo: PhotoAsset) async throws {
        try await libraryService.setRating(rating, for: photo)
        library.updatePhotoCuration(photoID: photo.id, rating: rating)
    }

    func setColorLabel(_ label: PhotoColorLabel?, for photo: PhotoAsset) async throws {
        try await libraryService.setColorLabel(label, for: photo)
        library.updatePhotoColorLabel(photoID: photo.id, label: label)
    }

    func colorLabel(for document: PhotoDocument) async throws -> PhotoColorLabel? {
        try await libraryService.colorLabel(forDocumentID: document.id)
    }

    func setColorLabel(
        _ label: PhotoColorLabel?, for document: PhotoDocument
    ) async throws -> PhotoDocumentColorLabelDestination {
        let destination = try await libraryService.setColorLabel(label, forDocumentID: document.id)
        if let id = document.indexedPhotoID ?? (document.storageMode == .appCopy ? PhotoID(document.id) : nil) {
            library.updatePhotoColorLabel(photoID: id, label: label)
        }
        return destination
    }

    func setFlag(_ flag: PhotoFlag, for photoID: PhotoID) async -> Bool {
        guard let asset = libraryPhoto(photoID) else { return false }
        do {
            try await libraryService.setFlag(flag, for: asset)
            library.updatePhotoCuration(photoID: photoID, flag: flag)
            await loadUnlistedPhoto(photoID)
            return true
        } catch {
            return false
        }
    }

    func setKeywords(_ inputs: [String], for photoID: PhotoID) async -> Bool {
        guard let asset = libraryPhoto(photoID) else { return false }
        do {
            try await libraryService.setKeywords(inputs, for: asset)
            let keywords = PhotoCuration(
                keywords: inputs.compactMap(PhotoKeyword.make(from:))
            ).keywords
            library.updatePhotoCuration(photoID: photoID, keywords: keywords)
            await loadUnlistedPhoto(photoID)
            return true
        } catch {
            return false
        }
    }

    /// Adds to the photo's own keywords instead of replacing them.
    func addKeywords(_ inputs: [String], for photoID: PhotoID) async -> Bool {
        guard let asset = libraryPhoto(photoID) else { return false }
        guard let keywords = try? await libraryService.addKeywords(inputs, for: asset) else { return false }
        library.updatePhotoCuration(photoID: photoID, keywords: keywords)
        await loadUnlistedPhoto(photoID)
        return true
    }

    /// Reverts the most recent batch transaction. A partial failure keeps the
    /// transaction available so the next attempt can retry only safe targets.
    func undoLastTransaction() async -> BatchAdjustmentSyncService.BatchUndoSummary? {
        guard !isUndoing, !isSyncing, let transaction = lastTransaction else { return nil }
        isUndoing = true
        defer { isUndoing = false }
        let openTarget = sourcePhotoID.flatMap { id in
            transaction.results[id] == .success ? id : nil
        }
        let session = editor?.editor
        if openTarget != nil, await session?.flushPendingEdits() == false { return nil }
        let previous = session?.adjustments
        let editorID = session?.photo?.id
        session?.undoBatchSource(id: transaction.id)
        let summary = await revertBatch(transaction)
        if let openTarget, let previous, let editorID,
           let asset = try? await Self.indexedPhoto(openTarget, libraryService: libraryService),
           let saved = try? await Self.load(asset, libraryService: libraryService, documentStore: documentStore) {
            session?.receiveBatchRevert(saved, for: editorID, replacing: previous)
        }
        return summary
    }

    private func revertBatch(_ transaction: BatchAdjustmentTransaction) async -> BatchAdjustmentSyncService.BatchUndoSummary {
        let summary = await service.undo(transaction)
        if summary.failed == 0, lastTransaction?.id == transaction.id {
            lastTransaction = nil
        }
        await refreshSuccessfulTargets(in: transaction)
        return summary
    }

    nonisolated static func summaryMessage(_ transaction: BatchAdjustmentTransaction) -> String {
        let succeeded = transaction.results.values.filter { $0 == .success }.count
        let failed = transaction.results.count - succeeded
        var parts: [String] = []
        if succeeded > 0 { parts.append("\(succeeded) \(L10n.t("synced"))") }
        if failed > 0 { parts.append("\(failed) \(L10n.t("failed to sync"))") }
        return parts.isEmpty ? L10n.t("Nothing to sync.") : parts.joined(separator: ", ")
    }

    nonisolated static func undoSummaryMessage(_ summary: BatchAdjustmentSyncService.BatchUndoSummary) -> String {
        var parts: [String] = []
        if summary.affected > 0 { parts.append("\(summary.affected) \(L10n.t("reverted"))") }
        if summary.failed > 0 { parts.append("\(summary.failed) \(L10n.t("failed to revert"))") }
        if summary.skipped > 0 { parts.append("\(summary.skipped) \(L10n.t("skipped"))") }
        return parts.isEmpty ? L10n.t("Nothing to undo.") : parts.joined(separator: ", ")
    }

    private func refreshSuccessfulTargets(in transaction: BatchAdjustmentTransaction) async {
        for targetID in transaction.targetPhotoIDs where transaction.results[targetID] == .success {
            guard let asset = library.photos.first(where: { $0.id == targetID }),
                  let adjustments = try? await Self.load(asset, libraryService: libraryService, documentStore: documentStore)
            else { continue }
            library.markPhotoHasEdits(targetID, hasEdits: !adjustments.isNeutral)
        }
    }

    private nonisolated static func indexedPhoto(
        _ id: PhotoID, libraryService: PhotoLibraryService
    ) async throws -> PhotoAsset {
        let index = await libraryService.indexStore
        guard let asset = try index.photo(id: id) else { throw TargetUnavailable() }
        return asset
    }

    /// A damaged file stays for the opening, which tells the user. A batch says
    /// only how many photos failed.
    private nonisolated static func load(
        _ asset: PhotoAsset,
        libraryService: PhotoLibraryService,
        documentStore: PhotoDocumentStore
    ) async throws -> PhotoAdjustments {
        if asset.libraryID == .appStorage {
            return try await documentStore.readAppCopyAdjustments(documentID: asset.id.rawValue)
        }
        return try await libraryService.adjustments(for: asset)
    }
}
