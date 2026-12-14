import Foundation
import RawProcessingCore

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
        if let task = skyMaskTask {
            task.cancel()
            skyMaskTask = nil
            skyMaskAvailability = .sourceUnavailable
        }
        let store = skyMaskStore
        Task(priority: .utility) { await store.releaseModelCaches() }
    }

    internal func prepareSkyMaskIfNeeded(_ adjustments: PhotoAdjustments) {
        guard skyMaskTask == nil, skyMaskResolution == nil, let input = skyMaskInput,
              LocalAdjustmentRenderer.usesSkyMask(adjustments.localAdjustments)
        else { return }
        let store = skyMaskStore
        if skyMaskAvailability != nil { skyMaskAvailability = nil }
        skyMaskTask = Task { [weak self] in
            let result = try? await store.resolve(input)
            guard let self, !Task.isCancelled else { return }
            self.skyMaskTask = nil
            guard let result else {
                self.skyMaskAvailability = .sourceUnavailable
                self.skyMaskStrength = 1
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
        skyMaskTask?.cancel()
        skyMaskFadeTask?.cancel()
        skyMaskTask = nil
        skyMaskFadeTask = nil
        skyMaskStrength = 0
        skyMaskInput = nil
        skyMaskResolution = nil
        skyMaskAvailability = nil
    }
}
