import Foundation
import PhotoLibraryCore
import RawProcessingCore

extension EditorSession {
    // MARK: - Editing

    public func setAdjustment(_ kind: AdjustmentKind, to value: Double) {
        guard photo != nil, value.isFinite else { return }
        advanceAdjustmentRevision()
        editRevision &+= 1
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        var requested = value
        var diagnostic: WhiteBalancePresentation.ResolutionDiagnostic?
        if kind == .temperature {
            guard let resolution = resolveNewTemperature(value),
                  let resolved = resolution.effectiveStoredOffset else { return }
            requested = resolved
            diagnostic = resolution.diagnostic
        }
        guard history.setAdjustment(kind, to: requested) else { return }
        didChangeAdjustments()
        if let diagnostic {
            committedWhiteBalanceDiagnostic = diagnostic
            refreshWhiteBalanceDiagnostic()
        }
    }

    /// Independent review of Task 3.3: a batch's other selected photos must
    /// hear about a reset the same way they hear about a drag on that same
    /// field -- otherwise resetting one of the ten basic sliders (via the
    /// context menu, a double-click, or "Reset All") silently leaves the
    /// rest of the batch stuck at whatever value the last real drag synced,
    /// with no way for the user to tell the two have diverged. Brackets its
    /// own change with the same begin/end hooks a drag fires, using the
    /// value from just before the reset as the baseline.
    public func resetAdjustment(_ kind: AdjustmentKind) {
        guard photo != nil else { return }
        advanceAdjustmentRevision()
        editRevision &+= 1
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        let baseline = history.current
        guard history.resetAdjustment(kind) else { return }
        timedOutGestureFields = nil
        services?.onBeginAdjustmentGesture?(baseline)
        didChangeAdjustments()
        services?.onEndAdjustmentGesture?(history.current, true)
    }

    public func resetAll() {
        guard photo != nil else { return }
        advanceAdjustmentRevision()
        editRevision &+= 1
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        let baseline = history.current
        guard history.resetToNeutral() else { return }
        timedOutGestureFields = nil
        services?.onBeginAdjustmentGesture?(baseline)
        didChangeAdjustments()
        services?.onEndAdjustmentGesture?(history.current, true)
    }

    /// General entry point for editing fields `setAdjustment(_:to:)` can't
    /// reach -- `hsl`, `advancedToneCurve`, `sharpening`, `noiseReduction`,
    /// `vignette` and `grain` have no `AdjustmentKind` case of their own, so
    /// the Color/Curve/Detail/Effects inspector panels (Phase 1 Task 3) go
    /// through this instead. Goes through exactly the same undo/autosave
    /// path as `setAdjustment(_:to:)`: `history.record` is a no-op when the
    /// transform doesn't actually change anything, and `clamped()` keeps a
    /// caller-supplied out-of-range value from reaching the render pipeline.
    public func updateAdjustments(_ transform: (inout PhotoAdjustments) -> Void) {
        updateAdjustments(replacingCurrentStep: false, transform)
    }

    /// One tick of a canvas drag. It edits, previews and saves like
    /// `updateAdjustments(_:)`, but the ticks of one drag share one undo step.
    /// Any other edit or an undo in between starts a new step.
    public func updateCanvasDrag(isFirstTick: Bool, _ transform: (inout PhotoAdjustments) -> Void) {
        if isFirstTick { canvasDragEditID = nil }
        let previousID = history.currentEditID
        let continuesStep = canvasDragEditID == previousID
        updateAdjustments(replacingCurrentStep: continuesStep, transform)
        guard history.currentEditID != previousID else { return }
        // A drag back to its start removes its step; the next tick adds a new one.
        canvasDragEditID = continuesStep ? nil : history.currentEditID
    }

    private func updateAdjustments(
        replacingCurrentStep: Bool, _ transform: (inout PhotoAdjustments) -> Void
    ) {
        guard photo != nil else { return }
        advanceAdjustmentRevision()
        editRevision &+= 1
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        var updated = history.current
        transform(&updated)
        var resolution: WhiteBalancePresentation.Resolution?
        if updated.temperature != history.current.temperature {
            resolution = resolveNewTemperature(updated.temperature)
            updated.temperature = resolution?.effectiveStoredOffset ?? history.current.temperature
        }
        if !updated.tint.isFinite { updated.tint = history.current.tint }
        let clouds = convertAutomaticClouds(in: updated.clamped(), isReplacing: replacingCurrentStep)
        updated = clouds.0
        guard replacingCurrentStep ? history.replaceCurrent(with: updated) : history.record(updated) else { return }
        didChangeAdjustments()
        if let switchedOff = clouds.waiting { measureClouds(switchedOff: switchedOff) }
        if let resolution {
            committedWhiteBalanceDiagnostic = resolution.diagnostic
            refreshWhiteBalanceDiagnostic()
        }
    }

