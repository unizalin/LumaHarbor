import Foundation
import XCTest
@testable import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore

@MainActor
final class SnapshotWorkflowTests: XCTestCase {
    private func makeOpenEditor() -> (EditorSession, PhotoAsset) {
        let editor = EditorSession()
        let photo = PhotoAsset(
            id: PhotoID(),
            libraryID: LibraryID(),
            relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"),
            status: .ready
        )
        editor.open(
            photo: photo,
            sourceURL: URL(fileURLWithPath: "/fixture.ARW"),
            adjustments: .neutral,
            isReadOnly: false
        )
        return (editor, photo)
    }

    func testCreateSnapshotCapturesCurrentAdjustments() {
        let (editor, _) = makeOpenEditor()
        editor.setAdjustment(.exposure, to: 1.5)
        editor.setAdjustment(.contrast, to: 20)

        editor.createSnapshot(name: "High Key")
        XCTAssertEqual(editor.snapshots.count, 1)
        let snapshot = editor.snapshots[0]
        XCTAssertEqual(snapshot.name, "High Key")
        XCTAssertEqual(snapshot.adjustments.exposure, 1.5)
        XCTAssertEqual(snapshot.adjustments.contrast, 20)
    }

    func testCreateSnapshotWithEmptyNameUsesDefault() {
        let (editor, _) = makeOpenEditor()
        editor.createSnapshot(name: "   ")
        XCTAssertEqual(editor.snapshots.count, 1)
        XCTAssertEqual(editor.snapshots[0].name, String(format: L10n.t("Snapshot %d"), 1))
    }

    func testRenameSnapshotUpdatesName() {
        let (editor, _) = makeOpenEditor()
        editor.createSnapshot(name: "Initial")
        let id = editor.snapshots[0].id

        editor.renameSnapshot(id: id, newName: "Renamed Snapshot")
        XCTAssertEqual(editor.snapshots[0].name, "Renamed Snapshot")
    }

    func testDuplicateSnapshotCreatesCopy() {
        let (editor, _) = makeOpenEditor()
        editor.setAdjustment(.exposure, to: 0.8)
        editor.createSnapshot(name: "Warm Look")
        let id = editor.snapshots[0].id

        editor.duplicateSnapshot(id: id)
        XCTAssertEqual(editor.snapshots.count, 2)
        XCTAssertEqual(editor.snapshots[1].name, "Warm Look \(L10n.t("Copy"))")
        XCTAssertEqual(editor.snapshots[1].adjustments.exposure, 0.8)
        XCTAssertNotEqual(editor.snapshots[0].id, editor.snapshots[1].id)
    }

    func testDeleteSnapshotRemovesIt() {
        let (editor, _) = makeOpenEditor()
        editor.createSnapshot(name: "To Delete")
        let id = editor.snapshots[0].id

        editor.deleteSnapshot(id: id)
        XCTAssertTrue(editor.snapshots.isEmpty)
    }

    func testRestoreSnapshotIsSingleCompoundUndo() {
        let (editor, _) = makeOpenEditor()

        // 1. Initial edit (State A)
        editor.setAdjustment(.exposure, to: 1.0)
        XCTAssertEqual(editor.adjustments.exposure, 1.0)

        // 2. Save snapshot of State A
        editor.createSnapshot(name: "State A")
        let snapshotAId = editor.snapshots[0].id

        // 3. Apply multiple edits to reach State B
        editor.setAdjustment(.exposure, to: -1.5)
        editor.setAdjustment(.contrast, to: 30)
        XCTAssertEqual(editor.adjustments.exposure, -1.5)
        XCTAssertEqual(editor.adjustments.contrast, 30)

        // 4. Restore snapshot State A
        editor.restoreSnapshot(id: snapshotAId)
        XCTAssertEqual(editor.adjustments.exposure, 1.0)
        XCTAssertEqual(editor.adjustments.contrast, 0.0)

        // 5. Single undo must revert the restoration entirely back to State B!
        XCTAssertTrue(editor.canUndo)
        editor.undo()

        // State B restored in ONE compound undo step!
        XCTAssertEqual(editor.adjustments.exposure, -1.5)
        XCTAssertEqual(editor.adjustments.contrast, 30)
    }

