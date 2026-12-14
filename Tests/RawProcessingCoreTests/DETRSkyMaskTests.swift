import CoreImage
import CoreVideo
import os
import XCTest
@testable import RawProcessingCore

final class DETRSkyMaskTests: XCTestCase {
    // Run this filter in a fresh process for each cold-with-cache sample.
    func testCoarseLatencyFromDecodedPreview() async throws {
        try await measureCoarseLatency(passes: 1)
    }

    func testTwoPassCoarseLatencyFromDecodedPreview() async throws {
        try await measureCoarseLatency(passes: 2)
    }

    private func measureCoarseLatency(passes: Int) async throws {
        let model = try Self.localModel()
        let source = LatencySource(model: model, passes: passes)
        let store = SkyMaskStore(cacheDirectory: nil, sources: [source], memoryByteBudget: 0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(count: 40 * 1_024 * 1_024).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let preview = Self.preview
        let context = CIContext(options: [.cacheIntermediates: false])
        var times: [Double] = []
        var reportedAvailability: SkyMaskAvailability?
        for _ in 0..<11 {
            let start = ContinuousClock.now
            let result = try await store.resolve(.init(url: url, preview: preview))
            if let image = result.renderMask(sourceExtent: preview.extent, geometry: .neutral) {
                XCTAssertNotNil(context.createCGImage(image, from: image.extent))
            }
            let duration = start.duration(to: .now).components
            times.append(Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15)
            reportedAvailability = result.availability
            XCTAssertEqual(result.mask?.pixels.count, 448 * 448)
        }
        let durations = times.map { String(format: "%.3f", $0) }.joined(separator: ",")
        print("SkyCoarseLatencyMS passes=\(passes) availability=\(String(describing: reportedAvailability)) values=\(durations)")
    }

    func testPreprocessingKeepsSolidImageOpaqueAtResampledEdges() throws {
        for bounds in [
            CGRect(x: 3, y: 5, width: 173, height: 107),
            CGRect(x: 3, y: 5, width: 17, height: 11)
        ] {
            let image = CIImage(color: .white).cropped(to: bounds)
            let input = try XCTUnwrap(ModelSkyMaskSource.modelInput(from: image, size: 32))
            let pixels = input.pixels
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixels)
            for y in [0, 31] {
                for x in [0, 31] {
                    XCTAssertEqual(base[y * stride + x * 4], 255)
                    XCTAssertEqual(base[y * stride + x * 4 + 3], 255)
                }
            }
        }
    }

    func testRejectsInvalidLabelStrides() {
        XCTAssertTrue(DETRSkyModel.labelStridesFit(size: 4, row: 4, column: 1, count: 16))
        XCTAssertTrue(DETRSkyModel.labelStridesFit(size: 4, row: 1, column: 5, count: 19))
        XCTAssertFalse(DETRSkyModel.labelStridesFit(size: 4, row: 5, column: 1, count: 18))
        XCTAssertFalse(DETRSkyModel.labelStridesFit(size: 4, row: -1, column: 4, count: 16))
        XCTAssertFalse(DETRSkyModel.labelStridesFit(size: 4, row: Int.max, column: 1, count: 16))
        XCTAssertFalse(DETRSkyModel.labelStridesFit(size: 4, row: Int.max / 2, column: 1, count: 16))
    }

    func testPrewarmProgressIsSkippedInLaterModelInstance() async throws {
        let url = try Self.localModelURL()
        let suite = "DETRSkyMaskTests-\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let first = DETRSkyModel(url: url, preferences: preferences)
        let rebuilt = OSAllocatedUnfairLock(initialState: [Bool]())
        await first.prewarm { preparing in rebuilt.withLock { $0.append(preparing) } }
        XCTAssertEqual(rebuilt.withLock { $0 }, [true, false])

        let second = DETRSkyModel(url: url, preferences: preferences)
        let reused = OSAllocatedUnfairLock(initialState: [Bool]())
        await second.prewarm { preparing in reused.withLock { $0.append(preparing) } }
        XCTAssertTrue(reused.withLock { $0.isEmpty })
    }

    func testMissingCompiledModelReportsSourceUnavailable() async throws {
        let modelURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SkyMaskStore(
            cacheDirectory: nil,
            sources: [ModelSkyMaskSource(model: DETRSkyModel(url: modelURL))]
        )
        let result = try await store.resolve(.init(url: modelURL, preview: Self.preview))
        XCTAssertEqual(result.availability, .sourceUnavailable)
    }

    func testPinnedModelProduces448By448Mask() async throws {
        let model = try Self.localModel()
        let source = ModelSkyMaskSource(model: model)
        let result = try await source.coarseSkyMask(for: .init(
            url: URL(fileURLWithPath: "/synthetic-preview"), preview: Self.preview
        ))
        let mask = try XCTUnwrap(result)
        XCTAssertEqual(mask.width, 448)
        XCTAssertEqual(mask.height, 448)
        XCTAssertTrue(mask.pixels.allSatisfy { $0 == 0 || $0 == 255 })
    }

    static func localModel() throws -> DETRSkyModel {
        try DETRSkyModel(url: localModelURL())
    }

    private static func localModelURL() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["LUMAHARBOR_SKY_MODEL_DIR"], !path.isEmpty else {
            throw XCTSkip("Set LUMAHARBOR_SKY_MODEL_DIR to the compiled DETR model to run this test.")
        }
        let url = DETRSkyModel.modelURL(in: URL(fileURLWithPath: path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        return url
    }

    static var preview: CIImage {
        let extent = CGRect(x: 0, y: 0, width: 1_536, height: 1_024)
        let ground = CIImage(color: CIColor(red: 0.25, green: 0.32, blue: 0.12)).cropped(to: extent)
        let sky = CIImage(color: CIColor(red: 0.25, green: 0.5, blue: 0.85))
            .cropped(to: CGRect(x: 0, y: 350, width: extent.width, height: 674))
        return sky.composited(over: ground)
    }
}

private struct LatencySource: SkyMaskSource {
    let model: DETRSkyModel
    let passes: Int
    var identifier: String { model.version }

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        try await ModelSkyMaskSource(model: model).coarseSkyMask(for: request) { primary in
            if passes == 1 {
                XCTAssertFalse(SkyMaskConfidence.isSuspicious(primary))
                return false
            }
            // The same horizon is used in both benchmarks. Force the
            // second pass while still running real prediction and agreement.
            return true
        }
    }
}
