import CoreImage
import PhotoLibraryCore
@testable import RawProcessingCore
import XCTest
@testable import EditorCore

@MainActor
final class EditorSessionSkyMaskTests: XCTestCase {
    func testDragFrameIntervalWithAndWithoutRealDetection() async throws {
        guard let directory = ProcessInfo.processInfo.environment["LUMAHARBOR_SKY_MODEL_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set LUMAHARBOR_SKY_MODEL_DIR to run the Core ML drag benchmark.")
        }
        let model = DETRSkyModel(url: DETRSkyModel.modelURL(in: URL(fileURLWithPath: directory)))
        await model.prewarm { _ in }
        let detectionStore = SkyMaskStore(
            cacheDirectory: nil, sources: [ModelSkyMaskSource(model: model)], memoryByteBudget: 0
        )
        let renderer = CoreImagePreviewRenderer(
            decoder: SkyPreviewDecoder(size: CGSize(width: 1_536, height: 1_024)),
            skyMaskStore: SkyMaskStore(cacheDirectory: nil, sources: [])
        )
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer), previewRenderer: renderer,
            loadAdjustments: { _ in .neutral }, saveAdjustments: { _, _ in },
            computeHistogram: { _ in nil }, computeVectorscope: { _ in nil }
        ))
        defer { editor.close() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(count: 40 * 1_024 * 1_024).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        editor.open(
            photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
                fingerprint: FileFingerprint(fileSize: 40 * 1_024 * 1_024, edgeDigest: "synthetic"), status: .ready),
            sourceURL: file, adjustments: .neutral, isReadOnly: false
        )
        try await waitForSettled(editor)
        let input = try XCTUnwrap(editor.skyMaskInput)

        // ABBA order from the preview-fluency harness. Count elapsed time
        // between adjacent published frames within each 60 Hz drag.
        var idle: [Double] = []
        var busy: [Double] = []
        for detecting in [false, true, true, false] {
            let detection = detecting ? Task.detached(priority: .utility) {
                var count = 0
                while !Task.isCancelled, let mask = try? await detectionStore.resolve(input) {
                    guard mask.availability != .sourceUnavailable else { break }
                    count += 1
                }
                return count
            } : nil
            defer { detection?.cancel() }
            var frames: [ContinuousClock.Instant] = []
            let observation = editor.renderState.$previewImage.dropFirst().sink { image in
                if image != nil { frames.append(.now) }
            }
            editor.beginAdjustmentGesture()
            let start = ContinuousClock.now
            for tick in 1...90 {
                editor.previewContinuousEdit { $0.exposure = Double(tick) / 45 }
                try await ContinuousClock().sleep(
                    until: start + .nanoseconds(Int64(tick) * 1_000_000_000 / 60), tolerance: .zero
                )
            }
            observation.cancel()
            detection?.cancel()
            if let count = await detection?.value {
                XCTAssertGreaterThan(count, 0, "a real detector must run during the measured drag")
                print("SkyDragDetections=\(count)")
            }
            let intervals = zip(frames, frames.dropFirst()).map { first, second in
                let duration = first.duration(to: second).components
                return Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15
            }
            if detecting { busy.append(contentsOf: intervals) }
            else { idle.append(contentsOf: intervals) }
            editor.commitContinuousEdit()
            try await waitForSettled(editor)
        }

        for (label, durations) in [("idle", idle), ("detecting", busy)] {
            XCTAssertGreaterThan(durations.count, 10)
            let sorted = durations.sorted()
            guard let maximum = sorted.last else { continue }
            let median = sorted[Int(ceil(Double(sorted.count) * 0.5)) - 1]
            let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
            print(String(format: "SkyDragIntervalMS %@ n=%d p50=%.3f p95=%.3f max=%.3f",
                         label, sorted.count, median, p95, maximum))
        }
    }

    func testLibraryComparisonAppliesSkyFromItsDecodedPreview() async throws {
        let source = SolidSkySource()
        let renderer = CoreImagePreviewRenderer(
            decoder: SkyPreviewDecoder(), skyMaskStore: SkyMaskStore(cacheDirectory: nil, sources: [source])
        )
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "synthetic"), status: .ready)

        let before = try await PhotoComparisonPreview.load(
            photo: photo, url: file, adjustments: .neutral, targetPixelDimension: 192, renderer: renderer
        )
        let after = try await PhotoComparisonPreview.load(
            photo: photo, url: file,
            adjustments: PhotoAdjustments(localAdjustments: [
                LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
            ]),
            targetPixelDimension: 192, renderer: renderer
        )
        let baseline = try XCTUnwrap(before.image.cgImage.dataProvider?.data) as Data
        let adjusted = try XCTUnwrap(after.image.cgImage.dataProvider?.data) as Data
        XCTAssertNotEqual(baseline, adjusted)
    }

    private func waitForSettled(_ editor: EditorSession) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while editor.previewImage == nil || editor.previewQuality != .high || editor.renderState.isRendering {
            guard ContinuousClock.now < deadline else { throw PreviewTimedOut() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private struct PreviewTimedOut: Error {}

    func testEditingRendersWhileSkyDetectionRunsAndPhotoChangeCancelsIt() async throws {
        let sourceStarted = expectation(description: "sky source received the opening decode")
        let sourceCancelled = expectation(description: "old photo detection was cancelled")
        let source = SlowSkySource(started: sourceStarted, cancelled: sourceCancelled)
        let renderer = CoreImagePreviewRenderer(
            decoder: SkyPreviewDecoder(), skyMaskStore: SkyMaskStore(cacheDirectory: nil, sources: [source])
        )
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer), previewRenderer: renderer,
            loadAdjustments: { _ in .neutral }, saveAdjustments: { _, _ in }
        ))
        defer { editor.close() }

        func open(_ name: String, adjustments: PhotoAdjustments) {
            editor.open(
                photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: name,
                    fingerprint: FileFingerprint(fileSize: 4, edgeDigest: name), status: .ready),
                sourceURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + name),
                adjustments: adjustments, isReadOnly: false
            )
        }
        open("first.ARW", adjustments: PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky)]))
        await fulfillment(of: [sourceStarted], timeout: 5)
        try await waitForSettled(editor)
        let firstFrame = try XCTUnwrap(editor.previewImage)
        editor.beginAdjustmentGesture()
        editor.previewContinuousEdit { $0.exposure = 1 }
        let deadline = ContinuousClock.now + .seconds(4)
        while editor.previewImage === firstFrame, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertFalse(editor.previewImage === firstFrame)
        XCTAssertEqual(editor.previewQuality, .interactive)
        XCTAssertNil(editor.skyMaskAvailability)

        open("second.ARW", adjustments: .neutral)
        await fulfillment(of: [sourceCancelled], timeout: 5)
        XCTAssertNil(editor.skyMaskAvailability)
    }
}