    func testSnapshotRestoreAndComparePreserveAdjustmentBrushes() throws {
        let (editor, _) = makeOpenEditor()
        let mask = BrushMask(
            name: "Subject",
            strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.2, y: 0.3)])],
            adjustments: BrushMaskPatch(exposure: 1)
        )
        editor.updateAdjustments { $0.brushMasks = [mask] }
        editor.createSnapshot(name: "Brush look")
        let snapshot = try XCTUnwrap(editor.snapshots.first)
        XCTAssertEqual(snapshot.adjustments.brushMasks, [mask])

        editor.updateAdjustments { $0.brushMasks = [] }
        editor.setComparisonSnapshot(snapshot)
        XCTAssertEqual(editor.displayedAdjustments.brushMasks, [mask])
        editor.setComparisonSnapshot(nil)
        editor.restoreSnapshot(id: snapshot.id)
        XCTAssertEqual(editor.adjustments.brushMasks, [mask])
    }

    func testABComparisonDoesNotMutateActiveAdjustmentsOrSidecar() {
        let (editor, _) = makeOpenEditor()
        editor.setAdjustment(.exposure, to: 2.0)

        let snapshotAdj = PhotoAdjustments.neutral
        let snapshot = EditSnapshot(name: "Before", adjustments: snapshotAdj)

        // Active adjustments are exposure: 2.0
        XCTAssertEqual(editor.adjustments.exposure, 2.0)
        XCTAssertEqual(editor.displayedAdjustments.exposure, 2.0)

        // Switch to A/B compare with snapshot
        editor.setComparisonSnapshot(snapshot)

        // displayedAdjustments reflects comparison snapshot
        XCTAssertEqual(editor.displayedAdjustments.exposure, 0.0)
        // But active adjustments remain untouched!
        XCTAssertEqual(editor.adjustments.exposure, 2.0)

        // Clear comparison
        editor.setComparisonSnapshot(nil)
        XCTAssertEqual(editor.displayedAdjustments.exposure, 2.0)
        XCTAssertEqual(editor.adjustments.exposure, 2.0)
    }

    func testProfessionalPreviewOptionsCanBeUpdated() {
        let (editor, _) = makeOpenEditor()
        XCTAssertFalse(editor.previewOptions.isActive)

        let newOptions = ProfessionalPreviewOptions(
            showHighlightClipping: true,
            showShadowClipping: true,
            softProofProfile: .sRGB
        )
        editor.setPreviewOptions(newOptions)
        XCTAssertTrue(editor.previewOptions.isActive)
        XCTAssertTrue(editor.previewOptions.showHighlightClipping)
        XCTAssertTrue(editor.previewOptions.showShadowClipping)
        XCTAssertEqual(editor.previewOptions.softProofProfile, .sRGB)
    }

    // MARK: - Failed writes without ordered snapshot saving (Mac)

    private func attachSnapshotStore(_ store: SnapshotStore, to editor: EditorSession) {
        let renderer = NoPreviewRenderer()
        editor.attach(dependencies: EditorDependencies(
            previewScheduler: PreviewScheduler(renderer: renderer),
            previewRenderer: renderer,
            loadAdjustments: { _ in .neutral },
            saveAdjustments: { _, _ in },
            saveSnapshots: { snapshots, _ in try await store.save(snapshots.map(\.name)) }
        ))
    }

    func testAFailedSnapshotWriteShowsTheSaveAlertAndALaterWriteRecovers() async {
        let (editor, _) = makeOpenEditor()
        let store = SnapshotStore(failing: [["First"]])
        attachSnapshotStore(store, to: editor)

        editor.createSnapshot(name: "First")
        let flushed = await editor.flushPendingEdits()

        XCTAssertTrue(flushed, "A failed snapshot must not start blocking a photo switch or quit")
        XCTAssertFalse(editor.hasPendingWrites)
        XCTAssertEqual(editor.alert?.title, L10n.t("Couldn't save your edits"))
        XCTAssertEqual(editor.snapshots.map(\.name), ["First"])

        editor.alert = nil
        editor.createSnapshot(name: "Second")
        _ = await editor.flushPendingEdits()

        XCTAssertNil(editor.alert)
        let saved = await store.saved
        XCTAssertEqual(saved, [["First", "Second"]])
    }

    func testAnOlderFailedSnapshotWriteStaysQuietOnceANewerOneIsSaved() async {
        let (editor, _) = makeOpenEditor()
        let store = SnapshotStore(failing: [["First"]], waitsForNextWrite: true)
        attachSnapshotStore(store, to: editor)

        editor.createSnapshot(name: "First")
        editor.createSnapshot(name: "Second")
        _ = await editor.flushPendingEdits()

        XCTAssertNil(editor.alert, "The newer write already contains the first snapshot")
        let saved = await store.saved
        XCTAssertEqual(saved, [["First", "Second"]])
    }
}

private struct NoPreviewRenderer: PreviewRendering {
    func render(_ request: PreviewRequest) async throws -> PreviewImage { throw CancellationError() }
}

private actor SnapshotStore {
    private(set) var saved: [[String]] = []
    private let failing: [[String]]
    private let waitsForNextWrite: Bool

    init(failing: [[String]], waitsForNextWrite: Bool = false) {
        self.failing = failing
        self.waitsForNextWrite = waitsForNextWrite
    }

    func save(_ names: [String]) async throws {
        guard failing.contains(names) else { saved.append(names); return }
        while waitsForNextWrite, saved.isEmpty { await Task.yield() }
        throw LibraryError.sidecar(.notWritable(path: "/Volumes/SSD"))
    }
}
