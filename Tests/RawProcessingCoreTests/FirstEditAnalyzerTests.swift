import CoreGraphics
import CoreImage
import os
import XCTest
@testable import RawProcessingCore

/// The path from the button to the result, with a synthetic photo and a synthetic sky.
final class FirstEditAnalyzerTests: XCTestCase {
    private static let size = CGSize(width: 240, height: 180)

    /// Upper 60%: a sky with soft clouds. Below: dark ground.
    private static func photo(sky: Double = 0.65) -> CIImage {
        let width = Int(size.width), height = Int(size.height)
        var values = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) / Double(width), v = Double(y) / Double(height)
                let value = v < 0.6 ? sky + 0.04 * sin(u * 16) * cos(v * 20) : 0.05
                let linear = value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                for channel in 0..<3 { values[(y * width + x) * 4 + channel] = Float(linear) }
            }
        }
        return CIImage(
            bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: width * 16, size: size,
            format: .RGBAf, colorSpace: ImageRenderService.workingColorSpace
        )
    }

    private struct Decoder: RawDecoding {
        let identifier = DecoderIdentifier(kind: "first-edit-test", version: "1")
        let image: CIImage
        func supportsFile(at url: URL) -> Bool { true }
        func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata() }
        func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
            DecodedRawImage(
                image: image, nativePixelSize: image.extent.size, decodedPixelSize: image.extent.size,
                baselineTemperature: 5_500, baselineTint: 0,
                metadata: RawMetadata(pixelWidth: Int(image.extent.width), pixelHeight: Int(image.extent.height))
            )
        }
    }

    private final class Sky: SkyMaskSource {
        let identifier = "first-edit-test-sky"
        let share: Double
        let fails: Bool
        let calls = OSAllocatedUnfairLock(initialState: 0)

        init(share: Double = 0.6, fails: Bool = false) {
            self.share = share
            self.fails = fails
        }

        func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
            calls.withLock { $0 += 1 }
            if fails { throw FirstEditError.unavailable }
            let pixels = (0..<100 * 100).map { UInt8(Double($0 / 100) < share * 100 ? 255 : 0) }
            return SkyCoarseMask(width: 100, height: 100, pixels: pixels)
        }
    }

    private var url: URL!

    override func setUpWithError() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("synthetic".utf8).write(to: url)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: url) }

    private func analyzer(_ sky: Sky, photo: CIImage = photo()) -> FirstEditAnalyzer {
        FirstEditAnalyzer(renderer: CoreImagePreviewRenderer(
            decoder: Decoder(image: photo), skyMaskStore: SkyMaskStore(cacheDirectory: nil, sources: [sky])
        ), pixelDimension: 240, gridDimension: 160)
    }

    private func values(_ recipe: FirstEditCloudRecipe) -> [Double] {
        [recipe.highlights ?? 0, recipe.luminanceMin, recipe.fade.y, recipe.fade.range, recipe.exposure,
         recipe.contrast, recipe.saturation, recipe.secondExposure, recipe.secondContrast]
    }

    func testASecondRunIgnoresItsOwnLayers() async throws {
        let sky = Sky(), analyzer = analyzer(sky)
        let first = try await analyzer.clouds(for: FirstEditRequest(url: url, adjustments: PhotoAdjustments()))
        guard case .suggested(let recipe) = first else { return XCTFail("\(first)") }
        // The sky sits on top, so the fade ends at its lower edge.
        XCTAssertEqual(recipe.fade.y, 0.6 * 0.83, accuracy: 0.02)

        var adjustments = PhotoAdjustments()
        adjustments.localAdjustments = recipe.layers()
        let second = try await analyzer.clouds(for: FirstEditRequest(url: url, adjustments: adjustments))
        guard case .suggested(let again) = second else { return XCTFail("\(second)") }
        XCTAssertEqual(values(again), values(recipe))
        XCTAssertEqual(sky.calls.withLock { $0 }, 1, "the sky position is reused")
    }

    func testTheUsersCropAndHighlightsAreRespected() async throws {
        let analyzer = analyzer(Sky(), photo: Self.photo(sky: 0.85))
        let plain = try await analyzer.clouds(for: FirstEditRequest(url: url, adjustments: PhotoAdjustments()))
        guard case .suggested(let recovered) = plain else { return XCTFail("\(plain)") }
        XCTAssertEqual(recovered.highlights, FirstEditCloudSolver.recoveredHighlights)

        var adjustments = PhotoAdjustments(highlights: -10)
        adjustments.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 1, height: 0.8)
        let cropped = try await analyzer.clouds(for: FirstEditRequest(url: url, adjustments: adjustments))
        guard case .suggested(let recipe) = cropped else { return XCTFail("\(cropped)") }
        XCTAssertNil(recipe.highlights, "a value that the user set stays")
        XCTAssertEqual(recipe.fade.y, 0.6 * 0.83 / 0.8, accuracy: 0.02, "the fade is relative to the crop")
    }

    func testAFailedOrMissingModelIsNotAnAnswer() async throws {
        let request = FirstEditRequest(url: url, adjustments: PhotoAdjustments())
        do {
            _ = try await analyzer(Sky(fails: true)).clouds(for: request)
            XCTFail("a failed detection must not look like a photo without a sky")
        } catch { XCTAssertEqual(error as? FirstEditError, .unavailable) }
        do {
            _ = try await analyzer(Sky()).scene(for: request)
            XCTFail("this source cannot find people")
        } catch { XCTAssertEqual(error as? FirstEditError, .unavailable) }
        let none = try await analyzer(Sky(share: 0)).clouds(for: request)
        XCTAssertEqual(none, .leftAlone(.noSky))
    }

    func testThumbnailShowsTheCrop() throws {
        let scene = FirstEditScene(image: try TestImage.make(width: 200, height: 100), things: [])
        let part = scene.thumbnail(of: NormalizedCropRect(x: 0.5, y: 0, width: 0.25, height: 1))
        XCTAssertEqual([part.width, part.height], [50, 100])
        XCTAssertEqual(scene.thumbnail(of: nil).width, 200)
    }

    /// Needs the installed model. Reading every class must not change the sky.
    func testSkyScoresComeFromTheSameLabels() async throws {
        guard let model = DETRSkyModel.installed() else { throw XCTSkip("no sky model on this Mac") }
        let input = try XCTUnwrap(ModelSkyMaskSource.modelInput(from: Self.photo(), size: model.inputSize))
        let labels = try await model.withLabelSession { try $0(input) }
        let scores = try await model.withPredictionSession { try $0(input) }
        XCTAssertEqual(scores.scores, labels.values.map { $0 == SceneLabels.sky ? 1 : 0 })
        XCTAssertEqual(labels.values.count, model.inputSize * model.inputSize)
    }
}
