import CoreGraphics
import CoreImage
import PhotoLibraryCore
import PresetCore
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
        // This case verifies a fresh detector request after reopening. Keep
        // the memory cache disabled so the third attempt is not a cache hit
        // for the same content and decode version.
        let editor = makeEditor(source, memoryByteBudget: 0)
        defer { editor.close() }
        let photo = openSkyPhoto(editor)
        try await waitForSky(editor, .detectionFailed)
        editor.updateAdjustments { $0.exposure = 1 }
        try await waitForSettled(editor)
        let attemptsAfterEdit = await source.versions.count
        XCTAssertEqual(attemptsAfterEdit, 1)

        editor.retrySkyMaskDetection()
        try await waitForSky(editor, .detected)
        let retriedAttempts = await source.versions.count
        XCTAssertEqual(retriedAttempts, 2)

        openSkyPhoto(editor, photo: photo)
        try await waitForSky(editor, .detected)
        let finalAttempts = await source.versions.count
        XCTAssertEqual(finalAttempts, 3)
    }

    func testSkySourceReopenReusesSameContentMemoryCache() async throws {
        let source = TrackingSkySource(failFirst: true)
        let editor = makeEditor(source)
        defer { editor.close() }
        let photo = openSkyPhoto(editor)
        try await waitForSky(editor, .detectionFailed)
        let attemptsAfterFailure = await source.versions.count
        XCTAssertEqual(attemptsAfterFailure, 1)

        openSkyPhoto(editor, photo: photo)
        try await waitForSky(editor, .detected)
        let attemptsAfterReopen = await source.versions.count
        XCTAssertEqual(attemptsAfterReopen, 2)

        openSkyPhoto(editor, photo: photo)
        try await waitForSky(editor, .detected)
        let attemptsAfterCachedReopen = await source.versions.count
        XCTAssertEqual(attemptsAfterCachedReopen, attemptsAfterReopen)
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
        XCTAssertEqual(editor.skyMaskAvailability, .detectionFailed)
        XCTAssertNil(editor.skyMaskTask)
        editor.retrySkyMaskDetection()
        XCTAssertTrue(editor.isPreparingSkyModel)
    }

    func testMemoryPressureBeforeSkyInputBlocksLateFrameUntilExplicitRetry() async throws {
        let editor = makeEditor(TrackingSkySource())
        defer { editor.close() }
        openSkyPhoto(editor, adjustments: .neutral)
        editor.addSkyMaskIfNeeded()
        editor.releaseSkyModelForMemoryPressure()
        try await waitForSettled(editor)

        XCTAssertEqual(editor.skyMaskAvailability, .detectionFailed)
        XCTAssertNil(editor.skyMaskTask)
        XCTAssertFalse(editor.isPreparingSkyModel)
        editor.addSkyMaskIfNeeded()
        XCTAssertEqual(editor.adjustments.localAdjustments.filter { $0.kind == .sky }.count, 1)

        editor.retrySkyMaskDetection()
        try await waitForSky(editor, .detected)
        XCTAssertEqual(editor.adjustments.localAdjustments.filter { $0.kind == .sky }.count, 1)
    }

    func testMemoryPressureOnOpeningSavedSkyBeforeFirstFrame() async throws {
        let source = TrackingSkySource()
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor)

        editor.releaseSkyModelForMemoryPressure()
        try await waitForSettled(editor)

        XCTAssertEqual(editor.skyMaskAvailability, .detectionFailed)
        let attemptsBeforeRetry = await source.versions.count
        XCTAssertEqual(attemptsBeforeRetry, 0)

        editor.retrySkyMaskDetection()
        try await waitForSky(editor, .detected)
        let attemptsAfterRetry = await source.versions.count
        XCTAssertEqual(attemptsAfterRetry, 1)
    }

    func testRemovingSkyWhileResolvingClearsStateAndAllowsAddingAgain() async throws {
        let started = expectation(description: "detection started")
        let cancelled = expectation(description: "detection cancelled")
        started.assertForOverFulfill = false
        cancelled.assertForOverFulfill = false
        let editor = makeEditor(SlowSkySource(started: started, cancelled: cancelled))
        defer { editor.close() }
        openSkyPhoto(editor, adjustments: .neutral)
        editor.addSkyMaskIfNeeded()
        await fulfillment(of: [started], timeout: 5)

        editor.updateAdjustments { $0.localAdjustments = [] }
        await fulfillment(of: [cancelled], timeout: 5)
        try await waitForSettled(editor)
        XCTAssertFalse(editor.isResolvingSkyMask)
        XCTAssertFalse(editor.isPreparingSkyModel)

        editor.addSkyMaskIfNeeded()
        XCTAssertEqual(editor.adjustments.localAdjustments.filter { $0.kind == .sky }.count, 1)
    }

    func testMissingSkySourceIsRetryableAndNotNoSky() async throws {
        let source = FlakyEmptyThenSkySource()
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor, adjustments: .neutral)
        editor.addSkyMaskIfNeeded()
        try await waitForSky(editor, .detectionFailed)
        let firstAttempts = await source.attempts
        XCTAssertEqual(firstAttempts, 1)
        XCTAssertFalse(editor.isPreparingSkyModel)

        editor.retrySkyMaskDetection()
        try await waitForSky(editor, .detected)
        let secondAttempts = await source.attempts
        XCTAssertEqual(secondAttempts, 2)
    }

    func testRetryDuringNoSkyComparisonResumesTheOriginalLayerAfterExit() async throws {
        let source = TrackingSkySource(failFirst: true)
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor)
        try await waitForSky(editor, .detectionFailed)

        editor.setComparisonSnapshot(EditSnapshot(name: "Before", adjustments: .neutral))
        editor.retrySkyMaskDetection()
        XCTAssertFalse(editor.isPreparingSkyModel)
        XCTAssertEqual(editor.skyMaskAvailability, .detectionFailed)
        editor.setComparisonSnapshot(nil)
        editor.retrySkyMaskDetection()
        try await waitForSky(editor, .detected)

        XCTAssertEqual(editor.adjustments.localAdjustments.filter { $0.kind == .sky }.count, 1)
        let attempts = await source.versions.count
        XCTAssertEqual(attempts, 2)
    }

    func testMemoryPressureDuringSavedSkyDecodeDropsLateFrameWithoutStartingDetector() async throws {
        let decodeStarted = expectation(description: "saved sky decode started")
        let decodeState = BlockingDecodeState(started: decodeStarted)
        let source = TrackingSkySource()
        let editor = makeEditor(source, decoder: BlockingSkyPreviewDecoder(state: decodeState))
        defer {
            decodeState.release()
            editor.close()
        }

        openSkyPhoto(editor)
        await fulfillment(of: [decodeStarted], timeout: 5)

        editor.releaseSkyModelForMemoryPressure()
        decodeState.release()
        try await waitForSettled(editor)

        let attempts = await source.versions.count
        XCTAssertEqual(attempts, 0,
                       "a late frame from the interrupted decode must not start detection")
        XCTAssertEqual(editor.skyMaskAvailability, .detectionFailed)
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
        try await waitForSky(editor, .detectionFailed)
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

    func testInFlightAResultSurvivesDifferentDecodeWithoutSkySnapshot() async throws {
        let started = expectation(description: "A detection started")
        let source = ControlledCompletionSkySource(started: started)
        let editor = makeEditor(source)
        defer { editor.close() }

        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky)
        ])
        openSkyPhoto(editor, adjustments: adjustmentsA)
        await fulfillment(of: [started], timeout: 5)

        var noSkyB = PhotoAdjustments.neutral
        noSkyB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "No Sky B", adjustments: noSkyB))
        await source.release()
        try await waitForSky(editor, .detected)
        XCTAssertNil(editor.skyMaskTask)

        editor.setComparisonSnapshot(nil)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 1)
        XCTAssertNil(editor.skyMaskTask)
        XCTAssertEqual(editor.skyMaskAvailability, .detected)
    }

    func testIdleWarningAfterNoSkyComparisonDoesNotBlockA_decode() async throws {
        let decodeStarted = expectation(description: "A decode started")
        let decodeState = BlockingDecodeState(started: decodeStarted)
        let source = TrackingSkySource()
        let editor = makeEditor(source, decoder: BlockingSkyPreviewDecoder(state: decodeState))
        defer {
            decodeState.release()
            editor.close()
        }

        let adjustmentsA = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky)])
        openSkyPhoto(editor, adjustments: adjustmentsA)
        await fulfillment(of: [decodeStarted], timeout: 5)

        var noSkyB = PhotoAdjustments.neutral
        noSkyB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "No Sky B", adjustments: noSkyB))
        decodeState.release()
        try await waitForPreviewSettled(editor, matching: noSkyB)

        editor.releaseSkyModelForMemoryPressure()
        editor.setComparisonSnapshot(nil)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let attempts = await source.versions.count
        XCTAssertEqual(attempts, 1, "an idle warning in B must not block A's later detector")
    }

    func testIdleWarningWhileNoSkyBDecodeIsInFlightDoesNotBlockA_decode() async throws {
        let aStarted = expectation(description: "A decode started")
        let bStarted = expectation(description: "B decode started")
        let decodeState = DualDecodeState(aStarted: aStarted, bStarted: bStarted)
        let source = TrackingSkySource()
        let editor = makeEditor(source, decoder: DualGateSkyPreviewDecoder(state: decodeState))
        defer {
            decodeState.releaseA()
            decodeState.releaseB()
            editor.close()
        }

        let adjustmentsA = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky)])
        openSkyPhoto(editor, adjustments: adjustmentsA)
        await fulfillment(of: [aStarted], timeout: 5)

        var noSkyB = PhotoAdjustments.neutral
        noSkyB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "No Sky B", adjustments: noSkyB))
        decodeState.releaseA()
        await fulfillment(of: [bStarted], timeout: 5)

        editor.releaseSkyModelForMemoryPressure()
        decodeState.releaseB()
        editor.setComparisonSnapshot(nil)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let attempts = await source.versions.count
        XCTAssertEqual(attempts, 1, "an idle B decode warning must not block A detection")
    }

    func testWarningBlockedAStaysBlockedAfterNormalBAndReturnToA() async throws {
        let started = expectation(description: "A detection started")
        let source = WarningThenNormalSkySource(started: started)
        let editor = makeEditor(source)
        defer { editor.close() }

        let adjustmentsA = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky)])
        openSkyPhoto(editor, adjustments: adjustmentsA)
        await fulfillment(of: [started], timeout: 5)
        let skyLayerID = try XCTUnwrap(
            editor.adjustments.localAdjustments.first(where: { $0.kind == .sky })?.id
        )
        editor.releaseSkyModelForMemoryPressure()

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        try await waitForSkySettled(editor, matching: adjustmentsB)
        let backupBeforeRejectedRetry = try XCTUnwrap(editor.skyMaskComparisonBackup)
        editor.retrySkyMaskDetection()
        XCTAssertEqual(editor.skyMaskComparisonBackup?.version, backupBeforeRejectedRetry.version,
                       "a blocked A retry rejected during B must preserve the backup")

        editor.setComparisonSnapshot(nil)
        try await waitForPreviewSettled(editor, matching: adjustmentsA)
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(editor.skyMaskAvailability, .detectionFailed)
        XCTAssertNil(editor.skyMaskTask)

        editor.retrySkyMaskDetection()
        try await waitForSky(editor, .detected)
        let attemptsAfterRetry = await source.attempts
        XCTAssertEqual(attemptsAfterRetry, 3)
        XCTAssertEqual(editor.adjustments.localAdjustments.filter { $0.kind == .sky }.count, 1)
        XCTAssertEqual(editor.adjustments.localAdjustments.first(where: { $0.kind == .sky })?.id, skyLayerID)
    }

    func testRejectedRetryPreservesReadyRestoreCandidate() async throws {
        let source = SnapshotSkySource()
        let editor = makeEditor(source, decoder: SnapshotSkyPreviewDecoder(), memoryByteBudget: 0)
        defer { editor.close() }

        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        ])
        openSkyPhoto(editor, adjustments: adjustmentsA)
        try await waitForSkySettled(editor, matching: adjustmentsA)

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        try await waitForSkySettled(editor, matching: adjustmentsB)

        editor.setComparisonSnapshot(nil)
        let candidateBeforeRejectedRetry = try XCTUnwrap(editor.skyMaskRestoreCandidate)
        editor.retrySkyMaskDetection()
        XCTAssertEqual(editor.skyMaskRestoreCandidate?.version, candidateBeforeRejectedRetry.version,
                       "a retry rejected while A is being restored must preserve the candidate")
    }

    func testWarningDuringBDetectionDoesNotContaminateReadyA() async throws {
        let bStarted = expectation(description: "B detection started")
        let bFinished = expectation(description: "B detection finished")
        let source = DelayedSnapshotSkySource(bStarted: bStarted, bFinished: bFinished)
        let editor = makeEditor(source, memoryByteBudget: 0)
        defer {
            Task { await source.releaseB() }
            editor.close()
        }
        let adjustmentsA = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky)])
        openSkyPhoto(editor, adjustments: adjustmentsA)
        try await waitForSkySettled(editor, matching: adjustmentsA)

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        await fulfillment(of: [bStarted], timeout: 5)
        editor.releaseSkyModelForMemoryPressure()
        await source.releaseB()
        await fulfillment(of: [bFinished], timeout: 5)
        editor.setComparisonSnapshot(nil)
        XCTAssertFalse(editor.skyMaskRetryBlocked)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let attempts = await source.versions.count
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(editor.skyMaskAvailability, .detected)
        XCTAssertEqual(editor.skyMaskStrength, 1)
    }

    func testReplacingComparisonSourceAtSamePathDoesNotReuseAResolution() async throws {
        let source = IdentityAwareSkySource()
        let editor = makeEditor(
            source, decoder: SnapshotSkyPreviewDecoder(), memoryByteBudget: 0
        )
        defer { editor.close() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "synthetic"), status: .ready)
        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        ])
        editor.open(photo: photo, sourceURL: file, adjustments: adjustmentsA, isReadOnly: false)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let oldALuma = try XCTUnwrap(editor.previewImage).columnLuma()

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        try await waitForSkySettled(editor, matching: adjustmentsB)

        try Data([1]).write(to: file, options: .atomic)
        editor.setComparisonSnapshot(nil)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let newALuma = try XCTUnwrap(editor.previewImage).columnLuma()
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 3, "a replaced source must require a fresh A detection")
        XCTAssertGreaterThan(newALuma.rightQuarter, newALuma.leftQuarter,
                             "the replacement file must not reuse A's old mask")
        XCTAssertNotEqual(newALuma, oldALuma)
    }

    func testReplacingSourceAfterSameDecodeComparisonStillRedetectsA() async throws {
        let source = IdentityAwareSkySource()
        let editor = makeEditor(
            source, decoder: SnapshotSkyPreviewDecoder(), memoryByteBudget: 0
        )
        defer { editor.close() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "synthetic"), status: .ready)
        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        ])
        editor.open(photo: photo, sourceURL: file, adjustments: adjustmentsA, isReadOnly: false)
        try await waitForSkySettled(editor, matching: adjustmentsA)

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        try await waitForSkySettled(editor, matching: adjustmentsB)

        var adjustmentsC = adjustmentsA
        adjustmentsC.localAdjustments[0].adjustments.exposure = 0.5
        editor.setComparisonSnapshot(EditSnapshot(name: "C", adjustments: adjustmentsC))
        try await waitForSkySettled(editor, matching: adjustmentsC)

        try Data([1]).write(to: file, options: .atomic)
        editor.setComparisonSnapshot(nil)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let newALuma = try XCTUnwrap(editor.previewImage).columnLuma()
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 3, "an atomic replacement after C must redetect A")
        XCTAssertGreaterThan(newALuma.rightQuarter, newALuma.leftQuarter)
    }

    func testReplacingSymlinkTargetAfterComparisonDoesNotReuseAResolution() async throws {
        let source = IdentityAwareSkySource()
        let editor = makeEditor(source, decoder: SnapshotSkyPreviewDecoder(), memoryByteBudget: 0)
        defer { editor.close() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let link = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: file)
        }

        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "synthetic"), status: .ready)
        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        ])
        editor.open(photo: photo, sourceURL: link, adjustments: adjustmentsA, isReadOnly: false)
        try await waitForSkySettled(editor, matching: adjustmentsA)

        var adjustmentsC = adjustmentsA
        adjustmentsC.localAdjustments[0].adjustments.exposure = 0.5
        editor.setComparisonSnapshot(EditSnapshot(name: "C", adjustments: adjustmentsC))
        try await waitForSkySettled(editor, matching: adjustmentsC)
        editor.setComparisonSnapshot(nil)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let attemptsBeforeB = await source.attempts
        XCTAssertEqual(attemptsBeforeB, 1)

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        try await waitForSkySettled(editor, matching: adjustmentsB)
        editor.setComparisonSnapshot(EditSnapshot(name: "B2", adjustments: adjustmentsB))
        try await waitForSkySettled(editor, matching: adjustmentsB)
        try Data([1]).write(to: file, options: .atomic)
        editor.setComparisonSnapshot(nil)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let newALuma = try XCTUnwrap(editor.previewImage).columnLuma()
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 3)
        XCTAssertGreaterThan(newALuma.rightQuarter, newALuma.leftQuarter)
    }

    func testSettledSameDecodeComparisonSwapRedetectsBeforeReturningA() async throws {
        let source = IdentityAwareSkySource()
        let editor = makeEditor(source, decoder: SnapshotSkyPreviewDecoder(), memoryByteBudget: 0)
        defer { editor.close() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "synthetic"), status: .ready)
        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        ])
        editor.open(photo: photo, sourceURL: file, adjustments: adjustmentsA, isReadOnly: false)
        try await waitForSkySettled(editor, matching: adjustmentsA)

        var adjustmentsC = adjustmentsA
        adjustmentsC.localAdjustments[0].adjustments.exposure = 0.5
        editor.setComparisonSnapshot(EditSnapshot(name: "C", adjustments: adjustmentsC))
        try await waitForSkySettled(editor, matching: adjustmentsC)
        try Data([1]).write(to: file, options: .atomic)
        editor.setComparisonSnapshot(nil)
        editor.scheduleSettledPreview(immediately: true)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 2)
    }

    func testSourceSwapWhileBlockedBDecodeWaitsForAThenRedetects() async throws {
        let bStarted = expectation(description: "B interactive decode started")
        let decodeState = BlockingBDecodeState(started: bStarted)
        let source = IdentityAwareSkySource()
        let editor = makeEditor(
            source, decoder: BlockingBPreviewDecoder(state: decodeState), memoryByteBudget: 0
        )
        defer {
            decodeState.release()
            editor.close()
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "synthetic"), status: .ready)
        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        ])
        editor.open(photo: photo, sourceURL: file, adjustments: adjustmentsA, isReadOnly: false)
        try await waitForSkySettled(editor, matching: adjustmentsA)

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        await fulfillment(of: [bStarted], timeout: 5)
        editor.setComparisonSnapshot(nil)

        let restoreDeadline = ContinuousClock.now + .seconds(5)
        while editor.skyMaskRestoreCandidate != nil || editor.skyMaskResolution == nil {
            guard ContinuousClock.now < restoreDeadline else { throw PreviewTimedOut() }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertNil(editor.skyMaskRestoreCandidate)
        XCTAssertNotNil(editor.skyMaskResolution)

        try Data([1]).write(to: file, options: .atomic)
        decodeState.release()
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let newALuma = try XCTUnwrap(editor.previewImage).columnLuma()
        let attempts = await source.attempts
        XCTAssertEqual(attempts, 2)
        XCTAssertGreaterThan(newALuma.rightQuarter, newALuma.leftQuarter)
    }

    func testSnapshotComparisonCommandsAdvanceIntentAndSettlePreview() async throws {
        let editor = makeEditor(TrackingSkySource())
        defer { editor.close() }
        let snapshot = EditSnapshot(name: "B", adjustments: .neutral)
        openSkyPhoto(editor, adjustments: .neutral)
        editor.snapshots = [snapshot]
        try await waitForSettled(editor)

        var intent = editor.previewIntentVersion
        editor.setComparisonSnapshot(snapshot)
        XCTAssertGreaterThan(editor.previewIntentVersion, intent)
        intent = editor.previewIntentVersion
        try await waitForSettled(editor)

        editor.toggleABCompare()
        XCTAssertGreaterThan(editor.previewIntentVersion, intent)
        intent = editor.previewIntentVersion
        try await waitForSettled(editor)

        editor.setComparisonSnapshot(snapshot)
        intent = editor.previewIntentVersion
        editor.deleteSnapshot(id: snapshot.id)
        XCTAssertGreaterThan(editor.previewIntentVersion, intent)
        XCTAssertNil(editor.comparisonSnapshot)
        try await waitForSettled(editor)
    }

    func testPresetHoverChangingDecoderOptionsKeepsTheCommittedSkyMask() async throws {
        let source = TrackingSkySource()
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor)
        try await waitForSky(editor, .detected)
        let attemptsBeforeHover = await source.versions.count
        let preset = PresetDocument(
            name: "Lens preview",
            patch: AdjustmentPatch(
                rawCameraProfile: RawCameraProfileSelection(requestedName: "Synthetic Camera Profile"),
                lensCorrection: LensCorrectionAdjustments(mode: .automatic)
            )
        )

        editor.previewPreset(preset, mode: .merge)
        try await waitForSettled(editor)

        XCTAssertEqual(editor.skyMaskAvailability, .detected)
        XCTAssertFalse(editor.skyMaskRetryBlocked)
        XCTAssertFalse(editor.displayedFrameContext?.request.capturesSkyMaskInput ?? true)
        let attemptsAfterHover = await source.versions.count
        XCTAssertEqual(attemptsAfterHover, attemptsBeforeHover)
        editor.cancelPresetPreview()
        try await waitForSettled(editor)
        let attemptsAfterCancel = await source.versions.count
        XCTAssertEqual(attemptsAfterCancel, attemptsBeforeHover)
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

    func testSkySnapshotSwitchUsesDistinctDecodeMasksAndReusesA() async throws {
        let source = SnapshotSkySource()
        let editor = makeEditor(
            source, decoder: SnapshotSkyPreviewDecoder(), memoryByteBudget: 0
        )
        defer { editor.close() }

        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        ])
        openSkyPhoto(editor, adjustments: adjustmentsA)
        try await waitForSky(editor, .detected)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let aLuma = try XCTUnwrap(editor.previewImage).columnLuma()
        XCTAssertGreaterThan(aLuma.leftQuarter, aLuma.rightQuarter,
                             "A's mask must affect its left quarter")

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        try await waitForSky(editor, .detected)
        try await waitForSkySettled(editor, matching: adjustmentsB)
        let backupBeforeRejectedRetry = try XCTUnwrap(editor.skyMaskComparisonBackup)
        editor.retrySkyMaskDetection()
        XCTAssertEqual(editor.skyMaskComparisonBackup?.version, backupBeforeRejectedRetry.version,
                       "a retry rejected during B must preserve A's comparison backup")
        let bLuma = try XCTUnwrap(editor.previewImage).columnLuma()
        XCTAssertGreaterThan(bLuma.rightQuarter, bLuma.leftQuarter,
                             "B must render its own mask, not only report detected")

        var adjustmentsC = adjustmentsA
        adjustmentsC.localAdjustments[0].adjustments.exposure = 0.5
        editor.setComparisonSnapshot(EditSnapshot(name: "C", adjustments: adjustmentsC))
        try await waitForSkySettled(editor, matching: adjustmentsC)
        let attemptsAfterC = await source.versions.count
        XCTAssertEqual(attemptsAfterC, 2, "C must reuse A's same-decode mask")
        XCTAssertEqual(editor.skyMaskStrength, 1)

        editor.setComparisonSnapshot(nil)
        let candidateBeforeRejectedRetry = try XCTUnwrap(editor.skyMaskRestoreCandidate)
        editor.retrySkyMaskDetection()
        XCTAssertEqual(editor.skyMaskRestoreCandidate?.version, candidateBeforeRejectedRetry.version,
                       "a retry rejected while A is being restored must preserve the candidate")
        XCTAssertEqual(editor.skyMaskStrength, 1,
                       "returning to A must not reset the committed mask before rendering")
        try await waitForSky(editor, .detected)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let returnedALuma = try XCTUnwrap(editor.previewImage).columnLuma()
        let versions = await source.versions
        XCTAssertEqual(Set(versions).count, 2, "A and B must use distinct decode keys")
        XCTAssertEqual(versions.count, 2, "returning to A must not redo detection")
        XCTAssertEqual(returnedALuma, aLuma, "returning to A must restore A's rendered mask")
        XCTAssertEqual(editor.skyMaskStrength, 1, "returning to A must not replay the fade")
        XCTAssertNil(editor.skyMaskComparisonBackup)
    }

    func testReturningToAWhileBDetectionRunsDropsLateBResult() async throws {
        let bStarted = expectation(description: "B detection started")
        let bFinished = expectation(description: "B detection returned late")
        let source = DelayedSnapshotSkySource(bStarted: bStarted, bFinished: bFinished)
        let editor = makeEditor(
            source, decoder: SnapshotSkyPreviewDecoder(), memoryByteBudget: 0
        )
        defer {
            Task { await source.releaseB() }
            editor.close()
        }

        let adjustmentsA = PhotoAdjustments(localAdjustments: [
            LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))
        ])
        openSkyPhoto(editor, adjustments: adjustmentsA)
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let aLuma = try XCTUnwrap(editor.previewImage).columnLuma()

        var adjustmentsB = adjustmentsA
        adjustmentsB.rawCameraProfile = .init(requestedName: "Synthetic B")
        editor.setComparisonSnapshot(EditSnapshot(name: "B", adjustments: adjustmentsB))
        await fulfillment(of: [bStarted], timeout: 5)

        editor.setComparisonSnapshot(nil)
        XCTAssertEqual(editor.skyMaskStrength, 1,
                       "A must remain fully applied while B detection is in flight")
        try await waitForSkySettled(editor, matching: adjustmentsA)
        let attemptsBeforeLateB = await source.versions.count
        XCTAssertEqual(attemptsBeforeLateB, 2, "A must reuse its committed result")

        await source.releaseB()
        await fulfillment(of: [bFinished], timeout: 5)
        try await waitForSkySettled(editor, matching: adjustmentsA)

        let returnedALuma = try XCTUnwrap(editor.previewImage).columnLuma()
        XCTAssertEqual(returnedALuma, aLuma, "late B must not replace A's rendered mask")
        XCTAssertEqual(editor.displayedFrameContext?.request.adjustments, adjustmentsA)
        XCTAssertEqual(editor.skyMaskAvailability, .detected)
        XCTAssertEqual(editor.skyMaskStrength, 1)
    }

    func testPreviewWithoutSkyDoesNotRequestDetectorInput() async throws {
        let source = TrackingSkySource()
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor, adjustments: .neutral)
        try await waitForSettled(editor)
        XCTAssertEqual(editor.displayedFrameContext?.request.capturesSkyMaskInput, false)
        XCTAssertNil(editor.skyMaskTask)
        let attempts = await source.versions.count
        XCTAssertEqual(attempts, 0)
    }

    func testRepeatedSkyAddIsIgnoredUntilFirstLayerCompletes() async throws {
        let source = TrackingSkySource()
        let editor = makeEditor(source)
        defer { editor.close() }
        openSkyPhoto(editor, adjustments: .neutral)
        try await waitForSettled(editor)

        editor.addSkyMaskIfNeeded()
        editor.addSkyMaskIfNeeded()
        XCTAssertEqual(editor.adjustments.localAdjustments.filter { $0.kind == .sky }.count, 1)
        try await waitForSky(editor, .detected)

        editor.addSkyMaskIfNeeded()
        XCTAssertEqual(editor.adjustments.localAdjustments.filter { $0.kind == .sky }.count, 2)
    }

    private func makeEditor(
        _ source: any SkyMaskSource, decoder: any RawDecoding = SkyPreviewDecoder(),
        memoryByteBudget: Int? = nil
    ) -> EditorSession {
        let renderer = CoreImagePreviewRenderer(
            decoder: decoder,
            skyMaskStore: SkyMaskStore(
                cacheDirectory: nil, sources: [source], memoryByteBudget: memoryByteBudget
            )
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
        let sourceURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? Data([0]).write(to: sourceURL)
        editor.open(photo: opened, sourceURL: sourceURL,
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

    private func waitForSkySettled(
        _ editor: EditorSession, matching adjustments: PhotoAdjustments
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while editor.previewImage == nil || editor.previewQuality != .high || editor.renderState.isRendering
                || editor.displayedFrameContext?.request.adjustments != adjustments
                || editor.skyMaskAvailability != .detected || editor.skyMaskFadeTask != nil
                || editor.skyMaskStrength != 1 {
            guard ContinuousClock.now < deadline else { throw PreviewTimedOut() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func waitForPreviewSettled(
        _ editor: EditorSession, matching adjustments: PhotoAdjustments
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while editor.previewImage == nil || editor.previewQuality != .high || editor.renderState.isRendering
                || editor.displayedFrameContext?.request.adjustments != adjustments {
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
        XCTAssertFalse(editor.skyMaskAddInFlight)
        XCTAssertFalse(editor.isPreparingSkyModel)
        XCTAssertFalse(editor.isFirstSkyModelPreparation)
        XCTAssertNil(editor.skyMaskAvailability)
    }

    func testClosingWhileSkyAddIsInFlightClearsPreparationState() async throws {
        let sourceStarted = expectation(description: "sky source received the opening decode")
        let sourceCancelled = expectation(description: "sky source cancelled on close")
        let source = SlowSkySource(started: sourceStarted, cancelled: sourceCancelled)
        let editor = makeEditor(source)

        openSkyPhoto(editor, adjustments: .neutral)
        editor.addSkyMaskIfNeeded()
        await fulfillment(of: [sourceStarted], timeout: 5)
        XCTAssertTrue(editor.skyMaskAddInFlight)
        XCTAssertTrue(editor.isPreparingSkyModel)

        editor.close()
        await fulfillment(of: [sourceCancelled], timeout: 5)
        XCTAssertFalse(editor.skyMaskAddInFlight)
        XCTAssertFalse(editor.isPreparingSkyModel)
        XCTAssertFalse(editor.isFirstSkyModelPreparation)
    }
}
private struct SolidSkySource: SkyMaskSource {
    let identifier = "solid-sky-test"

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        guard request.preview != nil else { return nil }
        return SkyCoarseMask(width: 1, height: 1, pixels: [255])
    }
}

private actor FlakyEmptyThenSkySource: SkyMaskSource {
    nonisolated let identifier = "flaky-empty-sky-test"
    private(set) var attempts = 0

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        attempts += 1
        return attempts == 1 ? nil : SkyCoarseMask(width: 1, height: 1, pixels: [255])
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

private final class BlockingDecodeState: @unchecked Sendable {
    let started: XCTestExpectation
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var shouldBlock = true

    init(started: XCTestExpectation) {
        self.started = started
    }

    func takeBlockingSlot() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard shouldBlock else { return false }
        shouldBlock = false
        return true
    }

    func waitForRelease() {
        _ = gate.wait(timeout: .now() + .seconds(5))
    }

    func release() {
        gate.signal()
    }
}

private struct BlockingSkyPreviewDecoder: RawDecoding {
    let state: BlockingDecodeState
    let identifier = DecoderIdentifier(kind: "blocking-sky-preview-test", version: "1")

    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata() }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        if state.takeBlockingSlot() {
            state.started.fulfill()
            state.waitForRelease()
        }
        let image = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 192, height: 128))
        return DecodedRawImage(
            image: image, nativePixelSize: image.extent.size, decodedPixelSize: image.extent.size,
            baselineTemperature: 5_500, baselineTint: 0, metadata: RawMetadata()
        )
    }
}

private final class DualDecodeState: @unchecked Sendable {
    let aStarted: XCTestExpectation
    let bStarted: XCTestExpectation
    private let aGate = DispatchSemaphore(value: 0)
    private let bGate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var shouldBlockA = true
    private var shouldBlockB = true

    init(aStarted: XCTestExpectation, bStarted: XCTestExpectation) {
        self.aStarted = aStarted
        self.bStarted = bStarted
    }

    func takeA() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard shouldBlockA else { return false }
        shouldBlockA = false
        return true
    }

    func takeB() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard shouldBlockB else { return false }
        shouldBlockB = false
        return true
    }

    func waitA() { _ = aGate.wait(timeout: .now() + .seconds(5)) }
    func waitB() { _ = bGate.wait(timeout: .now() + .seconds(5)) }
    func releaseA() { aGate.signal() }
    func releaseB() { bGate.signal() }
}

