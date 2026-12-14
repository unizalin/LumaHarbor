import Foundation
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

extension EditorSession {
    private var skyMaskStore: SkyMaskStore {
        (services?.previewRenderer as? CoreImagePreviewRenderer)?.skyMaskStore ?? .shared
    }

    internal func startSkyModelPrewarm() {
        guard skyModelPrewarmTask == nil else { return }
        let store = skyMaskStore
        skyModelPrewarmTask = Task(priority: .utility) { [weak self] in
            await store.prewarmModel { [weak self] preparing in
                await self?.showSkyModelProgress(preparing)
            }
            guard !Task.isCancelled else { return }
            self?.skyModelPrewarmTask = nil
        }
    }

    private func showSkyModelProgress(_ preparing: Bool) {
        guard !Task.isCancelled else { return }
        isPreparingSkyModel = preparing
    }

    public func releaseSkyModelForMemoryPressure() {
        skyModelPrewarmTask?.cancel()
        skyModelPrewarmTask = nil
        isPreparingSkyModel = false
        skyMaskRetryBlocked = true
        if skyMaskResolution == nil, LocalAdjustmentRenderer.usesSkyMask(displayedAdjustments.localAdjustments) {
            markSkyMaskUnavailable()
        }
        let store = skyMaskStore
        Task(priority: .utility) { await store.releaseModelCaches() }
    }

    internal func configureSkyMask(for request: inout PreviewRequest) {
        guard LocalAdjustmentRenderer.usesSkyMask(request.adjustments.localAdjustments) else {
            if skyMaskDecodeOptions != nil { clearSkyMaskResult() }
            skyMaskDecodeOptions = nil
            return
        }
        let options = SkyMaskDecodeOptions(request.adjustments)
        if skyMaskDecodeOptions != options {
            clearSkyMaskResult()
            skyMaskDecodeOptions = options
        }
        if skyMaskRetryBlocked, skyMaskResolution == nil {
            if skyMaskAvailability != .sourceUnavailable { skyMaskAvailability = .sourceUnavailable }
            skyMaskStrength = 1
        }
        request.capturesSkyMaskInput = !skyMaskRetryBlocked && skyMaskTask == nil && skyMaskResolution == nil
        request.skyMask = skyMaskResolution
        request.skyMaskStrength = skyMaskStrength
    }

    internal func acceptSkyMaskInput(from frame: PreviewImage, for request: PreviewRequest) {
        guard !skyMaskRetryBlocked, let options = skyMaskDecodeOptions,
              SkyMaskDecodeOptions(request.adjustments) == options,
              SkyMaskDecodeOptions(displayedAdjustments) == options,
              LocalAdjustmentRenderer.usesSkyMask(displayedAdjustments.localAdjustments),
              let recipe = frame.rawRenderRecipe else { return }
        let version = SkyMaskSourceRequest.decodeVersion(for: recipe)
        if let previous = skyMaskDecodeVersion, previous != version {
            clearSkyMaskResult()
            // This frame may have used the older resolution. Capture a new
            // source on the next render if this frame did not carry one.
            if frame.skyMaskInput == nil {
                refreshPreview(settleImmediately: false)
                return
            }
        }
        guard skyMaskTask == nil, skyMaskResolution == nil, let input = frame.skyMaskInput,
              input.url == sourceURL, input.decodeVersion == version else { return }
        skyMaskDecodeVersion = version
        let store = skyMaskStore
        skyMaskTask = Task { [weak self] in
            let result = try? await store.resolve(input)
            guard let self, !Task.isCancelled else { return }
            self.skyMaskTask = nil
            guard let result, result.availability != .sourceUnavailable else {
                self.skyMaskRetryBlocked = true
                self.markSkyMaskUnavailable()
                return
            }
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

    private func markSkyMaskUnavailable() {
        skyMaskTask?.cancel()
        skyMaskTask = nil
        skyMaskAvailability = .sourceUnavailable
        skyMaskStrength = 1
        refreshPreview(settleImmediately: false)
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
    }

    private func clearSkyMaskResult() {
        skyMaskTask?.cancel()
        skyMaskFadeTask?.cancel()
        skyMaskTask = nil
        skyMaskFadeTask = nil
        skyMaskStrength = 0
        skyMaskDecodeVersion = nil
        skyMaskResolution = nil
        skyMaskAvailability = nil
    }
}
