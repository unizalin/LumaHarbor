import Combine
import CoreGraphics
import Foundation
import PhotoLibraryCore
import PresetCore
@testable import RawProcessingCore
import XCTest
@testable import EditorCore

private actor OpeningPreviewRenderer: PreviewRendering {
    private let failOpening: Bool
    private let failFirstOriginal: Bool
    private let openingGate = AsyncStream<Void>.makeStream()
    private(set) var requests: [PreviewRequest] = []

    init(failOpening: Bool = false, failFirstOriginal: Bool = false) {
        self.failOpening = failOpening
        self.failFirstOriginal = failFirstOriginal
    }

    func releaseOpeningFrame() {
        openingGate.continuation.finish()
    }

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        requests.append(request)
        if requests.count == 1 {
            for await _ in openingGate.stream {}
        }
        if failOpening || request.adjustments.exposure == 2 {
            throw ImageRenderError.renderFailed
        }
        if failFirstOriginal {
            if request.usesExistingDecodeOnly { throw PreviewDecodeNotCached() }
            if request.adjustments.isNeutral,
               requests.filter({ $0.adjustments.isNeutral && !$0.usesExistingDecodeOnly }).count == 1 {
                throw ImageRenderError.renderFailed
            }
        }
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        return PreviewImage(cgImage: try XCTUnwrap(context.makeImage()), pixelSize: CGSize(width: 2, height: 2))
    }
}

@MainActor
final class EditorSessionOpeningPreviewTests: XCTestCase {
    private let exposurePreset = PresetDocument(
        name: "Exposure", patch: AdjustmentPatch(basic: .init(exposure: 2))
    )

    func testNoOpPresetHoverBeforeFirstFrameStillSettles() async throws {
        let (editor, renderer, _) = try await open()
        XCTAssertNil(editor.whiteBalanceBaseline)
        let preset = PresetDocument(
            name: "Daylight", source: .adobeXMP(tool: nil, version: nil),
            patch: AdjustmentPatch(basic: .init(temperature: 6_500))
        )
        editor.previewPreset(preset, mode: .merge)
        XCTAssertEqual(editor.displayedAdjustments, editor.adjustments)
        XCTAssertNotNil(editor.presetPreviewMessage)
        await renderer.releaseOpeningFrame()
        try await assertSettled(editor)
    }

    func testExitingPresetHoverBeforeFirstFrameStillSettles() async throws {
        let (editor, renderer, _) = try await open()
        editor.previewPreset(exposurePreset, mode: .merge)
        await editor.previewSubmissionTask?.value
        editor.cancelPresetPreview()
        await renderer.releaseOpeningFrame()
        try await assertSettled(editor)
        XCTAssertEqual(editor.displayedFrameContext?.recipe, editor.adjustments)
    }

    func testCreatingSnapshotBeforeFirstFrameStillSettles() async throws {
        let (editor, renderer, _) = try await open()
        editor.createSnapshot(name: "Opening")
        XCTAssertEqual(editor.snapshots.count, 1)
        await renderer.releaseOpeningFrame()
        try await assertSettled(editor)
    }

    func testSettingAnUnchangedAdjustmentBeforeFirstFrameStillSettles() async throws {
        try await assertOpeningRecoversAfterNoOp { $0.setAdjustment(.exposure, to: 0) }
    }

    func testSettingTemperatureWithoutBaselineBeforeFirstFrameStillSettles() async throws {
        try await assertOpeningRecoversAfterNoOp { editor in
            XCTAssertNil(editor.whiteBalanceBaseline)
            editor.setAdjustment(.temperature, to: 400)
        }
    }

    func testResettingAnUnchangedAdjustmentBeforeFirstFrameStillSettles() async throws {
        try await assertOpeningRecoversAfterNoOp { $0.resetAdjustment(.exposure) }
    }

    func testResettingAllOnANeutralPhotoBeforeFirstFrameStillSettles() async throws {
        try await assertOpeningRecoversAfterNoOp { $0.resetAll() }
    }

