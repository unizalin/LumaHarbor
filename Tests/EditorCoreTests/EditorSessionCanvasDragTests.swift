import Foundation
import XCTest
@testable import EditorCore
import PhotoLibraryCore
import RawProcessingCore

@MainActor
final class EditorSessionCanvasDragTests: XCTestCase {
    func testADragLongerThanTheHistoryIsOneStepAndKeepsOlderSteps() {
        let editor = makeOpenEditor()
        editor.setAdjustment(.exposure, to: 1)

        drag(editor, 1...300)

        XCTAssertEqual(editor.undoCountForTesting, 2)
        editor.undo()
        XCTAssertNil(editor.adjustments.geometry.crop)
        XCTAssertEqual(editor.adjustments.exposure, 1)
        editor.redo()
        XCTAssertEqual(editor.adjustments.geometry.crop, crop(300))
        editor.undo()
        editor.undo()
        XCTAssertEqual(editor.adjustments, .neutral)
    }

    func testEachDragIsItsOwnStepWhenTheFirstOneNeverReportedItsEnd() {
        let editor = makeOpenEditor()
        drag(editor, 1...5)
        drag(editor, 6...9)

        XCTAssertEqual(editor.undoCountForTesting, 2)
        editor.undo()
        XCTAssertEqual(editor.adjustments.geometry.crop, crop(5))
    }

    func testAnotherEditDuringADragKeepsItsOwnStep() {
        let editor = makeOpenEditor()
        drag(editor, 1...3)
        editor.updateAdjustments { $0.exposure = 1 }
        tick(editor, 4, isFirst: false)
        tick(editor, 5, isFirst: false)

        XCTAssertEqual(editor.undoCountForTesting, 3)
        editor.undo()
        XCTAssertEqual(editor.adjustments.exposure, 1)
        XCTAssertEqual(editor.adjustments.geometry.crop, crop(3))
        editor.undo()
        XCTAssertEqual(editor.adjustments.exposure, 0)
        XCTAssertEqual(editor.adjustments.geometry.crop, crop(3))
    }

    func testUndoDuringADragNeverChangesAnOlderStep() {
        let editor = makeOpenEditor()
        editor.setAdjustment(.exposure, to: 1)
        drag(editor, 1...3)
        editor.undo()
        tick(editor, 4, isFirst: false)

        XCTAssertEqual(editor.undoCountForTesting, 2)
        XCTAssertFalse(editor.canRedo)
        editor.undo()
        XCTAssertNil(editor.adjustments.geometry.crop)
        XCTAssertEqual(editor.adjustments.exposure, 1)
    }

    func testDraggingBackToTheStartLeavesNoStepAndCanGoOn() {
        let editor = makeOpenEditor()
        editor.setAdjustment(.exposure, to: 1)
        drag(editor, 1...3)
        editor.updateCanvasDrag(isFirstTick: false) { $0.geometry.crop = nil }
        XCTAssertEqual(editor.undoCountForTesting, 1)

        tick(editor, 4, isFirst: false)
        tick(editor, 5, isFirst: false)
        XCTAssertEqual(editor.undoCountForTesting, 2)
        editor.undo()
        XCTAssertEqual(editor.adjustments.exposure, 1)
        XCTAssertNil(editor.adjustments.geometry.crop)
    }

    /// Edit IDs restart with each photo, so a stale one could match.
    func testADragCutOffByAPhotoSwitchDoesNotJoinAnEditOfTheNextPhoto() {
        let editor = makeOpenEditor()
        drag(editor, 1...3)
        open(editor)
        editor.setAdjustment(.exposure, to: 1)
        tick(editor, 4, isFirst: false)

        XCTAssertEqual(editor.undoCountForTesting, 2)
        editor.undo()
        XCTAssertEqual(editor.adjustments.exposure, 1)
        XCTAssertNil(editor.adjustments.geometry.crop)
    }

    func testFlushDuringADragWritesTheValueOnScreenAndTheRestIsSavedLater() async {
        let writes = Writes()
        let editor = makeOpenEditor(writes: writes)
        drag(editor, 1...3)

        XCTAssertTrue(editor.hasPendingWrites)
        let flushed = await editor.flushPendingEdits()
        XCTAssertTrue(flushed)
        var saved = await writes.values
        XCTAssertEqual(saved.last?.geometry.crop, crop(3))

        tick(editor, 4, isFirst: false)
        XCTAssertTrue(editor.hasPendingWrites)
        await editor.flushPendingEdits()
        saved = await writes.values
        XCTAssertEqual(saved.last?.geometry.crop, crop(4))
        XCTAssertEqual(editor.undoCountForTesting, 1)
    }

    func testAutosaveWritesAPausedDragWithoutWaitingForItsEnd() async throws {
        let writes = Writes()
        let editor = makeOpenEditor(writes: writes)
        drag(editor, 1...3)

        let deadline = Date().addingTimeInterval(5)
        while await writes.values.isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let saved = await writes.values
        XCTAssertEqual(saved.last?.geometry.crop, crop(3))
    }

    // MARK: - Helpers

    private actor Writes {
        private(set) var values: [PhotoAdjustments] = []
        func add(_ value: PhotoAdjustments) { values.append(value) }
    }

    private struct NoOpRenderer: PreviewRendering {
        func render(_ request: PreviewRequest) async throws -> PreviewImage { throw CancellationError() }
    }

    private func crop(_ step: Int) -> NormalizedCropRect {
        NormalizedCropRect(x: Double(step) / 1_000, y: 0, width: 0.5, height: 0.5)
    }

    private func tick(_ editor: EditorSession, _ step: Int, isFirst: Bool) {
        editor.updateCanvasDrag(isFirstTick: isFirst) { $0.geometry.crop = crop(step) }
    }

    private func drag(_ editor: EditorSession, _ steps: ClosedRange<Int>) {
        for step in steps { tick(editor, step, isFirst: step == steps.lowerBound) }
    }

    private func makeOpenEditor(writes: Writes? = nil) -> EditorSession {
        let editor = EditorSession()
        if let writes {
            let renderer = NoOpRenderer()
            editor.attach(dependencies: EditorDependencies(
                previewScheduler: PreviewScheduler(renderer: renderer),
                previewRenderer: renderer,
                loadAdjustments: { _ in .neutral },
                saveAdjustments: { adjustments, _ in await writes.add(adjustments) }
            ))
        }
        open(editor)
        return editor
    }

    private func open(_ editor: EditorSession) {
        editor.open(
            photo: PhotoAsset(
                id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
                fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready
            ),
            sourceURL: URL(fileURLWithPath: "/fixture.ARW"), adjustments: .neutral, isReadOnly: false
        )
    }
}
