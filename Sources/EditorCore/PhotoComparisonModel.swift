import Combine
import CoreGraphics
import Foundation
import PhotoLibraryCore
import RawProcessingCore

/// The sheet keeps the same two photos while the library reloads or filters.
public struct PhotoComparisonSelection: Identifiable, Sendable {
    public let id = UUID()
    public let first: PhotoAsset
    public let second: PhotoAsset

    public init?(selectedIDs: Set<PhotoID>, photos: [PhotoAsset]) {
        guard selectedIDs.count == 2,
              let first = photos.first(where: { selectedIDs.contains($0.id) }),
              let second = photos.first(where: { $0.id != first.id && selectedIDs.contains($0.id) })
        else { return nil }
        self.first = first
        self.second = second
    }
}

/// One scale relative to fit and one pan in normalized image coordinates.
/// Each pane applies its own edge limits for its aspect ratio.
public struct PhotoComparisonViewport: Equatable, Sendable {
    public let scale: CGFloat
    fileprivate let normalizedOffset: CGSize

    fileprivate static let fit = Self(scale: 1, normalizedOffset: .zero)

    public func offset(fittedImage: CGSize, pane: CGSize) -> CGSize {
        let width = fittedImage.width * scale
        let height = fittedImage.height * scale
        return CGSize(
            width: Self.clamp(normalizedOffset.width * width, limit: max(0, (width - pane.width) / 2)),
            height: Self.clamp(normalizedOffset.height * height, limit: max(0, (height - pane.height) / 2))
        )
    }

    fileprivate func applying(
        scale: CGFloat, translation: CGSize, fittedImage: CGSize, pane: CGSize
    ) -> Self {
        let resized = Self(scale: scale, normalizedOffset: normalizedOffset)
        let start = resized.offset(fittedImage: fittedImage, pane: pane)
        let width = fittedImage.width * scale
        let height = fittedImage.height * scale
        return Self(
            scale: scale,
            normalizedOffset: CGSize(
                width: Self.panned(start.width, by: translation.width, image: width, pane: pane.width)
                    ?? normalizedOffset.width,
                height: Self.panned(start.height, by: translation.height, image: height, pane: pane.height)
                    ?? normalizedOffset.height
            )
        )
    }

    private static func panned(_ offset: CGFloat, by delta: CGFloat, image: CGFloat, pane: CGFloat) -> CGFloat? {
        guard delta.isFinite, delta != 0, image > pane, image > 0 else { return nil }
        return clamp(offset + delta, limit: (image - pane) / 2) / image
    }

    private static func clamp(_ offset: CGFloat, limit: CGFloat) -> CGFloat {
        min(max(-limit, offset), limit)
    }
}

@MainActor
public final class PhotoComparisonModel: ObservableObject {
    public static let maximumScale: CGFloat = 5
    @Published public private(set) var viewport: PhotoComparisonViewport = .fit

    public init() {}

    public func zoom(by factor: CGFloat) {
        applyGesture(from: viewport, magnification: factor, translation: .zero, fittedImage: .zero, pane: .zero)
    }

    public func resetZoom() {
        viewport = .fit
    }

    public func applyGesture(
        from baseline: PhotoComparisonViewport,
        magnification: CGFloat,
        translation: CGSize,
        fittedImage: CGSize,
        pane: CGSize
    ) {
        guard magnification.isFinite, magnification > 0 else { return }
        let scale = min(max(baseline.scale * magnification, 1), Self.maximumScale)
        viewport = scale == 1
            ? .fit
            : baseline.applying(scale: scale, translation: translation, fittedImage: fittedImage, pane: pane)
    }
}

/// Gesture values are relative to the start of each recognizer. Keep the
/// pinch's starting scale and the drag's last translation independently.
public struct PhotoComparisonGesture {
    private var magnificationBaseline: CGFloat?
    private var translationBaseline: CGSize = .zero

    public init() {}

    @MainActor
    public mutating func update(
        model: PhotoComparisonModel, magnification: CGFloat?, translation: CGSize?,
        fittedImage: CGSize, pane: CGSize, magnificationEnded: Bool = false
    ) {
        let current = model.viewport
        var factor: CGFloat = 1
        if !magnificationEnded, let magnification, magnification.isFinite, magnification > 0 {
            let baseline = magnificationBaseline ?? current.scale
            magnificationBaseline = baseline
            factor = baseline * magnification / current.scale
        } else {
            // An ending sample can reflect a different set of touches.
            // The displayed scale becomes the baseline of the next pinch.
            magnificationBaseline = nil
        }

        let delta = translation.map {
            CGSize(width: $0.width - translationBaseline.width, height: $0.height - translationBaseline.height)
        } ?? .zero
        translationBaseline = translation ?? .zero

        model.applyGesture(from: current, magnification: factor, translation: delta,
                           fittedImage: fittedImage, pane: pane)
    }
}

/// Converts samples from a touch recognizer that reports cumulative scale.
public struct PhotoComparisonPinch {
    private var scaleAnchor: CGFloat = 1
    private var needsScaleAnchor = false

    public init() {}

    public mutating func magnification(scale: CGFloat, touchCount: Int) -> CGFloat? {
        guard touchCount == 2, scale.isFinite, scale > 0 else {
            needsScaleAnchor = true
            return nil
        }
        if needsScaleAnchor {
            // UIKit can change the cumulative scale as the touches change.
            // The first sample from the restored pair starts at the current zoom.
            scaleAnchor = scale
            needsScaleAnchor = false
        }
        return scale / scaleAnchor
    }
}

public struct PhotoComparisonPreview: Sendable {
    public let image: PreviewImage
    public let geometry: GeometryAdjustments
    public let focusLocation: SonyFocusLocation?
    public let orientation: Int?

    public static func load(
        photo: PhotoAsset,
        url: URL,
        adjustments: PhotoAdjustments,
        targetPixelDimension: Int,
        renderer: any PreviewRendering
    ) async throws -> Self {
        async let focusMetadata = runOffActor(priority: .utility) {
            try Task.checkCancellation()
            let location = SonyFocusLocationCache.shared.focusLocation(for: url)
            // App Copies have no EXIF metadata in their index projection.
            let orientation = photo.metadata.orientation ?? (try? CoreImageRawDecoder().readMetadata(at: url))?.orientation
            return (location, orientation)
        }
        var request = PreviewRequest(
            subject: PreviewSubject(photo.id.rawValue),
            url: url,
            adjustments: adjustments,
            targetPixelDimension: targetPixelDimension,
            quality: .high,
            cameraProfileRequest: adjustments.rawCameraProfile.requestedName.map {
                RawCameraProfileRequest(sourceName: $0)
            }
        )
        let skyStore = (renderer as? CoreImagePreviewRenderer)?.skyMaskStore
        request.capturesSkyMaskInput = skyStore != nil && LocalAdjustmentRenderer.usesSkyMask(adjustments.localAdjustments)
        var image = try await renderer.render(request)
        if let input = image.skyMaskInput, let skyStore {
            let sky = try await skyStore.resolve(input)
            if sky.availability == .detected {
                request.capturesSkyMaskInput = false
                request.skyMask = sky
                image = try await renderer.render(request)
            }
        }
        let (location, orientation) = try await focusMetadata
        return Self(image: image, geometry: adjustments.geometry, focusLocation: location, orientation: orientation)
    }
}
