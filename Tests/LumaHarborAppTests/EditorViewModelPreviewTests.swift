import Foundation
import XCTest
@testable import EditorCore
@testable import LumaHarborApp
@testable import PhotoLibraryCore
@testable import PresetCore
@testable import RawProcessingCore

/// Regression coverage for the two P1s found during 2026-08-17 manual
/// acceptance (`docs/testing/reports/2026-08-16-mvp-acceptance-progress.md`):
///   - a rapid slider drag queued one uncoalesced decode per tick, since the
///     underlying RAW decode can't be preempted mid-flight (spec §11);
///   - a failed decode left the previous photo's frame on screen looking like
///     a successful one, instead of clearing it (Gate E: no fake success).
@MainActor
final class EditorViewModelPreviewTests: AppViewModelTestCase {

    // MARK: - Interactive preview scheduling

    func testAdjustmentBurstCoalescesToTheLatestValue() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = RecordingPreviewRenderer()
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )

        // Send ten committed adjustment changes in the same main-actor turn.
        for exposure in stride(from: -5.0, through: 4.0, by: 1.0) {
            model.editor.setAdjustment(.exposure, to: exposure)
        }

        await waitUntilAppCondition("the final adjustment to reach the renderer") {
            await renderer.calls.contains { $0.quality == .interactive && $0.exposure == 4.0 }
        }
        // The original comparison image and the open preview both use zero.
        let interactiveCalls = await renderer.calls.filter { $0.quality == .interactive && $0.exposure != 0 }
        XCTAssertEqual(interactiveCalls.map(\.exposure), [4.0])
    }

    func testAnIsolatedAdjustmentReachesTheRenderer() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = RecordingPreviewRenderer()
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        await waitUntilAppCondition("the initial preview to land") {
            await MainActor.run { model.editor.previewImage != nil }
        }

        model.editor.setAdjustment(.exposure, to: 5.0)

        await waitUntilAppCondition("the lone adjustment to reach the renderer") {
            await renderer.calls.contains { $0.exposure == 5.0 }
        }
    }

    // MARK: - Preset hover scheduling

    private func makePreset(exposure: Double) -> PresetDocument {
        PresetDocument(name: "Test Preset", patch: AdjustmentPatch(basic: BasicAdjustmentPatch(exposure: exposure)))
    }

    func testPresetHoverBurstCoalescesToTheLastPreset() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = RecordingPreviewRenderer()
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )

        for exposure in stride(from: -4.5, through: 4.5, by: 1.0) {
            model.editor.previewPreset(makePreset(exposure: exposure), mode: .merge)
        }

        await waitUntilAppCondition("the final hover to reach the renderer") {
            await renderer.calls.contains { $0.quality == .interactive && $0.exposure == 4.5 }
        }
        let hoverCalls = await renderer.calls.filter { $0.quality == .interactive && $0.exposure != 0 }
        XCTAssertEqual(hoverCalls.map(\.exposure), [4.5])
    }

    // MARK: - In-flight preview relevance

    func testPhotoSwitchDiscardsAnOldPhotoRenderEvenAfterTheNewPreviewLands() async throws {
        let renderer = GatedPreviewRenderer()
        let (editor, scheduler) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        editor.previewContinuousEdit { $0.exposure = 2 }
        await waitUntilAppCondition("old photo render to start") { await renderer.hasStarted(2) }
        let oldPhotoDiscardCount = await scheduler.discardedStaleCount

        var publishedWidths: [Int] = []
        let observation = editor.renderState.$previewImage.sink { image in
            if let image { publishedWidths.append(image.width) }
        }
        defer { observation.cancel() }
        await renderer.release(4)
        openRacePhoto(in: editor, exposure: 4)
        await waitForFrame(in: editor, width: 14, quality: .high)

        await renderer.release(2)
        await scheduler.waitUntilQuiescent()
        let discarded = await scheduler.discardedStaleCount
        XCTAssertEqual(discarded, oldPhotoDiscardCount + 1)
        XCTAssertEqual(editor.previewImage?.width, 14)
        XCTAssertFalse(publishedWidths.contains(12))
    }

    func testCancellingPresetHoverDiscardsItsLateFrameAndRestoresTheCommittedPreview() async throws {
        let renderer = GatedPreviewRenderer()
        let (editor, _) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        await renderer.release(1)
        editor.previewPreset(makePreset(exposure: 1), mode: .merge)
        await waitForFrame(in: editor, width: 11, quality: .interactive)
        editor.previewPreset(makePreset(exposure: 2), mode: .merge)
        await waitUntilAppCondition("second hover render to start") { await renderer.hasStarted(2) }

        var publishedWidths: [Int] = []
        let observation = editor.renderState.$previewImage.sink { image in
            if let image { publishedWidths.append(image.width) }
        }
        defer { observation.cancel() }
        editor.cancelPresetPreview()
        await renderer.release(2)
        await waitForFrame(in: editor, width: 10, quality: .high)

        XCTAssertFalse(publishedWidths.contains(12))
        XCTAssertEqual(editor.adjustments.exposure, 0)
    }

    func testDiagnosticOnlyHoverRestoresTheCommittedFrameAfterAnotherPresetWasDisplayed() async {
        let renderer = GatedPreviewRenderer()
        let (editor, _) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        await renderer.release(1)
        editor.previewPreset(makePreset(exposure: 1), mode: .merge)
        await waitForFrame(in: editor, width: 11, quality: .interactive)

        editor.previewPreset(makeNoOpPreset(), mode: .merge)
        await waitForFrame(in: editor, width: 10, quality: .high)
        XCTAssertNotNil(editor.presetPreviewMessage)
    }

    func testCancellingDiagnosticOnlyHoverReschedulesTheSettledFrame() async {
        let renderer = GatedPreviewRenderer()
        let (editor, _) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        await renderer.release(1)
        let settleGate = await renderer.holdHighQualityRenders()
        editor.previewPreset(makePreset(exposure: 1), mode: .merge)
        await waitForFrame(in: editor, width: 11, quality: .interactive)

        editor.previewPreset(makeNoOpPreset(), mode: .merge)
        await waitForFrame(in: editor, width: 10, quality: .interactive)
        await waitUntilAppCondition("the diagnostic-only preset's settled render to start") {
            await settleGate.enteredCount == 1
        }

        editor.cancelPresetPreview()
        XCTAssertTrue(editor.isRendering)
        await settleGate.open()
        await waitForFrame(in: editor, width: 10, quality: .high, timeout: 2)
        XCTAssertFalse(editor.isRendering)
        XCTAssertNil(editor.presetPreviewMessage)
    }

    func testCancellingNeutralEyedropperReschedulesTheSettledFrame() async throws {
        let renderer = GatedPreviewRenderer(whiteBalanceBaseline: .init(temperatureKelvin: 5500, tint: 0))
        let (editor, _) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        let image = try XCTUnwrap(editor.previewImage)
        let sample = try XCTUnwrap(editor.beginEyedropperSampling(sourceImage: image))
        let settleGate = await renderer.holdHighQualityRenders()
        editor.previewEyedropper(sample: .init(red: 0.6, green: 0.5, blue: 0.4), context: sample)
        await waitForFrame(in: editor, width: 11, quality: .interactive)

        editor.previewEyedropper(sample: .init(red: 0.5, green: 0.5, blue: 0.5), context: sample)
        await waitForFrame(in: editor, width: 10, quality: .interactive)
        await waitUntilAppCondition("the neutral eyedropper's settled render to start") {
            await settleGate.enteredCount == 1
        }

        editor.cancelEyedropperPreview()
        XCTAssertTrue(editor.isRendering)
        await settleGate.open()
        await waitForFrame(in: editor, width: 10, quality: .high, timeout: 2)
        XCTAssertFalse(editor.isRendering)
        XCTAssertFalse(editor.hasEyedropperPreview)
    }

    func testCancellingPresetBeforeSubmissionClearsRenderingOnTheSettledFrame() async {
        let renderer = GatedPreviewRenderer()
        let (editor, scheduler) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        let settledImage = editor.previewImage

        editor.previewPreset(makePreset(exposure: 1), mode: .merge)
        XCTAssertTrue(editor.isRendering)
        editor.cancelPresetPreview()

        XCTAssertFalse(editor.isRendering)
        XCTAssertTrue(editor.previewImage === settledImage)
        await renderer.release(1)
        await scheduler.waitUntilQuiescent()
        let startedPreview = await renderer.hasStarted(1)
        XCTAssertFalse(startedPreview)
    }

    func testAnUnchangedDragTickCancelsSettleScheduledByPreviewOptions() async throws {
        let renderer = GatedPreviewRenderer()
        let (editor, _) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        await renderer.release(1)
        let settleGate = await renderer.holdHighQualityRenders()
        editor.previewContinuousEdit { $0.exposure = 1 }
        await waitForFrame(in: editor, width: 11, quality: .interactive)

        editor.setPreviewOptions(.init(showHighlightClipping: true))
        editor.previewContinuousEdit { $0.exposure = 1 }
        // Observe the active gesture past the editor's settle delay.
        try await Task.sleep(for: .milliseconds(500))
        let settledDuringDrag = await settleGate.enteredCount
        await settleGate.open()
        XCTAssertEqual(settledDuringDrag, 0)

        editor.commitContinuousEdit()
        await waitForFrame(in: editor, width: 11, quality: .high)
    }

    func testPausedDragDoesNotSettleAfterChangingPreviewOptions() async throws {
        let renderer = GatedPreviewRenderer()
        let (editor, _) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        await renderer.release(1)
        let settleGate = await renderer.holdHighQualityRenders()
        editor.previewContinuousEdit { $0.exposure = 1 }
        await waitForFrame(in: editor, width: 11, quality: .interactive)

        editor.setPreviewOptions(.init(showHighlightClipping: true))
        try await Task.sleep(for: .milliseconds(450))
        let duringDrag = await settleGate.enteredCount
        XCTAssertEqual(duringDrag, 0)
        await settleGate.open()

        editor.commitContinuousEdit()
        await waitUntilAppCondition("the committed high-quality render to start", timeout: 0.30) {
            await settleGate.enteredCount > duringDrag
        }
        await waitForFrame(in: editor, width: 11, quality: .high)
    }

    func testCommittingADragRejectsItsLateFrameAndRetainsUndoAndRedo() async throws {
        let renderer = GatedPreviewRenderer()
        let (editor, _) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        editor.previewContinuousEdit { $0.exposure = 2 }
        await waitUntilAppCondition("old drag render to start") { await renderer.hasStarted(2) }

        var publishedWidths: [Int] = []
        let observation = editor.renderState.$previewImage.sink { image in
            if let image { publishedWidths.append(image.width) }
        }
        defer { observation.cancel() }
        editor.previewContinuousEdit { $0.exposure = 3 }
        editor.commitContinuousEdit()
        await renderer.release(3)
        await renderer.release(2)
        await waitForFrame(in: editor, width: 13, quality: .high)

        XCTAssertFalse(publishedWidths.contains(12))
        XCTAssertEqual(editor.adjustments.exposure, 3)
        editor.undo()
        XCTAssertEqual(editor.adjustments.exposure, 0)
        editor.redo()
        XCTAssertEqual(editor.adjustments.exposure, 3)
    }

    func testReleaseStartsWithTheSettledRequestAfterTheInFlightDrag() async throws {
        let renderer = GatedPreviewRenderer()
        let (editor, scheduler) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        editor.previewContinuousEdit { $0.exposure = 1 }
        await waitUntilAppCondition("in-flight drag to start") { await renderer.hasStarted(1) }

        editor.previewContinuousEdit { $0.exposure = 2 }
        editor.previewContinuousEdit { $0.exposure = 3 }
        editor.commitContinuousEdit()
        await renderer.release(1)
        await waitUntilAppCondition("first release render to start") { await renderer.hasStarted(3) }

        let nextRequests = await renderer.startedRequests.filter { $0.adjustments.exposure > 1 }
        XCTAssertEqual(nextRequests.map(\.quality), [.high])
        XCTAssertEqual(nextRequests.map(\.isContinuousGesture), [false])
        XCTAssertEqual(nextRequests.map(\.adjustments.exposure), [3])

        await renderer.release(2)
        await renderer.release(3)
        await waitForFrame(in: editor, width: 13, quality: .high)
        await scheduler.waitUntilQuiescent()
    }

    func testCancellingADragRejectsItsLateFrameAndRestoresTheCommittedPreview() async throws {
        let renderer = GatedPreviewRenderer()
        let (editor, _) = await openEditorForPreviewRace(renderer)
        defer { editor.close() }
        await renderer.release(1)
        editor.previewContinuousEdit { $0.exposure = 1 }
        await waitForFrame(in: editor, width: 11, quality: .interactive)
        editor.previewContinuousEdit { $0.exposure = 2 }
        await waitUntilAppCondition("second drag render to start") { await renderer.hasStarted(2) }

        var publishedWidths: [Int] = []
        let observation = editor.renderState.$previewImage.sink { image in
            if let image { publishedWidths.append(image.width) }
        }
        defer { observation.cancel() }
        editor.cancelContinuousEdit()
        await renderer.release(2)
        await waitForFrame(in: editor, width: 10, quality: .high)

        XCTAssertFalse(publishedWidths.contains(12))
        XCTAssertEqual(editor.adjustments.exposure, 0)
        XCTAssertFalse(editor.canUndo)
    }

    private func openEditorForPreviewRace(
        _ renderer: GatedPreviewRenderer
    ) async -> (EditorSession, PreviewScheduler) {
        let scheduler = PreviewScheduler(renderer: renderer)
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: scheduler, previewRenderer: renderer,
            loadAdjustments: { _ in .neutral }, saveAdjustments: { _, _ in }
        ))
        await renderer.release(0)
        openRacePhoto(in: editor, exposure: 0)
        await waitForFrame(in: editor, width: 10, quality: .high)
        return (editor, scheduler)
    }

    private func openRacePhoto(in editor: EditorSession, exposure: Double) {
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = exposure
        editor.open(
            photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
                fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready),
            sourceURL: URL(fileURLWithPath: "fixture.ARW"), adjustments: adjustments, isReadOnly: false
        )
    }

    private func waitForFrame(in editor: EditorSession, width: Int, quality: PreviewQuality,
                              timeout: TimeInterval = 5) async {
        await waitUntilAppCondition("preview frame \(width) at quality \(quality)", timeout: timeout) {
            await MainActor.run { editor.previewImage?.width == width && editor.previewQuality == quality }
        }
    }

    // MARK: - Decode failure must not look like success

    func testAFailedDecodeClearsTheOnScreenFrameInsteadOfLeavingTheOldOneUpVisible() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = SelectivelyFailingPreviewRenderer(failingExposures: [3.0])
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        await waitUntilAppCondition("the first, successful preview to land") {
            await MainActor.run { model.editor.previewImage != nil }
        }

        // Now an edit whose decode is made to fail — the scenario the corrupt
        // RAW fixture reproduced by hand: the app must not go on showing the
        // previous frame as if it were current.
        model.editor.setAdjustment(.exposure, to: 3.0)

        await waitUntilAppCondition("the failure to be reported") {
            await MainActor.run { model.editor.alert != nil }
        }
        XCTAssertNil(
            model.editor.previewImage,
            "A failed decode left the previous photo's frame on screen looking like a success"
        )
        XCTAssertTrue(
            model.editor.decodeFailed,
            "EditorView has no other way to tell this apart from still-in-flight and would show " +
            "an indefinite \"Decoding RAW…\" spinner over a decode that has already given up"
        )

        // A further edit that decodes successfully must clear the stuck-looking
        // state again -- decodeFailed isn't a one-way latch for this photo.
        model.editor.setAdjustment(.exposure, to: 1.0)
        await waitUntilAppCondition("the recovered preview to land") {
            await MainActor.run { model.editor.previewImage != nil }
        }
        XCTAssertFalse(
            model.editor.decodeFailed,
            "A subsequent successful decode must clear the earlier failure's state"
        )
    }

    // MARK: - Reverting on a read-only drive must not be a dead end

    /// Found manually on 2026-08-18 testing `Fixtures/Private/ReadOnly-Test/`:
    /// touch a slider on a read-only photo, then Reset All back to exactly
    /// what's on disk — the user should be able to navigate away again, since
    /// there is nothing left to lose. Before this fix, `didChangeAdjustments()`
    /// unconditionally set `saveState = .pending` on every edit event
    /// (including undo/reset), so it stayed `.failed` forever on a read-only
    /// drive and `flushPendingEdits()` refused to let the app navigate
    /// anywhere -- a real, un-escapable dead end confirmed by hand.
    func testResettingBackToTheSavedValueOnAReadOnlyDriveUnblocksNavigation() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: true
        )

        model.editor.setAdjustment(.exposure, to: 1.5)
        XCTAssertTrue(model.editor.saveState.isDirty, "The edit itself should still register as dirty")
        var flushed = await model.editor.flushPendingEdits()
        XCTAssertFalse(flushed, "A genuinely different value on a read-only drive should still block navigation")

        model.editor.resetAll()
        XCTAssertEqual(model.editor.adjustments, .neutral, "Reset All should restore the saved value")
        XCTAssertFalse(
            model.editor.saveState.isDirty,
            "Back to exactly what's on disk -- there is nothing to write, so this must not read as dirty"
        )

        flushed = await model.editor.flushPendingEdits()
        XCTAssertTrue(flushed, "Reset back to the saved value must not stay stuck behind a read-only save failure")
    }
}

