import Darwin
import Foundation
import PhotoLibraryCore
import RawProcessingCore

// The render recipe's non-quality decoder options come from these edit
// inputs. Track intent separately from the decoder's resolved capabilities.
struct SkyMaskDecodeOptions: Equatable {
    let policy: RawRenderingCompatibility
    let decoderLensCorrection: Bool
    let profile: RawCameraProfileSelection

    init(_ adjustments: PhotoAdjustments) {
        policy = adjustments.rawRenderingCompatibility
        decoderLensCorrection = adjustments.lensCorrection.decoderShouldEnableLensCorrection
        profile = adjustments.rawCameraProfile
    }
}
struct SkyMaskFileIdentity: Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init?(url: URL) {
        var info = stat()
        let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedURL.withUnsafeFileSystemRepresentation({ path in
            guard let path else { return false }
            return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
        }) else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }
}
struct SkyMaskComparisonBackup {
    let options: SkyMaskDecodeOptions
    let version: String?
    let resolution: SkyMaskResolution?
    let sourceIdentity: SkyMaskFileIdentity?
    let retryBlocked: Bool
}
extension EditorSession {
    /// Retry is an action on the committed edit.  A transient render (preset,
    /// eyedropper, continuous edit or A/B comparison) must finish or be
    /// cancelled before it can change detector state.
    public var canRetrySkyMaskDetection: Bool {
        comparisonSnapshot == nil
            && previewedPresetAdjustments == nil
            && previewedEyedropperAdjustments == nil
            && continuousEdit == nil
            && previewedFirstEditAdjustments == nil
    }

    private var skyMaskStore: SkyMaskStore {
        (services?.previewRenderer as? CoreImagePreviewRenderer)?.skyMaskStore ?? .shared
    }

    public func releaseSkyModelForMemoryPressure() {
        cancelSkyModelDetectionForMemoryPressure()
        let store = skyMaskStore
        Task(priority: .utility) { await store.releaseModelCaches() }
    }

    /// Cancels only this editor's in-flight request. The app-scoped Mac
    /// lifecycle owns the single model-cache release operation.
    package func cancelSkyModelDetectionForMemoryPressure() {
        interruptFirstEditAnalysis()
        let hadPendingSkyRequest = skyMaskCaptureInFlight || skyMaskTask != nil
            || skyMaskAddInFlight || skyMaskInputPending
        isPreparingSkyModel = false
        isFirstSkyModelPreparation = false
        isResolvingSkyMask = false
        skyMaskAddInFlight = false
        // Block retries for a detection that this warning interrupted until
        // the user explicitly retries the original layer.
        // A photo without a running detection keeps its cached or embedded
        // mask path, and adding a sky mask later still resolves normally.
        if hadPendingSkyRequest, skyMaskResolution == nil {
            skyMaskRetryBlocked = true
            markSkyMaskDetectionFailed()
        }
    }

    /// Hands over the sky that One-Tap Edit found, so the applied layers need
    /// no second detection. A frame with another decode version drops it again.
    internal func adoptSkyMask(_ sky: FirstEditSky, for adjustments: PhotoAdjustments) {
        guard skyMaskResolution == nil, skyMaskTask == nil else { return }
        clearSkyMaskResult()
        skyMaskRestoreCandidate = nil
        skyMaskRetryBlocked = false
        skyMaskDecodeOptions = SkyMaskDecodeOptions(adjustments)
        skyMaskDecodeVersion = sky.decodeVersion
        skyMaskResolution = sky.resolution
        skyMaskAvailability = sky.resolution.availability
        skyMaskStrength = 1
    }

