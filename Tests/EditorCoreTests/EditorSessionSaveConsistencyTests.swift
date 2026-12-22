import Foundation
import XCTest
@testable import EditorCore
import PhotoLibraryCore
import RawProcessingCore

private struct SilentPreviewRenderer: PreviewRendering {
    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        throw CancellationError()
    }
}

/// Stands in for the drive. A write changes the stored value only when it
/// finishes, so writes that overlap can also land in the wrong order.
private actor FakeDrive {
    private struct WriteFailed: Error {}

    private(set) var adjustments: PhotoAdjustments
    private(set) var snapshots: [EditSnapshot] = []
    private(set) var startedExposures: [Double] = []
    private(set) var overlapped = false
    private(set) var startedSnapshots = 0
    private var holdsSnapshots = false
    private var waitingSnapshot: CheckedContinuation<Void, Never>?
    private var running = 0
    private var held: Set<Int>
    private let failing: Set<Int>
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

    init(_ adjustments: PhotoAdjustments, holding held: Set<Int> = [], failing: Set<Int> = []) {
        self.adjustments = adjustments
        self.held = held
        self.failing = failing
    }

    func save(_ value: PhotoAdjustments) async throws {
        let index = startedExposures.count
        startedExposures.append(value.exposure)
        running += 1
        defer { running -= 1 }
        if running > 1 { overlapped = true }
        if held.contains(index) { await withCheckedContinuation { waiting[index] = $0 } }
        // A real drive write does not react to cancellation of its caller.
        if failing.contains(index) { throw WriteFailed() }
        adjustments = value
    }

    func save(_ value: [EditSnapshot]) async {
        startedSnapshots += 1
        if holdsSnapshots { await withCheckedContinuation { waitingSnapshot = $0 } }
        snapshots = value
    }

    func holdSnapshots() { holdsSnapshots = true }

    func finishSnapshots() {
        holdsSnapshots = false
        waitingSnapshot?.resume()
        waitingSnapshot = nil
    }

    func finish(_ index: Int) {
        held.remove(index)
        waiting.removeValue(forKey: index)?.resume()
    }
}

/// What a user sees after an edit that overlaps a running write: the drive
/// must hold what was on screen when the photo is opened again.
@MainActor
final class EditorSessionSaveConsistencyTests: XCTestCase {
    private static let photo = PhotoAsset(
        id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
        fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready
    )

    private static func value(_ exposure: Double) -> PhotoAdjustments {
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = exposure
        return adjustments
    }

