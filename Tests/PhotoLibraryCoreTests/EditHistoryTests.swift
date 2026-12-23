import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Spec §13.4: original comparison, undo, redo and reset all need test cover.
final class EditHistoryTests: XCTestCase {

    func testResetPreservesPhotoBaselinePolicy() {
        var history = EditHistory(initial: PhotoAdjustments.neutral(using: .adobeProcess2012V1))
        var adjusted = history.current
        adjusted.exposure = 1.0
        history.record(adjusted)

        history.resetToNeutral()

        XCTAssertEqual(history.current.rawRenderingCompatibility, .adobeProcess2012V1)
        XCTAssertFalse(history.current.hasUserAdjustments)
    }
    func testStartsWithNothingToUndoOrRedo() {
        let history = EditHistory(initial: PhotoAdjustments.neutral)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current, .neutral)
    }

    func testRecordingMovesForwardAndEnablesUndo() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        XCTAssertTrue(history.record(PhotoAdjustments(exposure: 1)))
        XCTAssertEqual(history.current.exposure, 1)
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)
    }

    func testRecordingTheSameValueIsANoOp() {
        // Holding a slider still shouldn't fill the undo stack with duplicates.
        var history = EditHistory(initial: PhotoAdjustments(exposure: 1))
        XCTAssertFalse(history.record(PhotoAdjustments(exposure: 1)))
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.undoCount, 0)
    }

    func testUndoThenRedoReturnsToWhereItStarted() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        history.record(PhotoAdjustments(exposure: 1))
        history.record(PhotoAdjustments(exposure: 2))

        XCTAssertEqual(history.undo()?.exposure, 1)
        XCTAssertEqual(history.undo()?.exposure, 0)
        XCTAssertFalse(history.canUndo)

        XCTAssertEqual(history.redo()?.exposure, 1)
        XCTAssertEqual(history.redo()?.exposure, 2)
        XCTAssertFalse(history.canRedo)
    }

    func testUndoAtTheStartReturnsNil() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        XCTAssertNil(history.undo())
        XCTAssertEqual(history.current, .neutral)
    }

    func testRedoAtTheEndReturnsNil() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        history.record(PhotoAdjustments(exposure: 1))
        XCTAssertNil(history.redo())
    }

    func testANewEditDiscardsTheRedoBranch() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        history.record(PhotoAdjustments(exposure: 1))
        history.record(PhotoAdjustments(exposure: 2))
        history.undo()
        XCTAssertTrue(history.canRedo)

        history.record(PhotoAdjustments(exposure: 5))
        XCTAssertFalse(history.canRedo, "Editing after undo must abandon the old branch")
        XCTAssertEqual(history.current.exposure, 5)
    }

    func testHistoryIsBoundedAndDropsTheOldestEntries() {
        var history = EditHistory(initial: PhotoAdjustments.neutral, limit: 3)
        for value in 1...10 {
            history.record(PhotoAdjustments(exposure: Double(value) * 0.1))
        }
        XCTAssertEqual(history.undoCount, 3)

        // Undoing to the bottom lands on the oldest value still retained, not
        // on the original.
        while history.canUndo { history.undo() }
        XCTAssertEqual(history.current.exposure, 0.7, accuracy: 1e-9)
    }

    func testLimitIsNeverBelowOne() {
        var history = EditHistory(initial: PhotoAdjustments.neutral, limit: 0)
        history.record(PhotoAdjustments(exposure: 1))
        XCTAssertTrue(history.canUndo)
    }

    func testResetClearsBothStacks() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        history.record(PhotoAdjustments(exposure: 1))
        history.undo()

        history.reset(to: PhotoAdjustments(contrast: 40))
        XCTAssertEqual(history.current.contrast, 40)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
    }

    // MARK: - PhotoAdjustments conveniences

    func testResetToNeutralIsItselfUndoable() {
        // Spec §6.2 lists "reset the whole photo" as an action; if it weren't
        // undoable it would be the one destructive button in the editor.
        var history = EditHistory(initial: PhotoAdjustments(exposure: 2, contrast: 30))
        XCTAssertTrue(history.resetToNeutral())
        XCTAssertTrue(history.current.isNeutral)

        history.undo()
        XCTAssertEqual(history.current.exposure, 2)
        XCTAssertEqual(history.current.contrast, 30)
    }

    func testResetToNeutralOnAnUneditedPhotoDoesNothing() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        XCTAssertFalse(history.resetToNeutral())
        XCTAssertFalse(history.canUndo)
    }

    func testResetToNeutralClearsKnownAndUnrecognizedLocalAdjustments() {
        var adjusted = PhotoAdjustments(localAdjustments: [LocalAdjustment(kind: .sky)])
        adjusted.unrecognizedLocalAdjustments = [
            UnrecognizedLocalAdjustment(
                position: 1,
                kind: "aiPerson",
                payload: .object(["kind": .string("aiPerson")])
            )
        ]
        var history = EditHistory(initial: adjusted)

        XCTAssertEqual(history.current.localAdjustments.count, 1)
        XCTAssertEqual(history.current.unrecognizedLocalAdjustments.count, 1)
        XCTAssertTrue(history.resetToNeutral())
        XCTAssertTrue(history.current.localAdjustments.isEmpty)
        XCTAssertTrue(history.current.unrecognizedLocalAdjustments.isEmpty)
    }

    func testResettingOneAdjustmentIsUndoable() {
        var history = EditHistory(initial: PhotoAdjustments(exposure: 2, contrast: 30))
        XCTAssertTrue(history.resetAdjustment(.contrast))
        XCTAssertEqual(history.current.contrast, 0)
        XCTAssertEqual(history.current.exposure, 2, "Other sliders must be untouched")

        history.undo()
        XCTAssertEqual(history.current.contrast, 30)
    }

    func testSetAdjustmentClampsThroughTheCatalog() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        history.setAdjustment(.exposure, to: 99)
        XCTAssertEqual(history.current.exposure, 5)
    }

    func testSetAdjustmentToTheCurrentValueIsANoOp() {
        var history = EditHistory(initial: PhotoAdjustments(exposure: 1))
        XCTAssertFalse(history.setAdjustment(.exposure, to: 1))
        XCTAssertEqual(history.undoCount, 0)
    }

    func testALongEditSessionUndoesInExactReverseOrder() {
        var history = EditHistory(initial: PhotoAdjustments.neutral)
        let kinds: [AdjustmentKind] = [.exposure, .contrast, .shadows, .vibrance, .saturation]
        for (index, kind) in kinds.enumerated() {
            history.setAdjustment(kind, to: Double(index + 1))
        }

        for kind in kinds.reversed() {
            XCTAssertNotEqual(history.current[kind], 0)
            history.undo()
            XCTAssertEqual(history.current[kind], 0, "\(kind) should be back to default")
        }
        XCTAssertTrue(history.current.isNeutral)
    }

    func testReplacingTheCurrentStepKeepsItsIDAndTheStepsBefore() {
        var history = EditHistory(initial: 0, limit: 2)
        history.record(1)
        history.record(2)
        let id = history.currentEditID
        for value in 3...10 { XCTAssertTrue(history.replaceCurrent(with: value)) }
        XCTAssertFalse(history.replaceCurrent(with: 10))

        XCTAssertEqual(history.currentEditID, id)
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertEqual(history.undo(), 1)
        XCTAssertEqual(history.redo(), 10)
        XCTAssertEqual(history.undo(), 1)
        XCTAssertEqual(history.undo(), 0)
    }

    func testRewritingStepsKeepsUndoAndRedo() {
        var history = EditHistory(initial: 0)
        for value in 1...3 { history.record(value) }
        history.undo()
        XCTAssertTrue(history.rewriteSteps { id, value in if id > 0 { value += 10 } })
        XCTAssertEqual(history.current, 12)
        XCTAssertEqual(history.redo(), 13)
        XCTAssertEqual(history.undo(), 12)
        XCTAssertEqual(history.undo(), 11)
        XCTAssertFalse(history.rewriteSteps { _, value in if value == 12 { value = 5 } })
        XCTAssertEqual(history.undo(), 0)
    }

    func testReplacingTheCurrentStepClearsRedoAndRemovesAStepWithoutAChange() {
        var history = EditHistory(initial: 0)
        history.record(1)
        history.record(2)
        history.undo()
        XCTAssertTrue(history.replaceCurrent(with: 5))
        XCTAssertFalse(history.canRedo)

        XCTAssertTrue(history.replaceCurrent(with: 0))
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.currentEditID, 0)
    }
}
