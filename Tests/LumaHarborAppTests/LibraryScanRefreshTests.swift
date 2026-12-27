import AdjustmentUI
import Combine
import EditorCore
import Foundation
import RawProcessingCore
import XCTest
@testable import LumaHarborApp
@testable import PhotoLibraryCore

/// How the library view model shows photos while a scan is still running.
/// The decoder holds the scan before its last file, so every check runs mid-scan.
@MainActor
final class LibraryScanRefreshTests: AppViewModelTestCase {
    private static let names = ["A.ARW", "B.ARW", "C.ARW", "D.ARW"]

    /// Starts a scan of four files, one per batch, and waits until three have arrived.
    private func startHeldScan(
        indexedBefore: Bool = false,
        mergeInterval: Duration,
        fetch: (@Sendable (PhotoIndexStore, LibraryQuery, PhotoPageCursor?, Int) async throws -> PhotoPage)? = nil,
        beforeScan: (LibraryViewModel) async -> Void = { _ in }
    ) async throws -> (LibraryViewModel, HoldingDecoder, LibraryFolder) {
        try seedPhotos(Self.names)
        let decoder = HoldingDecoder()
        addTeardownBlock { decoder.release() }
        let services = try makeServices(decoder: decoder)
        let library = try await addLibrary(services)
        if indexedBefore { await runScan(services, libraryID: library.id) }
        let model = fetch.map { LibraryViewModel(fetchVisiblePage: $0) } ?? LibraryViewModel()
        model.minimumScanMergeInterval = mergeInterval
        model.leavesArrivingFiles = false
        await model.attachForTesting(services: services)
        await model.selectForTesting(libraryID: library.id)
        await beforeScan(model)
        decoder.holdAfter(3)
        model.startScan()
        await waitForProgress(3, in: model)
        return (model, decoder, library)
    }

    private func waitForProgress(_ count: Int, in model: LibraryViewModel) async {
        await waitUntilAppCondition("\(count) scanned photos") {
            await MainActor.run { (model.scanProgress?.indexedCount ?? 0) >= count }
        }
    }

    private func waitUntil(_ description: String, _ condition: @escaping @MainActor () -> Bool) async {
        await waitUntilAppCondition(description) { await MainActor.run { condition() } }
    }

    func testAClearedFilterShowsItsResultWhileTheScanKeepsRefreshing() async throws {
        let firstRun = AsyncGate(), laterRuns = AsyncGate()
        defer { Task { await firstRun.open(); await laterRuns.open() } }
        var merges = 0
        var observation: AnyCancellable?
        defer { observation?.cancel() }
        let (model, _, _) = try await startHeldScan(
            indexedBefore: true, mergeInterval: .zero,
            fetch: { index, query, cursor, limit in
                let page = try index.page(matching: query, after: cursor, limit: limit)
                if query.rating == nil, query.sort == .filenameAscending {
                    let isFirst = await firstRun.enteredCount == 0
                    await (isFirst ? firstRun : laterRuns).enter()
                }
                return page
            },
            beforeScan: { model in
                model.sort = .filenameAscending
                await self.waitUntilAppCondition("the unfiltered query") { await firstRun.enteredCount == 1 }
                observation = model.$photos.dropFirst().sink { _ in merges += 1 }
            }
        )
        // Three batches always need at least two merges. Neither may replace the held query.
        await waitUntil("the merges") { merges >= 2 }
        await firstRun.open()
        await waitUntil("the first query's own result during the scan") { model.visiblePhotos.count == 4 }
        XCTAssertEqual(model.scanProgress?.isFinished, false)
    }

    func testANewFilterWinsOverAnOlderQueryThatOutlivedScanRefreshes() async throws {
        let gate = AsyncGate()
        let lateResult = expectation(description: "the older query returns")
        defer { Task { await gate.open() } }
        let (model, _, _) = try await startHeldScan(
            indexedBefore: true, mergeInterval: .zero,
            fetch: { index, query, cursor, limit in
                let page = try index.page(matching: query, after: cursor, limit: limit)
                if query.sort == .filenameAscending, query.filenameSearch == nil {
                    await gate.enter()
                    lateResult.fulfill()
                }
                return page
            },
            beforeScan: { model in
                await self.waitUntil("the first result") { model.visiblePhotos.count == 4 }
                model.sort = .filenameAscending
                await self.waitUntilAppCondition("the older query") { await gate.enteredCount == 1 }
            }
        )
        model.searchText = "B.ARW"
        await waitUntil("the newer result during the scan") { model.visiblePhotos.map(\.filename) == ["B.ARW"] }

        var published: [[String]] = []
        let observation = model.libraryQuery.$photos.dropFirst().sink { published.append($0.map(\.filename)) }
        defer { observation.cancel() }
        await gate.open()
        await fulfillment(of: [lateResult], timeout: 2)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(published.allSatisfy { $0 == ["B.ARW"] }, "\(published)")
        XCTAssertEqual(model.visiblePhotos.map(\.filename), ["B.ARW"])
    }

