import AppKit
import Combine
import EditorCore
import Foundation
import RawProcessingCore
import SwiftUI
import XCTest
@testable import LumaHarborApp
@testable import PhotoLibraryCore

/// Spec §5.3/§4.2 (`docs/superpowers/specs/2026-09-08-editor-workflow-ux-optimization.md`):
/// Mac library search and sort must reuse `PhotoIndexStore.page(matching:after:limit:)`
/// -- the same filename-search (Unicode normalization, `%`/`_` escaping) and
/// `ORDER BY`/tie-break contract the iPad browser (`LibraryBrowserSession`)
/// already relies on -- rather than a second, hand-rolled Swift-side
/// filter/sort. These tests exercise `LibraryViewModel.visiblePhotos`
/// end-to-end against the real SQLite-backed index, not a mock.
@MainActor
final class LibraryQueryWiringTests: AppViewModelTestCase {
    private func makePagedLibrary(photoCount: Int = 401) async throws -> (AppServices, LibraryFolder, [PhotoID]) {
        let services = try makeServices()
        let library = try await addLibrary(services)
        let index = await services.libraryService.indexStore
        // The edit regression saves the row just beyond the first page.
        let editableRow = 195
        let editableURLs = try seedPhotos(["IMG_\(editableRow).ARW"])
        let editableFingerprint = try FingerprintCalculator.fingerprint(forFileAt: editableURLs[0])
        let photos = (0..<photoCount).map { row in
            PhotoAsset(
                id: PhotoID(),
                libraryID: library.id,
                relativePath: "IMG_\(row).ARW",
                fingerprint: row == editableRow ? editableFingerprint : FileFingerprint(fileSize: 256, edgeDigest: "fixture-\(row)"),
                metadata: RawMetadata(captureDate: Date(timeIntervalSince1970: Double(row))),
                status: .ready,
                rating: row == 0 ? 5 : 0
            )
        }
        try index.upsert(photos: photos)
        return (services, library, photos.reversed().map(\.id))
    }