    internal func configureSkyMask(for request: inout PreviewRequest) {
        // One-Tap Edit has already found the sky for its own preview.
        if previewedFirstEditAdjustments != nil, let sky = firstEditWork?.scene?.sky {
            request.capturesSkyMaskInput = false
            request.skyMask = sky.resolution
            request.skyMaskStrength = 1
            return
        }
        // Preset, eyedropper, and continuous-edit renders are transient views
        // of the document. They may change decoder options while the committed
        // edit is still the same. A/B comparison renders are separate inputs.
        // Do not turn transient edits into detector requests or mutate a failed
        // retry block; the next committed history.current render owns that
        // decision.
        let isTransientPreview = previewedPresetAdjustments != nil
            || previewedEyedropperAdjustments != nil
            || continuousEdit != nil
            || previewedFirstEditAdjustments != nil
        guard LocalAdjustmentRenderer.usesSkyMask(request.adjustments.localAdjustments) else {
            // A Before/After snapshot without a sky mask must not discard the
            // detected mask of the current edit.
            if comparisonSnapshot != nil {
                skyMaskRestoreCandidate = nil
                return
            }
            if isTransientPreview {
                return
            }
            if skyMaskDecodeOptions != nil { clearSkyMaskResult() }
            skyMaskRestoreCandidate = nil
            skyMaskDecodeOptions = nil
            skyMaskComparisonBackup = nil
            if isPreparingSkyModel { isPreparingSkyModel = false }
            if isFirstSkyModelPreparation { isFirstSkyModelPreparation = false }
            skyMaskAddInFlight = false
            // Removing the sky mask is an explicit user action; adding it
            // again may retry detection.
            skyMaskRetryBlocked = false
            return
        }
        let options = SkyMaskDecodeOptions(request.adjustments)
        if let candidate = skyMaskRestoreCandidate, candidate.options != options {
            skyMaskRestoreCandidate = nil
        }
        if comparisonSnapshot != nil,
           let previousOptions = skyMaskDecodeOptions,
           previousOptions == SkyMaskDecodeOptions(history.current),
           previousOptions != options,
           skyMaskComparisonBackup == nil, skyMaskRestoreCandidate == nil,
           (skyMaskResolution != nil || skyMaskRetryBlocked) {
            skyMaskComparisonBackup = SkyMaskComparisonBackup(
                options: previousOptions, version: skyMaskDecodeVersion,
                resolution: skyMaskResolution, sourceIdentity: skyMaskDecodeIdentity,
                retryBlocked: skyMaskRetryBlocked
            )
        }
        if let backup = skyMaskComparisonBackup, backup.options == options,
           skyMaskDecodeOptions != options || skyMaskResolution == nil {
            clearSkyMaskResult()
            skyMaskDecodeOptions = options
            skyMaskRestoreCandidate = backup
            skyMaskRetryBlocked = backup.retryBlocked
            skyMaskStrength = 1
            skyMaskAvailability = backup.retryBlocked
                ? .detectionFailed : backup.resolution?.availability
        } else if skyMaskDecodeOptions != options {
            if isTransientPreview {
                request.capturesSkyMaskInput = false
                return
            }
            if comparisonSnapshot == nil { skyMaskComparisonBackup = nil }
            clearSkyMaskResult()
            // A changed decode is a new detection input, not a retry of the
            // blocked one.
            if skyMaskDecodeOptions != nil { skyMaskRetryBlocked = false }
            skyMaskDecodeOptions = options
        }
        if isTransientPreview {
            request.capturesSkyMaskInput = false
            request.skyMask = skyMaskResolution
            request.skyMaskStrength = skyMaskStrength
            return
        }
        if skyMaskRetryBlocked, skyMaskResolution == nil {
            if skyMaskAvailability == nil { skyMaskAvailability = .detectionFailed }
            skyMaskStrength = 1
        }
        request.capturesSkyMaskInput = !skyMaskRetryBlocked && skyMaskRestoreCandidate == nil
            && skyMaskTask == nil && skyMaskResolution == nil
        if request.capturesSkyMaskInput {
            skyMaskCaptureInFlight = true
            skyMaskCaptureID = UUID()
        } else {
            skyMaskCaptureInFlight = false
            skyMaskCaptureID = nil
        }
        skyMaskInputPending = request.capturesSkyMaskInput
        request.skyMask = skyMaskResolution
        request.skyMaskStrength = skyMaskStrength
    }