private struct DualGateSkyPreviewDecoder: RawDecoding {
    let state: DualDecodeState
    let identifier = DecoderIdentifier(kind: "dual-gate-sky-preview-test", version: "1")

    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata() }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        if request.cameraProfileRequest?.sourceName == "Synthetic B" {
            if state.takeB() {
                state.bStarted.fulfill()
                state.waitB()
            }
        } else if state.takeA() {
            state.aStarted.fulfill()
            state.waitA()
        }
        let image = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 192, height: 128))
        return DecodedRawImage(
            image: image, nativePixelSize: image.extent.size, decodedPixelSize: image.extent.size,
            baselineTemperature: 5_500, baselineTint: 0, metadata: RawMetadata()
        )
    }
}

private actor SnapshotSkySource: SkyMaskSource {
    nonisolated let identifier = "snapshot-sky-test"
    private(set) var versions: [String] = []

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        versions.append(request.decodeVersion)
        switch versions.count {
        case 1:
            return quarterSkyMask(skyOnLeft: true)
        case 2:
            return quarterSkyMask(skyOnLeft: false)
        default:
            return quarterSkyMask(skyOnLeft: true)
        }
    }
}

private actor DelayedSnapshotSkySource: SkyMaskSource {
    nonisolated let identifier = "delayed-snapshot-sky-test"
    private(set) var versions: [String] = []
    private let bStarted: XCTestExpectation
    private let bFinished: XCTestExpectation
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    init(bStarted: XCTestExpectation, bFinished: XCTestExpectation) {
        self.bStarted = bStarted
        self.bFinished = bFinished
    }

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        versions.append(request.decodeVersion)
        if versions.count == 2 {
            bStarted.fulfill()
            await withCheckedContinuation { continuation in
                releaseContinuation = continuation
            }
            bFinished.fulfill()
            return quarterSkyMask(skyOnLeft: false)
        }
        return quarterSkyMask(skyOnLeft: true)
    }

    func releaseB() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private actor ControlledCompletionSkySource: SkyMaskSource {
    nonisolated let identifier = "controlled-completion-sky-test"
    private let started: XCTestExpectation
    private(set) var attempts = 0
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    init(started: XCTestExpectation) {
        self.started = started
    }

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        attempts += 1
        if attempts == 1 { started.fulfill() }
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
        }
        return SkyCoarseMask(width: 192, height: 128, pixels: [UInt8](repeating: 255, count: 192 * 128))
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private actor WarningThenNormalSkySource: SkyMaskSource {
    nonisolated let identifier = "warning-then-normal-sky-test"
    private let started: XCTestExpectation
    private(set) var attempts = 0

    init(started: XCTestExpectation) {
        self.started = started
    }

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        attempts += 1
        if attempts == 1 {
            started.fulfill()
            try await Task.sleep(for: .seconds(30))
        }
        return SkyCoarseMask(width: 192, height: 128,
                             pixels: [UInt8](repeating: 255, count: 192 * 128))
    }
}

