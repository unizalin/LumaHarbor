import Combine
import CoreGraphics
import Foundation
import PresetCore
import RawProcessingCore

extension EditorSession {
    // MARK: - White balance eyedropper

    /// Captures the current committed frame for the whole sampling gesture.
    /// Each sample is relative to that frame's committed white balance.
    public func beginEyedropperSampling(sourceImage: CGImage) -> EyedropperSamplingContext? {
        guard let photo, whiteBalanceCapability == .valid,
              sourceImage === previewImage, let frame = displayedFrameContext,
              frame.recipe == history.current, frame.revision == editRevision else { return nil }
        let context = EyedropperSamplingContext(photoID: photo.id, revision: editRevision,
            generation: lastDisplayedGeneration, id: UUID(), request: frame.request)
        activeEyedropperContext = context
        requiresFreshEyedropperGesture = false
        return context
    }

    private func isCurrent(_ context: EyedropperSamplingContext) -> Bool {
        context == activeEyedropperContext && context.photoID == photo?.id
            && context.revision == editRevision
            && (context.generation == lastDisplayedGeneration
                || displayedFrameContext?.eyedropperGestureID == context.id)
    }

    public func previewEyedropper(sample: WhiteBalanceEyedropper.Sample,
                                  context: EyedropperSamplingContext? = nil) {
        guard photo != nil else { return }
        if let context {
            guard isCurrent(context) else { return }
        } else {
            guard !requiresFreshEyedropperGesture else { return }
            if activeEyedropperContext == nil {
                if let image = previewImage {
                    guard beginEyedropperSampling(sourceImage: image) != nil else {
                        rejectEyedropperSample(whiteBalanceCapability == .valid ? .staleFrame : .unavailableBaseline)
                        return
                    }
                } else if whiteBalanceCapability == .valid, let photo {
                    activeEyedropperContext = EyedropperSamplingContext(
                        photoID: photo.id, revision: editRevision,
                        generation: lastDisplayedGeneration, id: UUID()
                    )
                    requiresFreshEyedropperGesture = false
                } else {
                    rejectEyedropperSample(whiteBalanceCapability == .valid ? .staleFrame : .unavailableBaseline)
                    return
                }
            }
        }
        if let issue = WhiteBalanceEyedropper.issue(for: sample) {
            rejectEyedropperSample(issue)
            return
        }
        previewIntentVersion += 1
        eyedropperIssue = nil
        guard let baselineKelvin = whiteBalanceBaseline?.temperatureKelvin,
              let currentKelvin = WhiteBalancePresentation.kelvinIfResolvable(
                forStoredOffset: history.current.temperature, baselineKelvin: baselineKelvin
              ),
              let result = WhiteBalanceEyedropper.applyingResolved(
                delta: WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: currentKelvin),
                to: history.current,
                baselineKelvin: baselineKelvin
        ) else {
            rejectEyedropperSample(.unavailableBaseline)
            return
        }
        previewedEyedropperAdjustments = result.adjustments
        eyedropperCandidateRevision = editRevision
        eyedropperCandidatePhotoID = photo?.id
        eyedropperCandidateDiagnostic = result.diagnostic
        whiteBalanceDiagnostic = result.diagnostic
        guard result.adjustments != history.current else {
            restoreAuthoritativePreview()
            return
        }
        requestInteractivePreview()
    }

    /// Restores the render to the committed edit. Safe to call even if no
    /// eyedropper preview is active.
    public func rejectEyedropperSample(_ issue: WhiteBalanceEyedropper.SampleIssue,
                                       context: EyedropperSamplingContext? = nil) {
        guard photo != nil else { return }
        if let context, !isCurrent(context) { return }
        eyedropperRefinementTask?.cancel()
        eyedropperRefinementTask = nil
        previewIntentVersion += 1
        eyedropperIssue = issue
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        refreshWhiteBalanceDiagnostic()
        restoreAuthoritativePreview()
    }

    public func cancelEyedropperPreview() {
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        guard previewedEyedropperAdjustments != nil || eyedropperIssue != nil else { return }
        previewedEyedropperAdjustments = nil
        eyedropperIssue = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        refreshWhiteBalanceDiagnostic()
        previewIntentVersion += 1
        restoreAuthoritativePreview(rerenderOnlyDisplayedPreview: true)
    }

    /// Refines the released pixel against the captured frame's render recipe
    /// before committing. Drag updates still use the immediate estimate.
    public func finishEyedropper(at point: CGPoint, in sourceImage: CGImage,
                                context: EyedropperSamplingContext) {
        guard isCurrent(context), eyedropperRefinementTask == nil,
              let request = context.request, let renderer = services?.previewRenderer,
              let baseline = whiteBalanceBaseline?.temperatureKelvin,
              let candidate = previewedEyedropperAdjustments else { return }
        if candidate == history.current {
            if commitEyedropper(context: context) { setToolMode(.adjust) }
            return
        }

        let diagnostic = eyedropperCandidateDiagnostic
        let intent = previewIntentVersion
        let width = sourceImage.width
        let height = sourceImage.height
        eyedropperRefinementTask = Task { [weak self] in
            let refined = try? await WhiteBalanceEyedropper.refine(
                .init(adjustments: candidate, diagnostic: diagnostic), baselineKelvin: baseline
            ) { adjustments in
                var trial = request
                trial.adjustments = adjustments
                let image = try await renderer.render(trial).cgImage
                guard image.width == width, image.height == height,
                      let rgb = PixelSampler.sample(at: point, in: image) else { return nil }
                return .init(red: rgb.red, green: rgb.green, blue: rgb.blue)
            }
            guard !Task.isCancelled, let self else { return }
            self.eyedropperRefinementTask = nil
            guard self.previewIntentVersion == intent, self.isCurrent(context) else { return }
            if let refined {
                self.previewedEyedropperAdjustments = refined.adjustments
                self.eyedropperCandidateDiagnostic = refined.diagnostic
            }
            if self.commitEyedropper(context: context) { self.setToolMode(.adjust) }
        }
    }

    /// Commits the current eyedropper preview as one undoable step. A no-op
    /// if nothing is being previewed, or if the sample happened to resolve
    /// to exactly the current temperature/tint (`history.record` itself is
    /// the no-op guard, same as every other edit path in this class).
    @discardableResult
    public func commitEyedropper(context: EyedropperSamplingContext? = nil) -> Bool {
        if let context {
            guard isCurrent(context) else { return false }
        } else if let activeEyedropperContext {
            guard isCurrent(activeEyedropperContext) else { return false }
        }
        guard let baselineKelvin = whiteBalanceBaseline?.temperatureKelvin,
              WhiteBalancePresentation.isValidBaseline(baselineKelvin) else {
            return false
        }
        guard let previewed = previewedEyedropperAdjustments,
              eyedropperCandidateRevision == editRevision,
              eyedropperCandidatePhotoID == photo?.id else { return false }
        previewedEyedropperAdjustments = nil
        eyedropperIssue = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        previewIntentVersion += 1
        let diagnostic = eyedropperCandidateDiagnostic
        let baseline = history.current
        if history.record(previewed.clamped()) {
            timedOutGestureFields = nil
            services?.onBeginAdjustmentGesture?(baseline)
            didChangeAdjustments()
            services?.onEndAdjustmentGesture?(history.current, false)
        } else {
            restoreAuthoritativePreview()
        }
        committedWhiteBalanceDiagnostic = diagnostic
        whiteBalanceDiagnostic = diagnostic
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = false
        return true
    }

    internal func refreshWhiteBalanceDiagnostic() {
        let diagnostic: WhiteBalancePresentation.ResolutionDiagnostic
        if previewedEyedropperAdjustments != nil {
            diagnostic = eyedropperCandidateDiagnostic
        } else if committedWhiteBalanceDiagnostic == .clamped {
            diagnostic = .clamped
        } else if let baseline = whiteBalanceBaseline?.temperatureKelvin {
            diagnostic = WhiteBalancePresentation.resolve(
                storedOffset: history.current.temperature, baselineKelvin: baseline
            ).diagnostic
        } else {
            diagnostic = .none
        }
        if whiteBalanceDiagnostic != diagnostic {
            whiteBalanceDiagnostic = diagnostic
        }
    }

    internal func resolveNewTemperature(_ value: Double) -> WhiteBalancePresentation.Resolution? {
        guard value.isFinite, let baseline = whiteBalanceBaseline?.temperatureKelvin,
              WhiteBalancePresentation.isValidBaseline(baseline) else { return nil }
        return WhiteBalancePresentation.resolve(storedOffset: value, baselineKelvin: baseline)
    }

    internal func restoreAuthoritativePreview(
        rerenderOnlyDisplayedPreview: Bool = false, settleImmediately: Bool = false
    ) {
        // An opening request must reach the relevance check if this restore
        // doesn't submit a replacement. That check can recover the first frame.
        if openingPreviewRequestID == nil {
            previewSubmissionTask?.cancel()
            previewSubmissionTask = nil
        }
        guard let frame = displayedFrameContext, frame.recipe == committedDisplayedAdjustments,
              frame.request.previewOptions == previewOptions,
              frame.request.targetPixelDimension == previewPixelDimension,
              let image = previewImage else {
            // A no-op or cancelled hover may follow a failed decode, which
            // leaves no frame: don't retry that. Any other frame is outdated,
            // and the request that would have replaced it is no longer valid.
            guard !rerenderOnlyDisplayedPreview || displayedFrameContext != nil else { return }
            refreshPreview(settleImmediately: settleImmediately)
            return
        }
        displayedFrameContext = FrameContext(revision: editRevision,
            intent: previewIntentVersion, request: frame.request, isPreview: false,
            eyedropperGestureID: activeEyedropperContext?.id, isEyedropperPreview: false,
            continuousGestureID: nil)
        scheduleHistogramComputation(for: image, generation: lastDisplayedGeneration)
        renderState.isRendering = previewQuality == .interactive
        if renderState.isRendering { scheduleSettledPreview(immediately: settleImmediately) }
    }

    /// Live preview for one continuous-adjustment gesture (slider drag,
    /// pointer drag, keyboard continuous adjustment, accessibility
    /// adjustable action, or a tone-curve control-point drag/insert/delete).
    /// Mirrors `previewEyedropper(sample:)`: never touches `history` by
    /// itself, so a caller can invoke this on every drag tick for a live
    /// render without filling the Undo stack -- only
    /// `commitContinuousEdit()` does that, once, at the end of the gesture
    /// (inspector hierarchy/preview spec §5.6: "one gesture, one edit").
    public func previewContinuousEdit(_ transform: (inout PhotoAdjustments) -> Void) {
        guard photo != nil else { return }
        var updated = history.current
        transform(&updated)
        guard continuousEdit != nil || updated != history.current else { return }
        endFirstEdit()
        settleTask?.cancel()
        // Some controls disappear or lose their gesture without an end callback.
        // Refresh the timeout even when a tick snaps to the same value.
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.interruptedGestureDelay)
            guard !Task.isCancelled, let self, self.continuousEdit != nil else { return }
            let wasOpen = self.isAdjustmentGestureOpen
            self.commitContinuousEdit()
            self.endAdjustmentGesture()
            self.timedOutGestureFields = wasOpen ? self.continuousEditFields : nil
        }
        if let gesture = continuousEdit {
            guard updated != gesture.adjustments else { return }
            continuousEdit = (gesture.id, updated)
        } else {
            continuousEditFields = AdjustmentPatch.modifiedFields(in: updated, comparedTo: history.current)
            resumeTimedOutGesture()
            previewIntentVersion += 1
            continuousEdit = (UUID(), updated)
        }
        let dragTick = PreviewLatencyInterval.begin("Drag Tick to Submit")
        requestInteractivePreview(dragTick: dragTick)
    }

    /// The field check keeps a control that vanished without an end callback
    /// from handing its gesture to a different control.
    private func resumeTimedOutGesture() {
        guard let fields = timedOutGestureFields else { return }
        timedOutGestureFields = nil
        guard fields == continuousEditFields else { return }
        isAdjustmentGestureOpen = true
        services?.onResumeAdjustmentGesture?(history.current)
    }

    /// Commits the current continuous-adjustment preview as one undoable step.
    public func commitContinuousEdit() {
        guard let gesture = continuousEdit else { return }
        continuousEdit = nil
        previewIntentVersion += 1
        if history.record(gesture.adjustments.clamped()) {
            didChangeAdjustments(settlePreviewImmediately: true)
        } else {
            restoreAuthoritativePreview(settleImmediately: true)
        }
    }

    /// Restores the committed preview without adding a history entry.
    public func cancelContinuousEdit() {
        guard continuousEdit != nil else { return }
        continuousEdit = nil
        previewIntentVersion += 1
        restoreAuthoritativePreview(settleImmediately: true)
    }

    /// `CurveAdjustmentPanel`'s original entry points, kept as aliases over
    /// the generalized lifecycle above (2026-09-14 inspector hierarchy/
    /// preview spec §5.6) so existing call sites and tests keep compiling
    /// and behaving identically -- both names share the same underlying
    /// `continuousEdit` slot.
    public func previewCurveEdit(_ transform: (inout PhotoAdjustments) -> Void) {
        previewContinuousEdit(transform)
    }

    public func commitCurveEdit() {
        commitContinuousEdit()
    }

    internal func advanceAdjustmentRevision(notifyObservers: Bool = true) {
        if notifyObservers {
            objectWillChange.send()
        }
        adjustmentRevision &+= 1
        invalidateBrushMaskPreviewImage()
    }

    internal func didChangeAdjustments(
        notifyAdjustmentObservers: Bool = true, settlePreviewImmediately: Bool = false
    ) {
        continuousEdit = nil
        endFirstEdit()
        updateCloudMeasurement()
        recordCloudAngles()
        activeBrushMaskGesture = nil
        editRevision &+= 1
        advanceAdjustmentRevision(notifyObservers: notifyAdjustmentObservers)
        previewIntentVersion &+= 1
        activeEyedropperContext = nil
        requiresFreshEyedropperGesture = true
        previewedEyedropperAdjustments = nil
        eyedropperCandidateRevision = nil
        eyedropperCandidatePhotoID = nil
        if eyedropperIssue != nil {
            eyedropperIssue = nil
        }
        committedWhiteBalanceDiagnostic = .none
        refreshWhiteBalanceDiagnostic()
        refreshUndoState()
        if let selectedBrushMaskID,
           !history.current.brushMasks.contains(where: { $0.id == selectedBrushMaskID }) {
            // Keep the typed selection so Undo/Redo can restore it, but never
            // keep a visible overlay for a mask that is absent from history.
            resetBrushMaskPreviewState()
        }
        refreshPreview(settleImmediately: settlePreviewImmediately)

        if history.current == lastSavedAdjustments, !isWritingAdjustments {
            // Undid or reset back to what's already on disk: nothing to write.
            autosaveTask?.cancel()
            autosaveTask = nil
            if historyState.saveState != .unchanged {
                historyState.saveState = .unchanged
            }
        } else {
            if historyState.saveState != .pending {
                historyState.saveState = .pending
            }
            scheduleAutosave()
        }
    }

    internal func refreshUndoState() {
        if historyState.canUndo != history.canUndo {
            historyState.canUndo = history.canUndo
        }
        if historyState.canRedo != history.canRedo {
            historyState.canRedo = history.canRedo
        }
    }

    /// Exact history depths used by editor-core regression tests.  The
    /// production surface continues to expose only the boolean affordances.
    internal var undoCountForTesting: Int { history.undoCount }
    internal var redoCountForTesting: Int { history.redoCount }
}