    internal func acceptSkyMaskInput(
        from frame: PreviewImage, for request: PreviewRequest, captureID: UUID?
    ) {
        let isCurrentCapture = captureID != nil && captureID == skyMaskCaptureID
        let clearCaptureIfCurrent = {
            guard captureID != nil, captureID == self.skyMaskCaptureID else { return }
            self.skyMaskCaptureInFlight = false
            self.skyMaskCaptureID = nil
        }
        guard let recipe = frame.rawRenderRecipe else {
            clearCaptureIfCurrent()
            if isCurrentCapture, request.capturesSkyMaskInput,
               skyMaskTask == nil, skyMaskResolution == nil {
                markSkyMaskDetectionFailed()
            }
            return
        }
        guard LocalAdjustmentRenderer.usesSkyMask(request.adjustments.localAdjustments) else {
            clearCaptureIfCurrent()
            return
        }
        guard !skyMaskRetryBlocked, let options = skyMaskDecodeOptions,
              SkyMaskDecodeOptions(request.adjustments) == options,
              SkyMaskDecodeOptions(displayedAdjustments) == options,
              LocalAdjustmentRenderer.usesSkyMask(displayedAdjustments.localAdjustments) else {
            clearCaptureIfCurrent()
            return
        }
        let version = SkyMaskSourceRequest.decodeVersion(for: recipe)
        clearCaptureIfCurrent()
        if let previous = skyMaskDecodeVersion, previous != version {
            clearSkyMaskResult()
            skyMaskComparisonBackup = nil
            // This frame may have used the older resolution. Capture a new
            // source on the next render if this frame did not carry one.
            if frame.skyMaskInput == nil {
                skyMaskDecodeVersion = version
                isPreparingSkyModel = false
                isFirstSkyModelPreparation = false
                refreshPreview(settleImmediately: false)
                return
            }
        }
        guard isCurrentCapture, request.capturesSkyMaskInput,
              skyMaskTask == nil, skyMaskResolution == nil else { return }
        guard let input = frame.skyMaskInput,
              input.url == sourceURL, input.decodeVersion == version else {
            markSkyMaskDetectionFailed()
            return
        }
        skyMaskDecodeVersion = version
        let store = skyMaskStore
        skyMaskInputPending = false
        isResolvingSkyMask = true
        isPreparingSkyModel = true
        isFirstSkyModelPreparation = !store.isModelWarmed
        skyMaskTask = Task { [weak self] in
            let identity = await Task.detached { SkyMaskFileIdentity(url: input.url) }.value
            guard let self else { return }
            let result = try? await store.resolve(input)
            let finalIdentity = await Task.detached { SkyMaskFileIdentity(url: input.url) }.value
            guard !Task.isCancelled,
                  self.skyMaskDecodeVersion == version,
                  self.skyMaskDecodeOptions == options,
                  self.sourceURL == input.url
            else { return }
            guard identity == nil || finalIdentity == identity else {
                self.skyMaskTask = nil
                self.skyMaskRetryBlocked = true
                self.markSkyMaskUnavailable()
                return
            }
            self.skyMaskTask = nil
            self.isResolvingSkyMask = false
            self.isPreparingSkyModel = false
            self.isFirstSkyModelPreparation = false
            self.skyMaskAddInFlight = false
            guard let result else {
                self.markSkyMaskDetectionFailed()
                return
            }
            if result.detectorFailed {
                self.markSkyMaskDetectionFailed()
                return
            }
            self.skyMaskDecodeIdentity = identity
            self.skyMaskResolution = result
            self.skyMaskAvailability = result.availability
            if result.availability == .detected {
                self.fadeInSkyMask()
            } else {
                self.skyMaskStrength = 1
                self.refreshPreview(settleImmediately: false)
            }
        }
    }

    internal func markSkyMaskDetectionFailed() {
        skyMaskTask?.cancel()
        skyMaskTask = nil
        skyMaskCaptureInFlight = false
        skyMaskCaptureID = nil
        skyMaskRetryBlocked = true
        skyMaskAvailability = .detectionFailed
        skyMaskStrength = 1
        isResolvingSkyMask = false
        isPreparingSkyModel = false
        isFirstSkyModelPreparation = false
        skyMaskAddInFlight = false
        skyMaskInputPending = false
    }