private actor IdentityAwareSkySource: SkyMaskSource {
    nonisolated let identifier = "identity-aware-sky-test"
    private(set) var attempts = 0

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        attempts += 1
        let bytes = try Data(contentsOf: request.url)
        if request.decodeVersion.contains("Synthetic B") || bytes.first != 0 {
            return quarterSkyMask(skyOnLeft: false)
        }
        return quarterSkyMask(skyOnLeft: true)
    }
}

private final class BlockingBDecodeState: @unchecked Sendable {
    let started: XCTestExpectation
    private let gate = DispatchSemaphore(value: 0)

    init(started: XCTestExpectation) {
        self.started = started
    }

    func waitForRelease() { _ = gate.wait(timeout: .now() + .seconds(5)) }
    func release() { gate.signal() }
}

private struct BlockingBPreviewDecoder: RawDecoding {
    let state: BlockingBDecodeState
    let identifier = DecoderIdentifier(kind: "blocking-b-preview-test", version: "1")

    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata() }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        if request.cameraProfileRequest?.sourceName == "Synthetic B" {
            state.started.fulfill()
            state.waitForRelease()
        }
        let image = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 192, height: 128))
        return DecodedRawImage(
            image: image, nativePixelSize: image.extent.size, decodedPixelSize: image.extent.size,
            baselineTemperature: 5_500, baselineTint: 0, metadata: RawMetadata()
        )
    }
}

