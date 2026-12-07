import CoreImage
import ImageIO
import XCTest
@testable import RawProcessingCore

final class LocalMaskCombinationTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: NSNull()])
    private let bounds = CGRect(x: 9, y: 7, width: 48, height: 48)

    func testOperationsOnSoftMaskPixels() throws {
        let a = gray(0.6, in: bounds)
        let b = gray(0.4, in: bounds)

        for (operation, expected): (LocalMaskOperation, Float) in [
            (.add, 0.6), (.subtract, 0.36), (.intersect, 0.24)
        ] {
            let output = try XCTUnwrap(LocalAdjustmentRenderer.combine(a, b, using: operation, extent: bounds))
            XCTAssertEqual(output.extent, bounds)
            XCTAssertEqual(pixel(output, x: 10, y: 10), expected, accuracy: 0.002)
        }

        let largerRight = try XCTUnwrap(LocalAdjustmentRenderer.combine(b, a, using: .add, extent: bounds))
        XCTAssertEqual(pixel(largerRight, x: 10, y: 10), 0.6, accuracy: 0.002)

        let outOfRange = try XCTUnwrap(LocalAdjustmentRenderer.combine(
            gray(1.5, in: bounds), gray(-0.5, in: bounds), using: .subtract, extent: bounds
        ))
        XCTAssertEqual(pixel(outOfRange, x: 10, y: 10), 1, accuracy: 0.002)
    }

    func testGradientIntersectLuminanceVanishesOutsideEitherMask() throws {
        let source = splitImage(in: bounds)
        let mask = try XCTUnwrap(LocalAdjustmentRenderer.combinedMask(for: adjustment(), in: source))

        XCTAssertEqual(mask.extent, bounds)
        XCTAssertEqual(pixel(mask, x: 15, y: 13), 0, accuracy: 0.002, "outside gradient only")
        XCTAssertEqual(pixel(mask, x: 48, y: 48), 0, accuracy: 0.002, "outside luminance range only")
        XCTAssertGreaterThan(pixel(mask, x: 48, y: 13), 0.95, "inside both masks")
    }

    func testComponentOrderAndInversion() throws {
        let source = splitImage(in: bounds)
        var edit = adjustment()
        let inverseGradient = LocalMaskComponent(
            kind: .linearGradient, geometry: edit.geometry, isInverted: true, operation: .add
        )
        let components = try XCTUnwrap(edit.components)
        edit.components = components + [inverseGradient]
        let addedLast = try XCTUnwrap(LocalAdjustmentRenderer.combinedMask(for: edit, in: source))
        edit.components = [components[0], inverseGradient, components[1]]
        let intersectedLast = try XCTUnwrap(LocalAdjustmentRenderer.combinedMask(for: edit, in: source))

        XCTAssertGreaterThan(pixel(addedLast, x: 15, y: 48), 0.95)
        XCTAssertEqual(pixel(intersectedLast, x: 15, y: 48), 0, accuracy: 0.002)
        XCTAssertGreaterThan(pixel(intersectedLast, x: 15, y: 13), 0.95)
    }

    func testRemovingBasePromotesNextMaskAndRemovingLastDeletesAdjustment() throws {
        let original = adjustment()
        let base = try XCTUnwrap(original.components?.first)
        let remaining = try XCTUnwrap(original.components?.last)
        let result = [original].removingMaskComponent(base.id, from: original.id)
        let edited = try XCTUnwrap(result.first)
        XCTAssertEqual(edited.id, original.id)
        XCTAssertEqual(edited.kind, .luminanceRange)
        XCTAssertEqual(edited.geometry, remaining.geometry)
        XCTAssertEqual(edited.components?.first?.operation, .add)
        XCTAssertEqual(edited.adjustments, original.adjustments)
        XCTAssertTrue(result.removingMaskComponent(remaining.id, from: original.id).isEmpty)
    }

    func testPreviewAndTIFFExportRenderSameCombinedMask() async throws {
        let extent = CGRect(origin: .zero, size: bounds.size)
        let source = splitImage(in: extent)
        let decoder = SyntheticRawDecoder(pixelSize: extent.size, contentImage: source)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("S1")
        try Data([0]).write(to: sourceURL)
        let adjustments = PhotoAdjustments(localAdjustments: [adjustment()])

        let previewRenderer = CoreImagePreviewRenderer(decoder: decoder)
        let preview = try await previewRenderer.render(PreviewRequest(
            subject: PreviewSubject(UUID()), url: sourceURL, adjustments: adjustments, targetPixelDimension: 48, quality: .full
        ))
        let baseline = try await previewRenderer.render(PreviewRequest(
            subject: PreviewSubject(UUID()), url: sourceURL, adjustments: .neutral, targetPixelDimension: 48, quality: .full
        ))
        let exported = try await PhotoExporter(decoder: decoder).export(ExportRequest(
            sourceURL: sourceURL, adjustments: adjustments, destinationDirectory: directory,
            baseFilename: "S1", format: .tiff, bitDepth: .eightBit
        ))
        let tiff = try XCTUnwrap(CGImageSourceCreateWithURL(exported.url as CFURL, nil))
        let tiffImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(tiff, 0, nil))

        let previewImage = CIImage(cgImage: preview.cgImage)
        let previewPixels = pixels(previewImage)
        let exportedPixels = pixels(CIImage(cgImage: tiffImage))
        let baselinePixels = pixels(CIImage(cgImage: baseline.cgImage))
        XCTAssertEqual(previewImage.extent, extent)
        XCTAssertEqual(tiffImage.width, preview.cgImage.width)
        XCTAssertEqual(tiffImage.height, preview.cgImage.height)
        XCTAssertLessThanOrEqual(zip(previewPixels, exportedPixels).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1)
        XCTAssertEqual(pixel(previewImage, x: 5, y: 5), pixel(CIImage(cgImage: baseline.cgImage), x: 5, y: 5))
        XCTAssertGreaterThan(zip(previewPixels, baselinePixels).filter { $0 != $1 }.count, 100)
    }

    private func adjustment() -> LocalAdjustment {
        LocalAdjustment(
            kind: .linearGradient,
            adjustments: LocalAdjustmentPatch(exposure: 1),
            components: [
                LocalMaskComponent(
                    kind: .linearGradient, geometry: LocalAdjustmentGeometry(range: 0.1, feather: 0),
                    operation: .subtract
                ),
                LocalMaskComponent(
                    kind: .luminanceRange, geometry: LocalAdjustmentGeometry(feather: 0, luminanceMin: 0.05, luminanceMax: 0.6),
                    operation: .intersect
                )
            ]
        )
    }

    private func gray(_ value: CGFloat, in extent: CGRect) -> CIImage {
        CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: extent)
    }

    private func splitImage(in extent: CGRect) -> CIImage {
        gray(0.4, in: extent.divided(atDistance: extent.height / 2, from: .minYEdge).slice)
            .composited(over: gray(0.9, in: extent))
    }

    private func pixel(_ image: CIImage, x: Int, y: Int) -> Float {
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
