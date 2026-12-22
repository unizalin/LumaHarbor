import AppKit
import Foundation
import XCTest
@testable import EditorCore
@testable import LumaHarborApp
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Saved edits by photo name. A write lands when it finishes.
private actor EditStore {
    private var values: [String: PhotoAdjustments] = [:]
    private var loadGates: [String: AsyncGate] = [:]
    private var saveGates: [String: AsyncGate] = [:]
    private(set) var savedNames: [String] = []
    private(set) var loadedNames: [String] = []
    private var failingNames: Set<String> = []
    private var damagedNames: Set<String> = []

    func exposure(_ name: String) -> Double { (values[name] ?? .neutral).exposure }
    func loadCount(_ name: String) -> Int { loadedNames.filter { $0 == name }.count }

    func holdLoads(_ name: String) -> AsyncGate {
        let gate = AsyncGate()
        loadGates[name] = gate
        return gate
    }

    func holdSaves(_ name: String) -> AsyncGate {
        let gate = AsyncGate()
        saveGates[name] = gate
        return gate
    }

    func setFailing(_ names: Set<String>) { failingNames = names }

    func damage(_ name: String) { damagedNames.insert(name) }

    func load(_ photo: PhotoAsset) async throws -> PhotoAdjustments {
        let name = photo.relativePath
        loadedNames.append(name)
        // Read first: a slow read returns what was there when it started.
        let value = values[name] ?? .neutral
        await loadGates[name]?.enter()
        // A damaged file is moved away, so only the first read reports it.
        if damagedNames.remove(name) != nil {
            throw LibraryError.sidecar(.corruptSidecar(photoID: photo.id, quarantinedAt: nil, reason: "test"))
        }
        return value
    }

    func save(_ adjustments: PhotoAdjustments, _ photo: PhotoAsset) async throws {
        let name = photo.relativePath
        savedNames.append(name)
        await saveGates[name]?.enter()
        if failingNames.contains(name) {
            throw LibraryError.sidecar(.notWritable(path: "/Volumes/SSD"))
        }
        values[name] = adjustments
    }
}

/// Edits made around a photo switch, checked by opening the photo again.
@MainActor
final class PhotoSwitchSaveConsistencyTests: AppViewModelTestCase {
    private let names = ["A.ARW", "B.ARW", "C.ARW"]

    private func makeModel(_ store: EditStore) async throws -> (LibraryViewModel, [PhotoAsset]) {
        try seedPhotos(names)
        let services = try makeServices(
            loadAdjustments: { try await store.load($0) },
            saveAdjustments: { try await store.save($0, $1) }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        XCTAssertEqual(model.photos.map(\.relativePath), names)
        return (model, model.photos)
    }

    private func open(_ photo: PhotoAsset, in model: LibraryViewModel) async {
        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("\(photo.relativePath) to open") {
            await MainActor.run {
                model.selectedPhotoID == photo.id && model.editor.photo?.id == photo.id
            }
        }
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

    // MARK: - Undo while a write runs

    func testUndoDuringAWriteSurvivesAPhotoSwitch() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        let gate = await store.holdSaves("A.ARW")
        model.editor.setAdjustment(.exposure, to: 1)
        await waitUntilAppCondition("autosave to start") { await gate.enteredCount == 1 }
        model.editor.undo()

        model.requestSelectPhoto(photos[1].id)
        await settle()
        await gate.open()
        await open(photos[1], in: model)
        await open(photos[0], in: model)

        XCTAssertEqual(model.editor.adjustments.exposure, 0)
    }

    func testUndoDuringAWriteSurvivesQuitting() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        let gate = await store.holdSaves("A.ARW")
        model.editor.setAdjustment(.exposure, to: 1)
        await waitUntilAppCondition("autosave to start") { await gate.enteredCount == 1 }
        model.editor.undo()

        let delegate = LumaHarborAppDelegate()
        delegate.model = model
        delegate.confirmQuitWithUnsavedEdits = { _ in XCTFail("Nothing failed"); return false }
        let replied = expectation(description: "quit reply")
        delegate.replyToTermination = { XCTAssertTrue($0); replied.fulfill() }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateLater)
        if model.editor.hasPendingWrites == false { replied.fulfill() }
        await gate.open()
        await fulfillment(of: [replied], timeout: 5)