    /// Opens the photo with whatever the drive holds, like the app does.
    private func openEditor(on drive: FakeDrive, orderedSnapshots: Bool = false) async -> EditorSession {
        let editor = EditorSession(orderedSnapshotWrites: orderedSnapshots)
        let renderer = SilentPreviewRenderer()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in await drive.adjustments },
            saveAdjustments: { adjustments, _ in try await drive.save(adjustments) },
            saveSnapshots: { snapshots, _ in await drive.save(snapshots) }
        ))
        editor.open(
            photo: Self.photo, sourceURL: URL(fileURLWithPath: "/fixture.ARW"),
            adjustments: await drive.adjustments, isReadOnly: false, snapshots: await drive.snapshots
        )
        return editor
    }

    private func reopenedExposure(_ drive: FakeDrive) async -> Double {
        await openEditor(on: drive).adjustments.exposure
    }

    private func waitForWrites(_ drive: FakeDrive, _ count: Int) async throws {
        for _ in 0..<3_000 {
            if await drive.startedExposures.count >= count { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("Timed out waiting for write \(count)")
    }

    private func waitUntilClean(_ editor: EditorSession) async throws {
        for _ in 0..<3_000 {
            if !editor.hasPendingWrites { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("The editor stayed dirty: \(editor.saveState)")
    }

    // MARK: - Undo while a write runs

    func testUndoDuringAWriteIsWrittenByAutosave() async throws {
        let drive = FakeDrive(Self.value(0.2), holding: [0])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        try await waitForWrites(drive, 1)

        editor.undo()
        XCTAssertTrue(editor.hasPendingWrites, "Leaving now would keep the undone value on the drive")
        await drive.finish(0)

        try await waitForWrites(drive, 2)
        try await waitUntilClean(editor)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 0.2)
        XCTAssertNil(editor.alert)
    }

    func testClosingAfterAnUndoDuringAWriteKeepsTheUndo() async throws {
        let drive = FakeDrive(Self.value(0.2), holding: [0])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        let save = Task { await editor.save() }
        try await waitForWrites(drive, 1)

        editor.undo()
        let flush = Task { await editor.flushPendingEdits() }
        for _ in 0..<20 { await Task.yield() }
        await drive.finish(0)
        let flushed = await flush.value
        editor.close()
        await save.value

        XCTAssertTrue(flushed)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 0.2)
        let writes = await drive.startedExposures
        XCTAssertEqual(writes, [1, 0.2])
    }

    func testAFailedWriteAfterAnUndoLeavesNothingToSave() async throws {
        let drive = FakeDrive(Self.value(0.2), holding: [0], failing: [0])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        let save = Task { await editor.save() }
        try await waitForWrites(drive, 1)

        editor.undo()
        await drive.finish(0)
        await save.value

        XCTAssertEqual(editor.saveState, .unchanged)
        XCTAssertNil(editor.alert, "The value that failed is not on screen anymore")
        let flushed = await editor.flushPendingEdits()
        XCTAssertTrue(flushed)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 0.2)
        let writes = await drive.startedExposures
        XCTAssertEqual(writes, [1])
    }

    /// Undo is the way out when a drive stops accepting writes.
    func testUndoAfterAFailedWriteStillLetsTheUserLeave() async throws {
        let drive = FakeDrive(Self.value(0.2), failing: [0, 1])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        await editor.save()
        guard case .failed = editor.saveState else { return XCTFail("got \(editor.saveState)") }

        editor.undo()

        XCTAssertEqual(editor.saveState, .unchanged)
        let flushed = await editor.flushPendingEdits()
        XCTAssertTrue(flushed)
        let writes = await drive.startedExposures
        XCTAssertEqual(writes, [1])
    }

    func testRedoDuringAWriteNeedsNoSecondWrite() async throws {
        let drive = FakeDrive(Self.value(0.2), holding: [0])
        let editor = await openEditor(on: drive)
        var savedCalls = 0
        editor.onSaved = { _, _ in savedCalls += 1 }
        editor.setAdjustment(.exposure, to: 1)
        let save = Task { await editor.save() }
        try await waitForWrites(drive, 1)

        editor.undo()
        editor.redo()
        await drive.finish(0)
        await save.value
        let flushed = await editor.flushPendingEdits()

        XCTAssertTrue(flushed)
        guard case .saved = editor.saveState else { return XCTFail("got \(editor.saveState)") }
        XCTAssertEqual(savedCalls, 1)
        let writes = await drive.startedExposures
        XCTAssertEqual(writes, [1])
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 1)
    }

    func testEditingUndoingAndRedoingDuringOneWriteKeepsTheLastState() async throws {
        let drive = FakeDrive(Self.value(0.2), holding: [0])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        let save = Task { await editor.save() }
        try await waitForWrites(drive, 1)

        editor.setAdjustment(.exposure, to: 2)
        editor.setAdjustment(.exposure, to: 3)
        editor.undo()
        editor.undo()
        editor.undo()
        await drive.finish(0)
        await save.value
        let flushed = await editor.flushPendingEdits()

        XCTAssertTrue(flushed)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 0.2)
        let writes = await drive.startedExposures
        XCTAssertEqual(writes, [1, 0.2])
    }

    /// Without the write that just finished as the new baseline, this undo
    /// would look clean while the drive still holds 2.
    func testUndoAfterAWriteThatWasOvertakenIsStillWritten() async throws {
        let drive = FakeDrive(Self.value(0.2), holding: [0])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        let save = Task { await editor.save() }
        try await waitForWrites(drive, 1)
        editor.setAdjustment(.exposure, to: 2)
        await drive.finish(0)
        await save.value

        editor.undo()
        editor.undo()
        let flushed = await editor.flushPendingEdits()

        XCTAssertTrue(flushed)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 0.2)
    }

    // MARK: - Order and number of writes

    func testWritesOfOnePhotoNeverOverlap() async throws {
        let drive = FakeDrive(.neutral, holding: [0, 1])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        let first = Task { await editor.save() }
        try await waitForWrites(drive, 1)
        editor.setAdjustment(.exposure, to: 2)
        let second = Task { await editor.save() }
        for _ in 0..<50 { await Task.yield() }

        // The newer write is allowed to finish first.
        await drive.finish(1)
        for _ in 0..<50 { await Task.yield() }
        await drive.finish(0)
        await first.value
        await second.value

        let overlapped = await drive.overlapped
        XCTAssertFalse(overlapped)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 2, "An older write replaced a newer one")
    }

    func testAFlushDuringAWriteOfTheSameValueDoesNotWriteItAgain() async throws {
        let drive = FakeDrive(.neutral, holding: [0])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        let save = Task { await editor.save() }
        try await waitForWrites(drive, 1)
        let flush = Task { await editor.flushPendingEdits() }
        for _ in 0..<50 { await Task.yield() }
        await drive.finish(0)

        let flushed = await flush.value
        await save.value
        XCTAssertTrue(flushed)
        let writes = await drive.startedExposures
        XCTAssertEqual(writes, [1])
    }

    func testUndoBeforeAnyWriteStartsWritesNothing() async throws {
        let drive = FakeDrive(Self.value(0.2))
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        editor.undo()
        let flushed = await editor.flushPendingEdits()

        XCTAssertTrue(flushed)
        XCTAssertEqual(editor.saveState, .unchanged)
        let writes = await drive.startedExposures
        XCTAssertEqual(writes, [])
    }

    func testAWriteOfAnEarlierPhotoDoesNotChangeTheOpenOne() async throws {
        let drive = FakeDrive(.neutral, holding: [0])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        let save = Task { await editor.save() }
        try await waitForWrites(drive, 1)

        let next = PhotoAsset(
            id: PhotoID(), libraryID: LibraryID(), relativePath: "next.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "next"), status: .ready
        )
        editor.open(photo: next, sourceURL: URL(fileURLWithPath: "/next.ARW"),
                    adjustments: Self.value(1), isReadOnly: false)
        editor.setAdjustment(.exposure, to: 2)
        editor.undo()
        XCTAssertEqual(editor.saveState, .unchanged)
        await drive.finish(0)
        await save.value
        XCTAssertEqual(editor.saveState, .unchanged)
    }

    // MARK: - Snapshots

    func testASnapshotDuringTheWriteKeepsBothTheSnapshotAndTheUndo() async throws {
        let drive = FakeDrive(Self.value(0.2), holding: [0])
        let editor = await openEditor(on: drive)
        editor.setAdjustment(.exposure, to: 1)
        let save = Task { await editor.save() }
        try await waitForWrites(drive, 1)

        editor.createSnapshot(name: "Bright")
        editor.undo()
        let flush = Task { await editor.flushPendingEdits() }
        for _ in 0..<20 { await Task.yield() }
        await drive.finish(0)
        let flushed = await flush.value
        await save.value

        XCTAssertTrue(flushed)
        let reopened = await openEditor(on: drive)
        XCTAssertEqual(reopened.adjustments.exposure, 0.2)
        XCTAssertEqual(reopened.snapshots.map(\.adjustments.exposure), [1])
    }

    // MARK: - A value the slider has not committed

    func testAFlushWritesAValueTheSliderHasNotCommitted() async throws {
        let drive = FakeDrive(.neutral)
        let editor = await openEditor(on: drive)
        editor.beginAdjustmentGesture()
        editor.previewContinuousEdit { $0.exposure = 1 }

        XCTAssertTrue(editor.hasPendingWrites, "Quit and suspension skip the save without this")
        let flushed = await editor.flushPendingEdits()
        XCTAssertTrue(flushed)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 1)

        // The late end of the drag adds neither a step nor a write.
        editor.commitContinuousEdit()
        editor.endAdjustmentGesture()
        XCTAssertFalse(editor.hasPendingWrites)
        editor.undo()
        XCTAssertEqual(editor.adjustments.exposure, 0)
        XCTAssertFalse(editor.canUndo)
    }

    func testAFlushWritesADragThatContinuesDuringTheWrite() async throws {
        let drive = FakeDrive(.neutral, holding: [0])
        let editor = await openEditor(on: drive)
        editor.previewContinuousEdit { $0.exposure = 1 }
        let flush = Task { await editor.flushPendingEdits() }
        try await waitForWrites(drive, 1)
        editor.previewContinuousEdit { $0.exposure = 2 }
        await drive.finish(0)

        let flushed = await flush.value
        XCTAssertTrue(flushed)
        XCTAssertFalse(editor.hasPendingWrites)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 2)
    }

    /// The iPad saves snapshots after the adjustments.
    func testAFlushWritesADragThatContinuesDuringTheSnapshotWrite() async throws {
        let drive = FakeDrive(.neutral)
        await drive.holdSnapshots()
        let editor = await openEditor(on: drive, orderedSnapshots: true)
        editor.createSnapshot(name: "Before")
        let flush = Task { await editor.flushPendingEdits() }
        for _ in 0..<3_000 where await drive.startedSnapshots == 0 { try await Task.sleep(for: .milliseconds(1)) }
        try await Task.sleep(for: .milliseconds(20))
        editor.previewContinuousEdit { $0.exposure = 2 }
        await drive.finishSnapshots()

        let flushed = await flush.value
        XCTAssertTrue(flushed)
        XCTAssertFalse(editor.hasPendingWrites)
        let reopened = await reopenedExposure(drive)
        XCTAssertEqual(reopened, 2)
    }
}
