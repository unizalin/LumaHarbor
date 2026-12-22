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
            await MainActor.run { model.scanProgress?.indexedCount == count }
        }
    }

    private func waitUntil(_ description: String, _ condition: @escaping @MainActor () -> Bool) async {
        await waitUntilAppCondition(description) { await MainActor.run { condition() } }
    }

    func testAClearedFilterShowsItsResultWhileTheScanKeepsRefreshing() async throws {
        let gate = AsyncGate()
        defer { Task { await gate.open() } }
        let (model, _, _) = try await startHeldScan(
            indexedBefore: true, mergeInterval: .zero,
            fetch: { index, query, cursor, limit in
                if query.rating == nil, query.sort == .filenameAscending { await gate.enter() }
                return try index.page(matching: query, after: cursor, limit: limit)
            },
            beforeScan: { model in
                model.sort = .filenameDescending
                model.ratingFilter = .exact(5)
                await self.waitUntil("the empty filter result") { model.visiblePhotos.isEmpty }
                model.sort = .filenameAscending
                model.ratingFilter = nil
                await self.waitUntilAppCondition("the cleared filter's query") { await gate.enteredCount == 1 }
            }
        )
        // The merges behind these three batches must not start the query again.
        await waitUntil("every batch to be merged") { model.photos.count == 4 }
        try await Task.sleep(for: .milliseconds(100))
        let started = await gate.enteredCount
        XCTAssertEqual(started, 1)

        await gate.open()
        await waitUntil("the cleared filter's result during the scan") { model.visiblePhotos.count == 4 }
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
