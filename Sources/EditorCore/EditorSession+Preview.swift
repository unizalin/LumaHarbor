import Foundation
import Localization
import RawProcessingCore

extension EditorSession {
    // MARK: - Preview

    private func requestPreview(quality: PreviewQuality, dragTick: PreviewLatencyInterval? = nil) {
        guard let photo, let sourceURL, let services else { return }
        // An edit of the open photo comes first. Its first picture can take over
        // the prepared decode, and its sharp one has the higher priority anyway.
        if quality == .interactive, lastDisplayedGeneration != 0 { cancelPreparation() }
        let requestID = UUID()
        openingPreviewRequestID = lastDisplayedGeneration == 0 ? requestID : nil
        settledPreviewRequestID = quality == .high ? requestID : nil
        if !renderState.isRendering { renderState.isRendering = true }
        // Capture the recipe and preview scope before crossing to the scheduler.
        let eyedropperPreview = previewedEyedropperAdjustments != nil
        let presetPreview = previewedPresetAdjustments.map { $0 != history.current } ?? false
        let isPreviewContext = presetPreview || eyedropperPreview || continuousEdit != nil
            || previewedFirstEditAdjustments != nil
        let adjustments = displayedAdjustments
        var request = PreviewRequest(
            subject: PreviewSubject(photo.id.rawValue),
            url: sourceURL,
            adjustments: adjustments,
            targetPixelDimension: previewPixelDimension,
            quality: quality,
            previewOptions: previewOptions,
            cameraProfileRequest: adjustments.rawCameraProfile.requestedName.map {
                RawCameraProfileRequest(sourceName: $0)
            },
            contextID: requestID
        )
        configureSkyMask(for: &request)
        request.isContinuousGesture = quality == .interactive && !eyedropperPreview && continuousEdit != nil
        if request.isContinuousGesture, comparisonSnapshot == nil,
           adjustments.temperature != history.current.temperature || adjustments.tint != history.current.tint {
            request.dragWhiteBalanceAnchor = AdjustmentMapping.renderParameters(for: PhotoAdjustments(
                temperature: history.current.temperature, tint: history.current.tint
            )).whiteBalance
        }
        let frame = FrameContext(revision: editRevision, intent: previewIntentVersion,
            request: request, isPreview: isPreviewContext,
            eyedropperGestureID: activeEyedropperContext?.id, isEyedropperPreview: eyedropperPreview,
            continuousGestureID: eyedropperPreview ? nil : continuousEdit?.id,
            skyMaskCaptureID: skyMaskCaptureID,
            skyMaskValidationIdentity: skyMaskNeedsIdentityValidation ? skyMaskDecodeIdentity : nil)
        // Coalesce calls made in the same main-actor turn. Once submitted,
        // the scheduler owns pacing and can finish the current render.
        previewSubmissionTask?.cancel()
        previewSubmissionTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            if self.skyMaskRestoreCandidate != nil {
                guard self.isRelevant(frame) else {
                    self.recoverRejectedPreview(requestID: requestID)
                    return
                }
                let candidate = self.skyMaskRestoreCandidate!
                let expectedRevision = frame.revision
                let expectedIntent = self.previewIntentVersion
                let expectedPhotoID = self.photo?.id
                let expectedURL = self.sourceURL
                let restored = await self.restoreSkyMaskIfValid(
                    candidate: candidate, expectedRevision: expectedRevision,
                    expectedIntent: expectedIntent,
                    expectedPhotoID: expectedPhotoID, expectedURL: expectedURL
                )
                guard !Task.isCancelled else { return }
                guard self.editRevision == expectedRevision,
                      self.previewIntentVersion == expectedIntent,
                      self.photo?.id == expectedPhotoID,
                      self.sourceURL == expectedURL else {
                    self.recoverRejectedPreview(requestID: requestID)
                    return
                }
                guard restored else {
                    self.requestPreview(quality: quality, dragTick: dragTick)
                    return
                }
                var restoredRequest = request
                self.configureSkyMask(for: &restoredRequest)
                let restoredFrame = FrameContext(revision: frame.revision,
                    intent: frame.intent, request: restoredRequest,
                    isPreview: frame.isPreview, eyedropperGestureID: frame.eyedropperGestureID,
                    isEyedropperPreview: frame.isEyedropperPreview,
                    continuousGestureID: frame.continuousGestureID,
                    skyMaskCaptureID: skyMaskCaptureID,
                    skyMaskValidationIdentity: skyMaskNeedsIdentityValidation
                        ? skyMaskDecodeIdentity : nil)
                guard self.isRelevant(restoredFrame) else {
                    self.recoverRejectedPreview(requestID: requestID)
                    return
                }
                await services.previewScheduler.submit(
                    restoredRequest, dragTick: dragTick, context: restoredFrame
                )
                return
            }
            guard self.isRelevant(frame) else {
                self.recoverRejectedPreview(requestID: requestID)
                return
            }
            await services.previewScheduler.submit(request, dragTick: dragTick, context: frame)
        }
    }

    internal func requestInteractivePreview(dragTick: PreviewLatencyInterval? = nil) {
        requestPreview(quality: .interactive, dragTick: dragTick)
    }

    private func recoverRejectedPreview(requestID: UUID?) {
        guard let requestID else { return }
        if requestID == openingPreviewRequestID {
            // The latest request still owns the first frame. If it was rejected
            // without a replacement, capture the editor's current state and retry.
            requestInteractivePreview()
        } else if requestID == settledPreviewRequestID {
            // Nothing newer will replace the draft on screen. The settle delay
            // limits retries while no-op edits keep arriving.
            settledPreviewRequestID = nil
            scheduleSettledPreview()
        }
    }

    internal func refreshPreview(settleImmediately: Bool) {
        // A completed gesture can replace any queued drag tick with a single
        // exact frame. Discrete changes still use the two-stage preview.
        if !settleImmediately { requestInteractivePreview() }
        scheduleSettledPreview(immediately: settleImmediately)
    }

    internal func scheduleSettledPreview(immediately: Bool = false) {
        guard continuousEdit == nil else { return }
        settleTask?.cancel()
        if immediately {
            settleTask = nil
            requestPreview(quality: .high)
            return
        }
        // The scheduler can start queued work as soon as rendering finishes,
        // before the main actor has published the opening frame.
        guard lastDisplayedGeneration != 0 else { return }
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            self?.requestPreview(quality: .high)
        }
    }

    /// Decodes the photo that will probably be opened next. The result only
    /// fills the cache of the renderer: opening that photo reads its edits again.
    private func prepareUpcomingPhoto() {
        guard preparation == nil, preparedURL == nil, continuousEdit == nil, let upcomingPhoto, let sourceURL,
              let renderer = services?.previewRenderer as? any PreviewPreparing else { return }
        let pixels = previewPixelDimension
        preparation = Task { [weak self] in
            defer { if !Task.isCancelled { self?.preparation = nil } }
            guard await renderer.canPrepare(nextTo: sourceURL), !Task.isCancelled,
                  let next = await upcomingPhoto(), !Task.isCancelled else { return }
            self?.preparedURL = next.url
            await renderer.prepare(PreviewRequest(
                subject: PreviewSubject(UUID()),
                url: next.url,
                adjustments: next.adjustments,
                targetPixelDimension: pixels,
                quality: .interactive,
                cameraProfileRequest: next.adjustments.rawCameraProfile.requestedName.map {
                    RawCameraProfileRequest(sourceName: $0)
                }
            ), nextTo: sourceURL)
        }
    }

    internal func cancelPreparation() {
        preparation?.cancel()
        preparation = nil
        preparedURL = nil
    }

    /// Prepares the untouched reference from the opening decode when possible.
    /// A distinct decode is needed only when the user asks to compare.
    internal func renderOriginalReference(usingCachedDecodeOnly: Bool = false) {
        guard originalImage == nil, originalRenderTask == nil,
              let photo, let sourceURL, let services else { return }
        if !usingCachedDecodeOnly { cancelPreparation() }
        var request = PreviewRequest(
            subject: PreviewSubject(photo.id.rawValue),
            url: sourceURL,
            adjustments: .neutral,
            targetPixelDimension: originalPreviewPixelDimension,
            quality: .interactive
        )
        request.usesExistingDecodeOnly = usingCachedDecodeOnly
        let renderer = services.previewRenderer
        let openedPhotoID = photo.id
        originalRenderTask = Task { [weak self] in
            let result: Result<PreviewImage, Error>
            do {
                result = .success(try await renderer.render(request))
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled, self.photo?.id == openedPhotoID else { return }
            self.originalRenderTask = nil
            switch result {
            case .success(let image):
                self.originalImage = image.cgImage
                self.originalNeedsDecode = false
                self.renderCroppedOriginalIfNeeded()
            case .failure(let error) where usingCachedDecodeOnly && error is PreviewDecodeNotCached:
                self.originalNeedsDecode = true
                if self.isShowingOriginal || self.compareMode != .single {
                    self.renderOriginalReference()
                }
            case .failure:
                self.originalNeedsDecode = true
                self.isShowingOriginal = false
                self.compareMode = .single
            }
        }
    }

    /// Keeps the untouched half of a split comparison in the crop of the frame
    /// on screen. One render runs at a time, and the newest crop follows it.
    internal func renderCroppedOriginalIfNeeded() {
        guard let geometry = displayedFrameContext?.recipe.geometry, !geometry.isIdentity else {
            // A later crop must not start with the picture of this one.
            dropCroppedOriginal()
            return
        }
        guard compareMode != .single, originalImage != nil, croppedOriginalTask == nil,
              croppedOriginal?.geometry != geometry,
              let photo, let sourceURL, let services else { return }
        var adjustments = PhotoAdjustments.neutral
        adjustments.geometry = geometry
        let request = PreviewRequest(
            subject: PreviewSubject(photo.id.rawValue),
            url: sourceURL,
            adjustments: adjustments,
            targetPixelDimension: originalPreviewPixelDimension,
            quality: .interactive
        )
        let renderer = services.previewRenderer
        croppedOriginalTask = Task { [weak self] in
            let rendered = try? await renderer.render(request)
            guard let self, !Task.isCancelled else { return }
            self.croppedOriginalTask = nil
            if let image = rendered?.cgImage {
                self.croppedOriginal = (geometry, image)
            } else if self.displayedFrameContext?.recipe.geometry == geometry, let whole = self.originalImage {
                // The whole photo is still better than no comparison at all.
                self.croppedOriginal = (geometry, whole)
            }
            self.renderCroppedOriginalIfNeeded()
        }
    }

    internal func dropCroppedOriginal() {
        croppedOriginalTask?.cancel()
        croppedOriginalTask = nil
        if croppedOriginal != nil { croppedOriginal = nil }
    }

    internal func startObservingPreviews(scheduler: PreviewScheduler) {
        eventTask?.cancel()
        // `Task {}` here inherits `@MainActor`, so the handler runs on the main
        // actor while the stream itself suspends off it.
        eventTask = Task { [weak self] in
            for await event in scheduler.events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
    }

    /// A drag holds one intent through its ticks. Other preview interactions
    /// and edit revisions still invalidate all older intents.
    private func isRelevant(_ frame: FrameContext) -> Bool {
        guard frame.revision == editRevision, frame.intent == previewIntentVersion else { return false }
        if let gesture = frame.continuousGestureID, gesture != continuousEdit?.id { return false }
        return !frame.isEyedropperPreview || frame.eyedropperGestureID == activeEyedropperContext?.id
    }

    private func relevantFrame(for token: PreviewToken) -> FrameContext? {
        guard token.subject.rawValue == photo?.id.rawValue,
              token.generation > lastDisplayedGeneration,
              let frame = token.context as? FrameContext, isRelevant(frame) else { return nil }
        return frame
    }

    private func handle(_ event: PreviewEvent) async {
        switch event {
        case .produced(let result):
            defer { result.displayInterval?.end("discarded") }
            guard let frame = relevantFrame(for: result.token) else {
                recoverRejectedPreview(requestID: result.token.contextID)
                return
            }
            if let expectedIdentity = frame.skyMaskValidationIdentity {
                let observedIdentity = await Task.detached { [sourceURL] in
                    sourceURL.flatMap(SkyMaskFileIdentity.init)
                }.value
                guard !Task.isCancelled else { return }
                guard relevantFrame(for: result.token) != nil else {
                    recoverRejectedPreview(requestID: result.token.contextID)
                    return
                }
                guard isRelevant(frame), observedIdentity == expectedIdentity else {
                    invalidateSkyMaskAfterIdentityMismatch()
                    requestPreview(quality: result.quality)
                    if result.quality == .interactive { scheduleSettledPreview() }
                    return
                }
                if result.quality == .high { skyMaskNeedsIdentityValidation = false }
            }
            let isFirstFrame = lastDisplayedGeneration == 0
            openingPreviewRequestID = nil
            lastDisplayedGeneration = result.token.generation
            displayedFrameContext = frame
            renderState.previewImage = result.image.cgImage
            renderCroppedOriginalIfNeeded()
            acceptSkyMaskInput(
                from: result.image, for: frame.request, captureID: frame.skyMaskCaptureID
            )
            result.displayInterval?.end("displayed")
            renderState.latestRawRenderRecipe = result.image.rawRenderRecipe
            renderState.decodeFailed = false
            scheduleHistogramComputation(for: result.image.cgImage, generation: result.token.generation)
            renderState.previewQuality = result.quality
            let baseline = result.image.whiteBalanceBaseline
            if whiteBalanceBaseline?.temperatureKelvin.bitPattern != baseline?.temperatureKelvin.bitPattern
                || whiteBalanceBaseline?.tint.bitPattern != baseline?.tint.bitPattern {
                advanceAdjustmentRevision()
                activeEyedropperContext = nil
                requiresFreshEyedropperGesture = true
                previewedEyedropperAdjustments = nil
            }
            whiteBalanceBaseline = baseline
            whiteBalanceCapability = WhiteBalancePresentation.capability(
                baseline: baseline?.temperatureKelvin
            )
            refreshWhiteBalanceDiagnostic()
            // An interactive frame means the settled render is still to come.
            renderState.isRendering = result.quality == .interactive
            // What is still running prepared this photo, and it is here now.
            if isFirstFrame { cancelPreparation() }
            if isFirstFrame || result.quality == .high { prepareUpcomingPhoto() }
            if isFirstFrame {
                originalPreviewPixelDimension = frame.request.targetPixelDimension
                renderOriginalReference(usingCachedDecodeOnly: true)
                if result.quality == .interactive { scheduleSettledPreview() }
            }

        case .failed(let token, let error):
            guard let frame = relevantFrame(for: token) else {
                recoverRejectedPreview(requestID: token.contextID)
                return
            }
            let isCurrentSkyCapture = frame.skyMaskCaptureID != nil
                && frame.skyMaskCaptureID == skyMaskCaptureID
            if isCurrentSkyCapture {
                skyMaskCaptureInFlight = false
                skyMaskCaptureID = nil
            }
            renderState.isRendering = false
            renderState.latestRawRenderRecipe = nil
            if isCurrentSkyCapture, frame.request.capturesSkyMaskInput,
               skyMaskTask == nil, skyMaskResolution == nil,
               LocalAdjustmentRenderer.usesSkyMask(frame.request.adjustments.localAdjustments) {
                markSkyMaskDetectionFailed()
            }
            if frame.isPreview, firstEdit != nil {
                firstEdit?.notice = .previewFailed
                return
            }
            if frame.isPreview {
                previewRenderFailureMessage = Self.previewFailureMessage(for: error)
                if lastDisplayedGeneration == 0, frame.continuousGestureID == nil,
                   !frame.isEyedropperPreview, previewedPresetAdjustments != nil {
                    // Keep the hover diagnostic and finish opening the committed edit.
                    previewedPresetAdjustments = nil
                    requestInteractivePreview()
                }
                return
            }
            // A failed decode must not leave the previous photo's frame on
            // screen looking like a successful one (Gate E: no fake success).
            // This is the *general* path -- opening a photo, an actual edit,
            // or restoring the committed render after a preview -- so it
            // keeps the modal alert: spec requires a real error stay visible
            // here, not just the preview-only path above.
            renderState.previewImage = nil
            displayedFrameContext = nil
            renderState.decodeFailed = true
            histogramTask?.cancel()
            renderState.histogram = nil
            renderState.vectorscope = nil
            openingPreviewRequestID = nil
            alert = SafeErrorPresentation.alert(title: L10n.t("Couldn't show this photo"), for: error)
        }
    }

    /// Safe, fixed text for a preview-context render failure -- never the
    /// underlying error's own detail (same rule `userMessage(for:)` follows
    /// for preset-application diagnostics).
    private static func previewFailureMessage(for error: Error) -> String {
        L10n.t("This preset's preview couldn't be rendered right now.")
    }
}
