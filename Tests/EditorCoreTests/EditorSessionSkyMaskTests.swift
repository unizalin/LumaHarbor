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
        var detectorRequest = PreviewRequest(
            subject: PreviewSubject(UUID()), url: file, adjustments: .neutral,
            targetPixelDimension: 1_536, quality: .high
        )
        detectorRequest.capturesSkyMaskInput = true
        let detectorFrame = try await renderer.render(detectorRequest)
        let input = try XCTUnwrap(detectorFrame.skyMaskInput)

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

    func testSkySourceFailureDoesNotRetryOnEditsAndReopenAllowsDetection() async throws {
        let source = TrackingSkySource(failFirst: true)
        let editor = makeEditor(source)
        defer { editor.close() }
        let photo = openSkyPhoto(editor)
        try await waitForSky(editor, .sourceUnavailable)
        editor.updateAdjustments { $0.exposure = 1 }
        try await waitForSettled(editor)
        let attemptsAfterEdit = await source.versions.count
        XCTAssertEqual(attemptsAfterEdit, 1)

        openSkyPhoto(editor, photo: photo)
        try await waitForSky(editor, .detected)
        let finalAttempts = await source.versions.count
        XCTAssertEqual(finalAttempts, 2)
    }

    func testMemoryPressureCancelsDetectionAndSliderDoesNotRestartIt() async throws {
        let started = expectation(description: "detection started")
        let cancelled = expectation(description: "detection cancelled")
        started.assertForOverFulfill = false
        cancelled.assertForOverFulfill = false
        let editor = makeEditor(SlowSkySource(started: started, cancelled: cancelled))
        defer { editor.close() }
        openSkyPhoto(editor)
        await fulfillment(of: [started], timeout: 5)
        editor.releaseSkyModelForMemoryPressure()
        await fulfillment(of: [cancelled], timeout: 5)
        editor.updateAdjustments { $0.exposure = 1 }
        try await waitForSettled(editor)
        XCTAssertEqual(editor.skyMaskAvailability, .sourceUnavailable)
        XCTAssertNil(editor.skyMaskTask)
    }

    func testMemoryPressureWithoutRunningDetectionDoesNotBlockLaterSky() async throws {
        let editor = makeEditor(TrackingSkySource())
        defer { editor.close() }
        openSkyPhoto(editor, adjustments: .neutral)
        try await waitForSettled(editor)
        editor.releaseSkyModelForMemoryPressure()
        editor.updateAdjustments { $0.localAdjustments = [LocalAdjustment(kind: .sky)] }
        try await waitForSky(editor, .detected)
    }

    func testRemovingAndReaddingSkyRetriesAfterMemoryPressure() async throws {
        let started = expectation(description: "detection started")
        let cancelled = expectation(description: "detection cancelled")
        started.assertForOverFulfill = false
        cancelled.assertForOverFulfill = false
        let source = SlowSkySource(started: started, cancelled: cancelled)
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor)
        await fulfillment(of: [started], timeout: 5)
        editor.releaseSkyModelForMemoryPressure()
        await fulfillment(of: [cancelled], timeout: 5)
        try await waitForSky(editor, .sourceUnavailable)
        editor.updateAdjustments { $0.localAdjustments = [] }
        try await waitForSettled(editor)
        editor.updateAdjustments { $0.localAdjustments = [LocalAdjustment(kind: .sky)] }
        try await waitForSettled(editor)
        XCTAssertNotEqual(editor.skyMaskAvailability, .sourceUnavailable)
        XCTAssertNotNil(editor.skyMaskTask)
    }

    func testComparisonSnapshotWithoutSkyKeepsDetectedMask() async throws {
        let source = TrackingSkySource()
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor)
        try await waitForSky(editor, .detected)
        let fadeDeadline = ContinuousClock.now + .seconds(5)
        while editor.skyMaskStrength < 1 {
            guard ContinuousClock.now < fadeDeadline else { throw PreviewTimedOut() }
            try await Task.sleep(for: .milliseconds(5))
        }
        editor.setComparisonSnapshot(EditSnapshot(name: "Before", adjustments: .neutral))
        try await waitForSettled(editor)
        XCTAssertEqual(editor.skyMaskAvailability, .detected)
        editor.setComparisonSnapshot(nil)
        XCTAssertEqual(editor.skyMaskAvailability, .detected)
        XCTAssertEqual(editor.skyMaskStrength, 1)
        try await waitForSettled(editor)
        let attempts = await source.versions.count
        XCTAssertEqual(attempts, 1)
    }

    func testSwitchingCameraProfileAndDecoderLensRecapturesSkyInput() async throws {
        let source = TrackingSkySource()
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor)
        try await waitForSky(editor, .detected)
        editor.updateAdjustments { $0.rawCameraProfile = .init(requestedName: "Synthetic Camera Profile") }
        try await waitForSky(editor, .detected)
        editor.updateAdjustments { $0.lensCorrection.mode = .automatic }
        try await waitForSky(editor, .detected)
        let versions = await source.versions
        XCTAssertEqual(versions.count, 3)
        XCTAssertEqual(Set(versions).count, 3)
    }

    func testPreviewWithoutSkyDoesNotRequestDetectorInput() async throws {
        let editor = makeEditor(TrackingSkySource())
        defer { editor.close() }
        openSkyPhoto(editor, adjustments: .neutral)
        try await waitForSettled(editor)
        XCTAssertEqual(editor.displayedFrameContext?.request.capturesSkyMaskInput, false)
        XCTAssertNil(editor.skyMaskTask)
    }

    private func makeEditor(_ source: any SkyMaskSource) -> EditorSession {
        let renderer = CoreImagePreviewRenderer(
            decoder: SkyPreviewDecoder(), skyMaskStore: SkyMaskStore(cacheDirectory: nil, sources: [source])
        )
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer), previewRenderer: renderer,
            loadAdjustments: { _ in .neutral }, saveAdjustments: { _, _ in }
        ))
        return editor
    }

    @discardableResult
    private func openSkyPhoto(
        _ editor: EditorSession, photo: PhotoAsset? = nil,
        adjustments: PhotoAdjustments = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky)])
    ) -> PhotoAsset {
        let opened = photo ?? PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
            fingerprint: FileFingerprint(fileSize: 0, edgeDigest: "synthetic"), status: .ready)
        editor.open(photo: opened, sourceURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                    adjustments: adjustments, isReadOnly: false)
        return opened
    }

    private func waitForSky(_ editor: EditorSession, _ availability: SkyMaskAvailability) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while editor.skyMaskAvailability != availability {
            guard ContinuousClock.now < deadline else { throw PreviewTimedOut() }
            try await Task.sleep(for: .milliseconds(5))
        }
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

private actor TrackingSkySource: SkyMaskSource {
    nonisolated let identifier = "tracking-sky-test"
    private(set) var versions: [String] = []
    var failFirst = false

    init(failFirst: Bool = false) {
        self.failFirst = failFirst
    }

    func coarseSkyMask(for request: SkyMaskSourceRequest) throws -> SkyCoarseMask? {
        versions.append(request.decodeVersion)
        if failFirst && versions.count == 1 { throw SourceError.unavailable }
        return SkyCoarseMask(width: 1, height: 1, pixels: [255])
    }

    private enum SourceError: Error { case unavailable }
}
