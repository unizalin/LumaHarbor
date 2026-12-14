import CoreImage
import CoreVideo
import XCTest
import os
@testable import RawProcessingCore

final class SkyMaskConfidenceTests: XCTestCase {
    func testModelVersionChangesTheDiskCacheKey() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1, 2, 3]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        func cacheFile(version: String) throws -> URL {
            let source = ModelSkyMaskSource(model: ConfidenceTestModel(outputs: [], version: version))
            let store = SkyMaskStore(cacheDirectory: url.deletingLastPathComponent(), sources: [source])
            return try XCTUnwrap(store.cacheFileURL(for: url))
        }
        XCTAssertNotEqual(try cacheFile(version: "fake-v1"), try cacheFile(version: "fake-v2"))
    }

    func testOpenSkyAndEmptyImagesNeverRunLetterbox() async throws {
        let open = grid { _, y in y < 12 }
        let empty = grid { _, _ in false }
        for expected in [open, empty] {
            let model = ConfidenceTestModel(outputs: [expected])
            let source = ModelSkyMaskSource(model: model)
            let actual = try await source.coarseSkyMask(for: request)
            let predictions = model.predictions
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
        let predictions = model.predictions
        XCTAssertEqual(output, empty)
        XCTAssertEqual(predictions, 2)
        XCTAssertEqual(model.jobs, 1)
    }

    func testAgreementPreservesFragmentedSkyAfterRemovingLetterboxPadding() async throws {
        let primary = grid { x, y in (x < 6 || x > 24) && y < 16 }
        // The source is 2:1. The 32x16 content occupies model rows 8..<24.
        let padded = grid { x, y in (x < 6 || x > 24) && (8..<16).contains(y) }
        let model = ConfidenceTestModel(outputs: [primary, padded])
        let output = try await ModelSkyMaskSource(model: model).coarseSkyMask(for: request)
        let predictions = model.predictions
        XCTAssertEqual(output, primary)
        XCTAssertEqual(predictions, 2)
        XCTAssertEqual(model.jobs, 1)
    }

    func testTransientErrorsOnEitherPassLeaveExportAndDiskCacheRetryable() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fragmented = grid { x, y in (x < 4 && y < 4) || (x > 20 && y > 20) }
        let open = grid { _, y in y < 12 }
        for failurePass in [1, 2] {
            let photo = folder.appendingPathComponent("photo-\(failurePass).dng")
            try Data([UInt8(failurePass)]).write(to: photo)
            let source = ModelSkyMaskSource(model: ConfidenceTestModel(
                outputs: failurePass == 1 ? [nil, open] : [fragmented, nil, open]
            ))
            let cache = folder.appendingPathComponent("masks")
            let store = SkyMaskStore(cacheDirectory: cache, sources: [source])
            let failed = try await store.resolve(.init(url: photo, preview: request.preview))
            XCTAssertEqual(failed.availability, .sourceUnavailable)
            let file = try XCTUnwrap(store.cacheFileURL(for: photo))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            let exported = try await store.resolve(.init(url: photo, preview: request.preview))
            XCTAssertEqual(exported.mask, open)
            let reopened = SkyMaskStore(cacheDirectory: cache, sources: [source])
            let persisted = try await reopened.resolve(.init(url: photo, preview: request.preview))
            XCTAssertEqual(persisted.mask, open)
        }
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

private final class ConfidenceTestModel: SkySegmentationModel {
    let inputSize = 32
    let version: String
    private let outputs: [SkyCoarseMask?]
    private let counts = OSAllocatedUnfairLock(initialState: (jobs: 0, predictions: 0))
    var predictions: Int { counts.withLock { $0.predictions } }
    var jobs: Int { counts.withLock { $0.jobs } }

    init(outputs: [SkyCoarseMask?], version: String = "confidence-fake-v1") {
        self.outputs = outputs
        self.version = version
    }

    func withPredictionSession<T: Sendable>(
        _ operation: @escaping @Sendable ((SkyModelInput) throws -> SkyModelScores) throws -> T
    ) async throws -> T {
        counts.withLock { $0.jobs += 1 }
        return try operation(predict)
    }

    private func predict(_ input: SkyModelInput) throws -> SkyModelScores {
        XCTAssertEqual(CVPixelBufferGetWidth(input.pixels), inputSize)
        XCTAssertEqual(CVPixelBufferGetHeight(input.pixels), inputSize)
        let index = counts.withLock { counts in
            defer { counts.predictions += 1 }
            return counts.predictions
        }
        guard index < outputs.count else { throw UnexpectedInference() }
        let output = outputs[index]
        guard let mask = output else { throw UnexpectedInference() }
        return SkyModelScores(
            width: mask.width, height: mask.height, scores: mask.pixels.map { Float($0) / 255 }, encoding: .classIDs
        )
    }

    private struct UnexpectedInference: Error {}
}
