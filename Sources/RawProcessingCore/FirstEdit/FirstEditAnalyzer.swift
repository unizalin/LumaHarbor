import CoreGraphics
import CoreImage
import CoreML
import CoreVideo
import Foundation
import os
import Vision

public enum FirstEditError: Error, Equatable, Sendable {
    /// The model is missing or failed, or the photo could not be rendered.
    case unavailable
}

/// The photo and the edits to analyze. Automatic layers are ignored, so a
/// second run never builds on the first one.
public struct FirstEditRequest: Sendable {
    public var url: URL
    public var adjustments: PhotoAdjustments

    public init(url: URL, adjustments: PhotoAdjustments) {
        self.url = url
        self.adjustments = adjustments
        self.adjustments.localAdjustments.removeAll(where: FirstEditLayer.isAutomatic)
    }
}

/// The photo without its crop, and the people and vehicles in it. A tap reuses
/// it, so only the tapped place is analyzed again.
public struct FirstEditScene: @unchecked Sendable {
    public let image: CGImage
    public let things: [FirstEditThing]
    /// Whole heads, with hair or hat.
    public let heads: [FirstEditBox]
    /// `nil` when the sky could not be analyzed.
    public let sky: FirstEditSky?

    public init(image: CGImage, things: [FirstEditThing], heads: [FirstEditBox] = [], sky: FirstEditSky? = nil) {
        self.image = image
        self.things = things
        self.heads = heads
        self.sky = sky
    }

    public var frameSize: CGSize { CGSize(width: image.width, height: image.height) }

    /// `degrees` is the turn that levels the photo; the crops belong to the turned photo.
    public func planner(for subjects: [FirstEditSubject], degrees: Double = 0) -> FirstEditCropPlanner {
        FirstEditCropPlanner(subjects: subjects, things: things, heads: heads, frameSize: frameSize, degrees: degrees)
    }

    public func thumbnail(of crop: NormalizedCropRect?) -> CGImage { Self.thumbnail(of: crop, in: image) }

    public static func thumbnail(of crop: NormalizedCropRect?, in image: CGImage) -> CGImage {
        guard let crop else { return image }
        let rect = CGRect(
            x: crop.x * Double(image.width), y: crop.y * Double(image.height),
            width: crop.width * Double(image.width), height: crop.height * Double(image.height)
        )
        // Whole pixels inside the crop, so a turned photo shows no empty corner.
        let left = (rect.minX - 1e-6).rounded(.up), top = (rect.minY - 1e-6).rounded(.up)
        let inside = CGRect(
            x: left, y: top, width: max((rect.maxX + 1e-6).rounded(.down) - left, 1),
            height: max((rect.maxY + 1e-6).rounded(.down) - top, 1)
        )
        return image.cropping(to: inside) ?? image
    }
}

/// Runs only after the user presses the button or taps a subject.
public protocol FirstEditAnalyzing: Sendable {
    /// The horizon of the photo without its crop, or `nil` when none is clear.
    func horizon(for request: FirstEditRequest) async throws -> FirstEditHorizon?
    func clouds(for request: FirstEditRequest) async throws -> FirstEditCloudResult
    func scene(for request: FirstEditRequest) async throws -> FirstEditScene
    /// Positions are shares of the photo without its crop, from the top left.
    func subject(x: Double, y: Double, in scene: FirstEditScene) async throws -> FirstEditSubject
    /// Fails without a sky, because the surroundings must leave it out.
    func emphasis(for subjects: [FirstEditSubject], in scene: FirstEditScene) async throws -> FirstEditEmphasis
}

public struct FirstEditAnalyzer: FirstEditAnalyzing {
    /// One size for every device, so a photo gets the same answer everywhere.
    package static let pixelDimension = 1800

    private let renderer: CoreImagePreviewRenderer
    private let pixelDimension: Int
    private let gridDimension: Int

