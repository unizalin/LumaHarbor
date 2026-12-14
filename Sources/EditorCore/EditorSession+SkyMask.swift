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
        skyMaskTask?.cancel()
        skyMaskTask = nil
        let store = skyMaskStore
        Task(priority: .utility) { await store.releaseModelCaches() }
    }

    internal func prepareSkyMaskIfNeeded(_ adjustments: PhotoAdjustments) {
        guard skyMaskTask == nil, skyMaskResolution == nil, let input = skyMaskInput,
              LocalAdjustmentRenderer.usesSkyMask(adjustments.localAdjustments)
        else { return }
        let store = skyMaskStore
        skyMaskTask = Task { [weak self] in
            let result = try? await store.resolve(input)
            guard let self, !Task.isCancelled else { return }
            self.skyMaskTask = nil
            guard let result else { return }
            self.skyMaskResolution = result
            self.skyMaskAvailability = result.availability
            if LocalAdjustmentRenderer.usesSkyMask(self.displayedAdjustments.localAdjustments) {
                self.refreshPreview(settleImmediately: false)
            }
        }
    }

    internal func resetSkyMask() {
        skyMaskTask?.cancel()
        skyMaskTask = nil
        skyMaskInput = nil
        skyMaskResolution = nil
        skyMaskAvailability = nil
    }
}
