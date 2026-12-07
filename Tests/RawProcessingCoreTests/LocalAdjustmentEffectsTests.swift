import CoreImage
import ImageIO
import XCTest
@testable import RawProcessingCore

final class LocalAdjustmentEffectsTests: XCTestCase {
    private let linearSRGB = ImageRenderService.workingColorSpace
    private let bounds = CGRect(x: 0, y: 0, width: 48, height: 48)

    func testUnsetAndZeroEffectsArePassthroughs() {
        let source = texturedImage()
        for patch in [
            LocalAdjustmentPatch(),
            LocalAdjustmentPatch(
                colorOverlay: LocalColorOverlay(hue: 250, saturation: 0),
                clarity: 0, dehaze: 0, sharpness: 0, noiseReduction: 0
            )
        ] {
            XCTAssertTrue(LocalAdjustmentRenderer.apply([gradient(patch)], to: source) === source)
        }
    }

    func testSwatchPreservesLinearLuminanceAndBlendsBySaturation() throws {
        for workingSpace in [RawWorkingColorSpaceID.nativeExtendedLinearSRGBV1, .adobeCompatibleLinearWideGamutV1] {
            let context = CIContext(options: [.workingColorSpace: RawColorSpaceCatalog.workingColorSpace(for: workingSpace)])
            for level in [0.03, 0.35, 0.88, 1.2] {
                let color = try XCTUnwrap(CIColor(red: level, green: level, blue: level, colorSpace: linearSRGB))
                let source = CIImage(color: color).cropped(to: bounds)
                let original = pixel(source, x: 42, context: context)
                func rendered(_ saturation: Double, x: Int) -> [Float] {
                    let patch = LocalAdjustmentPatch(colorOverlay: LocalColorOverlay(hue: 240, saturation: saturation))
                    let tinted = LocalAdjustmentRenderer.apply([gradient(patch)], to: source)
                    return pixel(tinted, x: x, context: context)
                }

                let full = rendered(1, x: 42)
                let half = rendered(0.5, x: 42)
                XCTAssertEqual(luminance(full), luminance(original), accuracy: 0.002)
                XCTAssertEqual(luminance(half), luminance(original), accuracy: 0.002)
                XCTAssertGreaterThan(full[2] - full[0], 0.03)
                XCTAssertEqual(full[3], original[3], accuracy: 0.001)
                for channel in 0..<3 {
                    XCTAssertEqual(half[channel], (original[channel] + full[channel]) / 2, accuracy: 0.002)
                }
                XCTAssertEqual(rendered(1, x: 5), pixel(source, x: 5, context: context))
            }
        }
    }

    func testSwatchPreservesLuminanceAndAlphaThroughTheFeatherAndWrapsHue() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let color = try XCTUnwrap(CIColor(red: 0.2, green: 0.55, blue: 0.3, alpha: 0.7, colorSpace: linearSRGB))
        let source = CIImage(color: color).cropped(to: bounds)
        func rendered(hue: Double) -> CIImage {
            let patch = LocalAdjustmentPatch(colorOverlay: LocalColorOverlay(hue: hue, saturation: 1))
            return LocalAdjustmentRenderer.apply([gradient(patch)], to: source)
        }

