import Foundation
import CoreImage
import CoreGraphics
import XCTest
@testable import RawProcessingCore

final class PreviewExportRecipeParityTests: XCTestCase {
    private func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return bytes }
        context.draw(image, in: CGRect(
            x: -CGFloat(x), y: -(CGFloat(image.height) - CGFloat(y) - 1),
            width: CGFloat(image.width), height: CGFloat(image.height)
        ))
        return bytes
    }

    func testHorizontalGradientPreviewMatchesLosslessExport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("S1.ARW")
        try Data(repeating: 0x44, count: 64).write(to: source)

        let size = CGSize(width: 2048, height: 1024)
        let extent = CGRect(origin: .zero, size: size)
        let right = extent.divided(atDistance: extent.width * 0.75, from: .minXEdge).remainder
        let base = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: extent)
        let highlight = CIImage(color: CIColor(red: 0.85, green: 0.85, blue: 0.85)).cropped(to: right)
        let decoder = SyntheticRawDecoder(pixelSize: size, contentImage: highlight.composited(over: base))
        let renderer = CoreImagePreviewRenderer(decoder: decoder)
        var adjustments = PhotoAdjustments.neutral
        adjustments.localAdjustments = [LocalAdjustment(kind: .linearGradient, adjustments: .init(exposure: -2))]

        let preview = try await renderer.render(
            PreviewRequest(subject: PreviewSubject(UUID()), url: source, adjustments: adjustments,
                           targetPixelDimension: Int(size.width), quality: .full)
        )
        let outcome = try await PhotoExporter(decoder: decoder).export(
            ExportRequest(sourceURL: source, adjustments: adjustments,
                          destinationDirectory: root, baseFilename: "S2", format: .png)
        )
        let exported = try ImageRenderService().makeCGImage(XCTUnwrap(CIImage(contentsOf: outcome.url)))
        XCTAssertEqual(preview.pixelSize, outcome.pixelSize)

        var maximumChannelDifference = 0
        for y in [128, 512, 896] {
            for x in [127, 1023, 1535, 1536, 1920] {
                let previewPixel = pixel(preview.cgImage, x: x, y: y)
                let exportPixel = pixel(exported, x: x, y: y)
                let difference = zip(previewPixel, exportPixel).map { abs(Int($0) - Int($1)) }.max()!
                maximumChannelDifference = max(maximumChannelDifference, difference)
            }
        }
        print("F2 preview/PNG maximum channel difference=\(maximumChannelDifference)")
        XCTAssertLessThanOrEqual(maximumChannelDifference, 1)
        for x in [127, 1920] {
            XCTAssertGreaterThan(Int(pixel(preview.cgImage, x: x, y: 896)[0]),
                                 Int(pixel(preview.cgImage, x: x, y: 128)[0]) + 20)
        }
    }

    /// D-059: an inverted single mask must reach the preview and the export.
    func testInvertedSingleMaskPreviewMatchesLosslessExport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("S1.ARW")
        try Data(repeating: 0x44, count: 64).write(to: source)

        let size = CGSize(width: 512, height: 256)
        let gray = CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6)).cropped(to: CGRect(origin: .zero, size: size))
        let decoder = SyntheticRawDecoder(pixelSize: size, contentImage: gray)
        let points = [(8, 128), (150, 128), (256, 128), (362, 128), (504, 128)]
        let masks: [(kind: LocalAdjustmentKind, geometry: LocalAdjustmentGeometry, changed: Int, kept: Int)] = [
            (.radialGradient, .init(x: 0.5, y: 0.5, radius: 0.6, feather: 60), 0, 2),
            (.linearGradient, .init(x: 0.5, y: 0.5, angleDegrees: 0, range: 0.4, feather: 20), 0, 4),
            (.brush, .init(x: 0.5, y: 0.5, radius: 0.6, feather: 60), 0, 2),
        ]
        for mask in masks {
            var adjustments = PhotoAdjustments.neutral
            adjustments.localAdjustments = [LocalAdjustment(
                kind: mask.kind, isInverted: true, geometry: mask.geometry, adjustments: .init(exposure: -2)
            )]
            let preview = try await CoreImagePreviewRenderer(decoder: decoder).render(
                PreviewRequest(subject: PreviewSubject(UUID()), url: source, adjustments: adjustments,
                               targetPixelDimension: Int(size.width), quality: .full)
            )
            let outcome = try await PhotoExporter(decoder: decoder).export(
                ExportRequest(sourceURL: source, adjustments: adjustments,
                              destinationDirectory: root, baseFilename: mask.kind.rawValue, format: .png)
            )
            let exported = try ImageRenderService().makeCGImage(XCTUnwrap(CIImage(contentsOf: outcome.url)))
            XCTAssertEqual(preview.pixelSize, outcome.pixelSize)
            for (x, y) in points {
                let difference = zip(pixel(preview.cgImage, x: x, y: y), pixel(exported, x: x, y: y))
                    .map { abs(Int($0) - Int($1)) }.max()!
                XCTAssertLessThanOrEqual(difference, 1, "\(mask.kind) at \(x)")
            }
            let changed = points[mask.changed], kept = points[mask.kept]
            XCTAssertGreaterThan(Int(pixel(exported, x: kept.0, y: kept.1)[0]),
                                 Int(pixel(exported, x: changed.0, y: changed.1)[0]) + 20, "\(mask.kind)")
        }
    }

    func testPreviewAndExportReceiveTheSameFullQualityRecipe() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("RecipeParity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("DSC0001.ARW")
        try Data(repeating: 0x44, count: 64).write(to: source)
        var adjustments = PhotoAdjustments.neutral
        adjustments.rawRenderingCompatibility = .adobeProcess2012V1
        adjustments.lensCorrection = LensCorrectionAdjustments(mode: .automatic)
        adjustments.brushMasks = [
            BrushMask(
                strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.3, y: 0.35)], size: 0.2)],
                adjustments: BrushMaskPatch(exposure: 1)
            ),
            BrushMask(
                strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.7, y: 0.65)], size: 0.2)],
                adjustments: BrushMaskPatch(exposure: -1)
            )
        ]

        let decoder = SyntheticRawDecoder()
        let preview = try await CoreImagePreviewRenderer(decoder: decoder).render(
            PreviewRequest(
                subject: PreviewSubject(UUID()),
                url: source,
                adjustments: adjustments,
                targetPixelDimension: 64,
                quality: .full
            )
        )
        let outcome = try await PhotoExporter(decoder: decoder).export(
            ExportRequest(
                sourceURL: source,
                adjustments: adjustments,
                destinationDirectory: root,
                baseFilename: "output",
                format: .jpeg
            )
        )

        XCTAssertEqual(preview.rawRenderRecipe, outcome.rawRenderRecipe)
        XCTAssertEqual(preview.rawRenderRecipe?.policy, .adobeProcess2012V1)
        XCTAssertEqual(preview.rawRenderRecipe?.effectivePolicy, .native)
        XCTAssertEqual(preview.pixelSize, outcome.pixelSize)
        let exportedImage = try XCTUnwrap(CIImage(contentsOf: outcome.url))
        XCTAssertEqual(exportedImage.extent.size, preview.pixelSize)
        let exportedCG = try ImageRenderService().makeCGImage(exportedImage)
        XCTAssertEqual(exportedCG.width, preview.cgImage.width)
        XCTAssertEqual(exportedCG.height, preview.cgImage.height)
        var unbrushed = adjustments
        unbrushed.brushMasks = []
        let baseline = try await CoreImagePreviewRenderer(decoder: decoder).render(
            PreviewRequest(subject: PreviewSubject(UUID()), url: source, adjustments: unbrushed,
                           targetPixelDimension: 64, quality: .full)
        )
        let brushCenters = [(20, 17), (45, 31)]
        for point in brushCenters {
            let previewPixel = pixel(preview.cgImage, x: point.0, y: point.1)
            let exportPixel = pixel(exportedCG, x: point.0, y: point.1)
            let baselinePixel = pixel(baseline.cgImage, x: point.0, y: point.1)
            XCTAssertLessThanOrEqual(abs(Int(previewPixel[0]) - Int(exportPixel[0])), 25)
            XCTAssertLessThanOrEqual(abs(Int(previewPixel[1]) - Int(exportPixel[1])), 25)
            XCTAssertLessThanOrEqual(abs(Int(previewPixel[2]) - Int(exportPixel[2])), 25)
            XCTAssertGreaterThan(abs(Int(previewPixel[0]) - Int(baselinePixel[0])), 4,
                                 "brush center \(point) must differ from unbrushed baseline")
        }
        XCTAssertEqual(
            preview.rawRenderRecipe?.workingColorSpaceID,
            RawWorkingColorSpaceID.nativeExtendedLinearSRGBV1.rawValue
        )
    }
}