// MARK: - Round 3: hover-preview must not flood modal alerts (Codex re-review)
//
// `previewPreset`/`cancelPresetPreview` used to call `requestInteractivePreview()`
// unconditionally, even when the preset resolved to exactly the committed
// adjustments (nothing to render) or when the decode it triggered failed --
// against a photo whose decode always fails, every hover kicked off a fresh
// doomed decode and popped the modal `alert` reserved for "the photo itself
// can't be shown", burying `presetPreviewMessage` and flooding the screen
// with alerts as the pointer moved across the preset list.

extension EditorViewModelPreviewTests {
    private func makeNoOpPreset() -> PresetDocument {
        // Absolute Kelvin from an Adobe source, with no white-balance
        // baseline available yet (this test suite's fake renderers never
        // supply one) -- `PresetApplicator` skips the leaf entirely, so the
        // result is pixel-for-pixel the committed edit: a diagnostic with
        // nothing to render.
        PresetDocument(
            name: "No-Op Preset",
            source: .adobeXMP(tool: nil, version: nil),
            patch: AdjustmentPatch(basic: BasicAdjustmentPatch(temperature: 5500))
        )
    }

    // 1. diagnostic-only no-op preview must not submit a decode.
    func testDiagnosticOnlyNoOpPreviewSubmitsNoDecode() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = RecordingPreviewRenderer()
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        // Let open()'s own submissions (interactive + original reference)
        // land before measuring, so they're not mistaken for the preview's.
        try await Task.sleep(for: .milliseconds(150))
        let callsBeforeHover = await renderer.calls.count