    public init(renderer: CoreImagePreviewRenderer) {
        self.init(renderer: renderer, pixelDimension: Self.pixelDimension)
    }

    package init(renderer: CoreImagePreviewRenderer, pixelDimension: Int, gridDimension: Int? = nil) {
        self.renderer = renderer
        self.pixelDimension = pixelDimension
        self.gridDimension = gridDimension ?? FirstEditCloudSolver.gridDimension
    }

    private func previewRequest(_ request: FirstEditRequest) -> PreviewRequest {
        PreviewRequest(
            subject: PreviewSubject(UUID()), url: request.url, adjustments: request.adjustments,
            targetPixelDimension: pixelDimension, quality: .high,
            cameraProfileRequest: request.adjustments.rawCameraProfile.requestedName.map {
                RawCameraProfileRequest(sourceName: $0)
            }
        )
    }

    // MARK: - Horizon

    /// Tones do not count, so an edit of the light never changes the answer.
    public func horizon(for request: FirstEditRequest) async throws -> FirstEditHorizon? {
        var plain = PhotoAdjustments()
        plain.geometry = request.adjustments.geometry.withoutCrop
        plain.lensCorrection = request.adjustments.lensCorrection
        plain.rawCameraProfile = request.adjustments.rawCameraProfile
        let image = try await renderer.render(previewRequest(FirstEditRequest(url: request.url, adjustments: plain))).cgImage
        return try await runOffActor(priority: .userInitiated) { try FirstEditHorizonFinder.horizon(in: image) }
    }

    // MARK: - Clouds

    public func clouds(for request: FirstEditRequest) async throws -> FirstEditCloudResult {
        var preview = previewRequest(request)
        preview.capturesFirstEditFrame = true
        preview.capturesSkyMaskInput = true
        var rendered = try await renderer.render(preview)
        guard let input = rendered.skyMaskInput, let decoded = input.preview else { throw FirstEditError.unavailable }
        let sky = try await renderer.skyMaskStore.resolve(input)
        guard !sky.detectorFailed, sky.mask != nil else { throw FirstEditError.unavailable }
        guard sky.availability == .detected else { return .leftAlone(.noSky) }

        preview.capturesSkyMaskInput = false
        if LocalAdjustmentRenderer.usesSkyMask(request.adjustments.localAdjustments) {
            // The user's own sky layers are part of the starting picture.
            preview.skyMask = sky
            rendered = try await renderer.render(preview)
        }
        let first = try await solver(for: rendered, sky: sky, decoded: decoded, adjustments: request.adjustments)
        guard request.adjustments.highlights == 0, first.needsHighlightRecovery else {
            return try await Self.solve(first, highlights: nil)
        }
        let highlights = FirstEditCloudSolver.recoveredHighlights
        preview.adjustments.highlights = highlights
        let recovered = try await renderer.render(preview)
        guard let frame = recovered.firstEditFrame else { throw FirstEditError.unavailable }
        return try await Self.solve(
            FirstEditCloudSolver(frame: frame, shown: first.frame, sky: first.sky), highlights: highlights
        )
    }

    private static func solve(_ solver: FirstEditCloudSolver, highlights: Double?) async throws -> FirstEditCloudResult {
        try await runOffActor(priority: .userInitiated) { try solver.solve(highlights: highlights) }
    }

    private func solver(
        for rendered: PreviewImage, sky: SkyMaskResolution, decoded: CIImage, adjustments: PhotoAdjustments
    ) async throws -> FirstEditCloudSolver {
        guard let frame = rendered.firstEditFrame else { throw FirstEditError.unavailable }
        let input = UncheckedImage(image: decoded), dimension = gridDimension
        return try await runOffActor(priority: .userInitiated) {
            let grid = FirstEditCloudSolver.gridSize(for: frame.sourceSize, dimension: dimension)
            guard let mask = sky.renderMask(
                sourceExtent: input.image.extent, geometry: adjustments.geometry,
                lens: AdjustmentMapping.renderParameters(for: adjustments).lensCorrection, guide: input.image
            ) else { throw FirstEditError.unavailable }
            let bounds = GeometryRenderer.apply(adjustments.geometry, to: input.image).extent
            let values = FirstEditPixels.sample(mask.cropped(to: bounds), width: grid.width, height: grid.height)
            let isSky = (0..<grid.width * grid.height).map { values.values[$0 * 4] >= 0.5 }
            return FirstEditCloudSolver(
                frame: frame, sky: FirstEditSkyGrid(width: grid.width, height: grid.height, isSky: isSky)
            )
        }
    }

