import AdjustmentUI
import Combine
import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore

/// Main-actor bridge between the iPad selection model and the shared batch
/// adjustment engine. The engine remains an actor and owns all per-target
/// load/merge/save sequencing; this type only freezes the current selection,
/// forwards editor gesture hooks, and updates the visible edit badges.
@MainActor
final class PadBatchAdjustmentCoordinator: ObservableObject {
    @Published private(set) var lastTransaction: BatchAdjustmentTransaction?
    @Published private(set) var isSyncing = false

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
        self.service = BatchAdjustmentSyncService(
            loadAdjustments: { id in
                guard let asset = await MainActor.run(body: {
                    library.photos.first(where: { $0.id == id })
                }) else {
                    throw TargetUnavailable()
                }
                return try await Self.load(asset, libraryService: libraryService, documentStore: documentStore)
            },
            saveAdjustments: { adjustments, id in
                guard let asset = await MainActor.run(body: {
                    library.photos.first(where: { $0.id == id })
                }) else {
                    throw TargetUnavailable()
                }
                if asset.libraryID == .appStorage {
                    try await documentStore.saveAdjustments(adjustments, documentID: asset.id.rawValue)
                } else {
                    try await libraryService.saveAdjustments(adjustments, for: asset)
                }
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

    /// Called by `EditorSession` when a slider drag begins. The target list
    /// is read once here, before any await, so changing the grid selection
    /// during a drag cannot retarget that drag.
    func beginGesture(baseline: PhotoAdjustments) async {
        guard let sourcePhotoID = sourcePhotoID else { return }
        let targets = library.selectedPhotoIDs
        guard targets.count > 1 else { return }
        await service.beginGesture(
            sourcePhotoID: sourcePhotoID,
            targetPhotoIDs: targets,
            sourceBaseline: baseline
        )
    }

    /// Commits the frozen gesture and updates only the visible target badges.
    func endGesture(after: PhotoAdjustments) async {
        guard let transaction = await service.commitGesture(sourceAfter: after) else { return }
        guard !transaction.modifiedFieldIDs.isEmpty || transaction.brushMasksChanged else { return }
        lastTransaction = transaction
        await refreshSuccessfulTargets(in: transaction)
    }

    /// Applies the clipboard's fields and opted-in spatial groups to every
    /// other selected photo through the shared batch service.
    func sync(_ clipboard: PadAdjustmentClipboard?, sourcePhotoID: PhotoID?) async -> BatchAdjustmentTransaction? {
        guard let clipboard, let sourcePhotoID = self.sourcePhotoID ?? sourcePhotoID else { return nil }
        let targets = library.selectedPhotoIDs
        guard targets.count > 1 else { return nil }
        isSyncing = true
        defer { isSyncing = false }
        let transaction = await service.syncPatch(
            clipboard.patch,
            sourcePhotoID: sourcePhotoID,
            targetPhotoIDs: targets,
            brushMasks: clipboard.brushMasks,
            geometry: clipboard.geometry,
            localAdjustments: clipboard.localAdjustments
        )
        lastTransaction = transaction
        await refreshSuccessfulTargets(in: transaction)
        return transaction
    }

    /// Persists curation fields sidecar-first through `PhotoLibraryService`
    /// (spec §6.1 rule 1: the sidecar, not `PhotoIndexStore`, is
    /// authoritative). These methods do not touch RAW files.
    func setRating(_ rating: Int, for photoID: PhotoID) async -> Bool {
        guard let asset = await MainActor.run(body: { library.photos.first(where: { $0.id == photoID }) }) else {
            return false
        }
        do {
            try await libraryService.setRating(rating, for: asset)
            library.updatePhotoCuration(photoID: photoID, rating: rating)
            return true
        } catch {
            return false
        }
    }

    func setFlag(_ flag: PhotoFlag, for photoID: PhotoID) async -> Bool {
        guard let asset = await MainActor.run(body: { library.photos.first(where: { $0.id == photoID }) }) else {
            return false
        }
        do {
            try await libraryService.setFlag(flag, for: asset)
            library.updatePhotoCuration(photoID: photoID, flag: flag)
            return true
        } catch {
            return false
        }
    }

    func setKeywords(_ inputs: [String], for photoID: PhotoID) async -> Bool {
        guard let asset = await MainActor.run(body: { library.photos.first(where: { $0.id == photoID }) }) else {
            return false
        }
        do {
            try await libraryService.setKeywords(inputs, for: asset)
            let keywords = PhotoCuration(
                keywords: inputs.compactMap(PhotoKeyword.make(from:))
            ).keywords
            library.updatePhotoCuration(photoID: photoID, keywords: keywords)
            return true
        } catch {
            return false
        }
    }

    /// Reverts the most recent batch transaction. A partial failure keeps the
    /// transaction available so the next attempt can retry only safe targets.
    func undoLastTransaction() async -> BatchAdjustmentSyncService.BatchUndoSummary? {
        guard !isUndoing, let transaction = lastTransaction else { return nil }
        isUndoing = true
        defer { isUndoing = false }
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
            await libraryService.projectDocumentEditState(adjustments, for: targetID)
            library.markPhotoHasEdits(targetID, hasEdits: !adjustments.isNeutral)
        }
    }

    private nonisolated static func load(
        _ asset: PhotoAsset,
        libraryService: PhotoLibraryService,
        documentStore: PhotoDocumentStore
    ) async throws -> PhotoAdjustments {
        if asset.libraryID == .appStorage {
            return try await documentStore.loadAdjustments(documentID: asset.id.rawValue)
        }
        return try await libraryService.adjustments(for: asset)
    }
}
