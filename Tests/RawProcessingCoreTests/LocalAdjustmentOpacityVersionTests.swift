import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import XCTest
@testable import RawProcessingCore

/// D-018 item 6: a single mask's opacity was applied twice (50% mixed about
/// 25%). New edits blend linearly; edits written before the fix keep the old
/// look through `LocalAdjustment.blendVersion`.
final class LocalAdjustmentOpacityVersionTests: XCTestCase {
    private let linearSRGB = ImageRenderService.workingColorSpace
    private let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)

    // MARK: - Version field

    func testNewAdjustmentsBlendLinearly() {
        XCTAssertEqual(LocalAdjustment.legacyBlendVersion, 1)
        XCTAssertEqual(LocalAdjustment.linearBlendVersion, 2)
        XCTAssertGreaterThanOrEqual(LocalAdjustment.currentBlendVersion, LocalAdjustment.linearBlendVersion)
        XCTAssertEqual(LocalAdjustment(kind: .radialGradient).blendVersion, LocalAdjustment.currentBlendVersion)
        XCTAssertEqual(
            LocalAdjustment(kind: .brush, geometry: nil, adjustments: .init()).blendVersion,
            LocalAdjustment.currentBlendVersion
        )
    }

    func testSidecarWithoutBlendVersionDecodesAsLegacyAndKeepsItsBytes() throws {
        let legacyJSON = """
        {"id":"7B7C8F1E-2C61-4C3D-9E0A-1F2B3C4D5E6F","kind":"radialGradient","isEnabled":true,"opacity":50,\
        "geometry":{"x":0.5,"y":0.5,"angleDegrees":0,"range":0.3,"radius":0.3,"feather":50,"healMode":"heal"},\
        "adjustments":{"exposure":1}}
        """
        let decoded = try JSONDecoder().decode(LocalAdjustment.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.blendVersion, LocalAdjustment.legacyBlendVersion)

        let reencoded = try JSONEncoder().encode(decoded)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])
        XCTAssertNil(object["blendVersion"], "a legacy entry must not gain a version key on save")
        XCTAssertEqual(try JSONDecoder().decode(LocalAdjustment.self, from: reencoded), decoded)
    }

    func testBlendVersionRoundTripsThroughPhotoAdjustmentsSidecarCoding() throws {
        var legacy = LocalAdjustment(kind: .linearGradient, opacity: 40, adjustments: .init(exposure: 1))
        legacy.blendVersion = LocalAdjustment.legacyBlendVersion
        let linear = LocalAdjustment(kind: .radialGradient, opacity: 60, adjustments: .init(exposure: -1))
        let adjustments = PhotoAdjustments(localAdjustments: [legacy, linear])

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let decoded = try JSONDecoder().decode(PhotoAdjustments.self, from: encoder.encode(adjustments))

        XCTAssertEqual(decoded.localAdjustments.map(\.blendVersion), [1, LocalAdjustment.currentBlendVersion])
        XCTAssertEqual(decoded, adjustments)
    }

    func testUnknownFutureVersionIsKeptOnRoundTrip() throws {
        var future = LocalAdjustment(kind: .radialGradient)
        future.blendVersion = 9
        let decoded = try JSONDecoder().decode(LocalAdjustment.self, from: JSONEncoder().encode(future))
        XCTAssertEqual(decoded.blendVersion, 9)
    }

    func testDuplicatingKeepsBlendVersion() throws {
        var legacy = LocalAdjustment(kind: .radialGradient, opacity: 50)
        legacy.blendVersion = LocalAdjustment.legacyBlendVersion
        let copy = try XCTUnwrap([legacy].duplicating(legacy.id).last)
        XCTAssertNotEqual(copy.id, legacy.id)
        XCTAssertEqual(copy.blendVersion, LocalAdjustment.legacyBlendVersion)
    }

    // MARK: - Rendering

    func testLinearFiftyPercentBlendsHalfway() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let source = try solid(0.3)
        var full = LocalAdjustment(kind: .luminanceRange, adjustments: .init(exposure: 1))
        XCTAssertEqual(full.blendVersion, LocalAdjustment.currentBlendVersion)
        let fullPixel = pixel(LocalAdjustmentRenderer.apply([full], to: source), context: context)
        full.opacity = 50
        let halfPixel = pixel(LocalAdjustmentRenderer.apply([full], to: source), context: context)
        let original = pixel(source, context: context)

        XCTAssertGreaterThan(fullPixel[0], original[0] + 0.1)
        for channel in 0..<3 {
            XCTAssertEqual(halfPixel[channel], (fullPixel[channel] + original[channel]) / 2, accuracy: 0.002)
        }
        XCTAssertEqual(halfPixel[3], 1, accuracy: 0.002)
    }

    /// Feathered masks carry partial coverage. Linear opacity must halve the
    /// effect at every pixel, in the feather as well as the core.
    func testLinearHalfOpacityHalvesTheEffectAcrossFeatheredMasks() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let source = texturedImage()
        let original = floatBytes(source, context: context)
        let cases: [(LocalAdjustmentKind, LocalAdjustmentGeometry)] = [
            (.radialGradient, LocalAdjustmentGeometry(x: 0.4, y: 0.6, radius: 0.35, feather: 80)),
            (.linearGradient, LocalAdjustmentGeometry(angleDegrees: 30, range: 0.5)),
            (.brush, brushGeometry()),
        ]
        for (kind, geometry) in cases {
            var adjustment = LocalAdjustment(kind: kind, geometry: geometry, adjustments: .init(exposure: 1))
            let full = floatBytes(LocalAdjustmentRenderer.apply([adjustment], to: source), context: context)
            adjustment.opacity = 50
            let half = floatBytes(LocalAdjustmentRenderer.apply([adjustment], to: source), context: context)
            var partial = 0
            for index in original.indices where index % 4 != 3 {
                let effect = full[index] - original[index]
                if effect > 0.01 { partial += 1 }
                XCTAssertEqual(half[index], original[index] + effect / 2, accuracy: 0.003, "\(kind) at \(index)")
            }
            XCTAssertGreaterThan(partial, 30, "\(kind) should affect part of the frame")
        }
    }

    func testLegacyFiftyPercentStillBlendsAboutAQuarter() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let source = try solid(0.3)
        var full = LocalAdjustment(kind: .luminanceRange, adjustments: .init(exposure: 1))
        full.blendVersion = LocalAdjustment.legacyBlendVersion
        let fullPixel = pixel(LocalAdjustmentRenderer.apply([full], to: source), context: context)
        full.opacity = 50
        let halfPixel = pixel(LocalAdjustmentRenderer.apply([full], to: source), context: context)
        let original = pixel(source, context: context)

        for channel in 0..<3 {
            XCTAssertEqual(halfPixel[channel], original[channel] + (fullPixel[channel] - original[channel]) / 4, accuracy: 0.002)
        }
    }

    /// Old edits must render byte for byte as before the fix. The oracle is a
    /// verbatim copy of the pre-fix single-mask blend.
    func testLegacyVersionMatchesPreFixAlgorithmPixelForPixel() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let source = texturedImage()
        let cases: [(LocalAdjustmentKind, LocalAdjustmentGeometry, Bool)] = [
            (.radialGradient, LocalAdjustmentGeometry(x: 0.4, y: 0.6, radius: 0.35, feather: 60), false),
            (.linearGradient, LocalAdjustmentGeometry(x: 0.5, y: 0.5, angleDegrees: 30, range: 0.4), true),
            (.luminanceRange, LocalAdjustmentGeometry(feather: 40, luminanceMin: 0.05, luminanceMax: 0.6), false),
            (.colorRange, LocalAdjustmentGeometry(feather: 50, colorTargetHue: 200, colorHueTolerance: 60), false),
            (.brush, brushGeometry(), false),
        ]
        for (kind, geometry, inverted) in cases {
            for opacity in [0.0, 12.5, 37, 50, 99.95, 100] {
                var adjustment = LocalAdjustment(
                    kind: kind, opacity: opacity, isInverted: inverted, geometry: geometry,
                    adjustments: .init(exposure: 0.8, saturation: -30)
                )
                adjustment.blendVersion = LocalAdjustment.legacyBlendVersion
                let actual = floatBytes(LocalAdjustmentRenderer.apply([adjustment], to: source), context: context)
                let expected = floatBytes(preFixRender(adjustment, source: source), context: context)
                XCTAssertEqual(actual, expected, "\(kind) opacity \(opacity)")
            }
        }
    }

    func testFullOpacityLooksTheSameInBothVersions() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let source = texturedImage()
        var legacy = LocalAdjustment(
            kind: .radialGradient, geometry: LocalAdjustmentGeometry(radius: 0.3, feather: 70),
            adjustments: .init(exposure: 1)
        )
        let linear = legacy
        legacy.blendVersion = LocalAdjustment.legacyBlendVersion
        XCTAssertEqual(
            floatBytes(LocalAdjustmentRenderer.apply([legacy], to: source), context: context),
            floatBytes(LocalAdjustmentRenderer.apply([linear], to: source), context: context)
        )
    }

    func testCombinedMasksAndGradientColorsIgnoreBlendVersion() throws {
        let context = CIContext(options: [.workingColorSpace: linearSRGB])
        let source = texturedImage()
        var combined = LocalAdjustment(kind: .linearGradient, opacity: 50, adjustments: .init(exposure: 1))
        combined.appendComponent(LocalMaskComponent(kind: .radialGradient, operation: .intersect))
        let gradientColors = LocalAdjustment(kind: .linearGradient, opacity: 37, adjustments: .init(
            gradientColors: .init(start: .init(hue: 30, saturation: 0.6), end: .init(hue: 220, saturation: 0.4))
        ))
        for var adjustment in [combined, gradientColors] {
            adjustment.blendVersion = LocalAdjustment.linearBlendVersion
            let linear = floatBytes(LocalAdjustmentRenderer.apply([adjustment], to: source), context: context)
            adjustment.blendVersion = LocalAdjustment.legacyBlendVersion
            let legacy = floatBytes(LocalAdjustmentRenderer.apply([adjustment], to: source), context: context)
            XCTAssertEqual(linear, legacy, "\(adjustment.kind) with \(adjustment.components?.count ?? 0) components")
        }
    }

    func testPreviewAndTIFFExportMatchForBothVersionsAtHalfOpacity() async throws {
        let extent = bounds
        let source = texturedImage()
        let decoder = SyntheticRawDecoder(pixelSize: extent.size, contentImage: source)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("S1")
        try Data([0]).write(to: sourceURL)

        var previews: [Int: [UInt8]] = [:]
        for version in [LocalAdjustment.legacyBlendVersion, LocalAdjustment.linearBlendVersion] {
            var adjustment = LocalAdjustment(
                kind: .radialGradient, opacity: 50, geometry: LocalAdjustmentGeometry(radius: 0.4, feather: 30),
                adjustments: .init(exposure: 1.5)
            )
            adjustment.blendVersion = version
            let adjustments = PhotoAdjustments(localAdjustments: [adjustment])
            let preview = try await CoreImagePreviewRenderer(decoder: decoder).render(PreviewRequest(
                subject: PreviewSubject(UUID()), url: sourceURL, adjustments: adjustments,
                targetPixelDimension: Int(extent.width), quality: .full
            ))
            let exported = try await PhotoExporter(decoder: decoder).export(ExportRequest(
                sourceURL: sourceURL, adjustments: adjustments, destinationDirectory: directory,
                baseFilename: "S1-v\(version)", format: .tiff, bitDepth: .eightBit
            ))
            let tiff = try XCTUnwrap(CGImageSourceCreateWithURL(exported.url as CFURL, nil))
            let tiffImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(tiff, 0, nil))
            let previewPixels = rgba8(CIImage(cgImage: preview.cgImage))
            let exportPixels = rgba8(CIImage(cgImage: tiffImage))
            XCTAssertEqual(previewPixels.count, exportPixels.count)
            XCTAssertLessThanOrEqual(
                zip(previewPixels, exportPixels).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1, "version \(version)"
            )
            previews[version] = previewPixels
        }
        let legacy = try XCTUnwrap(previews[1])
        let linear = try XCTUnwrap(previews[2])
        XCTAssertGreaterThan(zip(legacy, linear).filter { $0 != $1 }.count, 100, "linear must be visibly stronger")
        XCTAssertGreaterThan(linear.reduce(0) { $0 + Int($1) }, legacy.reduce(0) { $0 + Int($1) }, "brighter with linear")
    }

    // MARK: - Oracle and helpers

    /// Verbatim copy of the single-mask path before D-018 item 6.
    private func preFixRender(_ adjustment: LocalAdjustment, source image: CIImage) -> CIImage {
        guard adjustment.isEnabled, !adjustment.adjustments.isMaskedPatchEmpty,
              let kind = LocalMaskKind(rawValue: adjustment.kind.rawValue) else { return image }
        let extent = image.extent
        let adjustedImage = LocalAdjustmentPatchRenderer.apply(adjustment.adjustments, to: image, scaleFactor: 1)
        guard adjustedImage !== image else { return image }
        var finalMask = LocalAdjustmentRenderer.makeMask(kind, geometry: adjustment.geometry, in: image).cropped(to: extent)
        if adjustment.isInverted {
            let invert = CIFilter.colorInvert()
            invert.inputImage = finalMask
            finalMask = invert.outputImage?.cropped(to: extent) ?? finalMask
        }
        let opacity = Swift.min(Swift.max(adjustment.opacity, 0), 100) / 100.0
        if opacity < 0.999 {
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = finalMask
            matrix.rVector = CIVector(x: CGFloat(opacity), y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: 0, y: CGFloat(opacity), z: 0, w: 0)
            matrix.bVector = CIVector(x: 0, y: 0, z: CGFloat(opacity), w: 0)
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))
            finalMask = matrix.outputImage?.cropped(to: extent) ?? finalMask
        }
        let blend = CIFilter.blendWithMask()
        blend.inputImage = adjustedImage
        blend.backgroundImage = image
        blend.maskImage = finalMask
        return blend.outputImage?.cropped(to: extent) ?? image
    }

    private func brushGeometry() -> LocalAdjustmentGeometry {
        var geometry = LocalAdjustmentGeometry()
        geometry.brushStrokes = [BrushStroke(
            points: [BrushPoint(x: 0.2, y: 0.3, pressure: 1), BrushPoint(x: 0.7, y: 0.6, pressure: 0.6)],
            radius: 0.15, feather: 70
        )]
        return geometry
    }

    private func solid(_ level: CGFloat) throws -> CIImage {
        let color = try XCTUnwrap(CIColor(red: level, green: level, blue: level, colorSpace: linearSRGB))
        return CIImage(color: color).cropped(to: bounds)
    }

    private func texturedImage() -> CIImage {
        let width = Int(bounds.width)
        let height = Int(bounds.height)
        var bytes = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                let tone = UInt8(20 + (x * 5 + y * 3) % 200)
                bytes += [tone, UInt8((Int(tone) + 40) % 256), UInt8(255 - Int(tone)), 255]
            }
        }
        return CIImage(
            bitmapData: Data(bytes), bytesPerRow: width * 4, size: bounds.size, format: .RGBA8, colorSpace: linearSRGB
        )
    }

    private func pixel(_ image: CIImage, context: CIContext) -> [Float] {
        var output = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &output, rowBytes: 16, bounds: CGRect(x: 16, y: 16, width: 1, height: 1),
                       format: .RGBAf, colorSpace: linearSRGB)
        return output
    }

    private func floatBytes(_ image: CIImage, context: CIContext) -> [Float] {
        var output = [Float](repeating: 0, count: Int(bounds.width * bounds.height) * 4)
        context.render(image, toBitmap: &output, rowBytes: Int(bounds.width) * 16, bounds: bounds,
                       format: .RGBAf, colorSpace: linearSRGB)
        return output
    }

    private func rgba8(_ image: CIImage) -> [UInt8] {
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        let stride = Int(image.extent.width) * 4
        var output = [UInt8](repeating: 0, count: stride * Int(image.extent.height))
        context.render(image, toBitmap: &output, rowBytes: stride, bounds: image.extent, format: .RGBA8, colorSpace: nil)
        return output
    }
}
