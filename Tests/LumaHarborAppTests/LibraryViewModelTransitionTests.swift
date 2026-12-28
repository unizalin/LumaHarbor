import AdjustmentUI
import Combine
import CoreGraphics
import EditorCore
import Foundation
import Localization
import os
import XCTest
@testable import LumaHarborApp
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Addendum §3.1 and §4.1, plus the two Codex review findings about leaving a
/// photo while work is still in flight.
@MainActor
final class LibraryViewModelTransitionTests: AppViewModelTestCase {

    // MARK: - Snapshot persistence

    func testSnapshotPersistsAndReloadsWhenPhotoReopens() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("photo to open") {
            await MainActor.run { model.editor.photo?.id == photo.id }
        }

        model.editor.createSnapshot(name: "Persistent Snapshot")
        await waitUntilAppCondition("snapshot sidecar write") {
            (try? await services.libraryService.snapshots(for: photo))?.count == 1
        }

        model.requestSelectPhoto(nil)
        await waitUntilAppCondition("editor to close") {
            await MainActor.run {
                model.selectedPhotoID == nil && model.editor.photo == nil
            }
        }

        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("snapshot to reload") {
            await MainActor.run {
                model.editor.photo?.id == photo.id
                    && model.editor.snapshots.map(\.name) == ["Persistent Snapshot"]
            }
        }