    /// Registers the target-undo work on the exact edit that started it.
    /// A later source edit gets its own history entry.
    public func registerBatchUndo(id: UUID, action: @escaping () -> Void) {
        guard history.canUndo else { return }
        batchUndoActions = batchUndoActions.filter { history.containsEdit($0.key) }
        batchUndoActions[history.currentEditID] = (id, action)
    }

    /// The explicit batch undo command may also consume the source's editor
    /// step when it is still current. It executes the target undo itself.
    public func undoBatchSource(id: UUID) {
        guard batchUndoActions[history.currentEditID]?.id == id else { return }
        performUndo(revertBatchTargets: false)
    }

    /// Reflects a successful batch revert if this session still shows the
    /// saved target state that was compared by the batch service.
    public func receiveBatchRevert(
        _ adjustments: PhotoAdjustments, for photoID: PhotoID, replacing previous: PhotoAdjustments
    ) {
        guard photo?.id == photoID, history.current == previous, lastSavedAdjustments == previous,
              history.record(adjustments) else { return }
        lastSavedAdjustments = adjustments
        didChangeAdjustments()
    }

    public func undo() {
        performUndo(revertBatchTargets: true)
    }

    private func performUndo(revertBatchTargets: Bool) {
        activeBrushMaskGesture = nil
        advanceAdjustmentRevision()
        editRevision &+= 1
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        let editID = history.currentEditID
        let previous = history.current
        guard history.undo() != nil else { return }
        let batch = batchUndoActions.removeValue(forKey: editID)
        didChangeAdjustments()
        leaveMaskToolIfItsMaskIsGone(since: previous)
        if revertBatchTargets { batch?.action() }
    }

    /// Marks the start of a continuous slider drag (Phase 3 Task 3.3).
    /// SwiftUI reports every tick of a drag as its own value change --
    /// there is no built-in signal distinguishing "the user just started
    /// dragging" from "one more tick of an already-running drag" -- so a
    /// caller (an `AdjustmentSliderRow`'s `Slider(..., onEditingChanged:)`)
    /// calls this exactly once, right before the drag's first change.
    /// Fires `EditorDependencies.onBeginAdjustmentGesture` with the
    /// adjustments as they stood at that instant, so a batch sync service
    /// can snapshot every other selected photo's own target list and
    /// baseline relative to this moment -- never a moment it has to guess
    /// at by watching `history` for changes. A no-op without an open photo
    /// or without a hook attached (every environment that doesn't support
    /// batch sync).
    public func beginAdjustmentGesture() {
        guard photo != nil else { return }
        isAdjustmentGestureOpen = true
        timedOutGestureFields = nil
        services?.onBeginAdjustmentGesture?(history.current)
    }

    /// Marks the end of a drag started by `beginAdjustmentGesture()`. Fires
    /// `EditorDependencies.onEndAdjustmentGesture` with the adjustments as
    /// they stand now -- the batch sync service (if any) is responsible for
    /// diffing this against the baseline it was given at
    /// `beginAdjustmentGesture` and syncing only the fields that actually
    /// changed (Task 3.3: "only modified field IDs are synchronized").
    public func endAdjustmentGesture() {
        endAdjustmentGesture(isReset: false)
    }

    private func endAdjustmentGesture(isReset: Bool) {
        guard photo != nil else { return }
        isAdjustmentGestureOpen = false
        timedOutGestureFields = nil
        services?.onEndAdjustmentGesture?(history.current, isReset)
    }

    /// The slider row commits the preview before reporting the end.
    public func adjustmentSliderEditingChanged(_ isEditing: Bool) {
        if isEditing { beginAdjustmentGesture() }
        else { endAdjustmentGesture() }
    }

