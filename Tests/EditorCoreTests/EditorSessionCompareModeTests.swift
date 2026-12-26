import CoreGraphics
import Foundation
import XCTest
@testable import EditorCore
import PhotoLibraryCore
import RawProcessingCore

/// Phase 2.1 (before/after comparison, spec §6.1): renders a small, fixed
/// image quickly so `renderOriginalReference()` actually populates
/// `originalImage`, letting these tests exercise `canCompareWithOriginal`
/// (which requires a real `originalImage`, not just an edit) without waiting
/// on a real RAW decode.
private struct StaticPreviewRenderer: PreviewRendering {
    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        let image = try Self.makeImage()
        return PreviewImage(cgImage: image, pixelSize: CGSize(width: 4, height: 4))
    }

    private static func makeImage() throws -> CGImage {
        var pixelData = [UInt8](repeating: 128, count: 4 * 4 * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixelData,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }
}

/// Holds each render of a cropped, otherwise untouched photo until it is released.
private actor CroppedOriginalRenderer: PreviewRendering {
    private(set) var held: [PreviewRequest] = []
    private var waiters: [CheckedContinuation<Void, any Error>] = []

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        var untouched = PhotoAdjustments.neutral
        untouched.geometry = request.adjustments.geometry
        if request.adjustments == untouched, !request.adjustments.geometry.isIdentity {
            held.append(request)
            try await withCheckedThrowingContinuation { waiters.append($0) }
        }
        // The width tells which crop an image shows.
        let width = Int((request.adjustments.geometry.crop?.width ?? 1) * 100)
        let context = CGContext(
            data: nil, width: width, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return PreviewImage(cgImage: context.makeImage()!, pixelSize: CGSize(width: width, height: 4))
    }

    func release(failing: Bool = false) {
        let waiter = waiters.removeFirst()
        if failing { waiter.resume(throwing: CocoaError(.fileReadUnknown)) } else { waiter.resume() }
    }
}

@MainActor
final class EditorSessionCompareModeTests: XCTestCase {
    private func makePhoto() -> PhotoAsset {
        PhotoAsset(
            id: PhotoID(),
            libraryID: LibraryID(),
            relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"),
            status: .ready
        )
    }

    private func waitUntilCondition(
        timeout: TimeInterval = 3,
        _ condition: @escaping () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for condition")
    }

