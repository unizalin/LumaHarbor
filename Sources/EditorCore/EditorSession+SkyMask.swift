import Foundation
import RawProcessingCore

extension EditorSession {
    internal func prepareSkyMaskIfNeeded(_ adjustments: PhotoAdjustments) {
        guard skyMaskTask == nil, skyMaskResolution == nil, let input = skyMaskInput,
              LocalAdjustmentRenderer.usesSkyMask(adjustments.localAdjustments)
        else { return }
        let store = (services?.previewRenderer as? CoreImagePreviewRenderer)?.skyMaskStore ?? .shared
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