    private func markSkyMaskUnavailable() {
        skyMaskTask?.cancel()
        skyMaskTask = nil
        skyMaskCaptureInFlight = false
        skyMaskCaptureID = nil
        skyMaskRetryBlocked = true
        skyMaskAvailability = .sourceUnavailable
        skyMaskStrength = 1
        isResolvingSkyMask = false
        isPreparingSkyModel = false
        isFirstSkyModelPreparation = false
        skyMaskAddInFlight = false
        skyMaskInputPending = false
        refreshPreview(settleImmediately: false)
    }

    /// Retries the existing sky layer after an actual detector failure. This
    /// is deliberately user initiated; edits and memory warnings never start
    /// an automatic retry loop.
    public func retrySkyMaskDetection() {
        guard canRetrySkyMaskDetection,
              skyMaskRetryBlocked,
              LocalAdjustmentRenderer.usesSkyMask(adjustments.localAdjustments)
        else { return }
        skyMaskRestoreCandidate = nil
        skyMaskComparisonBackup = nil
        skyMaskRetryBlocked = false
        skyMaskAddInFlight = true
        clearSkyMaskResult()
        isPreparingSkyModel = true
        isFirstSkyModelPreparation = !skyMaskStore.isModelWarmed
        refreshPreview(settleImmediately: false)
    }

    /// Adds one sky layer and starts its on-demand preparation. A repeated tap
    /// while the first layer is resolving is a no-op. Once it has completed,
    /// another tap intentionally creates an independent layer.
    public func addSkyMaskIfNeeded() {
        guard photo != nil, comparisonSnapshot == nil,
              !skyMaskAddInFlight, !isResolvingSkyMask,
              !(skyMaskRetryBlocked && skyMaskAvailability == .detectionFailed)
        else { return }
        skyMaskAddInFlight = true
        isPreparingSkyModel = true
        isFirstSkyModelPreparation = !skyMaskStore.isModelWarmed
        let mask = LocalAdjustment(kind: .sky, adjustments: LocalAdjustmentPatch(exposure: -0.3))
        updateAdjustments { $0.localAdjustments.append(mask) }
        selectedLocalAdjustmentID = mask.id
        setToolMode(.adjust)
        // A cached or embedded result is already complete, so the new layer
        // must not leave the duplicate-tap guard latched.
        if skyMaskResolution != nil {
            skyMaskAddInFlight = false
            isPreparingSkyModel = false
            isFirstSkyModelPreparation = false
        }
    }

    private func fadeInSkyMask() {
        skyMaskFadeTask?.cancel()
        skyMaskFadeTask = Task { [weak self] in
            for strength in [0.25, 0.65, 1.0] {
                guard !Task.isCancelled, let self else { return }
                self.skyMaskStrength = strength
                if LocalAdjustmentRenderer.usesSkyMask(self.displayedAdjustments.localAdjustments) {
                    if strength == 1 { self.refreshPreview(settleImmediately: false) }
                    else { self.requestInteractivePreview() }
                }
                if strength < 1 { try? await Task.sleep(for: .milliseconds(65)) }
            }
            self?.skyMaskFadeTask = nil
        }
    }

    internal func resetSkyMask() {
        clearSkyMaskResult()
        skyMaskDecodeOptions = nil
        skyMaskRetryBlocked = false
        skyMaskAddInFlight = false
        if isPreparingSkyModel { isPreparingSkyModel = false }
        if isFirstSkyModelPreparation { isFirstSkyModelPreparation = false }
        skyMaskComparisonBackup = nil
        skyMaskRestoreCandidate = nil
    }

