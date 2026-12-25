import Foundation

extension PreviewRendering {
    /// Renders a photo with all its edits, also those that need the sky, for a
    /// place outside the editor.
    package func renderEdited(
        subject: PreviewSubject, url: URL, adjustments: PhotoAdjustments, targetPixelDimension: Int
    ) async throws -> PreviewImage {
        var request = PreviewRequest(
            subject: subject,
            url: url,
            adjustments: adjustments,
            targetPixelDimension: targetPixelDimension,
            quality: .high,
            cameraProfileRequest: adjustments.rawCameraProfile.requestedName.map {
                RawCameraProfileRequest(sourceName: $0)
            }
        )
        let skyStore = (self as? CoreImagePreviewRenderer)?.skyMaskStore
        request.capturesSkyMaskInput = skyStore != nil && LocalAdjustmentRenderer.usesSkyMask(adjustments.localAdjustments)
        let image = try await render(request)
        guard let input = image.skyMaskInput, let skyStore else { return image }
        let sky = try await skyStore.resolve(input)
        guard sky.availability == .detected else { return image }
        request.capturesSkyMaskInput = false
        request.skyMask = sky
        return try await render(request)
    }
}