    func testTheFirstBatchShowsAtOnceAndTheRestIsCollected() async throws {
        let (model, _, _) = try await startHeldScan(mergeInterval: .seconds(3_600))
        XCTAssertEqual(model.photos.count, 1)
        await waitUntil("the first photo in the grid") { !model.visiblePhotos.isEmpty }
    }

    func testCollectedBatchesArriveWithoutAnotherScanEvent() async throws {
        let (model, _, _) = try await startHeldScan(mergeInterval: .milliseconds(300))
        await waitUntil("the collected photos") { model.photos.count == 3 && model.visiblePhotos.count == 3 }
        XCTAssertEqual(model.scanProgress?.isFinished, false)
    }

    func testCancellingTheScanKeepsTheLastBatch() async throws {
        let (model, _, _) = try await startHeldScan(mergeInterval: .seconds(3_600))
        model.cancelScan()
        XCTAssertEqual(model.photos.count, 3)
        await waitUntil("the last batch in the grid") { model.visiblePhotos.count == 3 }
    }

    func testAFinishedScanShowsEveryPhoto() async throws {
        let (model, decoder, _) = try await startHeldScan(mergeInterval: .seconds(3_600))
        decoder.release()
        await waitUntil("the end of the scan") { model.scanProgress?.isFinished == true }
        XCTAssertEqual(model.photos.count, 4)
        await waitUntil("every photo in the grid") { model.visiblePhotos.count == 4 }
    }

    func testAFailedScanKeepsTheLastBatch() async throws {
        let (model, decoder, _) = try await startHeldScan(mergeInterval: .seconds(3_600))
        try FileManager.default.moveItem(at: libraryRoot, to: temporaryDirectory.appendingPathComponent("Unplugged"))
        decoder.release()
        await waitUntil("the scan problem") { model.alert != nil }
        XCTAssertGreaterThanOrEqual(model.photos.count, 3)
        await waitUntil("the last batch in the grid") { model.visiblePhotos.count >= 3 }
    }

    func testChangesMadeDuringAScanShowAtOnceAndOlderBatchesDoNotRevertThem() async throws {
        let (model, _, library) = try await startHeldScan(indexedBefore: true, mergeInterval: .seconds(3_600))
        await waitUntil("the grid") { model.visiblePhotos.count == 4 }
        let stale = model.photos
        let rated = stale[1], edited = stale[2]

        model.setRatingForSelectedPhoto(4, targets: [rated])
        await waitUntil("the rating during the scan") {
            model.photos.first { $0.id == rated.id }?.rating == 4
                && model.visiblePhotos.first { $0.id == rated.id }?.rating == 4
        }
        model.editor.open(
            photo: edited, sourceURL: edited.url(inLibraryRootedAt: library.rootURL),
            adjustments: .neutral, isReadOnly: false
        )
        model.editor.setAdjustment(.vibrance, to: 30)
        let saved = await model.editor.flushPendingEdits()
        XCTAssertTrue(saved)

        // Batches the scan read before both changes.
        model.receiveScanBatch(stale)
        model.cancelScan()
        XCTAssertEqual(model.photos.first { $0.id == rated.id }?.rating, 4)
        XCTAssertEqual(model.photos.first { $0.id == edited.id }?.hasEdits, true)
        await waitUntil("the edit badge") { model.visiblePhotos.first { $0.id == edited.id }?.hasEdits == true }
        XCTAssertEqual(model.visiblePhotos.first { $0.id == rated.id }?.rating, 4)
    }

    /// Every way to change a photo has to outlast a batch the scan read before it.
    private func assertOlderBatchesKeep(
        _ description: String, file: StaticString = #filePath, line: UInt = #line,
        change: (LibraryViewModel, PhotoAsset) async throws -> Void,
        isKept: @escaping @MainActor (PhotoAsset?) -> Bool
    ) async throws {
        var copy: PhotoAsset?
        let (model, decoder, _) = try await startHeldScan(
            indexedBefore: true, mergeInterval: .seconds(3_600),
            beforeScan: { model in
                await model.duplicateAsVirtualCopy(model.photos[0])
                copy = model.photos.first { $0.isVirtualCopy }
            }
        )
        let target = try XCTUnwrap(copy)
        let stale = model.photos
        model.receiveScanBatch(stale)
        try await change(model, target)
        await waitUntil(description) { isKept(model.photos.first { $0.id == target.id }) }
        model.receiveScanBatch(stale)
        model.cancelScan()
        XCTAssertTrue(isKept(model.photos.first { $0.id == target.id }), description, file: file, line: line)
        decoder.release()
    }