    /// Opens a photo, makes one real edit, and waits for `originalImage` to
    /// land -- the exact state `canCompareWithOriginal` requires.
    private func makeComparableEditor() async throws -> EditorSession {
        let renderer = StaticPreviewRenderer()
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in }
        ))
        editor.open(
            photo: makePhoto(),
            sourceURL: URL(fileURLWithPath: "/tmp/fixture.ARW"),
            adjustments: .neutral,
            isReadOnly: false
        )
        editor.setAdjustment(.exposure, to: 1.0)
        try await waitUntilCondition { editor.canCompareWithOriginal }
        return editor
    }

    // MARK: - Default state

    func testCompareModeDefaultsToSingleAndWipePositionDefaultsToCenter() {
        let editor = EditorSession()
        XCTAssertEqual(editor.compareMode, .single)
        XCTAssertEqual(editor.wipePosition, 0.5)
    }

    // MARK: - setCompareMode gating

    func testSetCompareModeSwitchesToSideBySideAndWipeWhenComparisonIsAvailable() async throws {
        let editor = try await makeComparableEditor()

        editor.setCompareMode(.sideBySide)
        XCTAssertEqual(editor.compareMode, .sideBySide)

        editor.setCompareMode(.verticalWipe)
        XCTAssertEqual(editor.compareMode, .verticalWipe)

        editor.setCompareMode(.single)
        XCTAssertEqual(editor.compareMode, .single)
    }

    func testBrushCoverageRequiresAnActiveBrushAndSingleImageView() async throws {
        let editor = try await makeComparableEditor()
        let id = try XCTUnwrap(editor.addBrushMask(name: "Sky"))
        editor.selectBrushMask(id: id)
        editor.setBrushMaskPreviewVisible(true)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)

        editor.setToolMode(.brushMask)
        editor.setBrushMaskPreviewVisible(true)
        let frame = CGSize(width: 100, height: 100)
        let request = try XCTUnwrap(editor.makeBrushMaskPreviewRequest(frameSize: frame))
        editor.setBrushMaskPreviewVisible(true)
        let image = try XCTUnwrap(editor.originalImage)
        XCTAssertTrue(editor.setBrushMaskPreviewImage(image, for: request))

        editor.setCompareMode(.sideBySide)
        XCTAssertFalse(editor.canShowBrushMaskPreview)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)
        XCTAssertNil(editor.brushMaskPreviewImage)
        editor.setBrushMaskPreviewVisible(true)
        XCTAssertNil(editor.makeBrushMaskPreviewRequest(frameSize: frame))

        editor.setCompareMode(.single)
        XCTAssertTrue(editor.canShowBrushMaskPreview)
        XCTAssertEqual(editor.selectedBrushMaskID, id)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)

        editor.setBrushMaskPreviewVisible(true)
        editor.isShowingOriginal = true
        editor.setBrushMaskPreviewVisible(true)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)
        editor.isShowingOriginal = false
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)

        editor.createSnapshot(name: "Comparison")
        let snapshot = try XCTUnwrap(editor.snapshots.first)
        editor.setBrushMaskPreviewVisible(true)
        editor.setComparisonSnapshot(snapshot)
        editor.setBrushMaskPreviewVisible(true)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)
        editor.setComparisonSnapshot(nil)
        XCTAssertTrue(editor.canShowBrushMaskPreview)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)
    }

    /// Spec §6.1 / §4.3: "沒有原圖或沒有編輯時，比較入口應安全停用". A photo with no
    /// edits yet (`hasEdits == false`) must not be able to enter a
    /// comparison layout at all -- there would be nothing different to show.
    func testSetCompareModeIgnoresSideBySideOrWipeWithoutAnyEdits() {
        let editor = EditorSession()
        editor.open(
            photo: makePhoto(),
            sourceURL: URL(fileURLWithPath: "/tmp/fixture.ARW"),
            adjustments: .neutral,
            isReadOnly: false
        )
        XCTAssertFalse(editor.canCompareWithOriginal)

        editor.setCompareMode(.sideBySide)
        XCTAssertEqual(editor.compareMode, .single, "no edits yet -- comparison entry must stay disabled")

        editor.setCompareMode(.verticalWipe)
        XCTAssertEqual(editor.compareMode, .single)
    }

    /// Without an open photo at all, `originalImage` can never be rendered,
    /// so comparison must stay unavailable no matter what's requested.
    func testSetCompareModeIgnoresSideBySideOrWipeWithoutAnOpenPhoto() {
        let editor = EditorSession()
        editor.setCompareMode(.sideBySide)
        XCTAssertEqual(editor.compareMode, .single)
    }

    /// `.single` must always be reachable, even mid-comparison, so leaving a
    /// comparison layout can never get stuck.
    func testSetCompareModeToSingleAlwaysSucceeds() async throws {
        let editor = try await makeComparableEditor()
        editor.setCompareMode(.sideBySide)
        XCTAssertEqual(editor.compareMode, .sideBySide)

        editor.setCompareMode(.single)
        XCTAssertEqual(editor.compareMode, .single)
    }

    // MARK: - Same part of the photo in both halves

    private func makeCroppedEditor() async throws -> (EditorSession, CroppedOriginalRenderer) {
        let renderer = CroppedOriginalRenderer()
        let editor = EditorSession()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer), previewRenderer: renderer,
            loadAdjustments: { _ in .neutral }, saveAdjustments: { _, _ in }
        ))
        var adjustments = PhotoAdjustments(exposure: 1)
        adjustments.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 1)
        editor.open(
            photo: makePhoto(), sourceURL: URL(fileURLWithPath: "/tmp/fixture.ARW"),
            adjustments: adjustments, isReadOnly: false
        )
        try await waitUntilCondition { editor.originalImage != nil && editor.previewImage?.width == 50 }
        return (editor, renderer)
    }

    private func waitForHeldRenders(_ count: Int, in renderer: CroppedOriginalRenderer) async throws {
        let deadline = Date().addingTimeInterval(3)
        while await renderer.held.count < count {
            guard Date() < deadline else { return XCTFail("Timed out waiting for render \(count)") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testASplitComparisonShowsTheOriginalInTheSameCrop() async throws {
        let (editor, renderer) = try await makeCroppedEditor()
        XCTAssertEqual(editor.originalImage?.width, 100, "the single view shows the whole original")
        let heldBefore = await renderer.held.count
        XCTAssertEqual(heldBefore, 0, "nothing extra is rendered before a comparison")

        editor.setCompareMode(.sideBySide)
        XCTAssertNil(editor.comparisonOriginalImage, "the whole photo must not stand in for the crop")
        try await waitForHeldRenders(1, in: renderer)
        await renderer.release()
        try await waitUntilCondition { editor.comparisonOriginalImage?.width == 50 }
        XCTAssertEqual(editor.originalImage?.width, 100)

        editor.setCompareMode(.verticalWipe)
        XCTAssertEqual(editor.comparisonOriginalImage?.width, 50, "the other layout reuses it")
        editor.setCompareMode(.single)
        XCTAssertNil(editor.croppedOriginal)
        let held = await renderer.held.count
        XCTAssertEqual(held, 1)
    }

    func testTheOriginalFollowsTheNewestCropAndDropsItWithTheCrop() async throws {
        let (editor, renderer) = try await makeCroppedEditor()
        editor.setCompareMode(.sideBySide)
        try await waitForHeldRenders(1, in: renderer)
        for width in [0.6, 0.7, 0.8] {
            editor.updateAdjustments { $0.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: width, height: 1) }
        }
        try await waitUntilCondition { editor.previewImage?.width == 80 }
        await renderer.release()
        try await waitForHeldRenders(2, in: renderer)
        let newest = await renderer.held.last?.adjustments.geometry.crop?.width
        XCTAssertEqual(newest, 0.8, "one render at a time, then the newest crop")
        await renderer.release()
        try await waitUntilCondition { editor.comparisonOriginalImage?.width == 80 }

        editor.updateAdjustments { $0.geometry.crop = nil }
        try await waitUntilCondition { editor.previewImage?.width == 100 }
        XCTAssertEqual(editor.comparisonOriginalImage?.width, 100)
        XCTAssertNil(editor.croppedOriginal)

        editor.updateAdjustments { $0.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.4, height: 1) }
        try await waitForHeldRenders(3, in: renderer)
        XCTAssertNil(editor.comparisonOriginalImage, "a new crop must not start with the picture of the old one")
        await renderer.release()
        try await waitUntilCondition { editor.comparisonOriginalImage?.width == 40 }
    }

    func testAFailedRenderOfAnOldCropDoesNotShowTheWholeOriginal() async throws {
        let (editor, renderer) = try await makeCroppedEditor()
        editor.setCompareMode(.sideBySide)
        try await waitForHeldRenders(1, in: renderer)
        editor.updateAdjustments { $0.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.8, height: 1) }
        try await waitUntilCondition { editor.previewImage?.width == 80 }
        await renderer.release(failing: true)
        try await waitForHeldRenders(2, in: renderer)
        XCTAssertNil(editor.comparisonOriginalImage)
        await renderer.release()
        try await waitUntilCondition { editor.comparisonOriginalImage?.width == 80 }
    }

    func testACancelledRenderOfAnOldCropDoesNotReplaceTheNewOne() async throws {
        let (editor, renderer) = try await makeCroppedEditor()
        editor.setCompareMode(.sideBySide)
        try await waitForHeldRenders(1, in: renderer)
        editor.setCompareMode(.single)
        editor.updateAdjustments { $0.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.8, height: 1) }
        try await waitUntilCondition { editor.previewImage?.width == 80 }
        editor.setCompareMode(.sideBySide)
        try await waitForHeldRenders(2, in: renderer)

        await renderer.release()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(editor.croppedOriginal, "the cancelled render finished too late to count")
        let held = await renderer.held.count
        XCTAssertEqual(held, 2, "the newer render is still the running one")
        await renderer.release()
        try await waitUntilCondition { editor.comparisonOriginalImage?.width == 80 }
    }

    func testAFailedCropOfTheOriginalStillShowsTheWholeOriginal() async throws {
        let (editor, renderer) = try await makeCroppedEditor()
        editor.setCompareMode(.verticalWipe)
        try await waitForHeldRenders(1, in: renderer)
        await renderer.release(failing: true)
        try await waitUntilCondition { editor.comparisonOriginalImage?.width == 100 }
        XCTAssertEqual(editor.compareMode, .verticalWipe)
        try await Task.sleep(for: .milliseconds(50))
        let held = await renderer.held.count
        XCTAssertEqual(held, 1, "a failed render is not repeated for the same crop")
    }

    // MARK: - Non-destructive contract

    /// Spec §6.1: "比較狀態不進 undo、不寫 sidecar". Switching comparison layout
    /// must never touch the committed adjustments, the undo stack, or the
    /// save/autosave state -- exactly like `setToolMode(_:)` already
    /// guarantees for the on-canvas tool.
    func testSettingCompareModeDoesNotChangeAdjustmentsUndoOrSaveState() async throws {
        let editor = try await makeComparableEditor()
        let adjustmentsBefore = editor.adjustments
        let canUndoBefore = editor.canUndo

        editor.setCompareMode(.sideBySide)
        editor.setCompareMode(.verticalWipe)
        editor.setCompareMode(.single)

        XCTAssertEqual(editor.adjustments, adjustmentsBefore)
        XCTAssertEqual(editor.canUndo, canUndoBefore)
        XCTAssertNotEqual(editor.saveState, .saving, "switching layouts must never itself trigger a save")
    }

    // MARK: - Wipe position clamp

    func testSetWipePositionClampsToTheReasonableRange() {
        let editor = EditorSession()

        editor.setWipePosition(-1)
        XCTAssertEqual(editor.wipePosition, EditorSession.minimumWipePosition)

        editor.setWipePosition(2)
        XCTAssertEqual(editor.wipePosition, EditorSession.maximumWipePosition)

        editor.setWipePosition(0.5)
        XCTAssertEqual(editor.wipePosition, 0.5)
    }

    /// Moving the wipe divider is UI-only, same contract as
    /// `setCompareMode(_:)` above.
    func testSetWipePositionDoesNotChangeAdjustmentsUndoOrSaveState() async throws {
        let editor = try await makeComparableEditor()
        let adjustmentsBefore = editor.adjustments
        let canUndoBefore = editor.canUndo

        editor.setWipePosition(0.2)

        XCTAssertEqual(editor.adjustments, adjustmentsBefore)
        XCTAssertEqual(editor.canUndo, canUndoBefore)
    }

    // MARK: - Reset on open/close

    func testOpeningANewPhotoResetsCompareModeAndWipePositionToDefaults() async throws {
        let editor = try await makeComparableEditor()
        editor.setCompareMode(.verticalWipe)
        editor.setWipePosition(0.2)
        XCTAssertEqual(editor.compareMode, .verticalWipe)

        editor.open(
            photo: makePhoto(),
            sourceURL: URL(fileURLWithPath: "/tmp/second.ARW"),
            adjustments: .neutral,
            isReadOnly: false
        )

        XCTAssertEqual(editor.compareMode, .single)
        XCTAssertEqual(editor.wipePosition, 0.5)
    }

    func testClosingResetsCompareModeAndWipePositionToDefaults() async throws {
        let editor = try await makeComparableEditor()
        editor.setCompareMode(.sideBySide)
        editor.setWipePosition(0.8)

        editor.close()

        XCTAssertEqual(editor.compareMode, .single)
        XCTAssertEqual(editor.wipePosition, 0.5)
    }
}