    private struct UncheckedImage: @unchecked Sendable { let image: CIImage }

    // MARK: - Subjects

    public func scene(for request: FirstEditRequest) async throws -> FirstEditScene {
        var request = request
        request.adjustments.geometry.crop = nil
        var preview = previewRequest(request)
        preview.capturesSkyMaskInput = true
        var rendered = try await renderer.render(preview)
        var sky: FirstEditSky?
        if let input = rendered.skyMaskInput {
            // The crops work without a sky, so a failure must not stop them.
            let resolution = try? await renderer.skyMaskStore.resolve(input)
            try Task.checkCancellation()
            if let resolution, !resolution.detectorFailed, resolution.mask != nil {
                sky = FirstEditSky(resolution: resolution, decodeVersion: input.decodeVersion)
            }
            if LocalAdjustmentRenderer.usesSkyMask(request.adjustments.localAdjustments) {
                preview.capturesSkyMaskInput = false
                preview.skyMask = resolution
                rendered = try await renderer.render(preview)
            }
        }
        return try await scene(of: rendered.cgImage, sky: sky)
    }

    package func scene(of image: CGImage, sky: FirstEditSky? = nil) async throws -> FirstEditScene {
        let found = try await withFinder(for: image) { finder in
            let things = try finder.things()
            try finder.checkCancellation()
            return (things: things, heads: finder.heads())
        }
        return FirstEditScene(image: image, things: found.things, heads: found.heads, sky: sky)
    }

    public func subject(x: Double, y: Double, in scene: FirstEditScene) async throws -> FirstEditSubject {
        try await withFinder(for: scene.image) { try $0.subject(x: x, y: y, things: scene.things, heads: scene.heads) }
    }

    public func emphasis(for subjects: [FirstEditSubject], in scene: FirstEditScene) async throws -> FirstEditEmphasis {
        guard scene.sky != nil else { throw FirstEditError.unavailable }
        return try await runOffActor(priority: .userInitiated) { FirstEditEmphasis.measure(subjects, in: scene.image) }
    }

    private func withFinder<T: Sendable>(
        for image: CGImage, _ body: @escaping @Sendable (FirstEditSubjectFinder) throws -> T
    ) async throws -> T {
        guard let model = renderer.skyMaskStore.sceneLabelModel else { throw FirstEditError.unavailable }
        let size = model.inputSize
        // The model queue is outside the task, so it needs its own flag.
        let isCancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await model.withLabelSession { read in
                try withoutActuallyEscaping(read) { read in
                    try body(FirstEditSubjectFinder(
                        image: image,
                        readLabels: { try read(Self.modelInput(from: $0, size: size)) },
                        checkCancellation: { if isCancelled.withLock({ $0 }) { throw CancellationError() } }
                    ))
                }
            }
        } onCancel: {
            isCancelled.withLock { $0 = true }
        }
    }

    private static func modelInput(from image: CGImage, size: Int) throws -> SkyModelInput {
        let value = try MLFeatureValue(
            cgImage: image, pixelsWide: size, pixelsHigh: size, pixelFormatType: kCVPixelFormatType_32BGRA,
            options: [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue]
        )
        guard let pixels = value.imageBufferValue else { throw FirstEditError.unavailable }
        return SkyModelInput(pixels: pixels, content: CGRect(x: 0, y: 0, width: size, height: size))
    }
}