    /// A comparison transition validates an already resolved same-decode mask
    /// once. Slider edits do not call this path.
    internal func queueSkyMaskIdentityValidation(for adjustments: PhotoAdjustments) {
        guard LocalAdjustmentRenderer.usesSkyMask(adjustments.localAdjustments) else { return }
        let options = SkyMaskDecodeOptions(adjustments)
        if let candidate = skyMaskRestoreCandidate, candidate.options == options { return }
        skyMaskRestoreCandidate = nil
        guard skyMaskDecodeOptions == options,
              let version = skyMaskDecodeVersion,
              skyMaskResolution != nil || skyMaskRetryBlocked else { return }
        let candidate = SkyMaskComparisonBackup(
            options: options, version: version, resolution: skyMaskResolution,
            sourceIdentity: skyMaskDecodeIdentity, retryBlocked: skyMaskRetryBlocked
        )
        clearSkyMaskResult()
        skyMaskDecodeOptions = options
        skyMaskRestoreCandidate = candidate
        skyMaskStrength = 1
        skyMaskAvailability = candidate.retryBlocked
            ? .detectionFailed : candidate.resolution?.availability
    }

    internal func invalidateSkyMaskAfterIdentityMismatch() {
        clearSkyMaskResult()
        skyMaskComparisonBackup = nil
        skyMaskRestoreCandidate = nil
        skyMaskRetryBlocked = false
        previewIntentVersion &+= 1
    }

    /// Validates a saved A result off the main actor before reusing it for a
    /// comparison frame. A replacement at the same path invalidates it.
    internal func restoreSkyMaskIfValid(
        candidate: SkyMaskComparisonBackup,
        expectedRevision: UInt64,
        expectedIntent: UInt64,
        expectedPhotoID: PhotoID?,
        expectedURL: URL?
    ) async -> Bool {
        guard skyMaskRestoreCandidate?.options == candidate.options else { return false }
        let url = sourceURL
        let identity = await Task.detached {
            url.flatMap(SkyMaskFileIdentity.init)
        }.value
        guard !Task.isCancelled, editRevision == expectedRevision,
              previewIntentVersion == expectedIntent,
              photo?.id == expectedPhotoID, sourceURL == expectedURL,
              skyMaskRestoreCandidate?.options == candidate.options else { return false }
        let consumesBackup = skyMaskComparisonBackup?.options == candidate.options
            && skyMaskComparisonBackup?.version == candidate.version
        let identityMatches: Bool
        if candidate.resolution != nil {
            identityMatches = candidate.sourceIdentity != nil && candidate.sourceIdentity == identity
        } else {
            identityMatches = candidate.sourceIdentity == nil || candidate.sourceIdentity == identity
        }
        guard identityMatches, candidate.resolution != nil || candidate.retryBlocked else {
            clearSkyMaskResult()
            skyMaskRestoreCandidate = nil
            if consumesBackup { skyMaskComparisonBackup = nil }
            skyMaskRetryBlocked = false
            return false
        }
        skyMaskRestoreCandidate = nil
        if consumesBackup { skyMaskComparisonBackup = nil }
        skyMaskDecodeVersion = candidate.version
        skyMaskDecodeIdentity = identity
        skyMaskResolution = candidate.resolution
        skyMaskNeedsIdentityValidation = candidate.resolution != nil
        skyMaskRetryBlocked = candidate.retryBlocked
        skyMaskAvailability = candidate.retryBlocked
            ? .detectionFailed : candidate.resolution?.availability
        skyMaskStrength = 1
        isPreparingSkyModel = false
        isFirstSkyModelPreparation = false
        isResolvingSkyMask = false
        skyMaskAddInFlight = false
        skyMaskInputPending = false
        return true
    }

    private func clearSkyMaskResult() {
        skyMaskTask?.cancel()
        isResolvingSkyMask = false
        skyMaskInputPending = false
        skyMaskFadeTask?.cancel()
        skyMaskTask = nil
        skyMaskFadeTask = nil
        skyMaskCaptureInFlight = false
        skyMaskCaptureID = nil
        skyMaskStrength = 0
        skyMaskDecodeVersion = nil
        skyMaskDecodeIdentity = nil
        skyMaskNeedsIdentityValidation = false
        skyMaskResolution = nil
        skyMaskAvailability = nil
    }
}
