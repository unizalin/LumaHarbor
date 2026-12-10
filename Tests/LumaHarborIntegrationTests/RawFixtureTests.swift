import CoreGraphics
import Foundation
import ImageIO
import os
import XCTest
import EditorCore
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Acceptance tests against real camera RAW files.
///
/// Spec §12.3 forbids committing large private samples, so the fixtures live
/// outside the repository and the whole suite skips unless you point it at
/// them:
///
///     LUMAHARBOR_RAW_FIXTURE_DIR=/Volumes/SSD/Fixtures swift test
///
/// Sony `.ARW` is the MVP's required format (spec §13.7). Everything here needs
/// Apple's RAW decoder, so these are the tests that must be run on an Apple
/// Silicon Mac with full Xcode before the MVP can be called done — a green run
/// on a Command Line Tools x86_64 host proves nothing about the real target.
final class RawFixtureTests: TemporaryDirectoryTestCase {
    static let fixtureDirectoryEnvironmentKey = "LUMAHARBOR_RAW_FIXTURE_DIR"

    private var fixtures: [URL] = []

    override func setUpWithError() throws {
        try super.setUpWithError()

        guard let path = ProcessInfo.processInfo
            .environment[Self.fixtureDirectoryEnvironmentKey], !path.isEmpty else {
            throw XCTSkip(
                "Set \(Self.fixtureDirectoryEnvironmentKey) to a folder of camera RAW files "
                + "to run the fixture suite. Private samples must never be committed."
            )
        }

        let directory = URL(fileURLWithPath: path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else {
            throw XCTSkip("\(Self.fixtureDirectoryEnvironmentKey) points at \(path), which doesn't exist.")
        }

        let contents = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        fixtures = contents
            .filter { CoreImageRawDecoder.candidateFileExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard !fixtures.isEmpty else {
            throw XCTSkip("No RAW files found in \(path).")
        }
    }

    private var sonyFixtures: [URL] {
        fixtures.filter { $0.pathExtension.lowercased() == "arw" }
    }

    private func firstSonyFixture() throws -> URL {
        guard let url = sonyFixtures.first else {
            throw XCTSkip("No Sony .ARW fixture present; it is the MVP's required format.")
        }
        return url
    }

    // MARK: - Decoding

    func testEveryFixtureDecodes() throws {
        let decoder = CoreImageRawDecoder()
        for url in fixtures {
            XCTAssertTrue(
                decoder.supportsFile(at: url),
                "\(url.lastPathComponent) isn't supported by this macOS RAW decoder"
            )
            let decoded = try decoder.decode(
                RawDecodeRequest(url: url, quality: .thumbnail(maximumPixelDimension: 512))
            )
            XCTAssertGreaterThan(decoded.nativePixelSize.width, 0, url.lastPathComponent)
            XCTAssertGreaterThan(decoded.nativePixelSize.height, 0, url.lastPathComponent)
        }
    }

    func testSonyArwReportsPlausibleMetadata() throws {
        let url = try firstSonyFixture()
        let metadata = try CoreImageRawDecoder().readMetadata(at: url)

        XCTAssertGreaterThan(metadata.pixelWidth, 1_000)
        XCTAssertGreaterThan(metadata.pixelHeight, 1_000)
        XCTAssertNotNil(metadata.captureDate, "Expected EXIF DateTimeOriginal")
        XCTAssertEqual(metadata.cameraMake?.uppercased(), "SONY")
        XCTAssertNotNil(metadata.cameraModel)
    }

    func testPreviewDecodeHonoursTheRequestedSize() throws {
        // Spec §9: previews decode at display size, not native resolution.
        let url = try firstSonyFixture()
        let decoder = CoreImageRawDecoder()

        let preview = try decoder.decode(
            RawDecodeRequest(url: url, quality: .interactive(maximumPixelDimension: 1_024))
        )
        let longestEdge = max(preview.decodedPixelSize.width, preview.decodedPixelSize.height)
        XCTAssertLessThanOrEqual(longestEdge, 1_100, "Preview came back far larger than requested")
        XCTAssertGreaterThan(
            max(preview.nativePixelSize.width, preview.nativePixelSize.height),
            longestEdge,
            "A 24 MP RAW should be bigger than its 1024px preview"
        )
    }

    func testFullDecodeReturnsNativeResolution() throws {
        let url = try firstSonyFixture()
        let decoded = try CoreImageRawDecoder().decode(RawDecodeRequest(url: url, quality: .full))

        // CIRAWFilter.nativeSize ignores the orientation property, but the
        // decoded output's extent respects it, so a portrait-tagged fixture
        // (EXIF orientation 8, confirmed via CIRAWFilter debug output on
        // a private Sony fixture: nativeSize=6000x4000, outputExtent=4000x6000) swaps
        // axes here. Compare the pair rather than each side.
        let decodedPair = [decoded.decodedPixelSize.width, decoded.decodedPixelSize.height].sorted()
        let nativePair = [decoded.nativePixelSize.width, decoded.nativePixelSize.height].sorted()
        XCTAssertEqual(decodedPair[0], nativePair[0], accuracy: 2)
        XCTAssertEqual(decodedPair[1], nativePair[1], accuracy: 2)
    }

    func testWhiteBalanceOffsetChangesTheRender() throws {
        let url = try firstSonyFixture()
        let decoder = CoreImageRawDecoder()
        let renderer = ImageRenderService()

        let asShot = try decoder.decode(
            RawDecodeRequest(url: url, quality: .thumbnail(maximumPixelDimension: 256))
        )
        let warmed = try decoder.decode(RawDecodeRequest(
            url: url,
            quality: .thumbnail(maximumPixelDimension: 256),
            whiteBalance: RawWhiteBalance(temperatureOffsetKelvin: 3_000, tintOffset: 0)
        ))

        XCTAssertEqual(asShot.baselineTemperature, warmed.baselineTemperature, accuracy: 0.5)
        let plain = try renderer.jpegData(from: asShot.image, quality: 0.9)
        let shifted = try renderer.jpegData(from: warmed.image, quality: 0.9)
        XCTAssertNotEqual(plain, shifted, "The temperature offset never reached the decoder")
    }

    // MARK: - Export

    func testFullResolutionExportMatchesTheSourceDimensions() async throws {
        // Spec §13.7: export from the full-resolution RAW, tagged sRGB.
        let url = try firstSonyFixture()
        let destination = try makeSubdirectory("Exports")
        let metadata = try CoreImageRawDecoder().readMetadata(at: url)

        let exporter = PhotoExporter()
        let outcome = try await exporter.export(ExportRequest(
            sourceURL: url,
            adjustments: PhotoAdjustments(exposure: 0.3, contrast: 15, vibrance: 20),
            destinationDirectory: destination,
            baseFilename: url.deletingPathExtension().lastPathComponent,
            quality: 0.9
        ))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

        // Orientation may swap the axes, so compare the pair rather than each side.
        let exported = [image.width, image.height].sorted()
        let expected = [metadata.pixelWidth, metadata.pixelHeight].sorted()
        XCTAssertEqual(exported, expected, "Export was not full resolution")

        let colorSpace = try XCTUnwrap(image.colorSpace)
        XCTAssertEqual(
            colorSpace.name as String?,
            CGColorSpace.sRGB as String,
            "Expected an sRGB profile, got \((colorSpace.name as String?) ?? "none")"
        )
    }

    /// The Lightroom comparison corpus is kept outside Git. When an output
    /// directory is supplied, this opt-in acceptance test leaves the four
    /// current RAW exports available for the external reference comparator.
    /// Without the environment variable it remains a normal skipped private
    /// fixture test and never writes into the repository.
    func testSixteenBitTIFFExportIsRGBWithoutAlphaForEverySonyFixture() async throws {
        guard let outputPath = ProcessInfo.processInfo.environment["LUMAHARBOR_REFERENCE_EXPORT_DIR"],
              !outputPath.isEmpty else {
            throw XCTSkip("Set LUMAHARBOR_REFERENCE_EXPORT_DIR to retain private TIFF outputs for comparison.")
        }

        let destination = URL(fileURLWithPath: outputPath, isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for url in sonyFixtures {
            let outcome = try await PhotoExporter().export(ExportRequest(
                sourceURL: url,
                adjustments: .neutral,
                destinationDirectory: destination,
                baseFilename: url.deletingPathExtension().lastPathComponent,
                format: .tiff,
                bitDepth: .sixteenBit,
                exifRetentionPolicy: .removeAll
            ))

            let source = try XCTUnwrap(CGImageSourceCreateWithURL(outcome.url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.bitsPerComponent, 16, url.lastPathComponent)
            XCTAssertFalse(
                [CGImageAlphaInfo.first, .last, .premultipliedFirst, .premultipliedLast].contains(image.alphaInfo),
                "TIFF export unexpectedly contains alpha: \(url.lastPathComponent)"
            )
        }
    }

    func testExportingNeverModifiesTheOriginal() async throws {
        // Spec §13.6 — the promise the whole non-destructive design rests on.
        let url = try firstSonyFixture()
        let destination = try makeSubdirectory("Exports")

        let fingerprintBefore = try FingerprintCalculator.fingerprint(forFileAt: url)
        let attributesBefore = try FileManager.default.attributesOfItem(atPath: url.path)

        _ = try await PhotoExporter().export(ExportRequest(
            sourceURL: url,
            adjustments: PhotoAdjustments(exposure: 1),
            destinationDirectory: destination,
            baseFilename: "roundtrip",
            quality: 0.8
        ))

        let fingerprintAfter = try FingerprintCalculator.fingerprint(forFileAt: url)
        let attributesAfter = try FileManager.default.attributesOfItem(atPath: url.path)

        XCTAssertEqual(fingerprintBefore, fingerprintAfter)
        XCTAssertEqual(
            attributesAfter[.modificationDate] as? Date,
            attributesBefore[.modificationDate] as? Date
        )
    }

    // MARK: - Preview scheduling on real files

    func testPreviewSchedulerDeliversARenderedFrameForARealRaw() async throws {
        let url = try firstSonyFixture()
        let scheduler = PreviewScheduler(renderer: CoreImagePreviewRenderer())
        let subject = PreviewSubject(UUID())

        let token = await scheduler.submit(PreviewRequest(
            subject: subject,
            url: url,
            adjustments: PhotoAdjustments(exposure: 0.5),
            targetPixelDimension: 800,
            quality: .interactive
        ))

        for await event in scheduler.events {
            if case .produced(let result) = event {
                XCTAssertEqual(result.token, token)
                XCTAssertGreaterThan(result.image.cgImage.width, 0)
                XCTAssertLessThanOrEqual(
                    max(result.image.cgImage.width, result.image.cgImage.height), 900
                )
                return
            }
            if case .failed(_, let error) = event {
                return XCTFail("Preview failed for \(url.lastPathComponent): \(error)")
            }
        }
    }

    @MainActor
    func testEyedropperResampleConvergesOnC1Previews() async throws {
        let samples = [("S1", 6_808.0), ("S2", 3_226.0), ("S3", 3_060.0), ("S4", 3_296.0)]
        let decoder = CoreImageRawDecoder()
        let renderer = CoreImagePreviewRenderer(decoder: decoder)
        let candidates = sonyFixtures.compactMap { url -> (URL, Double)? in
            let request = RawDecodeRequest(url: url, quality: .thumbnail(maximumPixelDimension: 128))
            guard let decoded = try? decoder.decode(request) else { return nil }
            return (url, decoded.baselineTemperature)
        }

        for (code, baseline) in samples {
            let matches = candidates.filter { abs($0.1 - baseline) < 2 }
            guard matches.count == 1 else {
                throw XCTSkip("A unique C1 fixture for \(code) is unavailable.")
            }
            do {
                try await probeEyedropper(code: code, url: matches[0].0, renderer: renderer)
            } catch {
                XCTFail("\(code) preview probe could not complete.")
            }
        }
    }

    @MainActor
    private func probeEyedropper(code: String, url: URL, renderer: CoreImagePreviewRenderer) async throws {
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer, loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: code,
            fingerprint: FileFingerprint(fileSize: 0, edgeDigest: code), status: .ready)
        editor.open(photo: photo, sourceURL: url, adjustments: .neutral, isReadOnly: true)
        defer { editor.close() }

        func settledImage(for adjustments: PhotoAdjustments) async throws -> CGImage {
            let deadline = ContinuousClock.now + .seconds(8)
            while ContinuousClock.now < deadline {
                if let image = editor.previewImage, !editor.isRendering,
                   editor.adjustments == adjustments, editor.previewQuality == .high {
                    return image
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw CocoaError(.fileReadUnknown)
        }

        let original = try await settledImage(for: .neutral)
        let baseline = try XCTUnwrap(editor.whiteBalanceBaseline?.temperatureKelvin, code)
        let selectionImage: CGImage
        if code == "S2" {
            // Inspect bright paper candidates after a temperature-only correction.
            // The as-shot render of neutral paper can still have a strong warm cast.
            let reference = PreviewRequest(subject: PreviewSubject(photo.id.rawValue),
                url: url, adjustments: .init(temperature: (2_630 - baseline) / 45),
                targetPixelDimension: editor.previewPixelDimension, quality: .high)
            selectionImage = try await renderer.render(reference).cgImage
        } else {
            selectionImage = original
        }
        let point = try XCTUnwrap(Self.neutralProbePoint(in: selectionImage, upperHighlights: code == "S2"), code)
        if code == "S2" {
            let rgb = try XCTUnwrap(PixelSampler.sample(at: point, in: selectionImage), code)
            print(String(format: "S2 reference sRGB %.0f/%.0f/%.0f",
                rgb.red * 255, rgb.green * 255, rgb.blue * 255))
        }

        func pick(in image: CGImage) async throws -> PhotoAdjustments {
            editor.setToolMode(.whiteBalance)
            let context = try XCTUnwrap(editor.beginEyedropperSampling(sourceImage: image), code)
            let rgb = try XCTUnwrap(PixelSampler.sample(at: point, in: image), code)
            editor.previewEyedropper(sample: .init(red: rgb.red, green: rgb.green, blue: rgb.blue),
                context: context)
            editor.finishEyedropper(at: point, in: image, context: context)
            let deadline = ContinuousClock.now + .seconds(8)
            while ContinuousClock.now < deadline {
                if editor.toolMode == .adjust { return editor.adjustments }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw CocoaError(.fileReadUnknown)
        }

        let first = try await pick(in: original)
        let corrected = try await settledImage(for: first)
        let rgb = try XCTUnwrap(PixelSampler.sample(at: point, in: corrected), code)
        XCTAssertLessThanOrEqual(max(rgb.red, rgb.green, rgb.blue) - min(rgb.red, rgb.green, rgb.blue),
            3.0 / 255 + 1e-9, code)
        let second = try await pick(in: corrected)
        let firstKelvin = baseline + first.temperature * 45
        let secondKelvin = baseline + second.temperature * 45
        print(String(format: "%@ %.0f K → %.1f K / %+.2f → %.1f K / %+.2f (Δ %+.1f K / %+.2f)",
            code, baseline, firstKelvin, first.tint, secondKelvin, second.tint,
            secondKelvin - firstKelvin, second.tint - first.tint))
        if code == "S2" {
            XCTAssertGreaterThan(baseline - firstKelvin, 400, code)
        }
        XCTAssertLessThan(abs(secondKelvin - firstKelvin), 60, code)
        XCTAssertLessThan(abs(second.tint - first.tint), 1.5, code)
    }

    private static func neutralProbePoint(in image: CGImage, upperHighlights: Bool) -> CGPoint? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let rows = upperHighlights ? 6...49 : 7...93
        let step = upperHighlights ? 1 : 2
        let brightness = upperHighlights ? 0.73...0.92 : 0.24...0.85
        let targetBrightness = upperHighlights ? 0.84 : 0.46
        var best: (point: CGPoint, score: Double)?
        for row in stride(from: rows.lowerBound, through: rows.upperBound, by: step) {
            for column in stride(from: 7, through: 93, by: step) {
                let point = CGPoint(x: width * CGFloat(column) / 100, y: height * CGFloat(row) / 100)
                let neighbors = [point, CGPoint(x: point.x + 3, y: point.y),
                    CGPoint(x: point.x, y: point.y + 3)]
                let colors = neighbors.compactMap { PixelSampler.sample(at: $0, in: image) }
                guard colors.count == neighbors.count else { continue }
                let levels = colors.map { 0.2126 * $0.red + 0.7152 * $0.green + 0.0722 * $0.blue }
                guard let low = levels.min(), let high = levels.max(),
                      brightness.contains(low), brightness.contains(high), high - low < 0.035 else { continue }
                let saturation = colors.map { max($0.red, $0.green, $0.blue) - min($0.red, $0.green, $0.blue) }
                let score = saturation.reduce(0, +) / Double(colors.count)
                    + abs(levels[0] - targetBrightness) * 0.15
                if score < best?.score ?? .infinity { best = (point, score) }
            }
        }
        return best?.point
    }

    // MARK: - Performance (spec §11: interactive preview target ≤150ms)

    /// Measures a cold frame and successive slider values for each drag.
    func testInteractivePreviewLatencyForARealPhoto() async throws {
        let url = try firstSonyFixture()
        let decoder = CoreImageRawDecoder()
        let renderService = ImageRenderService()
        let latestTiming = OSAllocatedUnfairLock(initialState: PreviewStageTimings())
        let subject = PreviewSubject(UUID())
        let clock = ContinuousClock()
        let quality = DecodeQuality.interactive(maximumPixelDimension: 1_600)

        for control in ["exposure", "whiteBalance"] {
            let renderer = CoreImagePreviewRenderer(
                decoder: decoder,
                renderService: renderService,
                stageTimingObserver: { timing in latestTiming.withLock { $0 = timing } }
            )
            for tick in 0...10 {
                let adjustments = control == "exposure"
                    ? PhotoAdjustments(exposure: Double(tick) / 10)
                    : PhotoAdjustments(temperature: Double(tick) * 2)
                let start = clock.now
                var request = PreviewRequest(
                    subject: subject,
                    url: url,
                    adjustments: adjustments,
                    targetPixelDimension: 1_600,
                    quality: .interactive
                )
                request.isContinuousGesture = true
                if control == "whiteBalance" { request.dragWhiteBalanceAnchor = .asShot }
                let image = try await renderer.render(request)
                let wall = clock.now - start
                let timing = latestTiming.withLock { $0 }
                print(String(format: "RAWPreview %@ tick=%d rawDecode=%.3f adjustmentGraph=%.3f bitmap=%.3f total=%.3f",
                    control, tick, timing.rawDecode * 1_000, timing.globalAdjustmentGraph * 1_000,
                    timing.finalMakeCGImage * 1_000, timing.totalMaterialized * 1_000)
                    + " wall=\(wall) pixels=\(image.cgImage.width)x\(image.cgImage.height)")
            }
        }

        // Also materialize the same decoded graph without the adjustment
        // pipeline to estimate the cost of evaluating RAW through Core Image.
        let decoded = try decoder.decode(RawDecodeRequest(url: url, quality: quality))
        for _ in 0..<3 {
            let start = clock.now
            _ = try renderService.makeCGImage(decoded.image)
            print("RAWPreview decodedGraphBitmap=\(clock.now - start)")
        }
    }

    func testInteractiveWhiteBalanceApproximationForARealPhoto() async throws {
        let url = try firstSonyFixture()
        let renderer = CoreImagePreviewRenderer()
        var request = PreviewRequest(
            subject: PreviewSubject(UUID()), url: url, adjustments: .neutral,
            targetPixelDimension: 1_600, quality: .interactive
        )
        request.isContinuousGesture = true
        for (temperature, tint) in [(10.0, 0.0), (20, 0), (-20, 0), (0, 20), (0, -20)] {
            request.adjustments = PhotoAdjustments(temperature: temperature, tint: tint)
            request.dragWhiteBalanceAnchor = .asShot
            let approximate = try await renderer.render(request).cgImage
            request.dragWhiteBalanceAnchor = nil
            let exact = try await renderer.render(request).cgImage
            XCTAssertEqual(approximate.width, exact.width)
            XCTAssertEqual(approximate.height, exact.height)
            guard approximate.width == exact.width, approximate.height == exact.height else { return }
            XCTAssertEqual(exact.bitsPerPixel, 32)
            XCTAssertEqual(approximate.bitsPerPixel, 32)
            guard exact.bitsPerPixel == 32, approximate.bitsPerPixel == 32 else { return }
            let approximateBytes = try XCTUnwrap(approximate.dataProvider?.data) as Data
            let exactBytes = try XCTUnwrap(exact.dataProvider?.data) as Data
            var differences: [Int] = []
            for y in stride(from: 0, to: exact.height, by: 8) {
                for x in stride(from: 0, to: exact.width, by: 8) {
                    for channel in 0..<3 {
                        let offset = 4 * x + channel
                        differences.append(abs(Int(approximateBytes[y * approximate.bytesPerRow + offset])
                            - Int(exactBytes[y * exact.bytesPerRow + offset])))
                    }
                }
            }
            let p95 = differences.sorted()[Int(ceil(Double(differences.count) * 0.95)) - 1]
            let mean = Double(differences.reduce(0, +)) / Double(differences.count)
            print(String(format: "RAWPreviewWBDifference temperature=%+.0f tint=%+.0f mean=%.2f p95=%d",
                         temperature, tint, mean, p95))
        }
    }

}

private func XCTAssertEqual(
    _ lhs: CGFloat,
    _ rhs: CGFloat,
    accuracy: CGFloat,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertLessThanOrEqual(abs(lhs - rhs), accuracy, file: file, line: line)
}