private struct SolidSkySource: SkyMaskSource {
    let identifier = "solid-sky-test"

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        guard request.preview != nil else { return nil }
        return SkyCoarseMask(width: 1, height: 1, pixels: [255])
    }
}

private struct SlowSkySource: SkyMaskSource {
    let identifier = "slow-sky-test"
    let started: XCTestExpectation
    let cancelled: XCTestExpectation

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        XCTAssertNotNil(request.preview)
        XCTAssertFalse(Thread.isMainThread)
        started.fulfill()
        do {
            try await Task.sleep(for: .seconds(30))
        } catch is CancellationError {
            cancelled.fulfill()
            throw CancellationError()
        }
        return nil
    }
}

private struct SkyPreviewDecoder: RawDecoding {
    let identifier = DecoderIdentifier(kind: "sky-preview-test", version: "1")
    var size = CGSize(width: 192, height: 128)

    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata() }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        let image = CIImage(color: CIColor(red: 0.2, green: 0.3, blue: 0.4))
            .cropped(to: CGRect(origin: .zero, size: size))
        return DecodedRawImage(
            image: image, nativePixelSize: image.extent.size, decodedPixelSize: image.extent.size,
            baselineTemperature: 5_500, baselineTint: 0, metadata: RawMetadata()
        )
    }
}
