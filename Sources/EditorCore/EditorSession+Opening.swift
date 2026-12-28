import Foundation
import PhotoLibraryCore
import RawProcessingCore

extension EditorSession {
    // MARK: - Opening

    public func open(
        photo: PhotoAsset,
        sourceURL: URL,
        adjustments: PhotoAdjustments,
        isReadOnly: Bool,
        snapshots: [EditSnapshot] = []
    ) {
        cancelPendingWork()
        // The first picture of the prepared photo takes over a running decode.
        if sourceURL != preparedURL { cancelPreparation() }
        saveSession &+= 1

        self.photo = photo
        self.sourceURL = sourceURL
        self.history = EditHistory(initial: adjustments)
        // Edit IDs start again with each history.
        canvasDragEditID = nil
        batchUndoActions.removeAll()
        self.lastSavedAdjustments = adjustments
        self.isReadOnlyLibrary = isReadOnly
        self.snapshots = snapshots
        self.previewOptions = .standard
        self.comparisonSnapshot = nil
        renderState.previewImage = nil
        renderState.latestRawRenderRecipe = nil
        renderState.decodeFailed = false
        renderState.histogram = nil
        renderState.vectorscope = nil
        self.originalImage = nil
        self.originalNeedsDecode = false
        self.isShowingOriginal = false
        self.compareMode = .single
        self.wipePosition = 0.5
        self.historyState.saveState = .unchanged
        self.lastDisplayedGeneration = 0
        self.advanceAdjustmentRevision()
        self.whiteBalanceBaseline = nil
        self.whiteBalanceCapability = .loading
        self.whiteBalanceDiagnostic = .none
        self.eyedropperIssue = nil
        self.editRevision &+= 1
        self.activeEyedropperContext = nil
        self.requiresFreshEyedropperGesture = false
        self.displayedFrameContext = nil
        self.committedWhiteBalanceDiagnostic = .none
        self.eyedropperCandidateRevision = nil
        self.eyedropperCandidatePhotoID = nil
        self.previewedPresetAdjustments = nil
        self.previewedEyedropperAdjustments = nil
        self.continuousEdit = nil
        self.isAdjustmentGestureOpen = false
        self.timedOutGestureFields = nil
        self.latestUnorderedSnapshotWrite = nil
        self.presetPreviewDiagnostics = []
        self.previewRenderFailureMessage = nil
        self.previewIntentVersion += 1
        resetBrushMaskPreviewState()
        self.toolMode = .adjust
        self.selectedLocalAdjustmentID = nil
        self.selectedBrushMaskID = nil
        self.selectedAdjustmentIdentity = nil
        self.brushMaskGestureSettings = BrushMaskGestureSettings()
        self.activeBrushMaskGesture = nil
        refreshUndoState()
        self.focusLocation = nil

        recordCloudAngles()
        requestInteractivePreview()
        loadFocusLocation(photoID: photo.id, url: sourceURL)
    }

    /// Reads the focus location off the main actor. A result for a photo
    /// that is no longer open is dropped. Cancelling skips a read that has
    /// not started yet.
    private func loadFocusLocation(photoID: PhotoID, url: URL) {
        focusLocationTask?.cancel()
        let cache = focusLocationCache
        focusLocationTask = Task { [weak self] in
            defer { self?.focusLocationLoadsSettled &+= 1 }
            // Cancellation happens only on the main actor, so after this check
            // nothing can cancel the outer task before the handler below is
            // installed.
            guard self != nil, !Task.isCancelled else { return }
            let read = Task.detached(priority: .utility) { () -> SonyFocusLocation? in
                guard !Task.isCancelled else { return nil }
                return cache.focusLocation(for: url)
            }
            let location = await withTaskCancellationHandler {
                await read.value
            } onCancel: {
                read.cancel()
            }
            guard let self, !Task.isCancelled,
                  self.photo?.id == photoID, self.sourceURL == url
            else { return }
            self.focusLocation = location
        }
    }

    /// Tears the editor down.
    ///
    /// Callers must have called `flushPendingEdits()` first and seen it succeed
    /// — this drops `history`, so anything unsaved at this point is gone.
    public func close() {
        cancelPendingWork()
        cancelPreparation()
        saveSession &+= 1
        photo = nil
        sourceURL = nil
        focusLocation = nil
        renderState.previewImage = nil
        renderState.latestRawRenderRecipe = nil
        renderState.decodeFailed = false
        renderState.histogram = nil
        renderState.vectorscope = nil
        originalImage = nil
        originalNeedsDecode = false
        compareMode = .single
        wipePosition = 0.5
        snapshots = []
        previewOptions = .standard
        comparisonSnapshot = nil
        history = EditHistory(initial: .neutral)
        batchUndoActions.removeAll()
        historyState.saveState = .unchanged
        advanceAdjustmentRevision()
        whiteBalanceBaseline = nil
        whiteBalanceCapability = .unavailable
        whiteBalanceDiagnostic = .none
        eyedropperIssue = nil
        previewedPresetAdjustments = nil
        previewedEyedropperAdjustments = nil
        continuousEdit = nil
        isAdjustmentGestureOpen = false
        timedOutGestureFields = nil
        latestUnorderedSnapshotWrite = nil
        editRevision &+= 1
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        displayedFrameContext = nil
        committedWhiteBalanceDiagnostic = .none
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        presetPreviewDiagnostics = []
        previewRenderFailureMessage = nil
        previewIntentVersion += 1
        resetBrushMaskPreviewState()
        toolMode = .adjust
        selectedLocalAdjustmentID = nil
        selectedBrushMaskID = nil
        selectedAdjustmentIdentity = nil
        brushMaskGestureSettings = BrushMaskGestureSettings()
        activeBrushMaskGesture = nil
        refreshUndoState()
        if let scheduler = services?.previewScheduler {
            Task { await scheduler.cancelAll() }
        }
    }
}
