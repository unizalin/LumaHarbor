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
            (.init(noiseReduction: 100), .init(noiseReduction: .init(
                luminanceAmount: 100, colorAmount: 100, algorithmVersion: NoiseReduction.legacyAlgorithmVersion
            )))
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

    func testLocalSplitToningMatchesGlobalColorGradingWithFullMask() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let tone = SplitToning(shadowHue: 235, shadowSaturation: 80, highlightHue: 38, highlightSaturation: 90, balance: 12)
        for level in [0.035, 0.22, 0.75] {
            let color = try XCTUnwrap(CIColor(red: level, green: level, blue: level, colorSpace: linearSRGB))
            let source = CIImage(color: color).cropped(to: bounds)
            let adjustment = LocalAdjustment(kind: .luminanceRange, adjustments: .init(splitToning: tone))
            let local = LocalAdjustmentRenderer.apply([adjustment], to: source)
            let global = AdjustmentPipeline().apply(PhotoAdjustments(colorGrading: .init(
                shadows: .init(hue: tone.shadowHue, saturation: tone.shadowSaturation),
                highlights: .init(hue: tone.highlightHue, saturation: tone.highlightSaturation),
                balance: tone.balance
            )), to: source)
            let rendered = pixel(local, x: 24, context: context)
            for (actual, expected) in zip(rendered, pixel(global, x: 24, context: context)) {
                XCTAssertEqual(actual, expected, accuracy: 0.002)
            }
            if level < 0.04 {
                XCTAssertGreaterThan(rendered[2], rendered[0] + 0.003)
            } else if level > 0.7 {
                XCTAssertGreaterThan(rendered[0], rendered[2] + 0.003)
            }
        }
    }

    func testLocalSplitToningKeepsSemiTransparentSourceAlpha() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let tone = SplitToning(shadowHue: 235, shadowSaturation: 100, highlightHue: 38, highlightSaturation: 100)
        for level in [0.03, 0.75] {
            let color = try XCTUnwrap(CIColor(red: level, green: level, blue: level, alpha: 0.5, colorSpace: linearSRGB))
            let source = CIImage(color: color).cropped(to: bounds)
            let adjustment = LocalAdjustment(kind: .luminanceRange, adjustments: .init(splitToning: tone))
            let output = pixel(LocalAdjustmentRenderer.apply([adjustment], to: source), x: 24, context: context)
            XCTAssertEqual(output[3], 0.5, accuracy: 0.002, "level \(level)")
            XCTAssertGreaterThan(abs(output[0] - output[2]), 0.002, "level \(level) should still be tinted")
        }
    }

    func testSplitToningRespectsGradientMaskAndOpacity() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let color = try XCTUnwrap(CIColor(red: 0.035, green: 0.035, blue: 0.035, colorSpace: linearSRGB))
        let source = CIImage(color: color).cropped(to: bounds)
        var adjustment = gradient(.init(splitToning: .init(shadowHue: 240, shadowSaturation: 90, balance: -25)))
        adjustment.appendComponent(LocalMaskComponent(kind: .luminanceRange, operation: .intersect))
        let full = LocalAdjustmentRenderer.apply([adjustment], to: source)
        adjustment.opacity = 50
        let half = LocalAdjustmentRenderer.apply([adjustment], to: source)
        let original = pixel(source, x: 4, context: context)
        let outside = pixel(full, x: 4, context: context)
        let tinted = pixel(full, x: 43, context: context)
        XCTAssertGreaterThan(tinted[2] - tinted[0], 0.005)
        for (channel, actual) in pixel(half, x: 43, context: context).enumerated() {
            XCTAssertEqual(actual, (tinted[channel] + original[channel]) / 2, accuracy: 0.002)
        }
        for (actual, expected) in zip(outside, original) {
            XCTAssertEqual(actual, expected, accuracy: 0.0003)
        }
    }

    func testLocalAndGlobalColorGradingMatchAcrossDecodeScales() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let dark = try XCTUnwrap(CIColor(red: 0.02, green: 0.02, blue: 0.02, colorSpace: linearSRGB))
        let light = try XCTUnwrap(CIColor(red: 0.8, green: 0.8, blue: 0.8, colorSpace: linearSRGB))
        func scene(width: Int) -> CIImage {
            let extent = CGRect(x: 0, y: 0, width: width, height: width / 2)
            let darkHalf = CIImage(color: dark).cropped(to: CGRect(x: 0, y: 0, width: width / 2, height: width / 2))
            return darkHalf.composited(over: CIImage(color: light).cropped(to: extent))
        }
        let tone = SplitToning(shadowHue: 240, shadowSaturation: 100, highlightHue: 45, highlightSaturation: 100)
        let local = LocalAdjustment(kind: .luminanceRange, adjustments: .init(splitToning: tone))
        let global = PhotoAdjustments(colorGrading: .init(
            shadows: .init(hue: tone.shadowHue, saturation: tone.shadowSaturation),
            highlights: .init(hue: tone.highlightHue, saturation: tone.highlightSaturation),
            blending: 50 // The local path uses the same default; the blur must run.
        ))
        XCTAssertEqual(ColorGradingAdjustments().blending, 50, "Local split toning relies on this default")
        let pipe = AdjustmentPipeline()
        let renderers: [(String, (CIImage, Double) -> CIImage)] = [
            ("local", { LocalAdjustmentRenderer.apply([local], to: $0, scaleFactor: $1) }),
            ("global", { pipe.apply(global, to: $0, scaleFactor: $1) })
        ]
        let full = scene(width: 1024)
        let preview = scene(width: 256)
        for (name, render) in renderers {
            let fullOutput = render(full, 1)
            let previewOutput = render(preview, 0.25)
            for x in [123, 125, 126, 129, 130, 133, 136] {
                let previewPixel = pixel(previewOutput, x: x, y: 64, context: context)
                let left = pixel(fullOutput, x: x * 4 + 1, y: 256, context: context)
                let right = pixel(fullOutput, x: x * 4 + 2, y: 256, context: context)
                for channel in 0..<4 {
                    XCTAssertEqual(previewPixel[channel], (left[channel] + right[channel]) / 2,
                                   accuracy: 1.0 / 255, "\(name), x=\(x), channel \(channel)")
                }
            }
        }
    }

    func testDualColorGradientRendersBothEndsAndInterpolatesInBetween() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let color = try XCTUnwrap(CIColor(red: 0.35, green: 0.35, blue: 0.35, colorSpace: linearSRGB))
        let source = CIImage(color: color).cropped(to: bounds)
        var adjustment = gradient(.init(gradientColors: dualColors))
        adjustment.geometry.x = 24.5 / bounds.width
        let output = LocalAdjustmentRenderer.apply([adjustment], to: source)
        let start = pixel(output, x: 4, context: context)
        let middle = pixel(output, x: 24, context: context)
        let end = pixel(output, x: 43, context: context)
        XCTAssertGreaterThan(start[0] - start[2], 0.1)
        XCTAssertGreaterThan(end[2] - end[0], 0.1)
        for channel in 0..<4 {
            XCTAssertEqual(middle[channel], (start[channel] + end[channel]) / 2, accuracy: 0.002)
        }
        for pixel in [start, middle, end] {
            XCTAssertEqual(luminance(pixel), 0.35, accuracy: 0.002)
            XCTAssertEqual(pixel[3], 1, accuracy: 0.002)
        }

        adjustment.isInverted = true
        let inverted = LocalAdjustmentRenderer.apply([adjustment], to: source)
        for (actual, expected) in zip(pixel(inverted, x: 4, context: context), end) {
            XCTAssertEqual(actual, expected, accuracy: 0.002)
        }
    }

    func testDualColorGradientRespectsSubtractMaskAndOpacity() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let color = try XCTUnwrap(CIColor(red: 0.35, green: 0.35, blue: 0.35, alpha: 0.7, colorSpace: linearSRGB))
        let source = CIImage(color: color).cropped(to: bounds)
        var adjustment = gradient(.init(gradientColors: dualColors))
        let full = LocalAdjustmentRenderer.apply([adjustment], to: source)
        adjustment.appendComponent(LocalMaskComponent(
            kind: .radialGradient, geometry: LocalAdjustmentGeometry(x: 0.92, radius: 0.2, feather: 25), operation: .subtract
        ))
        adjustment.opacity = 50
        let masked = LocalAdjustmentRenderer.apply([adjustment], to: source)
        let original = pixel(source, x: 43, context: context)
        for (actual, expected) in zip(pixel(masked, x: 43, context: context), original) {
            XCTAssertEqual(actual, expected, accuracy: 0.0003)
        }
        let tintedStart = pixel(full, x: 4, context: context)
        XCTAssertGreaterThan(tintedStart[0], original[0] + 0.05)
        let halfStart = pixel(masked, x: 4, context: context)
        for channel in 0..<4 {
            XCTAssertEqual(halfStart[channel], (tintedStart[channel] + original[channel]) / 2, accuracy: 0.002)
        }
    }

    func testNeutralLocalGradingKeepsLegacyPixelsBitIdentical() {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let source = texturedImage()
        var legacy = gradient(.init(exposure: 0.5, colorOverlay: .init(hue: 30, saturation: 0.4)))
        legacy.appendComponent(LocalMaskComponent(kind: .radialGradient, operation: .subtract))
        let baseline = LocalAdjustmentRenderer.apply([legacy], to: source)
        var neutral = legacy
        neutral.adjustments.splitToning = .init(shadowHue: 182, highlightHue: 55, balance: -30)
        neutral.adjustments.gradientColors = .init(start: .init(hue: 22, saturation: 0))
        let output = LocalAdjustmentRenderer.apply([neutral], to: source)
        let byteCount = Int(bounds.width * bounds.height) * 16
        func floatBytes(_ image: CIImage) -> Data {
            var bytes = Data(count: byteCount)
            bytes.withUnsafeMutableBytes { buffer in
                guard let address = buffer.baseAddress else { return }
                context.render(image, toBitmap: address, rowBytes: Int(bounds.width) * 16,
                               bounds: bounds, format: .RGBAf, colorSpace: linearSRGB)
            }
            return bytes
        }
        XCTAssertEqual(floatBytes(output), floatBytes(baseline))
        neutral.adjustments.exposure = nil
        neutral.adjustments.colorOverlay = nil
        XCTAssertTrue(LocalAdjustmentRenderer.apply([neutral], to: source) === source)
    }

    func testPreviewAndTIFFExportMatchForAllNewEffects() async throws {
        try await assertPreviewAndTIFFExportMatch(for: LocalAdjustmentPatch(
            colorOverlay: LocalColorOverlay(hue: 32, saturation: 0.65),
            clarity: 30, dehaze: 40, sharpness: 50, noiseReduction: 25
        ))
    }

    func testPreviewAndTIFFExportMatchForLocalSplitToning() async throws {
        try await assertPreviewAndTIFFExportMatch(for: LocalAdjustmentPatch(splitToning: .init(
            shadowHue: 240, shadowSaturation: 95, highlightHue: 40, highlightSaturation: 85, balance: 20
        )))
    }

    func testPreviewAndTIFFExportMatchForDualColorGradient() async throws {
        try await assertPreviewAndTIFFExportMatch(for: LocalAdjustmentPatch(gradientColors: dualColors))
    }

    private func assertPreviewAndTIFFExportMatch(for patch: LocalAdjustmentPatch) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("S1")
        try Data([0]).write(to: sourceURL)

        var local = gradient(patch)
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

    private var dualColors: LinearGradientColors {
        .init(start: .init(hue: 0, saturation: 0.8), end: .init(hue: 240, saturation: 0.8))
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

    private func pixel(_ image: CIImage, x: Int, y: Int = 24, context: CIContext) -> [Float] {
        var output = [Float](repeating: 0, count: 4)
        context.render(
            image, toBitmap: &output, rowBytes: 16,
            bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: linearSRGB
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
