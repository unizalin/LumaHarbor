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
        scale: CGFloat, translation: CGSize, fittedImage: CGSize, pane: CGSize,
        keepPanInPoints: Bool
    ) -> Self {
        let resized = Self(scale: scale, normalizedOffset: normalizedOffset)
        let start = (keepPanInPoints ? self : resized).offset(fittedImage: fittedImage, pane: pane)
        let width = fittedImage.width * scale
        let height = fittedImage.height * scale
        return Self(
            scale: scale,
            normalizedOffset: CGSize(
                width: Self.panned(start.width, by: translation.width, image: width, pane: pane.width,
                                   keepPanInPoints: keepPanInPoints)
                    ?? normalizedOffset.width,
                height: Self.panned(start.height, by: translation.height, image: height, pane: pane.height,
                                    keepPanInPoints: keepPanInPoints)
                    ?? normalizedOffset.height
            )
        )
    }

    private static func panned(
        _ offset: CGFloat, by delta: CGFloat, image: CGFloat, pane: CGFloat, keepPanInPoints: Bool
    ) -> CGFloat? {
        guard delta.isFinite, keepPanInPoints || delta != 0, image > pane, image > 0 else { return nil }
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
        if viewport != .fit { viewport = .fit }
    }

    /// Zooms in so that `point` stays under the finger, or back out.
    public func toggleZoom(at point: CGPoint, fittedImage: CGSize, pane: CGSize) {
        guard viewport == .fit else { return resetZoom() }
        let scale: CGFloat = 2.5
        let translation = CGSize(
            width: (pane.width / 2 - point.x) * (scale - 1), height: (pane.height / 2 - point.y) * (scale - 1)
        )
        applyGesture(from: .fit, magnification: scale, translation: translation, fittedImage: fittedImage, pane: pane)
    }

    public func applyGesture(
        from baseline: PhotoComparisonViewport,
        magnification: CGFloat,
        translation: CGSize,
        fittedImage: CGSize,
        pane: CGSize,
        keepPanInPoints: Bool = false
    ) {
        guard magnification.isFinite, magnification > 0 else { return }
        let scale = min(max(baseline.scale * magnification, 1), Self.maximumScale)
        let next: PhotoComparisonViewport = scale == 1
            ? .fit
            : baseline.applying(scale: scale, translation: translation, fittedImage: fittedImage, pane: pane,
                                keepPanInPoints: keepPanInPoints)
        if viewport != next { viewport = next }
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

/// Rebases zoom and pan whenever the actual set of contacts changes.
public struct PhotoComparisonTouchGesture<TouchID: Hashable> {
    private var previous: [TouchID: CGPoint] = [:]
    private var pinchBaseline: (distance: CGFloat, scale: CGFloat)?

    public init() {}

    @MainActor
    public mutating func update(
        contacts: [TouchID: CGPoint], model: PhotoComparisonModel, fittedImage: CGSize, pane: CGSize
    ) {
        defer { previous = contacts }
        let distance = Self.pinchDistance(contacts)
        // Adding, lifting or replacing a touch changes the centroid and may
        // change the measured span without any drag or pinch movement.
        guard !contacts.isEmpty, contacts.keys == previous.keys else {
            pinchBaseline = distance.map { ($0, model.viewport.scale) }
            return
        }

        let current = model.viewport
        var requestedScale = current.scale
        if let distance {
            let baseline = pinchBaseline ?? (distance, current.scale)
            pinchBaseline = baseline
            requestedScale = baseline.scale * (distance / baseline.distance)
        }
        let before = Self.center(previous)
        let after = Self.center(contacts)
        let delta = CGSize(width: after.x - before.x, height: after.y - before.y)
        guard requestedScale != current.scale || delta != .zero else { return }
        model.applyGesture(from: current, magnification: requestedScale / current.scale, translation: delta,
                           fittedImage: fittedImage, pane: pane, keepPanInPoints: true)
        if let distance, requestedScale < 1 || requestedScale > PhotoComparisonModel.maximumScale {
            pinchBaseline = (distance, model.viewport.scale)
        }
    }

    private static func pinchDistance(_ contacts: [TouchID: CGPoint]) -> CGFloat? {
        guard contacts.count == 2 else { return nil }
        var points = contacts.values.makeIterator()
        guard let first = points.next(), let second = points.next() else { return nil }
        let distance = hypot(first.x - second.x, first.y - second.y)
        return distance > 0 ? distance : nil
    }

    private static func center(_ contacts: [TouchID: CGPoint]) -> CGPoint {
        var center = CGPoint.zero
        for point in contacts.values {
            center.x += point.x
            center.y += point.y
        }
        let count = CGFloat(contacts.count)
        return CGPoint(x: center.x / count, y: center.y / count)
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