    func testUpdatingWithoutChangesBeforeFirstFrameStillSettles() async throws {
        try await assertOpeningRecoversAfterNoOp { $0.updateAdjustments { _ in } }
    }

    func testUndoingWithEmptyHistoryBeforeFirstFrameStillSettles() async throws {
        try await assertOpeningRecoversAfterNoOp { $0.undo() }
    }

    func testChangingOnlyEditRevisionBeforeFirstFrameStillSettles() async throws {
        try await assertOpeningRecoversAfterNoOp { $0.editRevision &+= 1 }
    }

    func testChangingOnlyEditRevisionBeforeSubmissionStillSettles() async throws {
        let (editor, renderer, _) = openEditor()
        editor.editRevision &+= 1
        await renderer.releaseOpeningFrame()
        try await assertSettled(editor)
        let interactiveRequests = await renderer.requests.filter {
            $0.quality == .interactive && !$0.usesExistingDecodeOnly
        }
        XCTAssertEqual(interactiveRequests.count, 1)
    }

    func testCancellingPresetHoverBeforeSubmissionStillSettles() async throws {
        let (editor, renderer, _) = openEditor()
        editor.previewPreset(exposurePreset, mode: .merge)
        editor.cancelPresetPreview()
        await renderer.releaseOpeningFrame()
        try await assertSettled(editor)
        XCTAssertEqual(editor.displayedFrameContext?.recipe, editor.adjustments)
    }

    func testInvalidatingOnlyTheOpeningFrameGestureStillSettles() async throws {
        let (editor, renderer, _) = try await open()
        editor.previewContinuousEdit { $0.exposure = 1 }
        await editor.previewSubmissionTask?.value
        editor.continuousEdit = nil
        await renderer.releaseOpeningFrame()
        try await assertSettled(editor)
        XCTAssertEqual(editor.displayedFrameContext?.recipe, editor.adjustments)
    }

    func testFailedPresetHoverBeforeFirstFrameSettlesCommittedPreview() async throws {
        let (editor, renderer, _) = try await open()
        editor.previewPreset(exposurePreset, mode: .merge)
        await editor.previewSubmissionTask?.value
        await renderer.releaseOpeningFrame()
        try await assertSettled(editor)
        XCTAssertEqual(editor.displayedFrameContext?.recipe, editor.adjustments)
        XCTAssertNotNil(editor.previewRenderFailureMessage)
    }

    func testFailedOpeningStopsAfterOneRequestAndOneAlert() async throws {
        let (editor, renderer, scheduler) = try await open(failOpening: true)
        var alertCount = 0
        let observation = editor.$alert.compactMap { $0 }.sink { _ in alertCount += 1 }
        defer { observation.cancel() }

        await renderer.releaseOpeningFrame()
        try await waitUntil { editor.decodeFailed && alertCount > 0 }
        XCTAssertFalse(editor.isRendering)
        await editor.previewSubmissionTask?.value
        await scheduler.waitUntilQuiescent()
        let qualities = await renderer.requests.map(\.quality)
        XCTAssertEqual(qualities, [.interactive])
        XCTAssertEqual(alertCount, 1)
        XCTAssertNil(editor.previewImage)
    }

    func testRejectedOpeningFailureRetriesTheCurrentRevisionAndStopsOnFailure() async throws {
        let (editor, renderer, scheduler) = try await open(failOpening: true)
        editor.editRevision &+= 1
        await renderer.releaseOpeningFrame()
        try await waitUntil { editor.decodeFailed && editor.alert != nil }
        await scheduler.waitUntilQuiescent()
        let qualities = await renderer.requests.map(\.quality)
        XCTAssertEqual(qualities, [.interactive, .interactive])
        XCTAssertFalse(editor.isRendering)
        XCTAssertNil(editor.previewImage)
    }

