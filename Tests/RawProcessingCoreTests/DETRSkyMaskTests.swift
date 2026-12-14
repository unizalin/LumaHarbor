import CoreImage
import XCTest
@testable import RawProcessingCore

final class DETRSkyMaskTests: XCTestCase {
    // Run this filter in a fresh process for each cold-with-cache sample.
    func testCoarseLatencyFromDecodedPreview() async throws {
        let model = try Self.localModel()
        let store = SkyMaskStore(
            cacheDirectory: nil, sources: [ModelSkyMaskSource(model: model)], memoryByteBudget: 0
        )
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
        print("SkyCoarseLatencyMS availability=\(String(describing: reportedAvailability)) values=\(durations)")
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
        guard let path = ProcessInfo.processInfo.environment["LUMAHARBOR_SKY_MODEL_DIR"], !path.isEmpty else {
            throw XCTSkip("Set LUMAHARBOR_SKY_MODEL_DIR to the compiled DETR model to run this test.")
        }
        let url = DETRSkyModel.modelURL(in: URL(fileURLWithPath: path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        return DETRSkyModel(url: url)
    }

    static var preview: CIImage {
        let extent = CGRect(x: 0, y: 0, width: 1_536, height: 1_024)
        let ground = CIImage(color: CIColor(red: 0.25, green: 0.32, blue: 0.12)).cropped(to: extent)
        let sky = CIImage(color: CIColor(red: 0.25, green: 0.5, blue: 0.85))
            .cropped(to: CGRect(x: 0, y: 350, width: extent.width, height: 674))
        return sky.composited(over: ground)
    }
}
