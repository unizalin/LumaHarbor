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
    private enum Step: CaseIterable { case releasedDrag, heldDrag, dragWhileWaiting, dragWhileSaving, sync, undoCommand, editorUndo }

    private actor Store {
        private var values: [PhotoID: PhotoAdjustments] = [:]
        private var delay: Duration = .zero
        private var failing: PhotoID?
        func fail(_ id: PhotoID?) { failing = id }
        func slowDown() { delay = .milliseconds(60) }
        func get(_ id: PhotoID) -> PhotoAdjustments { values[id] ?? .neutral }
        func save(_ adjustments: PhotoAdjustments, _ id: PhotoID) async throws {
            try await Task.sleep(for: delay)
            guard id != failing else { throw LibraryError.sidecar(.notWritable(path: "/fixture")) }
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
            func drag(to value: Double = 1.5, releases: Bool = true) {
                model.editor.beginAdjustmentGesture()
                model.editor.previewContinuousEdit { $0.exposure = value }
                if releases { model.editor.commitContinuousEdit() }
                if releases { model.editor.endAdjustmentGesture() }
            }

            var expected = 1.5
            switch step {
            case .dragWhileSaving:
                await store.slowDown()
                model.editor.setAdjustment(.exposure, to: 1)
            case .releasedDrag, .dragWhileWaiting:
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
            if step == .dragWhileWaiting {
                // Any of them: the order of a batch step is not fixed.
                await waitUntilAppCondition("one photo to be saved") {
                    for photo in photos.dropFirst() where await store.get(photo.id).exposure == 1.5 { return true }
                    return false
                }
                XCTAssertTrue(model.hasBatchWork)
                drag(to: 2.5, releases: false)
                expected = 2.5
            }
            if step == .dragWhileSaving {
                await waitUntilAppCondition("the save to start") {
                    await MainActor.run { model.editor.saveState == .saving }
                }
                drag(to: 2.5, releases: false)
                expected = 2.5
            }
            await fulfillment(of: [replied], timeout: 10)
            for photo in photos {
                let saved = await store.get(photo.id).exposure
                XCTAssertEqual(saved, expected, "\(step) \(photo.relativePath)")
            }
            XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow, "\(step)")
        }
    }

    func testAFailedSaveAsksAndTheBatchStepStillFinishes() async throws {
        try seedPhotos((1...4).map { "\($0).ARW" })
        let store = Store()
        let services = try makeServices(
            loadAdjustments: { await store.get($0.id) },
            saveAdjustments: { try await store.save($0, $1.id) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photos = model.photos
        model.requestSelectPhoto(photos[0].id)
        await waitUntilAppCondition("the photo to open") {
            await MainActor.run { model.editor.photo?.id == photos[0].id }
        }
        for photo in photos.dropFirst() { model.toggleMultiSelect(photo.id) }
        await store.slowDown()
        await store.fail(photos[0].id)
        let delegate = LumaHarborAppDelegate()
        delegate.model = model

        for (quitsAnyway, value) in [(false, 1.0), (true, 2.0)] {
            var questions = 0
            delegate.confirmQuitWithUnsavedEdits = { _ in questions += 1; return quitsAnyway }
            model.editor.beginAdjustmentGesture()
            model.editor.previewContinuousEdit { $0.exposure = value }
            let replied = expectation(description: "reply")
            delegate.replyToTermination = { XCTAssertEqual($0, quitsAnyway); replied.fulfill() }
            XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateLater)
            XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateLater)
            await fulfillment(of: [replied], timeout: 10)
            XCTAssertEqual(questions, 1)
            XCTAssertEqual(model.editor.adjustments.exposure, value)
            if !quitsAnyway { await model.finishBatchWork() }
            for photo in photos.dropFirst() {
                let saved = await store.get(photo.id).exposure
                XCTAssertEqual(saved, value, photo.relativePath)
            }
        }
    }
}