private func quarterSkyMask(skyOnLeft: Bool) -> SkyCoarseMask {
    let width = 192
    let height = 128
    var pixels = [UInt8](repeating: 0, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            let inSkyQuarter = skyOnLeft ? x < width / 4 : x >= width * 3 / 4
            pixels[y * width + x] = inSkyQuarter ? 255 : 0
        }
    }
    return SkyCoarseMask(width: width, height: height, pixels: pixels)
}

private struct SnapshotSkyPreviewDecoder: RawDecoding {
    let identifier = DecoderIdentifier(kind: "snapshot-sky-preview-test", version: "1")

    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata() }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        let image = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 192, height: 128))
        return DecodedRawImage(
            image: image, nativePixelSize: image.extent.size, decodedPixelSize: image.extent.size,
            baselineTemperature: 5_500, baselineTint: 0, metadata: RawMetadata()
        )
    }
}

private extension CGImage {
    func columnLuma() throws -> [Int] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let didDraw = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .none
            context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard didDraw else { throw ImageReadError() }
        return (0..<width).map { x in
            var total = 0
            for y in 0..<height {
                let offset = (y * width + x) * 4
                total += Int(pixels[offset]) + Int(pixels[offset + 1]) + Int(pixels[offset + 2])
            }
            return total
        }
    }
}

private extension Array where Element == Int {
    var leftQuarter: Int {
        reduceQuarter(0..<(count / 4))
    }

    var rightQuarter: Int {
        reduceQuarter((count * 3 / 4)..<count)
    }

    private func reduceQuarter(_ range: Range<Int>) -> Int {
        self[range].reduce(0, +)
    }
}

private struct ImageReadError: Error {}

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