        let saved = await store.exposure("A.ARW")
        XCTAssertEqual(saved, 0)
    }

    // MARK: - Edits while the next photo loads

    func testAnEditMadeWhileTheNextPhotoLoadsIsSaved() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        let gate = await store.holdLoads("B.ARW")
        model.requestSelectPhoto(photos[1].id)
        await waitUntilAppCondition("B to start loading") { await gate.enteredCount == 1 }

        XCTAssertEqual(model.editor.photo?.id, photos[0].id)
        model.editor.setAdjustment(.exposure, to: 1)
        await gate.open()
        await open(photos[1], in: model)
        XCTAssertEqual(model.editor.adjustments.exposure, 0)

        await open(photos[0], in: model)
        XCTAssertEqual(model.editor.adjustments.exposure, 1)
        let writes = await store.savedNames
        XCTAssertEqual(writes, ["A.ARW"])
    }

    func testASwitchWithoutAnEditLoadsOnceAndWritesNothing() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        await open(photos[1], in: model)

        let loads = await store.loadedNames
        XCTAssertEqual(loads, ["A.ARW", "B.ARW"])
        let writes = await store.savedNames
        XCTAssertEqual(writes, [])
    }

    /// Same result as a failed save before the switch: the photo with the
    /// unsaved edit stays open and selected.
    func testAFailedSaveWhileTheNextPhotoLoadsReturnsToTheEditedPhoto() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        let gate = await store.holdLoads("B.ARW")
        model.requestSelectPhoto(photos[1].id)
        await waitUntilAppCondition("B to start loading") { await gate.enteredCount == 1 }
        await store.setFailing(["A.ARW"])
        model.editor.setAdjustment(.exposure, to: 1)
        await gate.open()

        await waitUntilAppCondition("the selection to return to A") {
            await MainActor.run { model.selectedPhotoID == photos[0].id }
        }
        XCTAssertEqual(model.selectedPhotoIDs, [photos[0].id])
        XCTAssertEqual(model.editor.photo?.id, photos[0].id)
        XCTAssertEqual(model.editor.adjustments.exposure, 1)
        XCTAssertTrue(model.editor.canUndo)
        XCTAssertTrue(model.editor.saveState.isDirty)
        XCTAssertNotNil(model.editor.alert?.nextStep)

        await store.setFailing([])
        await open(photos[1], in: model)
        await open(photos[0], in: model)
        XCTAssertEqual(model.editor.adjustments.exposure, 1)
    }

    /// The edit makes the app read B twice. The damage must still be reported.
    func testADamagedNextPhotoIsStillReportedAfterAnEditDuringItsLoad() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        await store.damage("B.ARW")
        let gate = await store.holdLoads("B.ARW")
        model.requestSelectPhoto(photos[1].id)
        await waitUntilAppCondition("B to start loading") { await gate.enteredCount == 1 }
        model.editor.setAdjustment(.exposure, to: 1)
        await gate.open()
        await open(photos[1], in: model)

        XCTAssertNotNil(model.alert)
        let loads = await store.loadCount("B.ARW")
        XCTAssertEqual(loads, 2)
        let saved = await store.exposure("A.ARW")
        XCTAssertEqual(saved, 1)
    }

    func testFastSwitchesSaveTheEditAndOpenOnlyTheLastPhoto() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        let gate = await store.holdLoads("B.ARW")
        model.requestSelectPhoto(photos[1].id)
        await waitUntilAppCondition("B to start loading") { await gate.enteredCount == 1 }
        model.editor.setAdjustment(.exposure, to: 1)
        await open(photos[2], in: model)

        await gate.open()
        await settle()
        XCTAssertEqual(model.editor.photo?.id, photos[2].id)
        await open(photos[0], in: model)
        XCTAssertEqual(model.editor.adjustments.exposure, 1)
    }

    /// The save for the edit still runs when another photo is chosen.
    func testALaterSelectionDuringTheSecondSaveWins() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        let loadGate = await store.holdLoads("B.ARW")
        let saveGate = await store.holdSaves("A.ARW")
        model.requestSelectPhoto(photos[1].id)
        await waitUntilAppCondition("B to start loading") { await loadGate.enteredCount == 1 }
        model.editor.setAdjustment(.exposure, to: 1)
        await loadGate.open()
        await waitUntilAppCondition("A to start saving") { await saveGate.enteredCount == 1 }
        model.requestSelectPhoto(photos[2].id)
        await settle()
        await saveGate.open()

        await waitUntilAppCondition("C to open") {
            await MainActor.run { model.editor.photo?.id == photos[2].id }
        }
        await settle()
        XCTAssertEqual(model.selectedPhotoID, photos[2].id)
        XCTAssertEqual(model.editor.photo?.id, photos[2].id)
        let saved = await store.exposure("A.ARW")
        XCTAssertEqual(saved, 1)
    }

    /// Going back to the photo the editor still shows reads its file again.
    /// An edit made during that read must not be replaced by the older read.
    func testGoingBackWhileEditingShowsTheEditNotTheOlderFile() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        let gateB = await store.holdLoads("B.ARW")
        model.requestSelectPhoto(photos[1].id)
        await waitUntilAppCondition("B to start loading") { await gateB.enteredCount == 1 }
        let gateA = await store.holdLoads("A.ARW")
        model.requestSelectPhoto(photos[0].id)
        await waitUntilAppCondition("A to start loading") { await gateA.enteredCount == 1 }
        model.editor.setAdjustment(.exposure, to: 1)
        // Autosave finishes before the read does, so nothing is pending then.
        await waitUntilAppCondition("autosave to finish") { await store.exposure("A.ARW") == 1 }
        await settle()
        await gateA.open()
        await gateB.open()
        await settle()

        XCTAssertEqual(model.selectedPhotoID, photos[0].id)
        XCTAssertEqual(model.editor.photo?.id, photos[0].id)
        XCTAssertEqual(model.editor.adjustments.exposure, 1)
        let saved = await store.exposure("A.ARW")
        XCTAssertEqual(saved, 1)
    }

    /// The next photo is also a batch target, so it waits for the sync and for
    /// a second sync that started while it loaded.
    func testAnEditDuringABatchSyncReachesTheSourceAndTheNextPhoto() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        model.toggleMultiSelect(photos[1].id)
        let gate = await store.holdSaves("B.ARW")
        model.editor.updateAdjustmentsWithAutoSync { $0.exposure = 1 }
        await waitUntilAppCondition("the sync to start") { await gate.enteredCount == 1 }
        model.requestSelectPhoto(photos[1].id)
        await waitUntilAppCondition("B to be selected") {
            await MainActor.run { model.selectedPhotoID == photos[1].id }
        }
        XCTAssertEqual(model.editor.photo?.id, photos[0].id)
        model.editor.updateAdjustmentsWithAutoSync { $0.exposure = 2 }
        await gate.open()

        await open(photos[1], in: model)
        XCTAssertEqual(model.editor.adjustments.exposure, 2)
        await open(photos[0], in: model)
        XCTAssertEqual(model.editor.adjustments.exposure, 2)
    }

    // MARK: - A value the slider has not committed

    func testAPhotoSwitchKeepsAValueTheSliderHasNotCommitted() async throws {
        let store = EditStore()
        let (model, photos) = try await makeModel(store)
        await open(photos[0], in: model)
        model.editor.beginAdjustmentGesture()
        model.editor.previewContinuousEdit { $0.exposure = 1 }

        await open(photos[1], in: model)
        await open(photos[0], in: model)
        XCTAssertEqual(model.editor.adjustments.exposure, 1)
    }
}