        XCTAssertEqual(model.editor.snapshots.map(\.name), ["Persistent Snapshot"])
    }

    // MARK: - Removing a library with unsaved edits

    func testRemovingSelectedLibraryWithAFailingSaveDoesNotRemoveIt() async throws {
        try seedPhotos(["DSC0001.ARW"])

        let log = ServiceCallLog()
        let services = try makeServices(
            saveAdjustments: { adjustments, photo in
                await log.recordSave(photo.id, adjustments)
                throw LibraryError.sidecar(.notWritable(path: "/Volumes/SSD"))
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        // Writable as far as the editor knows, so the flush really is attempted
        // and really fails — the state a user is in when the drive drops out
        // just as they hit "remove".
        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        model.editor.setAdjustment(.exposure, to: 1.5)
        XCTAssertTrue(model.editor.saveState.isDirty)

        await model.removeLibrary(library.id)

        // The write was genuinely attempted before the removal was abandoned.
        let attempts = await log.saveCount
        XCTAssertGreaterThan(attempts, 0, "removeLibrary skipped the flush entirely")

        // The folder must still be there: losing an unsaved edit is worse than
        // leaving a row in the sidebar.
        let remaining = await services.libraryService.knownLibraries()
        XCTAssertTrue(
            remaining.contains { $0.id == library.id },
            "A library with unsaved edits was removed anyway"
        )

        // And nothing about the editing session moved.
        XCTAssertEqual(model.selectedLibraryID, library.id)
        XCTAssertEqual(model.editor.photo?.id, photo.id)
        XCTAssertEqual(model.editor.adjustments.exposure, 1.5)
        XCTAssertTrue(model.editor.saveState.isDirty)
        XCTAssertNotNil(model.editor.alert?.nextStep, "The failure had no next step")
    }

    func testRemovingSelectedLibraryFlushesFirstWhenTheSaveSucceeds() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        model.editor.setAdjustment(.contrast, to: 25)

        // The sidecar has to be written before the folder goes away, because
        // afterwards there is nowhere left to write it.
        let repository = FileSidecarRepository(libraryRootURL: libraryRoot)
        await model.removeLibrary(library.id)

        let sidecar = try repository.loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.adjustments.contrast, 25, "The edit was lost with the library")

        let remaining = await services.libraryService.knownLibraries()
        XCTAssertFalse(remaining.contains { $0.id == library.id })
    }

    func testRemovingANonSelectedLibraryDoesNotFlushTheOpenEditor() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let log = ServiceCallLog()
        let services = try makeServices(
            saveAdjustments: { adjustments, photo in
                await log.recordSave(photo.id, adjustments)
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        // Leave a dirty editor open, then point the selection somewhere else.
        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )
        model.editor.setAdjustment(.exposure, to: 1.0)
        await model.selectForTesting(libraryID: nil)

        await model.removeLibrary(library.id)

        // Removing a folder the user isn't in must not drag their open edit
        // through a write it never asked for.
        let attempts = await log.saveCount
        XCTAssertEqual(attempts, 0, "A non-selected removal flushed the open editor")

        let remaining = await services.libraryService.knownLibraries()
        XCTAssertFalse(remaining.contains { $0.id == library.id })
        XCTAssertTrue(model.editor.saveState.isDirty, "The open edit was disturbed")
    }

    // MARK: - Stale sidecar reads

    func testALateAdjustmentsLoadDoesNotOpenThePhotoTheUserLeft() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])

        let firstGate = AsyncGate()
        let services = try makeServices(
            loadAdjustments: { photo in
                // Only the first photo stalls; the second answers immediately.
                if photo.relativePath.hasSuffix("DSC0001.ARW") {
                    await firstGate.enter()
                }
                return .neutral
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        XCTAssertEqual(model.photos.count, 2)
        let first = try XCTUnwrap(model.photos.first)
        let second = try XCTUnwrap(model.photos.last)

        // A → B in quick succession, with A's sidecar read still parked.
        model.requestSelectPhoto(first.id)
        await waitUntilAppCondition("A's sidecar read to start") {
            await firstGate.enteredCount > 0
        }
        model.requestSelectPhoto(second.id)
        await waitUntilAppCondition("B to be selected and open") {
            await MainActor.run { model.selectedPhotoID == second.id
                && model.editor.photo?.id == second.id }
        }

        // Now let A come back. It must not take the editor over.
        await firstGate.open()
        try? await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(model.selectedPhotoID, second.id)
        XCTAssertEqual(
            model.editor.photo?.id, second.id,
            "A late sidecar read reopened the photo the user had already left"
        )
    }

    func testALateAdjustmentsFailureDoesNotAlertOverTheCurrentPhoto() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])

        let firstGate = AsyncGate()
        let services = try makeServices(
            loadAdjustments: { photo in
                if photo.relativePath.hasSuffix("DSC0001.ARW") {
                    await firstGate.enter()
                    throw LibraryError.sidecar(
                        .corruptSidecar(photoID: photo.id, quarantinedAt: nil, reason: "test")
                    )
                }
                return .neutral
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let first = try XCTUnwrap(model.photos.first)
        let second = try XCTUnwrap(model.photos.last)

        model.requestSelectPhoto(first.id)
        await waitUntilAppCondition("A's read to start") { await firstGate.enteredCount > 0 }
        model.requestSelectPhoto(second.id)
        await waitUntilAppCondition("B to open") {
            await MainActor.run { model.editor.photo?.id == second.id }
        }

        await firstGate.open()
        try? await Task.sleep(for: .milliseconds(200))

        XCTAssertNil(
            model.alert,
            "A photo the user left put its error on screen over the one they're on"
        )
        XCTAssertEqual(model.editor.photo?.id, second.id)
    }

    /// Two photos. The first one has edits and four stars, and its edit file
    /// is damaged.
    private func makeDamagedLibrary(
        decoder: (any RawDecoding)? = nil,
        didLoadAdjustments: @escaping @Sendable (PhotoAsset) async -> Void = { _ in }
    ) async throws -> (model: LibraryViewModel, first: PhotoAsset, second: PhotoAsset, repository: FileSidecarRepository) {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let services = try makeServices(didLoadAdjustments: didLoadAdjustments, decoder: decoder)
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let first = try XCTUnwrap(model.photos.first)
        try await services.libraryService.saveAdjustments(PhotoAdjustments(exposure: 1), for: first)
        try await services.libraryService.setRating(4, for: first)
        let repository = FileSidecarRepository(libraryRootURL: libraryRoot)
        try Self.damaged.write(to: repository.sidecarURL(for: first.id))
        return (model, first, try XCTUnwrap(model.photos.last), repository)
    }

    private static let damaged = Data("{ damaged".utf8)

    /// The opening tells about the damaged file once, sets it aside, and the
    /// photo can be edited again.
    private func assertOpeningTells(
        _ model: LibraryViewModel, _ photo: PhotoAsset, _ repository: FileSidecarRepository
    ) async throws {
        XCTAssertNil(model.alert)
        let file = repository.sidecarURL(for: photo.id)
        XCTAssertEqual(try? Data(contentsOf: file), Self.damaged)
        // A save right after the opening must not meet the damaged file.
        var wasInPlaceAtOpening: Bool?
        let opening = model.editor.$photo.filter { $0?.id == photo.id }.first().sink { _ in
            wasInPlaceAtOpening = FileManager.default.fileExists(atPath: file.path)
        }
        defer { opening.cancel() }
        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("the damaged photo to open") {
            await MainActor.run { model.editor.photo?.id == photo.id }
        }
        XCTAssertEqual(wasInPlaceAtOpening, false)
        XCTAssertEqual(model.alert?.title, L10n.t("Couldn't read saved edits"))
        let kept = try FileManager.default.contentsOfDirectory(
            at: repository.quarantineDirectoryURL, includingPropertiesForKeys: nil
        )
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [Self.damaged])
        XCTAssertTrue(model.editor.adjustments.isNeutral)
        model.editor.setAdjustment(.exposure, to: 2)
        let saved = await model.editor.flushPendingEdits()
        XCTAssertTrue(saved)
        XCTAssertNil(model.editor.alert)
        let sidecar = try repository.loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.adjustments.exposure, 2)
        XCTAssertEqual(sidecar?.curation.rating, 4)
    }

    func testOpeningADamagedPhotoTellsAndSetsTheFileAside() async throws {
        let (model, first, _, repository) = try await makeDamagedLibrary()
        try await assertOpeningTells(model, first, repository)
    }

    /// Nobody sees the message of a photo that was left, so the file has to
    /// wait for the next opening.
    func testLeavingBeforeADamagedPhotoOpensKeepsTheMessageForLater() async throws {
        let gate = AsyncGate()
        let (model, first, second, repository) = try await makeDamagedLibrary { photo in
            if photo.relativePath == "DSC0001.ARW" { await gate.enter() }
        }
        model.requestSelectPhoto(first.id)
        await waitUntilAppCondition("the damaged edits to be read") { await gate.enteredCount > 0 }
        model.requestSelectPhoto(second.id)
        await waitUntilAppCondition("the other photo to open") {
            await MainActor.run { model.editor.photo?.id == second.id }
        }
        await gate.open()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.editor.photo?.id, second.id)
        try await assertOpeningTells(model, first, repository)
    }

    /// The RAW is read again before the file is set aside. That read stops when
    /// the user moves on, and the file stays.
    func testLeavingWhileADamagedFileIsSetAsideKeepsTheMessageForLater() async throws {
        let raw = libraryRoot.appendingPathComponent("DSC0001.ARW")
        let kept = temporaryDirectory.appendingPathComponent("kept.ARW")
        let isFirstRead = OSAllocatedUnfairLock(initialState: true)
        let (model, first, second, repository) = try await makeDamagedLibrary { photo in
            guard photo.relativePath == "DSC0001.ARW",
                  isFirstRead.withLock({ isFirst in defer { isFirst = false }; return isFirst }) else { return }
            // A pipe in place of the RAW holds the next read until the test writes.
            try? FileManager.default.moveItem(at: raw, to: kept)
            mkfifo(raw.path, 0o644)
        }
        model.requestSelectPhoto(first.id)
        let pipe = OSAllocatedUnfairLock<Int32>(initialState: -1)
        await waitUntilAppCondition("the RAW to be read again") {
            guard FileManager.default.fileExists(atPath: kept.path) else { return false }
            return pipe.withLock { $0 = open(raw.path, O_WRONLY | O_NONBLOCK); return $0 >= 0 }
        }
        model.requestSelectPhoto(second.id)
        await waitUntilAppCondition("the user to move on") { await model.selectedPhotoID == second.id }
        let descriptor = pipe.withLock { $0 }
        XCTAssertEqual(write(descriptor, "x", 1), 1)
        close(descriptor)
        await waitUntilAppCondition("the other photo to open") {
            await MainActor.run { model.editor.photo?.id == second.id }
        }
        XCTAssertNil(model.alert)
        try FileManager.default.removeItem(at: raw)
        try FileManager.default.moveItem(at: kept, to: raw)
        try await assertOpeningTells(model, first, repository)
    }

    func testABatchEditLeavesDamagedEditsForTheOpening() async throws {
        let (model, first, second, repository) = try await makeDamagedLibrary()
        model.requestSelectPhoto(second.id)
        await waitUntilAppCondition("the other photo to open") {
            await MainActor.run { model.editor.photo?.id == second.id }
        }
        model.editor.setAdjustment(.contrast, to: 20)
        for round in 1...2 {
            let transaction = await model.syncSettings(
                groups: Set(AdjustmentSyncGroup.allCases), sourceID: second.id, targetIDs: [first.id]
            )
            guard case .failure? = transaction?.results[first.id] else {
                return XCTFail("round \(round): \(String(describing: transaction?.results[first.id]))")
            }
        }
        model.alert = nil
        try await assertOpeningTells(model, first, repository)
    }

    /// An edit to the photo that is still on the screen is saved first. If that
    /// fails, the damaged photo does not open, so its file has to stay.
    func testAnEditWhileADamagedPhotoLoadsIsSavedBeforeTheFileIsSetAside() async throws {
        let gate = AsyncGate()
        let reads = OSAllocatedUnfairLock<[Bool]>(initialState: [])
        let folder = libraryRoot!
        let (model, first, second, repository) = try await makeDamagedLibrary { photo in
            guard photo.relativePath == "DSC0001.ARW" else { return }
            let file = FileSidecarRepository(libraryRootURL: folder).sidecarURL(for: photo.id)
            reads.withLock { $0.append(FileManager.default.fileExists(atPath: file.path)) }
            await gate.enter()
        }
        model.requestSelectPhoto(second.id)
        await waitUntilAppCondition("the other photo to open") {
            await MainActor.run { model.editor.photo?.id == second.id }
        }
        model.requestSelectPhoto(first.id)
        await waitUntilAppCondition("the damaged edits to be read") { await gate.enteredCount > 0 }
        XCTAssertEqual(model.editor.photo?.id, second.id)
        model.editor.setAdjustment(.exposure, to: 2)
        await gate.open()
        await waitUntilAppCondition("the damaged photo to open") {
            await MainActor.run { model.editor.photo?.id == first.id }
        }
        XCTAssertEqual(reads.withLock { $0 }, [true, true])
        XCTAssertEqual(try repository.loadSidecar(for: second.id)?.adjustments.exposure, 2)
        XCTAssertEqual(model.alert?.title, L10n.t("Couldn't read saved edits"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.sidecarURL(for: first.id).path))
    }

    /// The second export must not go out without the edits.
    func testABatchExportLeavesDamagedEditsForTheOpening() async throws {
        let (model, first, second, repository) = try await makeDamagedLibrary(decoder: SucceedingRawDecoder())
        model.toggleMultiSelect(first.id)
        model.toggleMultiSelect(second.id)
        for round in 1...2 {
            let directory = temporaryDirectory.appendingPathComponent("Export-\(round)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            model.startBatchExport(to: directory, options: .default)
            await waitUntilAppCondition("the batch export to finish") { await !model.isBatchExporting }
            let failed = model.batchExportItems.filter { if case .failed = $0.status { true } else { false } }
            XCTAssertEqual(failed.map(\.request.baseFilename), ["DSC0001"], "round \(round)")
            let exported = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            XCTAssertEqual(exported.map { $0.deletingPathExtension().lastPathComponent }, ["DSC0002"], "round \(round)")
        }
        try await assertOpeningTells(model, first, repository)
    }

    /// The text says whether the file was moved, so it has to match the disk.
    func testTheMessageOfADamagedLibraryFileSaysThatItWasSetAside() async throws {
        let (model, _, second, repository) = try await makeDamagedLibrary()
        let manifest = libraryRoot.appendingPathComponent(".lumaharbor/library.json")
        try? FileManager.default.removeItem(at: repository.sidecarURL(for: second.id))
        try Self.damaged.write(to: manifest)
        model.requestSelectPhoto(second.id)
        await waitUntilAppCondition("the photo to open") {
            await MainActor.run { model.editor.photo?.id == second.id }
        }
        let expected = SidecarError.corruptManifest(quarantinedAt: "moved", reason: "")
        XCTAssertEqual(model.alert?.message, expected.errorDescription)
        XCTAssertEqual(model.alert?.nextStep, expected.recoverySuggestion)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifest.path))
    }

    func testSelectingNothingCancelsAPendingOpen() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let gate = AsyncGate()
        let services = try makeServices(
            loadAdjustments: { _ in
                await gate.enter()
                return .neutral
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)

        model.requestSelectPhoto(photo.id)
        await waitUntilAppCondition("the read to start") { await gate.enteredCount > 0 }
        model.requestSelectPhoto(nil)
        await waitUntilAppCondition("selection to clear") {
            await MainActor.run { model.selectedPhotoID == nil }
        }

        await gate.open()
        try? await Task.sleep(for: .milliseconds(200))

        XCTAssertNil(model.editor.photo, "A cancelled open still put a photo in the editor")
    }


    // MARK: - B1 brush callbacks during selection

    func testBrushRacePhotoSwitchKeepsSelectedDocumentAndSidecars() async throws {
        let log = ServiceCallLog()
        let (model, first, second) = try await makeBrushRaceLibrary(log: log)
        let repository = FileSidecarRepository(libraryRootURL: libraryRoot)
        let aURL = repository.sidecarURL(for: first.id)
        let bURL = repository.sidecarURL(for: second.id)
        let aBefore = try Data(contentsOf: aURL)
        let bBefore = try Data(contentsOf: bURL)

        for mode in [BrushMaskStrokeMode.paint, .erase] {
            model.requestSelectPhoto(first.id)
            await waitUntilAppCondition("brush photo A open") { await model.editor.photo?.id == first.id }
            let old = try startBrushRaceStroke(in: model.editor, mode: mode)

            model.requestSelectPhoto(second.id)
            await waitUntilAppCondition("brush photo B open") { await model.editor.photo?.id == second.id }
            let bMask = try XCTUnwrap(model.editor.adjustments.brushMasks.first?.id)
            model.editor.setToolMode(.brushMask)
            model.editor.selectBrushMask(id: bMask)
            model.editor.setBrushMaskPreviewVisible(true)
            let currentPreview = try XCTUnwrap(model.editor.makeBrushMaskPreviewRequest(frameSize: CGSize(width: 100, height: 100)))
            let currentImage = try brushRaceImage(width: 2)
            XCTAssertTrue(model.editor.setBrushMaskPreviewImage(currentImage, for: currentPreview))

            XCTAssertFalse(model.editor.appendBrushMaskPoint(at: CGPoint(x: 35, y: 35), context: old.gesture))
            XCTAssertFalse(model.editor.endBrushMaskGesture(at: CGPoint(x: 35, y: 35), context: old.gesture))
            XCTAssertFalse(model.editor.setBrushMaskPreviewImage(try brushRaceImage(width: 1), for: old.preview))
            XCTAssertEqual(model.editor.brushMaskPreviewImage?.width, 2)
            XCTAssertEqual(model.selectedPhotoID, second.id)
            XCTAssertEqual(model.editor.photo?.id, second.id)
            XCTAssertEqual(model.editor.selectedBrushMaskID, bMask)
            XCTAssertEqual(model.editor.adjustments.exposure, -0.5)
            XCTAssertEqual(model.editor.adjustments.brushMasks[0].strokes.count, 1)
            XCTAssertEqual(model.editor.snapshots.map(\.name), ["Saved B"])
            XCTAssertFalse(model.editor.canUndo)
            let flushed = await model.editor.flushPendingEdits()
            XCTAssertTrue(flushed)
        }
        XCTAssertEqual(try Data(contentsOf: aURL), aBefore)
        XCTAssertEqual(try Data(contentsOf: bURL), bBefore)
        let writes = await log.saveCount
        XCTAssertEqual(writes, 0)
    }

    func testBrushRaceSwitchWithBlockedSaveDiscardsLatePaint() async throws {
        try await checkBrushRaceWhileSaving(close: false, mode: .paint)
    }

    func testBrushRaceSwitchWithBlockedSaveDiscardsLateErase() async throws {
        try await checkBrushRaceWhileSaving(close: false, mode: .erase)
    }

    func testBrushRaceCloseWithBlockedSaveDiscardsLatePaint() async throws {
        try await checkBrushRaceWhileSaving(close: true, mode: .paint)
    }

    func testBrushRaceCloseWithBlockedSaveDiscardsLateErase() async throws {
        try await checkBrushRaceWhileSaving(close: true, mode: .erase)
    }

    private func checkBrushRaceWhileSaving(close: Bool, mode: BrushMaskStrokeMode) async throws {

        let gate = AsyncGate()
        let log = ServiceCallLog()
        let (model, first, second) = try await makeBrushRaceLibrary(log: log, saveGate: gate)
        let repository = FileSidecarRepository(libraryRootURL: libraryRoot)
        let beforeB = try Data(contentsOf: repository.sidecarURL(for: second.id))
        model.requestSelectPhoto(first.id)
        await waitUntilAppCondition("brush photo A open") { await model.editor.photo?.id == first.id }

        model.editor.setAdjustment(.contrast, to: 15)
        let old = try startBrushRaceStroke(in: model.editor, mode: mode)
        let target = close ? nil : second.id
        model.requestSelectPhoto(target)
        await waitUntilAppCondition("A's flush entered its save gate") { await gate.enteredCount == 1 }

        XCTAssertEqual(model.selectedPhotoID, first.id)
        XCTAssertEqual(model.editor.saveState, .saving)
        let updated = model.editor.appendBrushMaskPoint(at: CGPoint(x: 40, y: 40), context: old.gesture)
        let released = model.editor.endBrushMaskGesture(at: CGPoint(x: 40, y: 40), context: old.gesture)
        XCTAssertFalse(updated, "A's late \(mode) update during navigation flush must be ignored")
        XCTAssertFalse(released, "A's late \(mode) release during navigation flush must be discarded")

        await gate.open()
        await waitUntilAppCondition("selection transition completed") {
            await MainActor.run { model.selectedPhotoID == target && model.editor.photo?.id == target }
        }
        XCTAssertFalse(model.editor.setBrushMaskPreviewImage(try brushRaceImage(width: 1), for: old.preview))

        let savedA = try XCTUnwrap(repository.loadSidecar(for: first.id))
        XCTAssertEqual(savedA.adjustments.contrast, 15)
        XCTAssertEqual(savedA.adjustments.brushMasks.first?.strokes.count, 1, "Only A's completed stroke may be saved")
        XCTAssertEqual(savedA.snapshots.map(\.name), ["Saved A"])
        let writes = await log.savedAdjustments
        XCTAssertEqual(writes.map(\.0), [first.id], "Only the original pending edit may request a write")

        XCTAssertEqual(try Data(contentsOf: repository.sidecarURL(for: second.id)), beforeB)
    }

    private func makeBrushRaceLibrary(
        log: ServiceCallLog,
        saveGate: AsyncGate? = nil
    ) async throws -> (LibraryViewModel, PhotoAsset, PhotoAsset) {
        try seedPhotos(["brush-a.ARW", "brush-b.ARW"])
        let root = try XCTUnwrap(libraryRoot)
        let services = try makeServices(saveAdjustments: { adjustments, photo in
            await log.recordSave(photo.id, adjustments)
            if await log.saveCount == 1 { await saveGate?.enter() }
            let repository = FileSidecarRepository(libraryRootURL: root)
            var sidecar = try XCTUnwrap(repository.loadSidecar(for: photo.id))
            sidecar.adjustments = adjustments
            sidecar.modifiedAt = Date()
            try repository.write(sidecar: sidecar)
        })
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        let photos = model.photos.sorted { $0.relativePath < $1.relativePath }
        XCTAssertEqual(photos.count, 2)
        let first = try XCTUnwrap(photos.first)
        let second = try XCTUnwrap(photos.dropFirst().first)

        for (photo, name, exposure) in [(first, "A", 0.5), (second, "B", -0.5)] {
            var committed = PhotoAdjustments.neutral
            committed.exposure = exposure
            committed.brushMasks = [
                BrushMask(name: name, strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.2, y: 0.3)])])
            ]
            try await services.libraryService.saveAdjustments(committed, for: photo)
            try await services.libraryService.saveSnapshots([EditSnapshot(name: "Saved \(name)", adjustments: committed)], for: photo)
        }
        return (model, first, second)
    }

    private func startBrushRaceStroke(
        in editor: EditorSession,
        mode: BrushMaskStrokeMode
    ) throws -> (gesture: BrushMaskGestureContext, preview: BrushMaskPreviewRequest) {
        editor.setToolMode(.brushMask)
        editor.selectBrushMask(id: try XCTUnwrap(editor.adjustments.brushMasks.first?.id))
        editor.setBrushMaskPreviewVisible(true)
        let frame = CGSize(width: 100, height: 100)
        let preview = try XCTUnwrap(editor.makeBrushMaskPreviewRequest(frameSize: frame))
        let gesture = try XCTUnwrap(editor.beginBrushMaskGesture(
            at: CGPoint(x: 10, y: 10),
            mapping: BrushCoordinateMapping(sourceSize: frame),
            settings: BrushMaskGestureSettings(mode: mode)
        ))
        XCTAssertTrue(editor.appendBrushMaskPoint(at: CGPoint(x: 20, y: 20), context: gesture))
        return (gesture, preview)
    }

    private func brushRaceImage(width: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }

    // MARK: - Addendum §4.1 flush semantics

    func testDirtyEditIsWrittenBeforeTheNextPhotoOpens() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let first = try XCTUnwrap(model.photos.first)
        let second = try XCTUnwrap(model.photos.last)

        model.requestSelectPhoto(first.id)
        await waitUntilAppCondition("A to open") {
            await MainActor.run { model.editor.photo?.id == first.id }
        }

        // Dirty, then immediately move on — inside the autosave debounce.
        model.editor.setAdjustment(.exposure, to: 0.75)
        XCTAssertTrue(model.editor.saveState.isDirty)
        model.requestSelectPhoto(second.id)

        await waitUntilAppCondition("B to be selected") {
            await MainActor.run { model.selectedPhotoID == second.id }
        }

        let repository = FileSidecarRepository(libraryRootURL: libraryRoot)
        let sidecar = try repository.loadSidecar(for: first.id)
        XCTAssertEqual(
            sidecar?.adjustments.exposure, 0.75,
            "Switching photos raced the autosave debounce and lost the edit"
        )
    }

    func testASaveFailureKeepsTheSelectionAndTheDirtyState() async throws {
        try seedPhotos(["DSC0001.ARW", "DSC0002.ARW"])
        let services = try makeServices(
            saveAdjustments: { _, _ in
                throw LibraryError.sidecar(.notWritable(path: "/Volumes/SSD"))
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let first = try XCTUnwrap(model.photos.first)
        let second = try XCTUnwrap(model.photos.last)

        model.requestSelectPhoto(first.id)
        await waitUntilAppCondition("A to open") {
            await MainActor.run { model.editor.photo?.id == first.id }
        }
        model.editor.setAdjustment(.shadows, to: 40)

        model.requestSelectPhoto(second.id)
        await waitUntilAppCondition("the failed flush to settle") {
            await MainActor.run {
                if case .failed = model.editor.saveState { return true }
                return false
            }
        }
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(model.selectedPhotoID, first.id, "The UI moved on despite a failed save")
        XCTAssertEqual(model.editor.photo?.id, first.id)
        XCTAssertEqual(model.editor.adjustments.shadows, 40)
        XCTAssertTrue(model.editor.saveState.isDirty)
        XCTAssertNotNil(model.editor.alert?.nextStep)
    }

    func testAnEditMadeDuringASaveIsAlsoWritten() async throws {
        try seedPhotos(["DSC0001.ARW"])

        let saveGate = AsyncGate()
        let log = ServiceCallLog()
        let repositoryRoot = libraryRoot!

        let services = try makeServices(
            saveAdjustments: { adjustments, photo in
                await log.recordSave(photo.id, adjustments)
                // Stall only the first write, so the test can edit underneath it.
                if await log.saveCount == 1 {
                    await saveGate.enter()
                }
                let repository = FileSidecarRepository(libraryRootURL: repositoryRoot)
                let existing = try? repository.loadSidecar(for: photo.id)
                try repository.write(sidecar: PhotoSidecar(
                    photoID: photo.id,
                    sourceRelativePath: photo.relativePath,
                    sourceFingerprint: photo.fingerprint,
                    adjustments: adjustments,
                    createdAt: existing?.createdAt ?? Date(),
                    modifiedAt: Date()
                ))
            }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)
        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )

        model.editor.setAdjustment(.exposure, to: 1.0)
        let flush = Task { await model.editor.flushPendingEdits() }

        await waitUntilAppCondition("the first write to start") { await log.saveCount == 1 }
        // The user keeps dragging while the write is in flight.
        model.editor.setAdjustment(.exposure, to: 2.0)
        await saveGate.open()

        let succeeded = await flush.value
        XCTAssertTrue(succeeded)

        // Addendum §3.1.5: the first snapshot's success must not be reported as
        // "everything saved".
        let lastSaved = await log.lastSavedAdjustments
        XCTAssertEqual(lastSaved?.exposure, 2.0, "The edit made during the save was dropped")

        let sidecar = try FileSidecarRepository(libraryRootURL: libraryRoot)
            .loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.adjustments.exposure, 2.0)
        XCTAssertFalse(model.editor.saveState.isDirty)
    }

    func testResettingToNeutralClearsTheEditBadge() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)
        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )

        model.editor.setAdjustment(.vibrance, to: 30)
        var flushed = await model.editor.flushPendingEdits()
        XCTAssertTrue(flushed)
        XCTAssertEqual(model.photos.first?.hasEdits, true, "The badge never appeared")

        // Addendum §3.2: the badge is the only thing a save changes in the grid,
        // and it has to come back off again.
        model.editor.resetAll()
        flushed = await model.editor.flushPendingEdits()
        XCTAssertTrue(flushed)
        XCTAssertEqual(model.photos.first?.hasEdits, false, "The badge stuck after a reset")

        let sidecar = try FileSidecarRepository(libraryRootURL: libraryRoot)
            .loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.adjustments, .neutral)
    }

    // MARK: - Editor changes reaching the UI

    /// `InspectorView` and `EditorView` only ever declare
    /// `@EnvironmentObject var model: LibraryViewModel` -- `editor` is never
    /// injected on its own (`LumaHarborMainApp.swift`, `RootView.swift`). If an
    /// editor-only change (a new preview arriving, a slider moving) doesn't
    /// republish through `model`, SwiftUI has no signal to redraw those views:
    /// they keep showing whatever editor state existed at the last unrelated
    /// `LibraryViewModel` publish -- one photo selection behind, which is
    /// exactly the stale-inspector-panel bug found manually on 2026-08-18.
    func testEditorOnlyChangesRepublishThroughTheLibraryViewModel() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)
        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )

        var publishCount = 0
        let cancellable = model.objectWillChange.sink { publishCount += 1 }
        defer { cancellable.cancel() }

        // Mutates only EditorViewModel's own @Published state (saveState,
        // undo flags) -- nothing on LibraryViewModel itself changes here.
        model.editor.setAdjustment(.exposure, to: 2.0)

        XCTAssertGreaterThan(
            publishCount, 0,
            "An editor-only state change must republish through LibraryViewModel, or InspectorView/EditorView never redraw"
        )
    }

    func testBrushGestureCommitStaysWithinDirectEditorObservers() async throws {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        let photo = try XCTUnwrap(model.photos.first)
        model.editor.open(
            photo: photo,
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral,
            isReadOnly: false
        )

        var modelPublishCount = 0
        var editorPublishCount = 0
        let modelCancellable = model.objectWillChange.sink { modelPublishCount += 1 }
        let editorCancellable = model.editor.objectWillChange.sink { editorPublishCount += 1 }
        defer {
            modelCancellable.cancel()
            editorCancellable.cancel()
        }

        let mapping = try BrushCoordinateMapping(sourceSize: CGSize(width: 100, height: 100))
        let point = CGPoint(x: 50, y: 50)
        let context = try XCTUnwrap(model.editor.beginBrushMaskGesture(at: point, mapping: mapping))
        XCTAssertTrue(model.editor.endBrushMaskGesture(at: point, context: context))

        XCTAssertGreaterThan(editorPublishCount, 0, "Brush UI subscribers must still redraw")
        XCTAssertEqual(
            modelPublishCount,
            0,
            "The root library hierarchy must not be invalidated for a brush commit"
        )
    }

    // MARK: - Manifest write failure next-step text

    /// Found by hand 2026-08-19 testing a genuinely full drive: the alert's
    /// message correctly said "insufficient space", but its next step still
    /// said "unlock the drive" -- correct advice for a read-only volume,
    /// actively wrong for one that's simply full. `startScan` used to hardcode
    /// that one next-step string for every `manifestWriteFailure` regardless
    /// of cause; it must now come from the failing error's own
    /// `recoverySuggestion` (`LibraryScanResult.manifestWriteRecoverySuggestion`)
    /// instead. This drives the read-only case specifically, since it is the
    /// one this test suite can reproduce without a real full disk, but the
    /// assertion is on the wiring (does the real per-error text arrive, not
    /// the old hardcoded one) rather than on read-only mechanics themselves.
    func testAReadOnlyManifestFailureShowsThatErrorsOwnRecoverySuggestionNotAHardcodedOne() async throws {
        try XCTSkipUnless(canSimulateReadOnlyDirectory, "Test must not run as root")

        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: library.rootURL.path
        )
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: library.rootURL.path
            )
        }

        let model = await makeModel(services: services, libraryID: library.id)
        model.startScan()
        // The scan counts as finished a moment before the alert appears.
        await waitUntilAppCondition("the read-only rescan to report its problem") {
            await MainActor.run { model.alert != nil }
        }

        let alert = try XCTUnwrap(model.alert, "A manifest write failure must still tell the user")
        XCTAssertEqual(
            alert.nextStep,
            "\(L10n.t("Your photos are still browsable.")) "
                + "\(L10n.t("Unlock the drive, or copy the library somewhere writable."))",
            "The next step must be this error's own recoverySuggestion (SidecarError.notWritable's), "
                + "not the old hardcoded \"Unlock the drive to save changes back to it.\" that was "
                + "wrong for non-read-only causes"
        )
    }
}