    func testOlderBatchesKeepAComparisonRating() async throws {
        try await assertOlderBatchesKeep("rating", change: { try await $0.setComparisonRating(3, for: $1) }) { $0?.rating == 3 }
    }

    func testOlderBatchesKeepAComparisonColorLabel() async throws {
        try await assertOlderBatchesKeep("label", change: { try await $0.setComparisonColorLabel(.red, for: $1) }) { $0?.colorLabel == .red }
    }

    func testOlderBatchesKeepAColorLabel() async throws {
        try await assertOlderBatchesKeep("label", change: { $0.setColorLabel(.blue, for: [$1]) }) { $0?.colorLabel == .blue }
    }

    func testOlderBatchesKeepKeywords() async throws {
        try await assertOlderBatchesKeep("keywords", change: { $0.setKeywordsForPhoto($1.id, inputs: ["Sea"]) }) { $0?.keywords.count == 1 }
    }

    func testOlderBatchesKeepAFlag() async throws {
        try await assertOlderBatchesKeep("flag", change: { model, photo in
            model.requestSelectPhoto(photo.id)
            await self.waitUntil("the photo to open") { model.selectedPhotoID == photo.id }
            model.setFlagForSelectedPhoto(.pick)
        }) { $0?.flag == .pick }
    }

    func testOlderBatchesDoNotBringBackADeletedVirtualCopy() async throws {
        try await assertOlderBatchesKeep("deletion", change: { await $0.deleteVirtualCopy($1) }) { $0 == nil }
    }

    func testOlderBatchesKeepSyncedSettings() async throws {
        try await assertOlderBatchesKeep("synced edit badge", change: { model, photo in
            let source = try XCTUnwrap(model.photos.first { $0.id != photo.id })
            model.editor.open(photo: source, sourceURL: self.libraryRoot, adjustments: .neutral, isReadOnly: false)
            model.editor.setAdjustment(.vibrance, to: 30)
            _ = await model.syncSettings(groups: AdjustmentSyncGroup.all, sourceID: source.id, targetIDs: [photo.id])
        }) { $0?.hasEdits == true }
    }

