import CoreImage
import ImageIO
import XCTest
@testable import RawProcessingCore

/// W2-1: `.sky` rendering. The sky mask arrives already in the rendered
/// (post-geometry) space; preview and export build it the same way.
final class SkyMaskRenderTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: NSNull()])
    private let extent = CGRect(x: 0, y: 0, width: 48, height: 32)

    // MARK: - Renderer

    func testSkyMaskBrightensOnlyTheSkyRegion() {
        let source = gray(0.4)
        let sky = LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        let output = LocalAdjustmentRenderer.apply([sky], to: source, skyMask: topHalfMask())

        XCTAssertGreaterThan(value(output, x: 20, y: 28), value(source, x: 20, y: 28) + 0.1)
        XCTAssertEqual(value(output, x: 20, y: 3), value(source, x: 20, y: 3), accuracy: 0.002)
    }

    func testMissingSkyMaskLeavesTheImageUnchanged() {
        let source = gray(0.4)
        let sky = LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        let output = LocalAdjustmentRenderer.apply([sky], to: source, skyMask: nil)

        XCTAssertEqual(value(output, x: 20, y: 28), value(source, x: 20, y: 28), accuracy: 0.002)
        XCTAssertEqual(value(output, x: 20, y: 3), value(source, x: 20, y: 3), accuracy: 0.002)
    }

    func testInvertedEmptySkyCoversTheWholeFrame() {
        let source = gray(0.4)
        let sky = LocalAdjustment(kind: .sky, isInverted: true, adjustments: .init(exposure: 1))
        let output = LocalAdjustmentRenderer.apply([sky], to: source, skyMask: nil)
        XCTAssertGreaterThan(value(output, x: 20, y: 3), value(source, x: 20, y: 3) + 0.1)
    }

    func testPendingAndFadingSkyKeepBrushCoverage() {
        let source = gray(0.4)
        let stroke = BrushStroke(points: [BrushPoint(x: 0.5, y: 0.85)], radius: 0.2, feather: 0)
        var brush = LocalAdjustment(kind: .brush, adjustments: .init(exposure: 1))
        brush.geometry = LocalAdjustmentGeometry(brushStrokes: [stroke])
        let brushOnly = LocalAdjustmentRenderer.apply([brush], to: source)
        brush.appendComponent(LocalMaskComponent(kind: .sky, operation: .add))

        let pending = LocalAdjustmentRenderer.apply([brush], to: source, skyMaskStrength: 0)
        let fading = LocalAdjustmentRenderer.apply([brush], to: source, skyMask: topHalfMask(), skyMaskStrength: 0.5)
        let ready = LocalAdjustmentRenderer.apply([brush], to: source, skyMask: topHalfMask())
        for frame in [pending, fading, ready] {
            XCTAssertEqual(value(frame, x: 24, y: 5), value(brushOnly, x: 24, y: 5), accuracy: 0.002)
        }
        let original = value(source, x: 24, y: 28)
        XCTAssertEqual(value(pending, x: 24, y: 28), original, accuracy: 0.002)
        XCTAssertEqual(value(fading, x: 24, y: 28), (original + value(ready, x: 24, y: 28)) / 2, accuracy: 0.002)
    }

    func testInvertedSkyWithNoPixelsMatchesExportAtAnyPreviewStrength() {
        let source = gray(0.4)
        let sky = LocalAdjustment(kind: .sky, isInverted: true, adjustments: .init(exposure: 1))
        let preview = LocalAdjustmentRenderer.apply([sky], to: source, skyMaskStrength: 0)
        let exported = LocalAdjustmentRenderer.apply([sky], to: source)
        XCTAssertEqual(pixels(preview), pixels(exported))
    }

    func testSingleSkyMaskUsesLinearOpacity() {
        let source = gray(0.3)
        var sky = LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        let original = value(source, x: 20, y: 28)
        let full = value(LocalAdjustmentRenderer.apply([sky], to: source, skyMask: topHalfMask()), x: 20, y: 28)
        sky.opacity = 50
        let half = value(LocalAdjustmentRenderer.apply([sky], to: source, skyMask: topHalfMask()), x: 20, y: 28)

        XCTAssertEqual(half, (full + original) / 2, accuracy: 0.01, "D-018 item 6: 50% mixes half")
    }

    func testBrushComponentPaintsSkyWhereNoSkyWasDetected() throws {
        let source = gray(0.4)
        var sky = LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        let stroke = BrushStroke(points: [BrushPoint(x: 0.5, y: 0.85)], radius: 0.2, feather: 0)
        sky.appendComponent(LocalMaskComponent(
            kind: .brush, geometry: LocalAdjustmentGeometry(brushStrokes: [stroke]), operation: .add
        ))

        let output = LocalAdjustmentRenderer.apply([sky], to: source, skyMask: nil)

        XCTAssertGreaterThan(value(output, x: 24, y: 5), value(source, x: 24, y: 5) + 0.1, "brushed area")
        XCTAssertEqual(value(output, x: 24, y: 28), value(source, x: 24, y: 28), accuracy: 0.002, "empty sky")
    }

    func testSkyComponentSubtractsFromAnotherMask() throws {
        let source = gray(0.4)
        var mask = LocalAdjustment(kind: .luminanceRange, adjustments: .init(exposure: 1))
        mask.geometry = LocalAdjustmentGeometry(feather: 0, luminanceMin: 0, luminanceMax: 1)
        mask.appendComponent(LocalMaskComponent(kind: .sky, operation: .subtract))

        let output = LocalAdjustmentRenderer.apply([mask], to: source, skyMask: topHalfMask())

        XCTAssertEqual(value(output, x: 20, y: 28), value(source, x: 20, y: 28), accuracy: 0.01, "sky removed")
        XCTAssertGreaterThan(value(output, x: 20, y: 3), value(source, x: 20, y: 3) + 0.1)
    }

    func testUsesSkyMaskDetectsBaseAndComponents() {
        XCTAssertFalse(LocalAdjustmentRenderer.usesSkyMask([LocalAdjustment(kind: .radialGradient)]))
        XCTAssertTrue(LocalAdjustmentRenderer.usesSkyMask([LocalAdjustment(kind: .sky)]))
        var combined = LocalAdjustment(kind: .brush)
        combined.appendComponent(LocalMaskComponent(kind: .sky))
        XCTAssertTrue(LocalAdjustmentRenderer.usesSkyMask([combined]))
        var disabled = LocalAdjustment(kind: .sky)
        disabled.isEnabled = false
        XCTAssertFalse(LocalAdjustmentRenderer.usesSkyMask([disabled]))
    }

    // MARK: - Preview and export

    func testPreviewAndTIFFExportPlaceFlippedSkyAtUpperRight() async throws {
        var geometry = GeometryAdjustments.neutral
        geometry.flipHorizontal = true
        try await assertPreviewAndExportSkyMask(
            geometry: geometry, expectedSize: extent.size,
            sky: (40, 27), ground: [(7, 27), (40, 4)]
        )
    }

    func testPreviewAndTIFFExportPlaceSkyRelativeToNonzeroCropOrigin() async throws {
        var geometry = GeometryAdjustments.neutral
        // The crop starts at (12, 8) in the 48×32 Core Image extent.
        geometry.crop = NormalizedCropRect(x: 0.25, y: 0.125, width: 0.75, height: 0.625)
        try await assertPreviewAndExportSkyMask(
            geometry: geometry, expectedSize: CGSize(width: 36, height: 20),
            sky: (3, 15), ground: [(18, 15), (3, 2)]
        )
    }

    func testPreviewAndTIFFExportPlaceClockwiseRotatedSkyAtUpperRight() async throws {
        var geometry = GeometryAdjustments.neutral
        geometry.rotationDegrees = 90
        try await assertPreviewAndExportSkyMask(
            geometry: geometry, expectedSize: CGSize(width: 32, height: 48),
            sky: (26, 40), ground: [(4, 40), (26, 7)]
        )
    }

    func testTIFFExportDetectsSkyAfterPreviewMaterializationExceedsCacheBudget() async throws {
        try await assertPreviewAndExportSkyMask(
            geometry: .neutral, expectedSize: extent.size,
            sky: (7, 27), ground: [(40, 27), (7, 4)], startWithOversizedPreview: true
        )
    }

    private func assertPreviewAndExportSkyMask(
        geometry: GeometryAdjustments, expectedSize: CGSize,
        sky: (x: Int, y: Int), ground: [(x: Int, y: Int)], startWithOversizedPreview: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("S1.dng")
        try Data([0]).write(to: sourceURL)
        // Rows are top down. Only the upper-left quadrant contains sky.
        let mask = SkyCoarseMask(width: 4, height: 4, pixels: [
            255, 255, 0, 0,
            255, 255, 0, 0,
              0,   0, 0, 0,
              0,   0, 0, 0
        ])
        let source = FakeSkySource(masks: ["S1.dng": mask], requiresPreview: true)
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source])
        let decoder = SyntheticRawDecoder(pixelSize: extent.size, contentImage: gray(0.4))
        var adjustments = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, opacity: 70, adjustments: .init(exposure: 1))
        ])
        adjustments.geometry = geometry

        let renderer = CoreImagePreviewRenderer(decoder: decoder, skyMaskStore: store)
        var request = PreviewRequest(
            subject: PreviewSubject(UUID()), url: sourceURL, adjustments: adjustments, targetPixelDimension: 48, quality: .interactive
        )
        let exporter = PhotoExporter(decoder: decoder, skyMaskStore: store)
        let exportRequest = ExportRequest(
            sourceURL: sourceURL, adjustments: adjustments, destinationDirectory: directory,
            baseFilename: "S1", format: .tiff, bitDepth: .eightBit
        )
        request.capturesSkyMaskInput = true
        let initialExport: ExportOutcome?
        if startWithOversizedPreview {
            let tinyRenderer = CoreImagePreviewRenderer(
                decoder: decoder, brushRenderObserverFactory: { nil },
                decodedPreviewCache: DecodedPreviewCache(maxBytes: 1), skyMaskStore: store
            )
            let preview = try await tinyRenderer.render(request)
            let input = try XCTUnwrap(preview.skyMaskInput)
            XCTAssertNil(input.preview)
            let unavailable = try await store.resolve(input)
            XCTAssertEqual(unavailable.availability, .sourceUnavailable)
            initialExport = try await exporter.export(exportRequest)
        } else {
            initialExport = nil
        }
        let first = try await renderer.render(request)
        let input = try XCTUnwrap(first.skyMaskInput)
        request.capturesSkyMaskInput = false
        request.skyMask = try await store.resolve(input)
        let preview = try await renderer.render(request)
        var neutral = PhotoAdjustments.neutral
        neutral.geometry = geometry
        let baseline = try await renderer.render(PreviewRequest(
            subject: PreviewSubject(UUID()), url: sourceURL, adjustments: neutral, targetPixelDimension: 48, quality: .full
        ))
        let exported: ExportOutcome
        if let initialExport { exported = initialExport }
        else { exported = try await exporter.export(exportRequest) }
        XCTAssertEqual(source.calls, startWithOversizedPreview ? 2 : 1, "preview and export share the definitive mask")
        let tiff = try XCTUnwrap(CGImageSourceCreateWithURL(exported.url as CFURL, nil))
        let tiffImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(tiff, 0, nil))

        let previewImage = CIImage(cgImage: preview.cgImage)
        let baselineImage = CIImage(cgImage: baseline.cgImage)
        XCTAssertEqual(preview.pixelSize, expectedSize, file: file, line: line)
        XCTAssertEqual(CGSize(width: tiffImage.width, height: tiffImage.height), expectedSize, file: file, line: line)
        let previewPixels = pixels(previewImage)
        XCTAssertLessThanOrEqual(
            zip(previewPixels, pixels(CIImage(cgImage: tiffImage))).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1,
            "TIFF and preview match at every pixel", file: file, line: line
        )
        XCTAssertGreaterThan(
            value(previewImage, x: sky.x, y: sky.y), value(baselineImage, x: sky.x, y: sky.y) + 0.05,
            "sky at \(sky) should brighten", file: file, line: line
        )
        for point in ground {
            XCTAssertEqual(
                value(previewImage, x: point.x, y: point.y), value(baselineImage, x: point.x, y: point.y),
                accuracy: 0.004, "ground at \(point) should keep its brightness", file: file, line: line
            )
        }
    }

    func testPreviewWithoutAnySkySourceMatchesNeutralRender() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("A1.ARW")
        try Data([0]).write(to: sourceURL)
        let store = SkyMaskStore(cacheDirectory: nil, sources: [FakeSkySource(masks: [:])])
        let decoder = SyntheticRawDecoder(pixelSize: extent.size, contentImage: gray(0.4))
        let renderer = CoreImagePreviewRenderer(decoder: decoder, skyMaskStore: store)

        let sky = try await renderer.render(PreviewRequest(
            subject: PreviewSubject(UUID()), url: sourceURL,
            adjustments: PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))]),
            targetPixelDimension: 48, quality: .full
        ))
        let neutral = try await renderer.render(PreviewRequest(
            subject: PreviewSubject(UUID()), url: sourceURL, adjustments: .neutral, targetPixelDimension: 48, quality: .full
        ))
        XCTAssertEqual(pixels(CIImage(cgImage: sky.cgImage)), pixels(CIImage(cgImage: neutral.cgImage)))
    }

    // MARK: - Helpers

    private func gray(_ level: CGFloat) -> CIImage {
        CIImage(color: CIColor(red: level, green: level, blue: level)).cropped(to: extent)
    }

    /// White in the top half of the frame (Core Image y-up).
    private func topHalfMask() -> CIImage {
        CIImage(color: .white).cropped(to: CGRect(x: 0, y: extent.height / 2, width: extent.width, height: extent.height / 2))
            .composited(over: CIImage(color: .black).cropped(to: extent))
    }

    private func value(_ image: CIImage, x: Int, y: Int) -> Float {
        var output = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &output, rowBytes: 16,
                       bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return output[0]
    }

    private func pixels(_ image: CIImage) -> [UInt8] {
        let stride = Int(image.extent.width) * 4
        var output = [UInt8](repeating: 0, count: stride * Int(image.extent.height))
        context.render(image, toBitmap: &output, rowBytes: stride, bounds: image.extent, format: .RGBA8, colorSpace: nil)
        return output
    }
}
