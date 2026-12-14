import CoreImage
import CoreVideo
import XCTest
@testable import RawProcessingCore

final class SkyMaskConfidenceTests: XCTestCase {
    func testOpenSkyAndEmptyImagesNeverRunLetterbox() async throws {
        let open = grid { _, y in y < 12 }
        let empty = grid { _, _ in false }
        for expected in [open, empty] {
            let model = ConfidenceTestModel(outputs: [expected])
            let source = ModelSkyMaskSource(model: model)
            let actual = try await source.coarseSkyMask(for: request)
            let predictions = await model.predictions
            XCTAssertEqual(actual, expected)
            XCTAssertEqual(predictions, 1)
        }
    }

    func testSmallFragmentedRegionRunsLetterboxEvenWithADominantComponent() {
        let mask = grid { x, y in (y == 0 && x < 31) || (x == 31 && y == 31) }
        XCTAssertTrue(SkyMaskConfidence.isSuspicious(mask))
        XCTAssertFalse(SkyMaskConfidence.isSuspicious(grid { x, y in y == 0 && x < 31 }))
    }

    func testDisagreementClearsFragmentedSky() async throws {
        let primary = grid { x, y in (x < 4 && y < 4) || (x > 20 && y > 20) }
        let empty = grid { _, _ in false }
        let model = ConfidenceTestModel(outputs: [primary, empty])
        let output = try await ModelSkyMaskSource(model: model).coarseSkyMask(for: request)
        let predictions = await model.predictions
        XCTAssertEqual(output, empty)
        XCTAssertEqual(predictions, 2)
    }

    func testAgreementPreservesFragmentedSkyAfterRemovingLetterboxPadding() async throws {
        let primary = grid { x, y in (x < 6 || x > 24) && y < 16 }
        // The source is 2:1. The 32x16 content occupies model rows 8..<24.
        let padded = grid { x, y in (x < 6 || x > 24) && (8..<16).contains(y) }
        let model = ConfidenceTestModel(outputs: [primary, padded])
        let output = try await ModelSkyMaskSource(model: model).coarseSkyMask(for: request)
        let predictions = await model.predictions
        XCTAssertEqual(output, primary)
        XCTAssertEqual(predictions, 2)
    }

    private var request: SkyMaskSourceRequest {
        let preview = CIImage(color: .gray).cropped(to: CGRect(x: 7, y: 3, width: 96, height: 48))
        return SkyMaskSourceRequest(url: URL(fileURLWithPath: "/synthetic"), preview: preview)
    }

    private func grid(_ contains: (Int, Int) -> Bool) -> SkyCoarseMask {
        let pixels: [UInt8] = (0..<32).flatMap { y in
            (0..<32).map { x in contains(x, y) ? 255 : 0 }
        }
        return SkyCoarseMask(width: 32, height: 32, pixels: pixels)
    }
}

private actor ConfidenceTestModel: SkySegmentationModel {
    nonisolated let inputSize = 32
    nonisolated let version = "confidence-fake-v1"
    private let outputs: [SkyCoarseMask]
    private(set) var predictions = 0

    init(outputs: [SkyCoarseMask]) {
        self.outputs = outputs
    }

    func predict(_ input: SkyModelInput) throws -> SkyModelScores {
        XCTAssertEqual(CVPixelBufferGetWidth(input.pixels), inputSize)
        XCTAssertEqual(CVPixelBufferGetHeight(input.pixels), inputSize)
        guard predictions < outputs.count else { throw UnexpectedInference() }
        let mask = outputs[predictions]
        predictions += 1
        return SkyModelScores(
            width: mask.width, height: mask.height, scores: mask.pixels.map { Float($0) / 255 }, encoding: .classIDs
        )
    }

    private struct UnexpectedInference: Error {}
}