    /// `isReset` is for an edit that puts values back to their defaults.
    public func updateAdjustmentsWithAutoSync(
        isReset: Bool = false, _ transform: (inout PhotoAdjustments) -> Void
    ) {
        beginAdjustmentGesture()
        updateAdjustments(transform)
        endAdjustmentGesture(isReset: isReset)
    }

    /// Switches the on-canvas interaction mode and clears the transient
    /// brush coverage when leaving the brush tool.
    public func setToolMode(_ mode: EditorToolMode) {
        if toolMode == .whiteBalance, mode != .whiteBalance,
           activeEyedropperContext != nil || eyedropperIssue != nil {
            cancelEyedropperPreview()
        }
        if mode != .brushMask, activeBrushMaskGesture != nil {
            cancelBrushMaskGesture()
        }
        if mode != .brushMask {
            resetBrushMaskPreviewState()
        }
        let previouslyDisplayed = displayedAdjustments
        if mode != toolMode {
            endFirstEdit()
            geometryBeforeCrop = mode == .crop ? adjustments.geometry : nil
        }
        toolMode = mode
        // The crop tool shows the frame without its crop.
        guard photo != nil, displayedAdjustments != previouslyDisplayed else { return }
        previewIntentVersion &+= 1
        refreshPreview(settleImmediately: false)
    }

    /// Leaves the crop tool with the crop that the photo had before. Going back
    /// is one step in the history, so Undo brings the new crop back.
    public func cancelCrop() {
        guard toolMode == .crop else { return }
        if let before = geometryBeforeCrop {
            updateAdjustments {
                $0.geometry.crop = before.crop
                $0.geometry.cropAspectRatio = before.cropAspectRatio
            }
        }
        setToolMode(.adjust)
    }

    /// Undo and redo can take away the mask the active tool works on. The next
    /// drag on the photo would then add a mask again and clear redo.
    internal func leaveMaskToolIfItsMaskIsGone(since previous: PhotoAdjustments) {
        let masks: (PhotoAdjustments) -> Set<UUID>
        switch toolMode {
        case .brushMask:
            masks = { [selectedBrushMaskID] in
                Set($0.brushMasks.map(\.id).filter { $0 == selectedBrushMaskID })
            }
        case .linearGradient, .radialGradient, .brush, .spotHeal:
            masks = { [selectedLocalAdjustmentID, selectedLocalMaskComponentID] in
                let selected = $0.localAdjustments.first { $0.id == selectedLocalAdjustmentID }
                let component = selected?.components?.first { $0.id == selectedLocalMaskComponentID }
                return Set([selected?.id, component?.id].compactMap { $0 })
            }
        default:
            return
        }
        if !masks(previous).isSubset(of: masks(history.current)) { setToolMode(.adjust) }
    }

    /// Selects one legacy local adjustment.  The explicit discriminator keeps
    /// a UUID collision from routing an edit to the independent brush array.
    public func selectLocalAdjustment(id: UUID?) {
        selectedLocalAdjustmentID = id
    }

    public func selectLocalMask(adjustmentID: UUID, componentID: UUID?) {
        if selectedLocalAdjustmentID != adjustmentID { selectedLocalAdjustmentID = adjustmentID }
        if selectedLocalMaskComponentID != componentID { selectedLocalMaskComponentID = componentID }
    }

    public func activeLocalMask(in adjustment: LocalAdjustment) -> LocalMaskEditTarget {
        let selectedComponent = adjustment.id == selectedLocalAdjustmentID
            ? adjustment.components?.first { $0.id == selectedLocalMaskComponentID }
            : nil
        return LocalMaskEditTarget(adjustment, component: selectedComponent ?? adjustment.components?.first)
    }

    public func localMaskTargets(for kind: LocalAdjustmentKind) -> [LocalMaskEditTarget] {
        adjustments.localAdjustments.map { activeLocalMask(in: $0) }.filter { $0.kind == kind }
    }

    /// Selects one independent adjustment brush.  Selection alone is UI state
    /// and never creates an undo entry or schedules a save.
    public func selectBrushMask(id: UUID?) {
        guard id == nil || history.current.brushMasks.contains(where: { $0.id == id }) else { return }
        selectedBrushMaskID = id
    }

    /// Compatibility name used by canvas clients.
    public func selectBrushMask(_ id: UUID?) { selectBrushMask(id: id) }
}