        model.editor.previewPreset(makeNoOpPreset(), mode: .merge)
        XCTAssertTrue(
            model.editor.presetPreviewDiagnostics.contains { $0.code == "missingWhiteBalanceBaseline" },
            "The skipped leaf must still be reported as a diagnostic"
        )

        try await Task.sleep(for: .milliseconds(150))
        let callsAfterHover = await renderer.calls.count
        XCTAssertEqual(
            callsAfterHover, callsBeforeHover,
            "A preview with nothing to render must not submit a new decode"
        )
    }

    // 2. a hover that genuinely changes the picture, but fails to render,
    // must never produce a modal alert -- and must not accumulate a second
    // one on a second failing hover.
    func testRapidFailingHoversNeverProduceAModalAlert() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = SelectivelyFailingPreviewRenderer(failingExposures: [2.0, 3.5])
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        await waitUntilAppCondition("open()'s own preview to land") {
            await MainActor.run { model.editor.previewImage != nil }
        }

        model.editor.previewPreset(makePreset(exposure: 2.0), mode: .merge)
        await waitUntilAppCondition("the first failing hover to be reported") {
            await MainActor.run { model.editor.previewRenderFailureMessage != nil }
        }
        XCTAssertNil(model.editor.alert, "A preview render failure must never use the modal alert")

        model.editor.cancelPresetPreview()
        model.editor.previewPreset(makePreset(exposure: 3.5), mode: .merge)
        await waitUntilAppCondition("the second failing hover to be reported") {
            await MainActor.run { model.editor.previewRenderFailureMessage != nil }
        }
        XCTAssertNil(model.editor.alert, "A second failing hover must still never produce a modal alert")
    }

    // 3. the most-recently-hovered preset always wins, even when it's a
    // no-op that submits nothing and an earlier real decode is still
    // in-flight when it eventually (and irrelevantly) resolves.
    func testTheLastHoveredPresetWinsEvenOverALateArrivingEarlierFailure() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = GatedPreviewRenderer(shouldFail: { $0 == 2.0 })
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        // open()'s own neutral submissions must not be blocked by the gate
        // for exposure 0 -- release it up front.
        await renderer.release(0.0)
        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        await waitUntilAppCondition("open()'s own preview to land") {
            await MainActor.run { model.editor.previewImage != nil }
        }

        // Hover A: a real change, whose decode will hang until released.
        model.editor.previewPreset(makePreset(exposure: 2.0), mode: .merge)
        await waitUntilAppCondition("the first hover to reach the renderer") {
            await renderer.hasStarted(2.0)
        }

        // Hover B: a no-op -- submits nothing at all (test 1's guarantee),
        // so the scheduler is never told A's in-flight decode is stale.
        model.editor.previewPreset(makeNoOpPreset(), mode: .merge)
        let messageAfterB = model.editor.presetPreviewMessage
        XCTAssertNotNil(messageAfterB, "B's own diagnostic must be showing")
        XCTAssertNil(model.editor.previewRenderFailureMessage, "Nothing has failed for B yet")

        // Now let A's long-delayed decode finally resolve (as a failure).
        await renderer.release(2.0)
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertNil(
            model.editor.previewRenderFailureMessage,
            "A's late failure must be discarded -- B is the current preview intent, not A"
        )
        XCTAssertEqual(
            model.editor.presetPreviewMessage, messageAfterB,
            "B's diagnostic must still be what's showing, undisturbed by A's late arrival"
        )
    }

    // 4. cancelling a preview restores the committed render state and clears
    // both kinds of transient message -- and, for a preview that never
    // rendered anything (a no-op), must not submit a wasted decode either.
    func testCancellingANoOpPreviewClearsStateWithoutSubmittingARestoreDecode() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = RecordingPreviewRenderer()
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        try await Task.sleep(for: .milliseconds(150))
        let callsBeforeHover = await renderer.calls.count

        model.editor.previewPreset(makeNoOpPreset(), mode: .merge)
        XCTAssertNotNil(model.editor.presetPreviewMessage)

        model.editor.cancelPresetPreview()
        XCTAssertNil(model.editor.presetPreviewDiagnostics.first)
        XCTAssertNil(model.editor.presetPreviewMessage, "Cancel must clear the diagnostic")
        XCTAssertNil(model.editor.previewRenderFailureMessage, "Cancel must clear any preview failure too")

        try await Task.sleep(for: .milliseconds(150))
        let callsAfterCancel = await renderer.calls.count
        XCTAssertEqual(
            callsAfterCancel, callsBeforeHover,
            "Cancelling a preview that never changed the screen must not submit a restoring decode"
        )
    }

    // 5. a general (non-preview) render failure -- opening a photo whose
    // decode fails outright -- must still surface through the modal alert,
    // not be silently absorbed by the preview-failure path.
    func testAGeneralOpenFailureStillShowsTheModalAlert() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let renderer = SelectivelyFailingPreviewRenderer(failingExposures: [0.0])
        let services = try makeServices(previewRenderer: renderer)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )

        await waitUntilAppCondition("the general open failure to be reported") {
            await MainActor.run { model.editor.alert != nil }
        }
        XCTAssertNil(
            model.editor.previewRenderFailureMessage,
            "A general open failure is not a preview failure and must not use that channel"
        )
        XCTAssertTrue(
            model.editor.decodeFailed,
            "A photo whose decode failed and won't be retried must not read as still rendering " +
            "-- EditorView would otherwise show an indefinite \"Decoding RAW…\" spinner over nothing"
        )
        XCTAssertFalse(
            model.editor.isRendering,
            "Nothing is actually in flight once the failure has been reported"
        )
    }
}
