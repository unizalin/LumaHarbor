import CoreGraphics
import Foundation
import PhotoLibraryCore
import PresetCore
@testable import RawProcessingCore
import XCTest
@testable import EditorCore

/// Draws a 4 pixel wide frame, or a 2 pixel wide frame when the request has a crop.
private actor GatedPreviewRenderer: PreviewRendering {
    private(set) var requests: [PreviewRequest] = []
    private var heldQuality: PreviewQuality?
    private var heldRequests: [CheckedContinuation<Void, Never>] = []
    private var failsSettledFrames = false

    var heldCount: Int { heldRequests.count }

    func hold(_ quality: PreviewQuality) { heldQuality = quality }

    func release() {
        heldQuality = nil
        heldRequests.forEach { $0.resume() }
        heldRequests = []
    }

    func failSettledFrames() { failsSettledFrames = true }

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        // The original reference is not part of the preview schedule.
        if !request.usesExistingDecodeOnly {
            requests.append(request)
            if request.quality == heldQuality {
                await withCheckedContinuation { heldRequests.append($0) }
            }
            if failsSettledFrames, request.quality == .high { throw ImageRenderError.renderFailed }
        }
        let width = request.adjustments.geometry.crop == nil ? 4 : 2
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        return PreviewImage(cgImage: try XCTUnwrap(context.makeImage()), pixelSize: CGSize(width: width, height: 2))
    }
}