    func testFirstPageIsPublishedBeforeTheFullResult() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let model = LibraryViewModel()
        await model.attachForTesting(services: services)
        var firstPublication: [PhotoID] = []
        let observation = model.libraryQuery.$photos
            .first(where: { !$0.isEmpty })
            .sink { firstPublication = $0.map(\.id) }
        defer { observation.cancel() }

        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the full result to load") {
            $0.count == expectedIDs.count
        }
        XCTAssertEqual(firstPublication.count, 200)
        XCTAssertEqual(firstPublication, Array(expectedIDs.prefix(firstPublication.count)))
        XCTAssertEqual(model.visiblePhotos.map(\.id), expectedIDs)
    }

    func testProgressiveQueryKeepsItsIndexUntilTheNextRun() async throws {
        let (services, library, _) = try await makePagedLibrary()
        let original = await services.libraryService.indexStore
        let firstPage = AsyncGate()
        let secondPage = expectation(description: "second page uses the original index")
        let nextRun = expectation(description: "next query uses the rebuilt index")
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil {
                XCTAssertTrue(index === original)
                secondPage.fulfill()
                return PhotoPage(photos: [], nextCursor: nil)
            }
            let page = try index.page(matching: query, after: cursor, limit: limit)
            if query.filenameSearch == nil {
                await firstPage.enter()
            } else {
                XCTAssertFalse(index === original)
                nextRun.fulfill()
            }
            return page
        }
        defer { Task { await firstPage.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitUntilAppCondition("the first page to be read") { await firstPage.enteredCount == 1 }

        try await services.libraryService.resetRebuildableLocalData()
        await firstPage.open()
        await fulfillment(of: [secondPage], timeout: 2)

        model.searchText = "IMG_"
        await fulfillment(of: [nextRun], timeout: 2)
    }

    func testFiftyThousandRowsPublishTheMacFirstBatchWithinBudget() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary(photoCount: 50_000)
        let nextPage = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil { await nextPage.enter() }
            try Task.checkCancellation()
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await nextPage.open() } }
        await model.attachForTesting(services: services)
        model.ratingFilter = .exact(5)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the initial filtered result") { $0.count == 1 }

        let started = ContinuousClock.now
        var firstBatchLatency: Duration?
        let observation = model.libraryQuery.$photos.dropFirst().first().sink { _ in
            firstBatchLatency = started.duration(to: .now)
        }
        defer { observation.cancel() }
        model.ratingFilter = nil

        await waitUntilAppCondition("the next page request while the first batch is visible") {
            await nextPage.enteredCount == 1
        }
        XCTAssertEqual(model.visiblePhotos.map(\.id), Array(expectedIDs.prefix(200)))
        XCTAssertLessThan(try XCTUnwrap(firstBatchLatency), .milliseconds(250))
        await model.selectForTesting(libraryID: nil)
    }

    func testGridReturnAnchorsTheLastPhotoAfterNavigatingWithoutEdits() async throws {
        try seedPhotos(["Alpha.ARW", "Beta.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "both photos to appear") { $0.count == 2 }
        let first = try XCTUnwrap(model.visiblePhotos.first?.id)
        let last = try XCTUnwrap(model.visiblePhotos.last?.id)

        await openPhoto(first, in: model)
        model.selectNextPhoto()
        await waitUntilAppCondition("the next photo to open") {
            await MainActor.run { model.editor.photo?.id == last }
        }
        XCTAssertNil(model.pendingScrollAnchor)

        await returnToGrid(from: model)
        XCTAssertEqual(model.pendingScrollAnchor, last)
        model.acknowledgeScrollToAnchor()
        XCTAssertNil(model.pendingScrollAnchor)
    }

    func testGridReturnWaitsForTheAnchorBeyondTheFirstPage() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let target = expectedIDs[205]
        let secondPage = AsyncGate()
        let finalPage = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            let page = try index.page(matching: query, after: cursor, limit: limit)
            if cursor != nil, query.filenameSearch == "IMG_" {
                if page.nextCursor == nil {
                    await finalPage.enter()
                } else {
                    await secondPage.enter()
                }
            }
            return page
        }
        defer {
            Task {
                await secondPage.open()
                await finalPage.open()
            }
        }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the initial result") { $0.count == expectedIDs.count }
        await openPhoto(target, in: model)

        model.searchText = "IMG_"
        await waitUntilAppCondition("the second page to be held") { await secondPage.enteredCount == 1 }
        XCTAssertEqual(model.visiblePhotos.count, 200)
        await returnToGrid(from: model)
        XCTAssertNil(model.pendingScrollAnchor)

        await secondPage.open()
        await waitUntilAppCondition("the final page to be held") { await finalPage.enteredCount == 1 }
        XCTAssertEqual(model.visiblePhotos.count, 400)
        XCTAssertEqual(model.pendingScrollAnchor, target)
        model.acknowledgeScrollToAnchor()

        await finalPage.open()
        await waitForVisiblePhotos(model, toSatisfy: "the final page") { $0.count == expectedIDs.count }
        XCTAssertNil(model.pendingScrollAnchor)
    }

    func testGridReturnUsesThePhotoInTheSameQueryRefresh() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let target = expectedIDs[205]
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil, try index.photo(id: target)?.hasEdits == true { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the initial result") { $0.count == expectedIDs.count }
        await openPhoto(target, in: model)
        model.editor.setAdjustment(.vibrance, to: 30)

        await returnToGrid(from: model)
        await waitUntilAppCondition("the refresh's second page to be held") { await gate.enteredCount == 1 }
        XCTAssertEqual(model.visiblePhotos.map(\.id), expectedIDs)
        XCTAssertNil(model.pendingScrollAnchor)

        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the refreshed edit badge") {
            $0.contains { $0.id == target && $0.hasEdits }
        }
        XCTAssertEqual(model.pendingScrollAnchor, target)
        model.acknowledgeScrollToAnchor()
        XCTAssertNil(model.pendingScrollAnchor)
    }

    func testGridReturnDiscardsTheAnchorWhenAnEditFiltersOutThePhoto() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let target = expectedIDs[205]
        let model = LibraryViewModel()
        model.hasEditsFilter = false
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the unedited result") { $0.count == expectedIDs.count }
        await openPhoto(target, in: model)
        model.editor.setAdjustment(.vibrance, to: 30)

        var offeredAnchors: [PhotoID] = []
        let observation = model.libraryQuery.$pendingScrollAnchor.compactMap { $0 }.sink { offeredAnchors.append($0) }
        defer { observation.cancel() }
        await returnToGrid(from: model)
        await waitForVisiblePhotos(model, toSatisfy: "the edited photo to drop out of the refreshed result") {
            $0.count == expectedIDs.count - 1 && !$0.contains { $0.id == target }
        }

        let index = await services.libraryService.indexStore
        try index.setEditState(for: target, hasEdits: false, lastEditAt: nil)
        model.setKeywordsForPhoto(target, inputs: ["Refresh"])
        await waitForVisiblePhotos(model, toSatisfy: "the photo to reappear on a later refresh of the same query") {
            $0.count == expectedIDs.count && $0.contains { $0.id == target }
        }
        XCTAssertTrue(offeredAnchors.isEmpty)
        XCTAssertNil(model.pendingScrollAnchor)
    }

    private func openPhoto(_ id: PhotoID, in model: LibraryViewModel) async {
        model.requestSelectPhoto(id)
        await waitUntilAppCondition("the photo to open") {
            await MainActor.run { model.editor.photo?.id == id }
        }
    }

    private func returnToGrid(from model: LibraryViewModel) async {
        model.requestSelectPhoto(nil)
        await waitUntilAppCondition("the editor to close") {
            await MainActor.run { model.selectedPhotoID == nil && model.editor.photo == nil }
        }
    }

    func testEditBadgeRefreshKeepsTheFullListAndAppliesSelectionImmediately() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let editedID = expectedIDs[205]
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil, try index.photo(id: editedID)?.hasEdits == true { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the full result to load") { $0.count == expectedIDs.count }

        var publishedCounts: [Int] = []
        let observation = model.libraryQuery.$photos.dropFirst().sink { publishedCounts.append($0.count) }
        defer { observation.cancel() }
        try await saveFirstEdit(on: editedID, in: model, library: library)
        await waitUntilAppCondition("the edit refresh's second page to be held") { await gate.enteredCount == 1 }
        XCTAssertEqual(model.visiblePhotos.map(\.id), expectedIDs)

        model.toggleMultiSelect(expectedIDs[195])
        model.selectRange(to: editedID)
        XCTAssertEqual(model.selectedPhotoIDs, Set(expectedIDs[195...205]))
        XCTAssertEqual(model.selectionAnchor, editedID)
        model.selectAllVisible()
        XCTAssertEqual(model.selectedPhotoIDs, Set(expectedIDs))
        XCTAssertEqual(model.selectionAnchor, expectedIDs.first)

        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the full result with the updated badge") { photos in
            photos.count == expectedIDs.count && photos.contains { $0.id == editedID && $0.hasEdits }
        }
        XCTAssertEqual(publishedCounts, [expectedIDs.count])
    }

    func testScanBatchRefreshNeverPublishesAShorterList() async throws {
        let oldCount = 202
        try seedPhotos((0..<oldCount).map { "IMG_\($0).ARW" })
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil, try index.photoCount(inLibrary: library.id) > oldCount { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the full result to load") { $0.count == oldCount }

        var mergedScanBatch = false
        let scanObservation = model.$photos.dropFirst().sink { photos in
            if model.scanProgress?.isFinished == false, photos.count == oldCount + 1 {
                mergedScanBatch = true
            }
        }
        var publishedCounts: [Int] = []
        let visibleObservation = model.libraryQuery.$photos.dropFirst().sink { publishedCounts.append($0.count) }
        defer {
            scanObservation.cancel()
            visibleObservation.cancel()
        }
        try Data(repeating: 0xFF, count: 256).write(to: libraryRoot.appendingPathComponent("New.ARW"))
        model.leavesArrivingFiles = false
        model.startScan()
        await waitUntilAppCondition("a scan refresh's second page to be held") { await gate.enteredCount > 0 }
        XCTAssertTrue(mergedScanBatch)
        XCTAssertEqual(model.visiblePhotos.count, oldCount)

        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the new photo and the existing rows to be published") {
            $0.count == oldCount + 1 && $0.contains { $0.filename == "New.ARW" }
        }
        XCTAssertTrue(publishedCounts.allSatisfy { $0 >= oldCount }, "Published counts: \(publishedCounts)")
    }

    func testSearchChangeStillPublishesTheFirstPageWhileTheNextPageIsHeld() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil, query.filenameSearch == "IMG_" { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the full result to load") { $0.count == expectedIDs.count }

        model.searchText = "IMG_"
        await waitUntilAppCondition("the search's second page to be held") { await gate.enteredCount == 1 }
        XCTAssertEqual(model.visiblePhotos.map(\.id), Array(expectedIDs.prefix(200)))

        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the full search result to load") { $0.map(\.id) == expectedIDs }
    }

    func testLateEditBadgeRefreshCannotOverwriteAFreshQuery() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let editedID = expectedIDs[205]
        let gate = AsyncGate()
        let latePageReturned = expectation(description: "the superseded refresh page returns")
        let model = LibraryViewModel { index, query, cursor, limit in
            let page = try index.page(matching: query, after: cursor, limit: limit)
            if cursor != nil, try index.photo(id: editedID)?.hasEdits == true {
                await gate.enter()
                latePageReturned.fulfill()
            }
            return page
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the full result to load") { $0.count == expectedIDs.count }
        try await saveFirstEdit(on: editedID, in: model, library: library)
        await waitUntilAppCondition("the edit refresh's second page to be held") { await gate.enteredCount == 1 }

        model.ratingFilter = .exact(5)
        let filteredIDs = Array(expectedIDs.suffix(1))
        await waitForVisiblePhotos(model, toSatisfy: "the new filter result to publish") { $0.map(\.id) == filteredIDs }

        let stalePublication = expectation(description: "the old refresh publishes again")
        stalePublication.isInverted = true
        let observation = model.libraryQuery.$photos.dropFirst().sink { photos in
            if photos.map(\.id) != filteredIDs { stalePublication.fulfill() }
        }
        defer { observation.cancel() }
        await gate.open()
        await fulfillment(of: [latePageReturned], timeout: 2)
        await fulfillment(of: [stalePublication], timeout: 0.2)
        XCTAssertEqual(model.visiblePhotos.map(\.id), filteredIDs)
    }

    private func saveFirstEdit(on id: PhotoID, in model: LibraryViewModel, library: LibraryFolder) async throws {
        let photo = try XCTUnwrap(model.photos.first { $0.id == id })
        model.editor.open(
            photo: photo, sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral, isReadOnly: false
        )
        model.editor.setAdjustment(.vibrance, to: 30)
        let flushed = await model.editor.flushPendingEdits()
        XCTAssertTrue(flushed)
        XCTAssertEqual(model.photos.first { $0.id == id }?.hasEdits, true)
    }

    func testLatePageCannotAppendAfterFilterResultIsPublished() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let gate = AsyncGate()
        let latePageReturned = expectation(description: "the superseded page returns")
        let model = LibraryViewModel { index, query, cursor, limit in
            let page = try index.page(matching: query, after: cursor, limit: limit)
            if cursor != nil, query.rating == nil {
                await gate.enter()
                latePageReturned.fulfill()
            }
            return page
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitUntilAppCondition("the second page to be held") { await gate.enteredCount == 1 }
        XCTAssertEqual(model.visiblePhotos.count, 200)

        model.ratingFilter = .exact(5)
        let filteredIDs = Array(expectedIDs.suffix(1))
        await waitForVisiblePhotos(model, toSatisfy: "the new filter to publish") {
            $0.map(\.id) == filteredIDs
        }

        let stalePublication = expectation(description: "the old query publishes again")
        stalePublication.isInverted = true
        let observation = model.libraryQuery.$photos.dropFirst().sink { photos in
            if photos.map(\.id) != filteredIDs { stalePublication.fulfill() }
        }
        defer { observation.cancel() }
        await gate.open()
        await fulfillment(of: [latePageReturned], timeout: 2)
        await fulfillment(of: [stalePublication], timeout: 0.2)
        XCTAssertEqual(model.visiblePhotos.map(\.id), filteredIDs)
    }

    func testSelectAllDuringPagingSelectsTheFullResultAndKeepsItsFirstPhotoAsAnchor() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitUntilAppCondition("the second page to be held") { await gate.enteredCount == 1 }
        XCTAssertEqual(model.visiblePhotos.count, 200)

        model.selectAllVisible()
        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the full result to load") {
            $0.count == expectedIDs.count
        }
        XCTAssertEqual(model.selectedPhotoIDs.count, expectedIDs.count)
        XCTAssertEqual(model.selectedPhotoIDs, Set(expectedIDs))
        XCTAssertEqual(model.selectionAnchor, expectedIDs.first)
    }

    func testDoneDuringPagingKeepsThePendingSelectAll() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitUntilAppCondition("the second page to be held") { await gate.enteredCount == 1 }

        model.selectAllVisible()
        model.finishSelection()
        XCTAssertFalse(model.isSelecting)
        XCTAssertNil(model.selectionAnchor)
        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the full result to load") {
            $0.count == expectedIDs.count
        }
        XCTAssertEqual(model.selectedPhotoIDs.count, expectedIDs.count)
        XCTAssertFalse(model.isSelecting)
        XCTAssertNil(model.selectionAnchor)
    }

    func testShiftRangeUsesAnchorOutsideTheNewFirstPage() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil, query.sort == .captureDateDescending { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        model.sort = .captureDateAscending
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the previous order to load") {
            $0.count == expectedIDs.count
        }
        model.toggleMultiSelect(expectedIDs[205])
        model.sort = .captureDateDescending
        await waitUntilAppCondition("the new second page to be held") { await gate.enteredCount == 1 }
        XCTAssertEqual(model.visiblePhotos.count, 200)

        model.selectRange(to: expectedIDs[195])
        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the full result in the new order") {
            $0.count == expectedIDs.count && $0.first?.id == expectedIDs.first
        }
        XCTAssertEqual(model.selectedPhotoIDs, Set(expectedIDs[195...205]))
        XCTAssertEqual(model.selectionAnchor, expectedIDs[195])
    }

    private func waitForVisiblePhotos(
        _ model: LibraryViewModel,
        toSatisfy description: String,
        _ condition: @Sendable @escaping ([PhotoAsset]) -> Bool
    ) async {
        await waitUntilAppCondition(description) {
            await MainActor.run { condition(model.visiblePhotos) }
        }
    }

    // MARK: - Filmstrip and next photo

    /// Opens `name` with its newest name first, the reverse of the order in which the library is loaded.
    private func modelWithOpenPhoto(
        _ name: String, of names: [String], prepare: (LibraryViewModel) -> Void = { _ in }, showing count: Int
    ) async throws -> LibraryViewModel {
        try seedPhotos(names)
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        model.sort = .filenameDescending
        prepare(model)
        await waitForVisiblePhotos(model, toSatisfy: "the prepared grid") {
            $0.count == count && $0.map(\.filename) == $0.map(\.filename).sorted(by: >)
        }
        await openPhoto(try XCTUnwrap(model.visiblePhotos.first { $0.filename == name }).id, in: model)
        return model
    }

    private func waitForOpenPhoto(_ name: String, in model: LibraryViewModel) async {
        await waitUntilAppCondition("\(name) to open") {
            await MainActor.run { model.editor.photo?.filename == name && model.selectedPhoto?.filename == name }
        }
    }

    func testThePhotoToPrepareFollowsTheOrderOfTheGridAndTheLastStep() async throws {
        let model = try await modelWithOpenPhoto("C.ARW", of: ["A.ARW", "B.ARW", "C.ARW", "D.ARW"], showing: 4)
        let upcoming = try XCTUnwrap(model.editor.upcomingPhoto)
        let afterOpening = await upcoming()
        XCTAssertEqual(afterOpening?.url.lastPathComponent, "B.ARW")

        model.selectPreviousPhoto()
        await waitForOpenPhoto("D.ARW", in: model)
        let atTheStart = await upcoming()
        XCTAssertNil(atTheStart, "There is no photo before the first one")

        model.selectNextPhoto()
        await waitForOpenPhoto("C.ARW", in: model)
        model.selectPreviousPhoto()
        await waitForOpenPhoto("D.ARW", in: model)
        model.selectNextPhoto()
        await waitForOpenPhoto("C.ARW", in: model)
        let forward = await upcoming()
        XCTAssertEqual(forward?.url.lastPathComponent, "B.ARW")
    }

    func testThePhotoToPrepareHasItsSavedEdits() async throws {
        let model = try await modelWithOpenPhoto("B.ARW", of: ["A.ARW", "B.ARW"], showing: 2)
        model.editor.setAdjustment(.exposure, to: 1)
        model.selectNextPhoto()
        await waitForOpenPhoto("A.ARW", in: model)
        model.selectPreviousPhoto()
        await waitForOpenPhoto("B.ARW", in: model)
        model.selectNextPhoto()
        await waitForOpenPhoto("A.ARW", in: model)
        model.selectPreviousPhoto()
        await waitForOpenPhoto("B.ARW", in: model)
        XCTAssertEqual(model.editor.adjustments.exposure, 1)
        let first = await model.editor.upcomingPhoto?()
        XCTAssertNil(first, "The last step went back to the first photo")
        model.selectNextPhoto()
        await waitForOpenPhoto("A.ARW", in: model)
        await returnToGrid(from: model)
        let closed = await model.editor.upcomingPhoto?()
        XCTAssertNil(closed)
    }

    func testNextAndPreviousPhotoFollowTheOrderOfTheGrid() async throws {
        let model = try await modelWithOpenPhoto("B.ARW", of: ["A.ARW", "B.ARW", "C.ARW"], showing: 3)
        XCTAssertEqual(model.filmstripPhotos, model.visiblePhotos)

        model.selectNextPhoto()
        await waitForOpenPhoto("A.ARW", in: model)
        model.selectPreviousPhoto()
        await waitForOpenPhoto("B.ARW", in: model)
        model.selectPreviousPhoto()
        await waitForOpenPhoto("C.ARW", in: model)
    }

    func testNextPhotoSkipsPhotosHiddenByTheSearch() async throws {
        let model = try await modelWithOpenPhoto(
            "Keep3.ARW", of: ["Keep1.ARW", "Drop2.ARW", "Keep3.ARW", "Kept.ARW"],
            prepare: { $0.searchText = "Keep" }, showing: 2
        )
        XCTAssertEqual(model.filmstripPhotos.map(\.filename), ["Keep3.ARW", "Keep1.ARW"])
        model.selectNextPhoto()
        await waitForOpenPhoto("Keep1.ARW", in: model)
    }

    func testAFlaggedPhotoKeepsItsPlaceUntilTheNextPhotoOpens() async throws {
        let model = try await modelWithOpenPhoto(
            "C.ARW", of: ["A.ARW", "B.ARW", "C.ARW", "D.ARW"], prepare: { $0.flagFilter = PhotoFlag.none }, showing: 4
        )
        model.setFlagForSelectedPhoto(.pick)
        await waitForVisiblePhotos(model, toSatisfy: "the flagged photo to leave the grid") { $0.count == 3 }
        XCTAssertEqual(model.filmstripPhotos.map(\.filename), ["D.ARW", "C.ARW", "B.ARW", "A.ARW"])

        model.selectNextPhoto()
        await waitForOpenPhoto("B.ARW", in: model)
        XCTAssertEqual(model.filmstripPhotos.map(\.filename), ["D.ARW", "B.ARW", "A.ARW"])
    }

    /// A partial list ends before the open photo, so its neighbors are not known yet.
    func testTheOpenPhotoWaitsUntilTheGridIsReadThatFar() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil, query.filenameSearch == "IMG_" { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "every photo") { $0.count == expectedIDs.count }
        let row = 300
        model.requestSelectPhoto(expectedIDs[row])
        await waitUntilAppCondition("the selection") {
            await MainActor.run { model.selectedPhotoID == expectedIDs[row] }
        }

        model.searchText = "IMG_"
        await waitUntilAppCondition("the search's second page to be held") { await gate.enteredCount == 1 }
        XCTAssertEqual(model.filmstripPhotos.map(\.id), Array(expectedIDs.prefix(200)))
        model.selectPreviousPhoto()
        model.selectNextPhoto()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.selectedPhotoID, expectedIDs[row], "neither neighbor is known yet")

        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the full search result") { $0.count == expectedIDs.count }
        model.selectNextPhoto()
        await waitUntilAppCondition("the next photo") {
            await MainActor.run { model.selectedPhotoID == expectedIDs[row + 1] }
        }
    }

    /// The first page is enough to place a hidden photo that belongs inside it.
    func testAHiddenPhotoKeepsItsPlaceOnTheFirstPage() async throws {
        let (services, library, photoIDs) = try await makePagedLibrary()
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if cursor != nil, query.flag != nil { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        model.sort = .filenameAscending
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "every photo") { $0.count == photoIDs.count }
        let names = model.visiblePhotos.map(\.filename)
        // The one photo of this library that has a file.
        let row = try XCTUnwrap(names.firstIndex(of: "IMG_195.ARW"))
        XCTAssertLessThan(row, 199)
        await openPhoto(model.visiblePhotos[row].id, in: model)
        model.setFlagForSelectedPhoto(.pick)
        await waitForVisiblePhotos(model, toSatisfy: "the flag") { $0[row].flag == .pick }

        model.flagFilter = PhotoFlag.none
        await waitUntilAppCondition("the filter's second page to be held") { await gate.enteredCount == 1 }
        XCTAssertFalse(model.visiblePhotos.contains { $0.filename == names[row] })
        XCTAssertTrue(model.filmstripPhotos.map(\.filename) == Array(names.prefix(201)))
        model.selectNextPhoto()
        await waitForOpenPhoto(names[row + 1], in: model)
    }

    /// The rows still follow the old order until the first page of the new one arrives.
    func testAHiddenPhotoKeepsItsPlaceWhileANewOrderIsRead() async throws {
        try seedPhotos(["A.ARW", "B.ARW", "C.ARW", "D.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let gate = AsyncGate()
        let model = LibraryViewModel { index, query, cursor, limit in
            if query.sort == .filenameAscending { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { Task { await gate.open() } }
        await model.attachForTesting(services: services)
        model.sort = .filenameDescending
        model.flagFilter = PhotoFlag.none
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "every photo") { $0.count == 4 }
        await openPhoto(try XCTUnwrap(model.visiblePhotos.first { $0.filename == "C.ARW" }).id, in: model)
        model.setFlagForSelectedPhoto(.pick)
        await waitForVisiblePhotos(model, toSatisfy: "the flagged photo to leave the grid") { $0.count == 3 }

        model.sort = .filenameAscending
        await waitUntilAppCondition("the new order to be held") { await gate.enteredCount == 1 }
        XCTAssertEqual(model.filmstripPhotos.map(\.filename), ["D.ARW", "C.ARW", "B.ARW", "A.ARW"])
        await gate.open()
        await waitForVisiblePhotos(model, toSatisfy: "the new order") { $0.first?.filename == "A.ARW" }
        XCTAssertEqual(model.filmstripPhotos.map(\.filename), ["A.ARW", "B.ARW", "C.ARW", "D.ARW"])
        model.selectPreviousPhoto()
        await waitForOpenPhoto("B.ARW", in: model)
    }

    func testTheFilmstripStartsAtTheOpenPhoto() async throws {
        let (services, library, expectedIDs) = try await makePagedLibrary()
        let model = LibraryViewModel()
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "every photo") { $0.count == expectedIDs.count }
        let row = 300
        model.requestSelectPhoto(expectedIDs[row])
        await waitUntilAppCondition("the selection") {
            await MainActor.run { model.selectedPhotoID == expectedIDs[row] }
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 104), styleMask: [.borderless],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(
            rootView: FilmstripView().frame(width: 600, height: 104).environmentObject(model)
        )
        window.orderFrontRegardless()
        defer { window.close() }

        // Each cell is 120 points wide with 8 between them, after 12 at the start.
        let center = CGFloat(12 + row * 128 + 60)
        func scrollView(in view: NSView?) -> NSScrollView? {
            guard let view else { return nil }
            return view as? NSScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        await waitUntilAppCondition("the open photo in the middle of the filmstrip") {
            await MainActor.run {
                guard let visible = scrollView(in: window.contentView)?.documentVisibleRect else { return false }
                return abs(visible.midX - center) < 64
            }
        }
    }

    func testSearchTextFiltersVisiblePhotosThroughTheSharedIndexQuery() async throws {
        try seedPhotos(["Alpha.ARW", "Beta.ARW", "Gamma.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the unfiltered first page to load") {
            $0.count == 3
        }

        model.searchText = "eta"
        await waitForVisiblePhotos(model, toSatisfy: "the debounced search to land") {
            $0.map(\.filename) == ["Beta.ARW"]
        }

        model.searchText = ""
        await waitForVisiblePhotos(model, toSatisfy: "clearing the search to restore every photo") {
            $0.count == 3
        }
    }

    func testSearchTreatsPercentAndUnderscoreAsLiteralCharactersNotSQLWildcards() async throws {
        // `PhotoIndexStore`'s own `escapeForLike` contract (spec §5.3.1):
        // reused here, not re-implemented, so "%" must not match everything
        // and "_" must not match any single character.
        try seedPhotos(["100%.ARW", "Normal.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the unfiltered first page to load") {
            $0.count == 2
        }

        model.searchText = "100%"
        await waitForVisiblePhotos(model, toSatisfy: "a literal percent search to match only its own file") {
            $0.map(\.filename) == ["100%.ARW"]
        }
    }

    func testSortOrdersVisiblePhotosThroughTheSharedIndexQuery() async throws {
        try seedPhotos(["Charlie.ARW", "Alpha.ARW", "Bravo.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the first page to load") { $0.count == 3 }

        model.sort = .filenameAscending
        await waitForVisiblePhotos(model, toSatisfy: "ascending filename order") {
            $0.map(\.filename) == ["Alpha.ARW", "Bravo.ARW", "Charlie.ARW"]
        }

        model.sort = .filenameDescending
        await waitForVisiblePhotos(model, toSatisfy: "descending filename order") {
            $0.map(\.filename) == ["Charlie.ARW", "Bravo.ARW", "Alpha.ARW"]
        }
    }

    func testRapidSearchEditsOnlySurfaceTheLatestQueryResult() async throws {
        try seedPhotos(["Alpha.ARW", "Beta.ARW", "Gamma.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the first page to load") { $0.count == 3 }

        // A burst of edits well inside the 250ms debounce window -- only the
        // last one may ever land, and no stale intermediate result may
        // ever briefly (or permanently) overwrite it.
        model.searchText = "A"
        model.searchText = "Al"
        model.searchText = "Alp"
        model.searchText = "Alph"
        model.searchText = "Alpha"

        await waitForVisiblePhotos(model, toSatisfy: "only the final search term's result to land") {
            $0.map(\.filename) == ["Alpha.ARW"]
        }
        // Give any stale, superseded query a chance to (wrongly) land too.
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(model.visiblePhotos.map(\.filename), ["Alpha.ARW"])
    }

    func testChangingLibrarySelectionRequeriesVisiblePhotosForTheNewLibrary() async throws {
        try seedPhotos(["Alpha.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let model = await makeModel(services: services, libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the library's own photo to load") {
            $0.map(\.filename) == ["Alpha.ARW"]
        }

        await model.selectForTesting(libraryID: nil)
        await waitForVisiblePhotos(model, toSatisfy: "no library selected clears visiblePhotos") {
            $0.isEmpty
        }
    }

    func testAdvancedCurationFiltersComposeWithFilenameSearch() async throws {
        let filenames = ["Hero-Edited.ARW", "Hero-Unedited.ARW", "Hero-Untagged.ARW",
                         "Hero-Reject.ARW", "Hero-Unrated.ARW", "Other.ARW"]
        try seedPhotos(filenames)
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)

        let index = await services.libraryService.indexStore
        for photo in try index.photos(inLibrary: library.id) {
            if photo.filename != "Hero-Unrated.ARW" { try index.setRating(4, for: photo.id) }
            try index.setFlag(photo.filename == "Hero-Reject.ARW" ? .reject : .pick, for: photo.id)
            if photo.filename != "Hero-Untagged.ARW" { try index.setKeywords(["Selects"], for: photo.id) }
            if photo.filename == "Hero-Edited.ARW" {
                try index.setEditState(for: photo.id, hasEdits: true, lastEditAt: Date())
            }
        }

        let model = await makeModel(services: services, libraryID: library.id)
        await waitForVisiblePhotos(model, toSatisfy: "the unfiltered result") { $0.count == 6 }

        model.searchText = " Hero "
        await waitForVisiblePhotos(model, toSatisfy: "the trimmed filename search") { $0.count == 5 }
        model.ratingFilter = .exact(4)
        await waitForVisiblePhotos(model, toSatisfy: "the rating filter") { $0.count == 4 }
        model.flagFilter = .pick
        await waitForVisiblePhotos(model, toSatisfy: "the flag filter") { $0.count == 3 }
        model.keywordFilter = "selects"
        await waitForVisiblePhotos(model, toSatisfy: "the keyword filter") { $0.count == 2 }
        model.hasEditsFilter = true
        await waitForVisiblePhotos(model, toSatisfy: "all catalog filters and filename search to compose") {
            $0.map(\.filename) == ["Hero-Edited.ARW"]
        }

        model.clearCatalogFilters()
        await waitForVisiblePhotos(model, toSatisfy: "clearing filters while keeping the search") { $0.count == 5 }
        model.searchText = ""
        await waitForVisiblePhotos(model, toSatisfy: "clearing the filename search") { $0.count == 6 }
    }
}
