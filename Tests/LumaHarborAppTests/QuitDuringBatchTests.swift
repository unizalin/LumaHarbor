import AdjustmentUI
import AppKit
import XCTest
@testable import EditorCore
@testable import LumaHarborApp
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Quitting right after a batch step must not leave some photos without it.
@MainActor
final class QuitDuringBatchTests: AppViewModelTestCase {
    private enum Step: CaseIterable { case releasedDrag, heldDrag, sync, undoCommand, editorUndo }

    private actor Store {
        private var values: [PhotoID: PhotoAdjustments] = [:]
        private var delay: Duration = .zero
        func slowDown() { delay = .milliseconds(60) }
        func get(_ id: PhotoID) -> PhotoAdjustments { values[id] ?? .neutral }
        func save(_ adjustments: PhotoAdjustments, _ id: PhotoID) async throws {
            try await Task.sleep(for: delay)
            values[id] = adjustments
        }
    }

    func testQuitWaitsForEveryPhotoOfABatchStep() async throws {
        try seedPhotos((1...5).map { "\($0).ARW" })
        let store = Store()
        let services = try makeServices(
            loadAdjustments: { await store.get($0.id) },
            saveAdjustments: { try await store.save($0, $1.id) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        for step in Step.allCases {
            let model = await makeModel(services: services, libraryID: library.id)
            let photos = model.photos
            for photo in photos { try await store.save(.neutral, photo.id) }
            model.requestSelectPhoto(photos[0].id)
            await waitUntilAppCondition("the photo to open") {
                await MainActor.run { model.editor.photo?.id == photos[0].id }
            }
            for photo in photos.dropFirst() { model.toggleMultiSelect(photo.id) }
            let delegate = LumaHarborAppDelegate()
            delegate.model = model
            delegate.confirmQuitWithUnsavedEdits = { _ in XCTFail("nothing failed"); return false }
            func drag(releases: Bool = true) {
                model.editor.beginAdjustmentGesture()
                model.editor.setAdjustment(.exposure, to: 1.5)
                if releases { model.editor.endAdjustmentGesture() }
            }

            var expected = 1.5
            switch step {
            case .releasedDrag:
                await store.slowDown()
                drag()
            case .heldDrag:
                drag(releases: false)
            case .sync:
                drag()
                await model.finishBatchWork()
                model.editor.setAdjustment(.exposure, to: 2)
                expected = 2
                Task {
                    await model.syncSettings(
                        groups: AdjustmentSyncGroup.all, sourceID: photos[0].id, targetIDs: Set(photos.map(\.id))
                    )
                }
                await waitUntilAppCondition("the sync to start") { await MainActor.run { model.isSyncingSettings } }
            case .undoCommand, .editorUndo:
                drag()
                await model.finishBatchWork()
                expected = 0
                if step == .editorUndo {
                    model.editor.undo()
                } else {
                    Task { await model.undoLastBatchTransaction() }
                    await waitUntilAppCondition("the undo to start") { await MainActor.run { model.hasBatchWork } }
                }
            }

            let replied = expectation(description: "\(step)")
            delegate.replyToTermination = { shouldQuit in
                XCTAssertTrue(shouldQuit)
                replied.fulfill()
            }
            XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateLater, "\(step)")
            await fulfillment(of: [replied], timeout: 10)
            for photo in photos {
                let saved = await store.get(photo.id).exposure
                XCTAssertEqual(saved, expected, "\(step) \(photo.relativePath)")
            }
            XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow, "\(step)")
        }
    }
}