    func testOriginalLookupUsesFirstDisplayedRequestSize() async throws {
        let (editor, renderer, _) = try await open()
        editor.previewPixelDimension = 2_304
        editor.setAdjustment(.exposure, to: 1)
        await editor.previewSubmissionTask?.value
        await renderer.releaseOpeningFrame()
        try await waitUntil { editor.originalImage != nil }
        XCTAssertEqual(editor.displayedFrameContext?.request.targetPixelDimension, 2_304)
        let lookup = await renderer.requests.first(where: \.usesExistingDecodeOnly)
        XCTAssertEqual(lookup?.targetPixelDimension, 2_304)
        try await assertSettled(editor)
        let interactiveRequests = await renderer.requests.filter {
            $0.quality == .interactive && !$0.usesExistingDecodeOnly
        }
        XCTAssertEqual(interactiveRequests.map(\.targetPixelDimension), [1_600, 2_304])
    }

    func testTransientOriginalFailureClearsTheActiveComparisonAndAllowsRetry() async throws {
        let (editor, renderer, _) = try await open(
            adjustments: PhotoAdjustments(temperature: 400), failFirstOriginal: true
        )
        await renderer.releaseOpeningFrame()
        try await waitUntil { editor.canCompareWithOriginal && editor.originalRenderTask == nil }

        editor.isShowingOriginal = true
        XCTAssertNotNil(editor.originalRenderTask)
        await editor.originalRenderTask?.value
        XCTAssertFalse(editor.isShowingOriginal)
        XCTAssertNil(editor.originalImage)
        XCTAssertTrue(editor.canCompareWithOriginal)

        editor.setCompareMode(.sideBySide)
        await editor.originalRenderTask?.value
        XCTAssertEqual(editor.compareMode, .sideBySide)
        XCTAssertNotNil(editor.originalImage)
        XCTAssertFalse(editor.originalNeedsDecode)
    }

    private func open(
        failOpening: Bool = false, adjustments: PhotoAdjustments = .neutral, failFirstOriginal: Bool = false
    ) async throws -> (EditorSession, OpeningPreviewRenderer, PreviewScheduler) {
        let (editor, renderer, scheduler) = openEditor(
            failOpening: failOpening, adjustments: adjustments, failFirstOriginal: failFirstOriginal
        )
        try await waitUntil { await renderer.requests.count == 1 }
        return (editor, renderer, scheduler)
    }

    private func openEditor(
        failOpening: Bool = false, adjustments: PhotoAdjustments = .neutral, failFirstOriginal: Bool = false
    ) -> (EditorSession, OpeningPreviewRenderer, PreviewScheduler) {
        let renderer = OpeningPreviewRenderer(failOpening: failOpening, failFirstOriginal: failFirstOriginal)
        let scheduler = PreviewScheduler(renderer: renderer)
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: scheduler,
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        editor.open(
            photo: PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
                              fingerprint: .init(fileSize: 1, edgeDigest: "synthetic")),
            sourceURL: FileManager.default.temporaryDirectory.appendingPathComponent("synthetic.ARW"),
            adjustments: adjustments,
            isReadOnly: false
        )
        return (editor, renderer, scheduler)
    }

    private func assertOpeningRecoversAfterNoOp(_ edit: (EditorSession) -> Void) async throws {
        let (editor, renderer, _) = try await open()
        let revision = editor.editRevision
        edit(editor)
        XCTAssertEqual(editor.editRevision, revision &+ 1)
        XCTAssertEqual(editor.adjustments, .neutral)
        XCTAssertNil(editor.previewImage)
        await renderer.releaseOpeningFrame()
        try await assertSettled(editor)
        XCTAssertEqual(editor.displayedFrameContext?.revision, editor.editRevision)
    }

    private func assertSettled(_ editor: EditorSession) async throws {
        try await waitUntil { editor.previewImage != nil && editor.previewQuality == .high }
        XCTAssertFalse(editor.isRendering)
        XCTAssertFalse(editor.decodeFailed)
        XCTAssertNil(editor.alert)
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while clock.now < deadline {
            if await condition() { return }
            try await clock.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for preview state")
    }
}