    private func looseModel() async throws -> (LibraryViewModel, AppServices, LibraryFolder) {
        try seedPhotos(["A.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        model.minimumScanMergeInterval = .seconds(3_600)
        return (model, services, library)
    }

    func testARefusedScanShowsAnAlertAndStopsTheProgress() async throws {
        let (model, _, library) = try await looseModel()
        let photos = model.photos
        let manifestURL = FileSidecarRepository(libraryRootURL: library.rootURL).manifestURL
        try Data(#"{"schemaVersion": 99}"#.utf8).write(to: manifestURL)

        model.startScan()
        await waitUntil("the end of the refused scan") { model.scanProgress?.isFinished == true }

        XCTAssertNotNil(model.alert)
        XCTAssertEqual(model.photos, photos)
    }

    private func scanned(_ name: String, in library: LibraryFolder) -> PhotoAsset {
        PhotoAsset(
            id: PhotoID(), libraryID: library.id, relativePath: name,
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: name), metadata: RawMetadata(), status: .ready
        )
    }

    func testTheFirstBatchOfANewScanOrSourceDoesNotWait() async throws {
        let (model, _, library) = try await looseModel()
        model.receiveScanBatch([scanned("B.ARW", in: library)])
        model.startScan()
        model.receiveScanBatch([scanned("C.ARW", in: library)])
        XCTAssertEqual(model.photos.map(\.filename), ["A.ARW", "B.ARW", "C.ARW"])
        model.cancelScan()

        await model.selectForTesting(libraryID: nil)
        await model.selectForTesting(libraryID: library.id)
        model.receiveScanBatch([scanned("D.ARW", in: library)])
        XCTAssertEqual(model.photos.map(\.filename), ["A.ARW", "D.ARW"])
    }

    func testABatchDuringAReloadIsNotLost() async throws {
        let (model, services, library) = try await looseModel()
        // A write that holds the index keeps the reload in flight.
        let index = await services.libraryService.indexStore
        let held = expectation(description: "the index is held"), release = DispatchSemaphore(value: 0)
        index.setLibraryMutationHook { _ in
            held.fulfill()
            // The limit ends the wait if the test stops before it signals.
            _ = release.wait(timeout: .now() + 30)
            throw CancellationError()
        }
        held.assertForOverFulfill = false
        let write = DispatchGroup()
        defer {
            release.signal()
            index.setLibraryMutationHook(nil)
            write.wait()
        }
        DispatchQueue.global().async(group: write) { try? index.upsert(library: library) }
        await fulfillment(of: [held], timeout: 5)
        let reload = Task { await model.selectForTesting(libraryID: library.id) }
        await waitUntil("the reload to start") { model.reloadsInFlight == 1 }
        model.receiveScanBatch([scanned("B.ARW", in: library)])
        release.signal()
        await reload.value
        XCTAssertEqual(model.photos.map(\.filename), ["A.ARW", "B.ARW"])
        XCTAssertEqual(model.reloadsInFlight, 0)
    }

    func testAFailedReloadLeavesNoWaitingPhotosBehind() async throws {
        let (model, services, library) = try await looseModel()
        model.receiveScanBatch([scanned("B.ARW", in: library)])
        model.receiveScanBatch([scanned("C.ARW", in: library)])
        await services.libraryService.indexStore.close()
        await model.selectForTesting(libraryID: library.id)
        XCTAssertNotNil(model.alert)
        XCTAssertTrue(model.photos.isEmpty)
        model.cancelScan()
        XCTAssertTrue(model.photos.isEmpty)
    }

    func testNextPhotoMovesOnFromAPhotoThatWasStillWaiting() async throws {
        let (model, services, library) = try await looseModel()
        let first = scanned("D.ARW", in: library)
        let waiting = scanned("B.ARW", in: library), next = scanned("C.ARW", in: library)
        // A scan writes the index before it reports its photos, and the grid reads the index.
        try await services.libraryService.indexStore.upsert(photos: [first, waiting, next])
        model.sort = .filenameAscending
        model.receiveScanBatch([first])
        model.receiveScanBatch([waiting, next])
        XCTAssertEqual(model.photos.count, 2)
        await waitUntil("the scanned photos in the grid") { model.visiblePhotos.count == 4 }
        model.requestSelectPhoto(waiting.id)
        await waitUntil("the waiting photo") { model.selectedPhotoID == waiting.id }
        model.selectNextPhoto()
        await waitUntil("the photo after it") { model.selectedPhotoID == next.id }
    }

    func testAGridPhotoCanBeUsedBeforeItsBatchIsMerged() async throws {
        let (model, _, _) = try await startHeldScan(mergeInterval: .seconds(3_600))
        // A new query reads the index, which is ahead of the merged photos.
        model.sort = .filenameAscending
        await waitUntil("three scanned photos in the grid") { model.visiblePhotos.count == 3 }
        XCTAssertEqual(model.photos.count, 1)
        model.selectAllVisible()
        XCTAssertEqual(Set(model.curationTargets.map(\.id)), Set(model.visiblePhotos.map(\.id)))

        let merged = Set(model.photos.map(\.id))
        let waiting = try XCTUnwrap(model.visiblePhotos.first { !merged.contains($0.id) })
        model.requestSelectPhoto(waiting.id)
        await waitUntil("the photo to open") { model.editor.photo?.id == waiting.id }
        XCTAssertEqual(model.selectedPhoto?.id, waiting.id)
    }

    func testBatchesOfAnotherSourceStayOutOfTheOpenOne() async throws {
        let (model, _, _) = try await startHeldScan(indexedBefore: true, mergeInterval: .zero)
        let other = PhotoAsset(
            id: PhotoID(), libraryID: LibraryID(), relativePath: "Other.ARW",
            fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "other"),
            metadata: RawMetadata(), status: .ready
        )
        model.receiveScanBatch([other])
        model.cancelScan()
        XCTAssertFalse(model.photos.contains { $0.id == other.id })
    }
}

/// Reads metadata at once until told to hold, then blocks after `count` more files.
private final class HoldingDecoder: RawDecoding, @unchecked Sendable {
    let identifier = DecoderIdentifier(kind: "scan-refresh-test", version: "1")
    private let condition = NSCondition()
    private var remaining = Int.max

    func holdAfter(_ count: Int) { condition.withLock { remaining = count } }
    func release() {
        condition.withLock {
            remaining = .max
            condition.broadcast()
        }
    }

    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata {
        condition.withLock {
            while remaining == 0 { condition.wait() }
            remaining -= 1
        }
        return RawMetadata(pixelWidth: 64, pixelHeight: 48)
    }
    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        throw RawDecodingError.unsupportedFormat(path: request.url.path)
    }
}