@MainActor
final class EditorSessionPreviewSettleTests: XCTestCase {
    private static let cropped = PhotoAdjustments(
        geometry: GeometryAdjustments(crop: NormalizedCropRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
    )

    /// Changes nothing on the photos of these tests.
    private static let unchangedPreset = PresetDocument(name: "Unchanged", patch: AdjustmentPatch())
    private static let exposurePreset = PresetDocument(
        name: "Exposure", patch: AdjustmentPatch(basic: .init(exposure: 2))
    )

    // MARK: - Crop tool

    func testEnteringAndLeavingTheCropToolRendersTheMatchingFrame() async throws {
        let (editor, renderer) = try await openSettled(adjustments: Self.cropped)
        XCTAssertEqual(editor.previewImage?.width, 2)

        var before = await renderer.requests.count
        editor.setToolMode(.crop)
        try await waitUntil { editor.previewImage?.width == 4 && editor.previewQuality == .high }
        try await assertRequests(renderer, after: before, equal: [.interactive, .high])

        before = await renderer.requests.count
        editor.setToolMode(.adjust)
        try await waitUntil { editor.previewImage?.width == 2 && editor.previewQuality == .high }
        try await assertRequests(renderer, after: before, equal: [.interactive, .high])
        XCTAssertFalse(editor.isRendering)
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(editor.saveState, .unchanged)
    }

    func testToolChangesThatKeepTheFrameRequestNothing() async throws {
        let (uncropped, uncroppedRenderer) = try await openSettled()
        var before = await uncroppedRenderer.requests.count
        uncropped.setToolMode(.crop)
        uncropped.setToolMode(.adjust)
        try await assertRequests(uncroppedRenderer, after: before, equal: [])

        let (cropped, croppedRenderer) = try await openSettled(adjustments: Self.cropped)
        before = await croppedRenderer.requests.count
        cropped.setToolMode(.brushMask)
        cropped.setToolMode(.linearGradient)
        cropped.setToolMode(.adjust)
        try await assertRequests(croppedRenderer, after: before, equal: [])
    }

    func testAFrameFromBeforeTheCropToolIsNotShownInIt() async throws {
        let (editor, renderer) = try await openSettled(adjustments: Self.cropped)
        await renderer.hold(.interactive)
        editor.setAdjustment(.exposure, to: 1)
        try await waitUntil { await renderer.heldCount == 1 }

        editor.setToolMode(.crop)
        var widths: [Int] = []
        let observation = editor.renderState.$previewImage.dropFirst().sink { image in
            if let image { widths.append(image.width) }
        }
        defer { observation.cancel() }
        await renderer.release()
        try await waitUntil { editor.previewImage?.width == 4 && editor.previewQuality == .high }
        XCTAssertEqual(Set(widths), [4])
    }

    func testCropToolBeforeTheFirstFrameStillSettles() async throws {
        let renderer = GatedPreviewRenderer()
        await renderer.hold(.interactive)
        let editor = makeEditor(renderer)
        open(editor, adjustments: Self.cropped)
        try await waitUntil { await renderer.heldCount == 1 }
        editor.setToolMode(.crop)
        await renderer.release()
        try await waitUntil { editor.previewImage?.width == 4 && editor.previewQuality == .high }
        XCTAssertFalse(editor.isRendering)
    }

    // MARK: - Comparison

    func testCompareChangeEndsWithOneSettledFrame() async throws {
        let (editor, renderer) = try await openSettled(adjustments: PhotoAdjustments(exposure: 1))
        try await waitUntil { editor.canCompareWithOriginal }
        let before = await renderer.requests.count
        editor.setCompareMode(.sideBySide)
        try await assertRequests(renderer, after: before, equal: [.interactive, .high])
        XCTAssertEqual(editor.previewQuality, .high)
        XCTAssertFalse(editor.isRendering)

        editor.setCompareMode(.sideBySide)
        try await assertRequests(renderer, after: before, equal: [.interactive, .high])
    }

    // MARK: - Rejected settled frames

    func testUnchangedAdjustmentDuringTheSettledRenderStillSettles() async throws {
        try await assertSettles { $0.setAdjustment(.exposure, to: 1) }
    }

    func testCreatingSnapshotDuringTheSettledRenderStillSettles() async throws {
        try await assertSettles { $0.createSnapshot(name: "Settled") }
    }

    func testSeveralNoOpsDuringTheSettledRenderAddOneRequest() async throws {
        try await assertSettles { editor in
            for _ in 0..<10 { editor.updateAdjustments { _ in } }
            editor.redo()
            editor.createSnapshot(name: "Settled")
        }
    }

    func testNoOpBeforeTheSettledRequestIsSubmittedStillSettles() async throws {
        let (editor, renderer) = try await openSettled()
        let before = await renderer.requests.count
        editor.previewContinuousEdit { $0.exposure = 1 }
        editor.commitContinuousEdit()
        // Still in the same main-actor turn as the settled request.
        editor.createSnapshot(name: "Settled")
        try await waitUntil {
            editor.displayedFrameContext?.recipe.exposure == 1 && editor.previewQuality == .high
        }
        try await assertRequests(renderer, after: before, equal: [.high])
        XCTAssertFalse(editor.isRendering)
    }

    func testUnchangedPresetHoverBeforeTheSettledRequestIsSubmittedStillSettles() async throws {
        let (editor, renderer) = try await openSettled()
        let before = await renderer.requests.count
        editor.previewContinuousEdit { $0.exposure = 1 }
        editor.commitContinuousEdit()
        // Same main-actor turn: the settled request is not submitted yet.
        editor.previewPreset(Self.unchangedPreset, mode: .merge)
        try await waitUntil {
            editor.displayedFrameContext?.recipe.exposure == 1 && editor.previewQuality == .high
        }
        try await assertRequests(renderer, after: before, equal: [.interactive, .high])
        XCTAssertFalse(editor.isRendering)
    }

    func testUnchangedPresetHoverInTheCropToolStillSettles() async throws {
        let (editor, renderer) = try await openSettled(adjustments: Self.cropped)
        await renderer.hold(.high)
        editor.setToolMode(.crop)
        try await waitUntil { editor.previewImage?.width == 4 }
        editor.scheduleSettledPreview(immediately: true)
        XCTAssertEqual(editor.previewQuality, .interactive)
        editor.previewPreset(Self.unchangedPreset, mode: .merge)
        await renderer.release()
        try await waitUntil { editor.previewQuality == .high && !editor.isRendering }
        XCTAssertEqual(editor.previewImage?.width, 4)
    }

    func testAPresetHoverThatEndsBeforeItsFrameStillSettlesInTheCropTool() async throws {
        let (editor, renderer) = try await openSettled(adjustments: Self.cropped)
        await renderer.hold(.high)
        editor.setToolMode(.crop)
        try await waitUntil { editor.previewImage?.width == 4 }
        editor.scheduleSettledPreview(immediately: true)
        XCTAssertEqual(editor.previewQuality, .interactive)
        editor.previewPreset(Self.exposurePreset, mode: .merge)
        editor.cancelPresetPreview()
        await renderer.release()
        try await waitUntil { editor.previewQuality == .high && !editor.isRendering }
        XCTAssertEqual(editor.previewImage?.width, 4)
        XCTAssertEqual(editor.displayedFrameContext?.recipe.exposure, 0)
    }

    func testAPresetHoverThatEndsBeforeItsFrameKeepsAnEditThatIsNotOnScreenYet() async throws {
        let (editor, renderer) = try await openSettled()
        await renderer.hold(.high)
        editor.previewContinuousEdit { $0.exposure = 1 }
        editor.commitContinuousEdit()
        try await waitUntil { await renderer.heldCount == 1 }
        XCTAssertEqual(editor.displayedFrameContext?.recipe.exposure, 0)
        editor.previewPreset(Self.exposurePreset, mode: .merge)
        editor.cancelPresetPreview()
        await renderer.release()
        try await waitUntil {
            editor.displayedFrameContext?.recipe.exposure == 1 && editor.previewQuality == .high
        }
        XCTAssertFalse(editor.isRendering)
    }

    func testAPresetHoverKeepsPreviewOptionsThatAreNotOnScreenYet() async throws {
        let (editor, renderer) = try await openSettled()
        var options = editor.previewOptions
        options.showHighlightClipping.toggle()
        await renderer.hold(.interactive)
        editor.setPreviewOptions(options)
        try await waitUntil { await renderer.heldCount == 1 }
        editor.previewPreset(Self.unchangedPreset, mode: .merge)
        await renderer.release()
        try await waitUntil {
            editor.displayedFrameContext?.request.previewOptions == options && editor.previewQuality == .high
        }
        XCTAssertFalse(editor.isRendering)
    }

    func testAPresetHoverThatEndsBeforeItsFrameRequestsNothingOnASettledCropFrame() async throws {
        let (editor, renderer) = try await openSettled(adjustments: Self.cropped)
        editor.setToolMode(.crop)
        try await waitUntil { editor.previewImage?.width == 4 && editor.previewQuality == .high }
        let before = await renderer.requests.count
        editor.previewPreset(Self.exposurePreset, mode: .merge)
        editor.cancelPresetPreview()
        XCTAssertFalse(editor.isRendering)
        try await assertRequests(renderer, after: before, equal: [])
        XCTAssertEqual(editor.previewQuality, .high)
    }

    func testNoOpWhileASavedSkyMaskIsCheckedStillSettles() async throws {
        let adjustments = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky, adjustments: .init(exposure: 1))])
        let (editor, renderer) = try await openSettled(adjustments: adjustments)
        let before = await renderer.requests.count
        editor.skyMaskRestoreCandidate = SkyMaskComparisonBackup(
            options: SkyMaskDecodeOptions(adjustments), version: nil, resolution: nil,
            sourceIdentity: nil, retryBlocked: true
        )
        editor.scheduleSettledPreview(immediately: true)
        // The submission starts its file check off the main actor here.
        await Task.yield()
        XCTAssertNotNil(editor.skyMaskRestoreCandidate)
        editor.createSnapshot(name: "Checking")
        try await assertRequests(renderer, after: before, equal: [.high])
        XCTAssertFalse(editor.isRendering)
    }

    func testARetriedSettledFrameThatFailsIsNotRetriedAgain() async throws {
        let (editor, renderer) = try await openSettled()
        await renderer.hold(.high)
        await renderer.failSettledFrames()
        let before = await renderer.requests.count
        editor.setAdjustment(.exposure, to: 1)
        try await waitUntil { await renderer.heldCount == 1 }
        editor.createSnapshot(name: "Failing")
        await renderer.release()
        try await waitUntil { editor.decodeFailed }
        try await assertRequests(renderer, after: before, equal: [.interactive, .high, .high])
        XCTAssertFalse(editor.isRendering)
    }

    func testARejectedSettledFrameAddsNoRequestToTheNextPhoto() async throws {
        let (editor, renderer) = try await openSettled()
        await renderer.hold(.high)
        editor.setAdjustment(.exposure, to: 1)
        try await waitUntil { await renderer.heldCount == 1 }
        editor.createSnapshot(name: "Previous")
        let before = await renderer.requests.count
        let next = open(editor, adjustments: Self.cropped)
        await renderer.release()
        try await waitUntil { editor.previewImage?.width == 2 && editor.previewQuality == .high }
        try await assertRequests(renderer, after: before, equal: [.interactive, .high])
        let subjects = await Set(renderer.requests.dropFirst(before).map(\.subject.rawValue))
        XCTAssertEqual(subjects, [next.rawValue])
    }

    // MARK: - Dragging

    func testADragRequestsOneSettledFrameAfterItEnds() async throws {
        let (editor, renderer) = try await openSettled()
        // Reject a settled frame first, so its replacement is due during the drag.
        await renderer.hold(.high)
        editor.setAdjustment(.contrast, to: 10)
        try await waitUntil { await renderer.heldCount == 1 }
        editor.createSnapshot(name: "Before drag")
        await renderer.release()

        let before = await renderer.requests.count
        for tick in 1...30 {
            editor.previewContinuousEdit { $0.exposure = Double(tick) / 30 }
            try await Task.sleep(for: .milliseconds(10))
        }
        let duringDrag = await renderer.requests.dropFirst(before).map(\.quality)
        XCTAssertFalse(duringDrag.contains(.high))
        XCTAssertGreaterThan(duringDrag.count, 1)
        editor.commitContinuousEdit()
        try await waitUntil { editor.previewQuality == .high }
        try await Task.sleep(for: EditorSession.settleDelay * 3)
        let settled = await renderer.requests.dropFirst(before).filter { $0.quality == .high }
        XCTAssertEqual(settled.map(\.adjustments.exposure), [1])
    }

    // MARK: - Helpers

    private func assertSettles(
        _ change: (EditorSession) -> Void, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let (editor, renderer) = try await openSettled()
        await renderer.hold(.high)
        let before = await renderer.requests.count
        editor.setAdjustment(.exposure, to: 1)
        try await waitUntil(file: file, line: line) { await renderer.heldCount == 1 }
        XCTAssertEqual(editor.previewQuality, .interactive, file: file, line: line)
        change(editor)
        await renderer.release()
        try await waitUntil(file: file, line: line) { editor.previewQuality == .high }
        try await assertRequests(renderer, after: before, equal: [.interactive, .high, .high], file: file, line: line)
        XCTAssertFalse(editor.isRendering, file: file, line: line)
        XCTAssertEqual(editor.displayedFrameContext?.recipe, editor.adjustments, file: file, line: line)
    }

    /// Waits long enough for any delayed settled request, then compares the full list.
    private func assertRequests(
        _ renderer: GatedPreviewRenderer, after count: Int, equal expected: [PreviewQuality],
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        try await Task.sleep(for: EditorSession.settleDelay * 3)
        let qualities = await renderer.requests.dropFirst(count).map(\.quality)
        XCTAssertEqual(qualities, expected, file: file, line: line)
    }

    private func openSettled(
        adjustments: PhotoAdjustments = .neutral
    ) async throws -> (EditorSession, GatedPreviewRenderer) {
        let renderer = GatedPreviewRenderer()
        let editor = makeEditor(renderer)
        open(editor, adjustments: adjustments)
        try await waitUntil { editor.previewImage != nil && editor.previewQuality == .high }
        return (editor, renderer)
    }

    private func makeEditor(_ renderer: GatedPreviewRenderer) -> EditorSession {
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        return editor
    }

    @discardableResult
    private func open(_ editor: EditorSession, adjustments: PhotoAdjustments) -> PhotoID {
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "synthetic.ARW",
                               fingerprint: .init(fileSize: 1, edgeDigest: "synthetic"))
        editor.open(
            photo: photo,
            sourceURL: FileManager.default.temporaryDirectory.appendingPathComponent("synthetic.ARW"),
            adjustments: adjustments,
            isReadOnly: false
        )
        return photo.id
    }

    private func waitUntil(
        file: StaticString = #filePath, line: UInt = #line, _ condition: () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for preview state", file: file, line: line)
    }
}
