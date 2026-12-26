import Combine
import CoreGraphics
import Foundation
import XCTest
@testable import EditorCore
import PhotoLibraryCore
import RawProcessingCore

private struct BrushGesturePreviewRenderer: PreviewRendering {
    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        throw CancellationError()
    }
}

private actor BrushSaveCounter {
    private(set) var values: [PhotoAdjustments] = []
    func append(_ value: PhotoAdjustments) { values.append(value) }
    func count() -> Int { values.count }
}

@MainActor
final class EditorSessionBrushMaskGestureTests: XCTestCase {
    private func makeEditor(counter: BrushSaveCounter? = nil, isReadOnly: Bool = false) -> EditorSession {
        let editor = EditorSession()
        let renderer = BrushGesturePreviewRenderer()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { adjustments, _ in
                if let counter { await counter.append(adjustments) }
            }
        ))
        editor.open(
            photo: PhotoAsset(
                id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
                fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready
            ),
            sourceURL: URL(fileURLWithPath: "/fixture.ARW"),
            adjustments: .neutral,
            isReadOnly: isReadOnly
        )
        return editor
    }

    private func mapping() throws -> BrushCoordinateMapping {
        try BrushCoordinateMapping(sourceSize: CGSize(width: 100, height: 100))
    }

    private func previewImage() -> CGImage {
        let context = CGContext(
            data: nil,
            width: 2,
            height: 2,
            bitsPerComponent: 8,
            bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return context.makeImage()!
    }

    func testRenameBrushMaskPreservesCoverageAndRecordsAnUndoableName() async throws {
        let counter = BrushSaveCounter()
        let editor = makeEditor(counter: counter)
        let maskID = try XCTUnwrap(editor.addBrushMask(name: "Adjustment Brush"))
        let otherID = try XCTUnwrap(editor.addBrushMask(name: "Adjustment Brush"))
        editor.updateAdjustments { adjustments in
            adjustments.brushMasks[0].strokes.append(
                BrushMaskStroke(points: [BrushMaskPoint(x: 0.3, y: 0.4)])
            )
        }
        editor.selectBrushMask(id: maskID)
        editor.setToolMode(.brushMask)
        editor.setBrushMaskPreviewVisible(true)
        let before = editor.adjustments

        XCTAssertFalse(editor.renameBrushMask(id: UUID(), newName: "Sky"))
        XCTAssertFalse(editor.renameBrushMask(id: maskID, newName: "  "))
        XCTAssertFalse(editor.renameBrushMask(id: maskID, newName: " Adjustment Brush "))
        XCTAssertEqual(editor.adjustments, before)

        XCTAssertTrue(editor.renameBrushMask(id: maskID, newName: "  Sky  "))
        var expected = before
        expected.brushMasks[0].name = "Sky"
        XCTAssertEqual(editor.adjustments, expected)
        XCTAssertEqual(editor.adjustments.brushMasks[1].id, otherID)
        XCTAssertEqual(editor.selectedBrushMaskID, maskID)
        XCTAssertTrue(editor.isBrushMaskPreviewVisible)

        editor.undo()
        XCTAssertEqual(editor.adjustments, before)
        editor.redo()
        XCTAssertEqual(editor.adjustments, expected)
        await editor.save()
        let saved = await counter.values
        XCTAssertEqual(saved.last, expected)
        let encoded = try JSONEncoder().encode(expected)
        XCTAssertEqual(try JSONDecoder().decode(PhotoAdjustments.self, from: encoded), expected)
    }

    func testBrushMaskPreviewIsTransientAndClearsWhenSelectionOrToolChanges() throws {
        let editor = makeEditor()
        let id = try XCTUnwrap(editor.addBrushMask(name: "A"))
        editor.selectBrushMask(id: id)
        editor.setToolMode(.brushMask)
        editor.setBrushMaskPreviewVisible(true)
        XCTAssertTrue(editor.isBrushMaskPreviewVisible)
        XCTAssertNotNil(editor.makeBrushMaskPreviewRequest(frameSize: CGSize(width: 100, height: 100)))

        editor.setToolMode(.adjust)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)
        XCTAssertNil(editor.brushMaskPreviewImage)

        editor.selectBrushMask(id: id)
        editor.setToolMode(.brushMask)
        editor.setBrushMaskPreviewVisible(true)
        editor.selectBrushMask(id: nil)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)
        XCTAssertNil(editor.brushMaskPreviewImage)
    }

    func testBrushMaskPreviewRejectsResultFromAnOlderAdjustmentRevision() throws {
        let editor = makeEditor()
        let id = try XCTUnwrap(editor.addBrushMask(name: "A"))
        editor.selectBrushMask(id: id)
        editor.setToolMode(.brushMask)
        editor.setBrushMaskPreviewVisible(true)
        let request = try XCTUnwrap(editor.makeBrushMaskPreviewRequest(frameSize: CGSize(width: 100, height: 100)))

        editor.updateAdjustments { $0.brushMasks[0].strokes.append(
            BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)])
        ) }

        XCTAssertFalse(editor.setBrushMaskPreviewImage(previewImage(), for: request))
        XCTAssertNil(editor.brushMaskPreviewImage)
    }

    func testUndoRemovingSelectedBrushHidesPreviewWithoutDroppingTypedSelection() throws {
        let editor = makeEditor()
        let id = try XCTUnwrap(editor.addBrushMask(name: "A"))
        editor.selectBrushMask(id: id)
        editor.setToolMode(.brushMask)
        editor.setBrushMaskPreviewVisible(true)

        editor.undo()
        XCTAssertEqual(editor.selectedBrushMaskID, id)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)
        XCTAssertNil(editor.brushMaskPreviewImage)

        editor.redo()
        XCTAssertEqual(editor.selectedBrushMaskID, id)
        XCTAssertFalse(editor.isBrushMaskPreviewVisible)
    }

    func testUndoingANewBrushLeavesTheBrushTool() throws {
        let editor = makeEditor()
        _ = try XCTUnwrap(editor.addBrushMask(name: "Sky"))
        editor.setToolMode(.brushMask)

        editor.undo()

        XCTAssertTrue(editor.adjustments.brushMasks.isEmpty)
        XCTAssertEqual(editor.toolMode, .adjust, "the next drag on the photo would add a brush again and clear redo")
        XCTAssertTrue(editor.canRedo)
    }

    func testUndoingAnEditOfTheBrushKeepsTheBrushTool() throws {
        let editor = makeEditor()
        let id = try XCTUnwrap(editor.addBrushMask(name: "Sky"))
        editor.setToolMode(.brushMask)
        XCTAssertTrue(editor.renameBrushMask(id: id, newName: "Sea"))

        editor.undo()

        XCTAssertEqual(editor.toolMode, .brushMask)
    }

    func testRedoingTheDeletionOfABrushLeavesTheBrushTool() throws {
        let editor = makeEditor()
        let id = try XCTUnwrap(editor.addBrushMask(name: "Sky"))
        XCTAssertTrue(editor.deleteBrushMask(id: id))
        editor.undo()
        editor.selectBrushMask(id: id)
        editor.setToolMode(.brushMask)

        editor.redo()

        XCTAssertEqual(editor.toolMode, .adjust)
    }

    func testUndoingANewMaskLeavesItsTool() {
        for (kind, mode) in [
            (LocalAdjustmentKind.linearGradient, EditorToolMode.linearGradient),
            (.radialGradient, .radialGradient), (.brush, .brush), (.spotHeal, .spotHeal)
        ] {
            let editor = makeEditor()
            editor.updateAdjustments { $0.exposure = 1 }
            let mask = LocalAdjustment(kind: kind)
            editor.updateAdjustments { $0.localAdjustments.append(mask) }
            editor.selectLocalAdjustment(id: mask.id)
            editor.setToolMode(mode)
            editor.updateAdjustments { $0.contrast = 10 }

            editor.undo()
            XCTAssertEqual(editor.toolMode, mode, "the mask is still there")

            editor.undo()
            XCTAssertEqual(editor.toolMode, .adjust)
        }
    }

    func testActivatingBrushMaskAndEmptyOrOutsideReleaseDoNotCreateHistory() throws {
        let editor = makeEditor()
        editor.setToolMode(.brushMask)
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(editor.undoCountForTesting, 0)
        let mapper = try mapping()
        XCTAssertNil(editor.beginBrushMaskGesture(at: CGPoint(x: -1, y: -1), mapping: mapper))
        XCTAssertFalse(editor.endBrushMaskGesture())
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(editor.undoCountForTesting, 0)
        editor.cancelBrushMaskGesture()
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(editor.undoCountForTesting, 0)
        XCTAssertNil(editor.beginBrushMaskGesture(
            at: CGPoint(x: 10, y: 10), mapping: mapper,
            settings: BrushMaskGestureSettings(size: .nan)
        ))
        XCTAssertFalse(editor.canUndo)
        let invalidRelease = try XCTUnwrap(editor.beginBrushMaskGesture(
            at: CGPoint(x: 10, y: 10), mapping: mapper
        ))
        XCTAssertFalse(editor.endBrushMaskGesture(
            at: CGPoint(x: -1, y: 10), context: invalidRelease
        ))
        XCTAssertFalse(editor.hasActiveBrushMaskGesture)
        XCTAssertFalse(editor.canUndo)
    }

    func testNaNReleaseDiscardsBrushGestureWithoutCreatingHistory() throws {
        let editor = makeEditor()
        editor.setToolMode(.brushMask)
        let context = try XCTUnwrap(editor.beginBrushMaskGesture(
            at: CGPoint(x: 10, y: 10), mapping: try mapping()
        ))
        XCTAssertTrue(editor.hasActiveBrushMaskGesture)

        XCTAssertFalse(editor.endBrushMaskGesture(
            at: CGPoint(x: CGFloat.nan, y: 10), context: context
        ))
        XCTAssertFalse(editor.hasActiveBrushMaskGesture)
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(editor.undoCountForTesting, 0)
    }

    func testValidGestureCommitsOneEntryAndKeepsGapPathsSeparate() throws {
        let editor = makeEditor()
        editor.setToolMode(.brushMask)
        let mapper = try mapping()
        let context = try XCTUnwrap(editor.beginBrushMaskGesture(
            at: CGPoint(x: 10, y: 10), mapping: mapper,
            settings: BrushMaskGestureSettings(adjustments: BrushMaskPatch(exposure: 1))
        ))
        XCTAssertTrue(editor.updateBrushMaskGesture(at: CGPoint(x: 20, y: 20), context: context))
        XCTAssertFalse(editor.updateBrushMaskGesture(at: CGPoint(x: -2, y: 20), context: context))
        XCTAssertTrue(editor.updateBrushMaskGesture(at: CGPoint(x: 80, y: 80), context: context))
        XCTAssertTrue(editor.endBrushMaskGesture(context: context))

        XCTAssertEqual(editor.adjustments.brushMasks.count, 1)
        XCTAssertEqual(editor.adjustments.brushMasks[0].strokes.count, 2)
        XCTAssertTrue(editor.canUndo)
        XCTAssertEqual(editor.undoCountForTesting, 1)
        XCTAssertEqual(editor.redoCountForTesting, 0)
        XCTAssertFalse(editor.canRedo)
        editor.undo()
        XCTAssertTrue(editor.adjustments.brushMasks.isEmpty)
        XCTAssertEqual(editor.undoCountForTesting, 0)
        XCTAssertEqual(editor.redoCountForTesting, 1)
        XCTAssertTrue(editor.canRedo)
        editor.redo()
        XCTAssertEqual(editor.adjustments.brushMasks.count, 1)
        XCTAssertEqual(editor.adjustments.brushMasks[0].strokes.count, 2)
        XCTAssertEqual(editor.undoCountForTesting, 1)
        XCTAssertEqual(editor.redoCountForTesting, 0)
    }

    func testAdditionalStrokePublishesOnlyTheBrushDisplayBoundary() throws {
        let editor = makeEditor()
        let brushID = try XCTUnwrap(editor.addBrushMask(name: "A"))
        editor.selectBrushMask(id: brushID)
        editor.setToolMode(.brushMask)

        var editorPublishCount = 0
        var brushDisplayPublishCount = 0
        let editorCancellable = editor.objectWillChange.sink { editorPublishCount += 1 }
        let displayCancellable = editor.brushDisplayState.objectWillChange.sink {
            brushDisplayPublishCount += 1
        }
        defer {
            editorCancellable.cancel()
            displayCancellable.cancel()
        }

        let mapper = try mapping()
        let point = CGPoint(x: 50, y: 50)
        let context = try XCTUnwrap(editor.beginBrushMaskGesture(at: point, mapping: mapper))
        XCTAssertTrue(editor.endBrushMaskGesture(at: point, context: context))

        XCTAssertEqual(brushDisplayPublishCount, 1)
        XCTAssertEqual(
            editorPublishCount,
            0,
            "A stroke must not rebuild controls whose values did not change"
        )
    }

    func testCompetingEditInvalidatesReleaseAndDoesNotAddHistory() throws {
        let editor = makeEditor()
        editor.setToolMode(.brushMask)
        let mapper = try mapping()
        let context = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))
        editor.setAdjustment(.exposure, to: 0.5)
        XCTAssertFalse(editor.endBrushMaskGesture(context: context))
        XCTAssertTrue(editor.adjustments.brushMasks.isEmpty)
        editor.undo()
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(editor.undoCountForTesting, 0)
    }

    func testPhotoGeometryUndoSnapshotAndCancelInvalidateOldRelease() throws {
        let mapper = try mapping()
        let editor = makeEditor()

        let photoChange = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))
        editor.open(
            photo: PhotoAsset(
                id: PhotoID(), libraryID: LibraryID(), relativePath: "other.ARW",
                fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "other"), status: .ready
            ),
            sourceURL: URL(fileURLWithPath: "/other.ARW"), adjustments: .neutral, isReadOnly: false
        )
        XCTAssertFalse(editor.endBrushMaskGesture(context: photoChange))

        let geometryChange = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))
        editor.updateAdjustments { $0.geometry.rotationDegrees = 90 }
        XCTAssertFalse(editor.endBrushMaskGesture(context: geometryChange))

        let undoChange = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))
        editor.setAdjustment(.exposure, to: 0.4)
        editor.undo()
        XCTAssertFalse(editor.endBrushMaskGesture(context: undoChange))

        let snapshotChange = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))
        editor.createSnapshot(name: "base")
        let snapshot = try XCTUnwrap(editor.snapshots.first)
        editor.restoreSnapshot(id: snapshot.id)
        XCTAssertFalse(editor.endBrushMaskGesture(context: snapshotChange))

        let cancelled = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))
        editor.cancelBrushMaskGesture()
        XCTAssertFalse(editor.endBrushMaskGesture(context: cancelled))
        XCTAssertTrue(editor.adjustments.brushMasks.isEmpty)
    }


    // MARK: - B1 interrupted event delivery

    func testBrushRaceGeometrySwitchDropsOldCallbacksAndNextStrokeSavesOnce() async throws {
        try await checkInterruptedBrushStroke("geometry tool") { editor in
            editor.setToolMode(.crop)
            XCTAssertEqual(editor.toolMode, .crop)
            XCTAssertFalse(editor.isBrushMaskPreviewVisible)
        }
    }

    func testBrushRaceExplicitCancelDropsOldCallbacksAndNextStrokeSavesOnce() async throws {
        try await checkInterruptedBrushStroke("explicit cancel") { editor in
            editor.cancelBrushMaskGesture()
        }
    }

    func testBrushRaceLateGeometryCallbacksCannotCancelTheNextStroke() throws {
        try checkLateBrushCallbacksAgainstSuccessor { $0.setToolMode(.crop) }
    }

    func testBrushRaceLateSnapshotCallbacksCannotCancelTheNextStroke() throws {
        try checkLateBrushCallbacksAgainstSuccessor { $0.createSnapshot(name: "During stroke") }
    }

    func testBrushRaceLateCancelCallbacksCannotCancelTheNextStroke() throws {
        try checkLateBrushCallbacksAgainstSuccessor { $0.cancelBrushMaskGesture() }
    }

    private func checkInterruptedBrushStroke(
        _ interruption: String,
        interrupt: (EditorSession) -> Void
    ) async throws {
        for mode in [BrushMaskStrokeMode.paint, .erase] {
            let counter = BrushSaveCounter()
            let editor = makeEditor(counter: counter)
            let maskID = try XCTUnwrap(editor.addBrushMask(name: "Committed"))
            editor.updateAdjustments {
                $0.brushMasks[0].strokes = [BrushMaskStroke(points: [BrushMaskPoint(x: 0.2, y: 0.2)])]
            }
            let flushed = await editor.flushPendingEdits()
            XCTAssertTrue(flushed)
            let committed = editor.adjustments
            let undoCount = editor.undoCountForTesting
            let writesBefore = await counter.count()
            let mapper = try mapping()

            editor.setToolMode(.brushMask)
            editor.selectBrushMask(id: maskID)
            editor.setBrushMaskPreviewVisible(true)
            let oldPreview = try XCTUnwrap(editor.makeBrushMaskPreviewRequest(frameSize: CGSize(width: 100, height: 100)))
            let old = try XCTUnwrap(editor.beginBrushMaskGesture(
                at: CGPoint(x: 10, y: 10), mapping: mapper, settings: BrushMaskGestureSettings(mode: mode)
            ))
            XCTAssertTrue(editor.appendBrushMaskPoint(at: CGPoint(x: 20, y: 20), context: old))
            interrupt(editor)

            XCTAssertFalse(editor.hasActiveBrushMaskGesture, "\(interruption), \(mode)")
            XCTAssertFalse(editor.appendBrushMaskPoint(at: CGPoint(x: 30, y: 30), context: old))
            XCTAssertFalse(editor.endBrushMaskGesture(at: CGPoint(x: 30, y: 30), context: old))
            XCTAssertEqual(editor.adjustments, committed)
            XCTAssertEqual(editor.undoCountForTesting, undoCount)
            XCTAssertEqual(editor.selectedBrushMaskID, maskID)
            let flushedAfterInterruption = await editor.flushPendingEdits()
            let writesAfterInterruption = await counter.count()
            XCTAssertTrue(flushedAfterInterruption)
            XCTAssertEqual(writesAfterInterruption, writesBefore)

            // A new viewport request owns the same committed mask after
            // returning to the tool or refreshing it after explicit cancel.
            editor.setToolMode(.brushMask)
            editor.setBrushMaskPreviewVisible(true)
            let newPreview = try XCTUnwrap(editor.makeBrushMaskPreviewRequest(frameSize: CGSize(width: 96, height: 96)))
            XCTAssertTrue(editor.setBrushMaskPreviewImage(previewImage(), for: newPreview))
            XCTAssertFalse(editor.setBrushMaskPreviewImage(previewImage(), for: oldPreview))
            XCTAssertNotNil(editor.brushMaskPreviewImage)

            let next = try XCTUnwrap(editor.beginBrushMaskGesture(
                at: CGPoint(x: 40, y: 40), mapping: mapper, settings: BrushMaskGestureSettings(mode: mode)
            ))
            XCTAssertTrue(editor.appendBrushMaskPoint(at: CGPoint(x: 50, y: 50), context: next))
            XCTAssertTrue(editor.endBrushMaskGesture(at: CGPoint(x: 50, y: 50), context: next))
            XCTAssertFalse(editor.endBrushMaskGesture(at: CGPoint(x: 50, y: 50), context: next))
            XCTAssertEqual(editor.undoCountForTesting, undoCount + 1)
            XCTAssertEqual(editor.adjustments.brushMasks[0].strokes.count, 2)
            XCTAssertEqual(editor.adjustments.brushMasks[0].strokes.last?.mode, mode)
            let flushedAfterNextStroke = await editor.flushPendingEdits()
            let writesAfterNextStroke = await counter.count()
            XCTAssertTrue(flushedAfterNextStroke)
            XCTAssertEqual(writesAfterNextStroke, writesBefore + 1)
        }
    }

    private func checkLateBrushCallbacksAgainstSuccessor(
        interrupt: (EditorSession) -> Void
    ) throws {

        let mapper = try mapping()
        for mode in [BrushMaskStrokeMode.paint, .erase] {
            for lateRelease in [false, true] {
                let editor = makeEditor()
                editor.setToolMode(.brushMask)
                let settings = BrushMaskGestureSettings(mode: mode)
                let old = try XCTUnwrap(editor.beginBrushMaskGesture(
                    at: CGPoint(x: 10, y: 10), mapping: mapper, settings: settings
                ))
                interrupt(editor)
                XCTAssertFalse(editor.hasActiveBrushMaskGesture)
                editor.setToolMode(.brushMask)
                let next = try XCTUnwrap(editor.beginBrushMaskGesture(
                    at: CGPoint(x: 50, y: 50), mapping: mapper, settings: settings
                ))

                let delivered = lateRelease
                    ? editor.endBrushMaskGesture(at: CGPoint(x: 30, y: 30), context: old)
                    : editor.appendBrushMaskPoint(at: CGPoint(x: 30, y: 30), context: old)
                let event = lateRelease ? "release" : "update"
                XCTAssertFalse(delivered, "The old \(mode) \(event) must be rejected")
                let nextCommitted = editor.endBrushMaskGesture(at: CGPoint(x: 60, y: 60), context: next)
                XCTAssertTrue(nextCommitted, "The next \(mode) stroke must still commit after a stale \(event)")
            }
        }
    }

    func testDeleteBrushMaskIsUndoableAndSelectionIsTyped() throws {
        let editor = makeEditor()
        let id = try XCTUnwrap(editor.addBrushMask(name: "A"))
        XCTAssertEqual(editor.selectedAdjustmentIdentity, .brushMask(id))
        XCTAssertTrue(editor.deleteSelectedBrushMask())
        XCTAssertTrue(editor.adjustments.brushMasks.isEmpty)
        editor.undo()
        XCTAssertEqual(editor.adjustments.brushMasks.map(\.id), [id])
        editor.redo()
        XCTAssertTrue(editor.adjustments.brushMasks.isEmpty)
    }

    func testValidGestureSchedulesOnlyOneSaveIntent() async throws {
        let counter = BrushSaveCounter()
        let editor = makeEditor(counter: counter)
        let mapper = try mapping()
        let context = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))
        XCTAssertTrue(editor.endBrushMaskGesture(context: context))
        XCTAssertEqual(editor.saveState, .pending)
        await editor.save()
        let saveCount = await counter.count()
        XCTAssertEqual(saveCount, 1)
    }

    func testPressFreezesSettingsAndMappingUntilRelease() throws {
        let editor = makeEditor()
        editor.setToolMode(.brushMask)
        let mapper = try mapping()
        var settings = BrushMaskGestureSettings(size: 0.12, feather: 0.25, flow: 0.6, density: 0.7)
        let context = try XCTUnwrap(editor.beginBrushMaskGesture(
            at: CGPoint(x: 10, y: 20), mapping: mapper, settings: settings
        ))

        // UI controls and any newly-created mapper may change while the
        // pointer is down; the press context owns the values used at release.
        settings.size = 0.8
        settings.feather = 0.9
        XCTAssertTrue(editor.updateBrushMaskGesture(at: CGPoint(x: 30, y: 40), context: context))
        XCTAssertTrue(editor.endBrushMaskGesture(context: context))

        let stroke = try XCTUnwrap(editor.adjustments.brushMasks.first?.strokes.first)
        XCTAssertEqual(stroke.size, 0.12)
        XCTAssertEqual(stroke.feather, 0.25)
        XCTAssertEqual(stroke.flow, 0.6)
        XCTAssertEqual(stroke.density, 0.7)
        let firstPoint = try XCTUnwrap(stroke.points.first)
        XCTAssertEqual(firstPoint.x, 0.1, accuracy: 0.000_001)
        XCTAssertEqual(firstPoint.y, 0.2, accuracy: 0.000_001)
    }

    func testSnapshotAndCompareChangesInvalidateAnInFlightGesture() throws {
        let editor = makeEditor()
        editor.setToolMode(.brushMask)
        let mapper = try mapping()

        let snapshotGesture = try XCTUnwrap(editor.beginBrushMaskGesture(
            at: CGPoint(x: 10, y: 10), mapping: mapper
        ))
        editor.createSnapshot(name: "base")
        XCTAssertFalse(editor.endBrushMaskGesture(context: snapshotGesture))

        let snapshot = try XCTUnwrap(editor.snapshots.first)
        let compareGesture = try XCTUnwrap(editor.beginBrushMaskGesture(
            at: CGPoint(x: 10, y: 10), mapping: mapper
        ))
        editor.setComparisonSnapshot(snapshot)
        XCTAssertFalse(editor.endBrushMaskGesture(context: compareGesture))
        XCTAssertTrue(editor.adjustments.brushMasks.isEmpty)
    }

    func testRenamingSnapshotInvalidatesAnInFlightGesture() throws {
        let editor = makeEditor()
        editor.setToolMode(.brushMask)
        let mapper = try mapping()
        editor.createSnapshot(name: "base")
        let snapshot = try XCTUnwrap(editor.snapshots.first)
        let context = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))

        editor.renameSnapshot(id: snapshot.id, newName: "renamed")

        XCTAssertFalse(editor.endBrushMaskGesture(context: context))
        XCTAssertEqual(editor.undoCountForTesting, 0)
        XCTAssertTrue(editor.adjustments.brushMasks.isEmpty)
    }

    func testReadOnlyGestureNeverClaimsSavedOrWrites() async throws {
        let counter = BrushSaveCounter()
        let editor = makeEditor(counter: counter, isReadOnly: true)
        editor.setToolMode(.brushMask)
        let mapper = try mapping()
        let context = try XCTUnwrap(editor.beginBrushMaskGesture(at: CGPoint(x: 10, y: 10), mapping: mapper))
        XCTAssertTrue(editor.endBrushMaskGesture(context: context))
        guard case .failed = editor.saveState else {
            return XCTFail("read-only edit must remain failed, got \(editor.saveState)")
        }
        await editor.save()
        guard case .failed = editor.saveState else {
            return XCTFail("manual save must not claim success for a read-only photo")
        }
        let saveCount = await counter.count()
        XCTAssertEqual(saveCount, 0)
    }
}