        let red = rendered(hue: 0)
        let wrapped = rendered(hue: 360)
        for x in [24, 42] {
            let original = pixel(source, x: x, context: context)
            let tinted = pixel(red, x: x, context: context)
            XCTAssertEqual(luminance(tinted), luminance(original), accuracy: 0.002)
            XCTAssertEqual(tinted[3], original[3], accuracy: 0.002)
            for (channel, wrappedChannel) in zip(tinted, pixel(wrapped, x: x, context: context)) {
                XCTAssertEqual(channel, wrappedChannel, accuracy: 0.002)
            }
        }
        let middle = pixel(red, x: 24, context: context)
        let fullyTinted = pixel(red, x: 42, context: context)
        XCTAssertGreaterThan(middle[0], pixel(source, x: 24, context: context)[0])
        XCTAssertLessThan(middle[0], fullyTinted[0])
        XCTAssertGreaterThan(fullyTinted[0], fullyTinted[1])
    }

    func testEachDetailEffectUsesTheGlobalImplementationAtPreviewScale() {
        let source = texturedImage()
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let samples: [(LocalAdjustmentPatch, PhotoAdjustments)] = [
            (.init(clarity: 100), .init(presence: .init(clarity: 100))),
            (.init(dehaze: 100), .init(presence: .init(dehaze: 100))),
            (.init(sharpness: 150), .init(sharpening: .init(amount: 150))),
            (.init(noiseReduction: 100), .init(noiseReduction: .init(luminanceAmount: 100, colorAmount: 100)))
        ]

        for (patch, global) in samples {
            let local = LocalAdjustmentRenderer.apply([gradient(patch)], to: source, scaleFactor: 0.5)
            let expected = AdjustmentPipeline().apply(global, to: source, scaleFactor: 0.5)
            XCTAssertEqual(local.extent, source.extent)
            var maximumDifferenceFromSource: Float = 0
            for x in 34...42 {
                let original = pixel(source, x: x, context: context)
                let adjusted = pixel(local, x: x, context: context)
                let expectedPixel = pixel(expected, x: x, context: context)
                for channel in 0..<3 {
                    XCTAssertEqual(adjusted[channel], expectedPixel[channel], accuracy: 0.002)
                    maximumDifferenceFromSource = max(maximumDifferenceFromSource, abs(adjusted[channel] - original[channel]))
                }
            }
            XCTAssertGreaterThan(maximumDifferenceFromSource, 0.003, "\(patch)")
            // The masked graph may be evaluated at half precision even at zero mask weight.
            let outside = pixel(local, x: 5, context: context)
            for (channel, original) in zip(outside, pixel(source, x: 5, context: context)) {
                XCTAssertEqual(channel, original, accuracy: 0.0003)
            }
        }
    }

    func testPreviewAndTIFFExportMatchForAllNewEffects() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("S1")
        try Data([0]).write(to: sourceURL)

        var local = gradient(LocalAdjustmentPatch(
            colorOverlay: LocalColorOverlay(hue: 32, saturation: 0.65),
            clarity: 30, dehaze: 40, sharpness: 50, noiseReduction: 25
        ))
        local.appendComponent(LocalMaskComponent(
            kind: .radialGradient, geometry: LocalAdjustmentGeometry(radius: 0.15), operation: .subtract
        ))
        let adjustments = PhotoAdjustments(localAdjustments: [local])
        let decoder = SyntheticRawDecoder(pixelSize: bounds.size, contentImage: texturedImage())
        let renderer = CoreImagePreviewRenderer(decoder: decoder)
        let preview = try await renderer.render(PreviewRequest(
            subject: PreviewSubject(UUID()), url: sourceURL, adjustments: adjustments, targetPixelDimension: 48, quality: .full
        ))
        let baseline = try await renderer.render(PreviewRequest(
            subject: PreviewSubject(UUID()), url: sourceURL, adjustments: .neutral, targetPixelDimension: 48, quality: .full
        ))
        let exported = try await PhotoExporter(decoder: decoder).export(ExportRequest(
            sourceURL: sourceURL, adjustments: adjustments, destinationDirectory: directory,
            baseFilename: "S1", format: .tiff, bitDepth: .eightBit
        ))
        let tiff = try XCTUnwrap(CGImageSourceCreateWithURL(exported.url as CFURL, nil))
        let tiffImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(tiff, 0, nil))

        XCTAssertEqual(preview.cgImage.width, tiffImage.width)
        XCTAssertEqual(preview.cgImage.height, tiffImage.height)
        let previewPixels = pixels(preview.cgImage)
        let exportPixels = pixels(tiffImage)
        XCTAssertLessThanOrEqual(zip(previewPixels, exportPixels).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1)
        XCTAssertGreaterThan(zip(previewPixels, pixels(baseline.cgImage)).filter { $0 != $1 }.count, 100)
    }

    private func gradient(_ patch: LocalAdjustmentPatch) -> LocalAdjustment {
        LocalAdjustment(
            kind: .linearGradient,
            geometry: LocalAdjustmentGeometry(range: 0.3, feather: 0),
            adjustments: patch
        )
    }

    private func luminance(_ rgba: [Float]) -> Float {
        0.2126 * rgba[0] + 0.7152 * rgba[1] + 0.0722 * rgba[2]
    }

    private func texturedImage() -> CIImage {
        let width = Int(bounds.width)
        let height = Int(bounds.height)
        var bytes = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                let tone: UInt8 = (x + y).isMultiple(of: 2) ? 72 : 92
                bytes += [tone + 12, tone, tone - 8, 255]
            }
        }
        return CIImage(
            bitmapData: Data(bytes), bytesPerRow: width * 4, size: bounds.size, format: .RGBA8, colorSpace: linearSRGB
        )
    }

    private func pixel(_ image: CIImage, x: Int, context: CIContext) -> [Float] {
        var output = [Float](repeating: 0, count: 4)
        context.render(
            image, toBitmap: &output, rowBytes: 16,
            bounds: CGRect(x: x, y: 24, width: 1, height: 1), format: .RGBAf, colorSpace: linearSRGB
        )
        return output
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        let stride = image.width * 4
        var output = [UInt8](repeating: 0, count: stride * image.height)
        context.render(CIImage(cgImage: image), toBitmap: &output, rowBytes: stride, bounds: bounds, format: .RGBA8, colorSpace: nil)
        return output
    }
}
