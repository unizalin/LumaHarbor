import Combine
import Foundation
import XCTest
@testable import EditorCore
import Localization
import PhotoLibraryCore

// MARK: - Fixtures (scoped to this file only)

/// `LibraryBrowserSessionTests.swift` already has a much larger
/// `FakeLibraryEnvironment`/`makeDependencies`/`makePhoto`/`makeFolder`/
/// `waitUntil` set, but every one of them is `private` to that file, and
/// that file isn't part of this task's file list to extend or make
/// internal. This file defines its own minimal subset scoped to exactly
/// what the five grid-flow scenarios below need (gated/scripted paging,
/// offline gating, and multi-page restoration) rather than the full surface
/// (add/relink/remove source, scan events) the other file's tests exercise.
/// Worth flagging in the Task 7 report as a fixture-duplication call, not a
/// silent extraction of shared test helpers.
private actor GridFlowFakeEnvironment {
    var sourcesResult: Result<[LibraryFolder], Error> = .success([])
    func setSourcesResult(_ result: Result<[LibraryFolder], Error>) { sourcesResult = result }
    func restoreSources() async throws -> [LibraryFolder] { try sourcesResult.get() }

    private(set) var fetchCalls: [(query: LibraryQuery, cursor: PhotoPageCursor?)] = []
    private var pagesBySignature: [String: [[PhotoAsset]]] = [:]
    private var isGated = false
    private var isGateOpen = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var gatedEntryCount = 0

    func setPages(for query: LibraryQuery, pages: [[PhotoAsset]]) {
        pagesBySignature[Self.signature(for: query)] = pages
    }

    func setGated(_ gated: Bool) { isGated = gated }

    /// Permanently opens the gate, matching the level-triggered
    /// `InspectionGate` pattern this codebase's tests already use.
    func openGate() {
        isGateOpen = true
        for waiter in gateWaiters { waiter.resume() }
        gateWaiters = []
    }

    var fetchCallCount: Int { fetchCalls.count }
    var fetchQueries: [LibraryQuery] { fetchCalls.map(\.query) }

    func fetchPage(_ query: LibraryQuery, _ cursor: PhotoPageCursor?, _ limit: Int) async throws -> PhotoPage {
        fetchCalls.append((query, cursor))
        if isGated, !isGateOpen {
            gatedEntryCount += 1
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gateWaiters.append(continuation)
            }
        }
        let signature = Self.signature(for: query)
        let pages = pagesBySignature[signature] ?? []
        let index: Int
        if let cursor {
            guard let matchIndex = pages.firstIndex(where: { $0.last?.id == cursor.photoID }) else {
                return PhotoPage(photos: [], nextCursor: nil)
            }
            index = matchIndex + 1
        } else {
            index = 0
        }
        guard index < pages.count else { return PhotoPage(photos: [], nextCursor: nil) }
        let batch = pages[index]
        let hasMore = index + 1 < pages.count
        let nextCursor: PhotoPageCursor? = (hasMore && !batch.isEmpty) ? PhotoPageCursor(photoID: batch.last!.id) : nil
        return PhotoPage(photos: batch, nextCursor: nextCursor)
    }

    private static func signature(for query: LibraryQuery) -> String {
        "\(query.scope)|\(query.filenameSearch ?? "")|\(query.sort)"
    }

    private(set) var resolveOpenAssetCalls: [PhotoID] = []
    private var resolveResults: [PhotoID: Result<LibraryOpenAsset, Error>] = [:]

    func setResolveResult(for photoID: PhotoID, _ result: Result<LibraryOpenAsset, Error>) {
        resolveResults[photoID] = result
    }

    func resolveOpenAsset(_ photoID: PhotoID) throws -> LibraryOpenAsset {
        resolveOpenAssetCalls.append(photoID)
        guard let result = resolveResults[photoID] else { throw GridFlowFixtureError.unconfigured }
        return try result.get()
    }
}

private enum GridFlowFixtureError: Error { case unconfigured }

private func makeGridFlowDependencies(_ environment: GridFlowFakeEnvironment) -> LibraryBrowserDependencies {
    LibraryBrowserDependencies(
        restoreSources: { try await environment.restoreSources() },
        fetchPage: { query, cursor, limit in try await environment.fetchPage(query, cursor, limit) },
        childDirectories: { _, _ in [] },
        addSource: { _, _, _ in throw GridFlowFixtureError.unconfigured },
        relinkSource: { _, _ in throw GridFlowFixtureError.unconfigured },
        runScan: { _, _ in },
        removeSource: { _ in },
        resolveOpenAsset: { photoID in try await environment.resolveOpenAsset(photoID) }
    )
}

private func makeGridFlowPhoto(
    id: PhotoID = PhotoID(),
    libraryID: LibraryID,
    name: String = "IMG_0001.ARW"
) -> PhotoAsset {
    PhotoAsset(
        id: id,
        libraryID: libraryID,
        relativePath: name,
        fingerprint: FileFingerprint(fileSize: 1_024, edgeDigest: UUID().uuidString),
        status: .ready,
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
}

private func makeGridFlowFolder(
    id: LibraryID = LibraryID(),
    name: String = "Source",
    connectionState: LibraryConnectionState = .ready
) -> LibraryFolder {
    LibraryFolder(
        id: id,
        displayName: name,
        rootURL: URL(fileURLWithPath: "/tmp/\(name)", isDirectory: true),
        connectionState: connectionState
    )
}

private func waitUntilGridFlow(
    timeout: TimeInterval = 3,
    _ condition: @MainActor () -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Timed out waiting for condition")
}

private func waitUntilGridFlowAsync(
    timeout: TimeInterval = 3,
    _ condition: () async -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Timed out waiting for condition")
}

// MARK: - Tests

/// Task 7's own contract tests over `LibraryBrowserSession`: the two small
/// grid-support additions this task makes (`folder(for:)`,
/// `isSortFixedByScope`), plus the five scenarios the task brief calls out
/// by name -- near-end prefetch, a rapid scope/search/sort burst, editor
/// return restoring by `PhotoID`, a missing anchor falling back to page
/// one, and an offline selection's alert. Most of the underlying guarantees
/// already exist and are covered from a different angle in
/// `LibraryBrowserSessionTests.swift`; these tests exercise them the way
/// `PadLibraryGrid`/`PadThumbnailCell` actually call this session, so they
/// double as a regression contract for that UI layer, which has no test
/// target of its own that `swift test` can compile.
@MainActor
final class LibraryBrowserGridFlowTests: XCTestCase {

    func testProgressivePageFetcherRunsOffTheMainThread() async throws {
        let source = LibraryID()
        let photo = makeGridFlowPhoto(libraryID: source)
        let engine = LibraryQueryEngine { _, _, _ in
            XCTAssertFalse(Thread.isMainThread)
            return PhotoPage(photos: [photo], nextCursor: nil)
        }

        engine.refreshSource(source)
        try await waitUntilGridFlow { engine.photos.map(\.id) == [photo.id] }
    }

    func testKeptRunPublishesThenRefreshesOnceWithSelectionAndGridReturn() async throws {
        let environment = GridFlowFakeEnvironment()
        let source = LibraryID()
        let query = LibraryQuery(scope: .source(source), sort: .captureDateDescending)
        let old = makeGridFlowPhoto(libraryID: source, name: "old.ARW")
        let new = makeGridFlowPhoto(libraryID: source, name: "new.ARW")
        await environment.setPages(for: query, pages: [[old]])
        let gate = GridFlowFakeEnvironment()
        await gate.setGated(true)
        let engine = LibraryQueryEngine { query, cursor, limit in
            // Hold the page after it was read, so it is out of date once released.
            let page = try await environment.fetchPage(query, cursor, limit)
            _ = try await gate.fetchPage(query, cursor, limit)
            return page
        }
        var published: [[PhotoID]] = []
        let observation = engine.$photos.dropFirst().sink { photos in
            published.append(photos.map(\.id))
        }
        defer { observation.cancel() }

        engine.refreshSource(source)
        try await waitUntilGridFlowAsync { await gate.gatedEntryCount == 1 }
        engine.selectAllPhotos()
        engine.returnToGrid(at: new.id)
        for _ in 0..<3 { engine.refreshSource(source, keepingCurrentRun: true) }
        await environment.setPages(for: query, pages: [[old, new]])
        await gate.openGate()

        try await waitUntilGridFlow { engine.photos.map(\.id) == [old.id, new.id] }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(published, [[old.id], [old.id, new.id]])
        let queries = await environment.fetchCallCount
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(engine.selectedPhotoIDs, [old.id])
        XCTAssertEqual(engine.pendingScrollAnchor, new.id)
    }

    func testQueuedSelectionSurvivesAKeptRunThatFails() async throws {
        let source = LibraryID()
        let photo = makeGridFlowPhoto(libraryID: source)
        let gate = GridFlowFakeEnvironment()
        await gate.setGated(true)
        let engine = LibraryQueryEngine { query, cursor, limit in
            let isFirst = await gate.fetchCallCount == 0
            _ = try await gate.fetchPage(query, cursor, limit)
            if isFirst { throw GridFlowFixtureError.unconfigured }
            return PhotoPage(photos: [photo], nextCursor: nil)
        }
        engine.refreshSource(source)
        try await waitUntilGridFlowAsync { await gate.gatedEntryCount == 1 }
        engine.selectAllPhotos()
        engine.refreshSource(source, keepingCurrentRun: true)
        await gate.openGate()

        try await waitUntilGridFlow { engine.photos.map(\.id) == [photo.id] }
        XCTAssertEqual(engine.selectedPhotoIDs, [photo.id])
    }

    func testOrdinaryRefreshStillReplacesTheRunningQuery() async throws {
        let environment = GridFlowFakeEnvironment()
        let source = LibraryID()
        let photo = makeGridFlowPhoto(libraryID: source)
        await environment.setPages(for: LibraryQuery(scope: .source(source), sort: .captureDateDescending), pages: [[photo]])
        await environment.setGated(true)
        let engine = LibraryQueryEngine { query, cursor, limit in
            try await environment.fetchPage(query, cursor, limit)
        }
        engine.refreshSource(source)
        try await waitUntilGridFlowAsync { await environment.fetchCallCount == 1 }
        engine.refreshSource(source, keepingCurrentRun: true)
        engine.refreshSource(source)
        try await waitUntilGridFlowAsync { await environment.fetchCallCount == 2 }
        await environment.openGate()
        try await waitUntilGridFlow { engine.photos.map(\.id) == [photo.id] }
    }

    func testRefreshingDifferentSourcePublishesItsFirstPageWhilePaging() async throws {
        let environment = GridFlowFakeEnvironment()
        let source = LibraryID()
        let other = LibraryID()
        let firstPage = (0..<200).map { makeGridFlowPhoto(libraryID: other, name: "\($0).ARW") }
        let lastPhoto = makeGridFlowPhoto(libraryID: other, name: "last.ARW")
        let original = makeGridFlowPhoto(libraryID: source)
        let secondPageStarted = expectation(description: "second page requested")
        await environment.setPages(for: LibraryQuery(scope: .source(source), sort: .captureDateDescending), pages: [[original]])
        await environment.setPages(for: LibraryQuery(scope: .source(other), sort: .captureDateDescending), pages: [firstPage, [lastPhoto]])
        let engine = LibraryQueryEngine { query, cursor, limit in
            if cursor != nil {
                await environment.setGated(true)
                secondPageStarted.fulfill()
            }
            return try await environment.fetchPage(query, cursor, limit)
        }

        engine.refreshSource(source)
        try await waitUntilGridFlow { engine.photos.map(\.id) == [original.id] }
        engine.refreshSource(other)
        await fulfillment(of: [secondPageStarted], timeout: 2)
        XCTAssertEqual(engine.photos.map(\.id), firstPage.map(\.id))
        await environment.openGate()
        try await waitUntilGridFlow { engine.photos.last?.id == lastPhoto.id }
    }

    func testRefreshingDifferentSourceDropsQueuedSelectionAndGridReturn() async throws {
        let environment = GridFlowFakeEnvironment()
        let source = LibraryID()
        let other = LibraryID()
        let firstPage = (0..<200).map { makeGridFlowPhoto(libraryID: source, name: "\($0).ARW") }
        let original = makeGridFlowPhoto(libraryID: source, name: "moved.ARW")
        let moved = makeGridFlowPhoto(id: original.id, libraryID: other, name: original.relativePath)
        await environment.setPages(for: LibraryQuery(scope: .source(source), sort: .captureDateDescending), pages: [firstPage, [original]])
        await environment.setPages(for: LibraryQuery(scope: .source(other), sort: .captureDateDescending), pages: [[moved]])
        let engine = LibraryQueryEngine { query, cursor, limit in
            try await environment.fetchPage(query, cursor, limit)
        }
        let observation = engine.$photos.first(where: { $0.count == firstPage.count }).sink { _ in
            engine.selectAllPhotos()
            engine.returnToGrid(at: original.id)
            engine.refreshSource(other)
        }
        defer { observation.cancel() }

        engine.refreshSource(source)
        try await waitUntilGridFlow { engine.photos.map(\.id) == [moved.id] }
        XCTAssertTrue(engine.selectedPhotoIDs.isEmpty)
        XCTAssertNil(engine.pendingScrollAnchor)
    }

    func testInvalidationCancelsNextPageStartedByRestorationSubscriber() async throws {
        let environment = GridFlowFakeEnvironment()
        let source = LibraryID()
        let query = LibraryQuery(scope: .source(source), sort: .captureDateDescending)
        let anchor = makeGridFlowPhoto(libraryID: source)
        let next = makeGridFlowPhoto(libraryID: source)
        let started = expectation(description: "next page requested")
        let cancelled = expectation(description: "next page cancelled")
        await environment.setPages(for: query, pages: [[anchor], [next]])
        let engine = LibraryQueryEngine(paging: .windowed) { query, cursor, limit in
            guard cursor != nil else { return try await environment.fetchPage(query, cursor, limit) }
            await environment.setGated(true)
            return try await withTaskCancellationHandler {
                started.fulfill()
                return try await environment.fetchPage(query, cursor, limit)
            } onCancel: {
                cancelled.fulfill()
            }
        }
        let observation = engine.$pendingScrollAnchor.compactMap { $0 }.first().sink { _ in
            engine.loadNextPage()
        }
        defer { observation.cancel() }

        engine.restoreGridPosition(GridRestorationState(query: query, anchorPhotoID: anchor.id))
        await fulfillment(of: [started], timeout: 2)
        engine.reload()
        await fulfillment(of: [cancelled], timeout: 2)
        await environment.openGate()
        try await waitUntilGridFlow { engine.loadState == .loaded }
        XCTAssertEqual(engine.photos.map(\.id), [anchor.id])
    }

    // MARK: 1. folder(for:) -- grid/cell source lookup (new, Task 7)

    func testFolderForReturnsTheMatchingSourceOrNilForAppStorage() async throws {
        let environment = GridFlowFakeEnvironment()
        let sourceID = LibraryID()
        let folder = makeGridFlowFolder(id: sourceID, name: "Trip")
        await environment.setSourcesResult(.success([folder]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }

        XCTAssertEqual(session.folder(for: sourceID)?.id, sourceID)
        XCTAssertNil(session.folder(for: .appStorage), "the synthetic App Copies library never appears in sources")
    }

    func testASourceThatComesBackIsShownAsConnected() async throws {
        let environment = GridFlowFakeEnvironment()
        let sourceID = LibraryID()
        var folder = makeGridFlowFolder(id: sourceID, name: "Trip")
        folder.connectionState = .offline
        await environment.setSourcesResult(.success([folder]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        folder.connectionState = .ready
        let returned = [folder, makeGridFlowFolder(id: LibraryID(), name: "Removed meanwhile")]
        var dependencies = makeGridFlowDependencies(environment)
        dependencies.reconnectReturnedSources = { returned }

        let session = LibraryBrowserSession(dependencies: dependencies)
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }
        XCTAssertEqual(session.sources.map(\.connectionState), [.offline])
        await session.reconnectReturnedSources()
        XCTAssertEqual(session.sources.map(\.id), [sourceID])
        XCTAssertEqual(session.sources.map(\.connectionState), [.ready])
    }

    func testASourceThatComesBackDuringTheStartIsShownAsConnected() async throws {
        let environment = GridFlowFakeEnvironment()
        var folder = makeGridFlowFolder(id: LibraryID(), name: "Trip")
        folder.connectionState = .offline
        let offline = folder
        folder.connectionState = .ready
        let returned = folder
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        var dependencies = makeGridFlowDependencies(environment)
        dependencies.restoreSources = {
            try await Task.sleep(for: .milliseconds(100))
            return [offline]
        }
        dependencies.reconnectReturnedSources = { [returned] }

        let session = LibraryBrowserSession(dependencies: dependencies)
        session.start()
        await session.reconnectReturnedSources()
        XCTAssertEqual(session.sources.map(\.connectionState), [.ready])
    }

    // MARK: 2. isSortFixedByScope (new, Task 7)

    func testIsSortFixedByScopeIsTrueOnlyForRecentlyEdited() async throws {
        let environment = GridFlowFakeEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: LibraryQuery(scope: .recentlyEdited, sort: .captureDateDescending), pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }
        XCTAssertFalse(session.isSortFixedByScope)

        session.select(.smart(.recentlyEdited))
        try await waitUntilGridFlow { session.selection == .smart(.recentlyEdited) && session.loadState == .loaded }
        XCTAssertTrue(session.isSortFixedByScope)
    }

    // MARK: 3. Near-end sentinel prefetch (brief Step 1 / Step 2)

    func testNearEndSentinelLoadsExactlyOneNextPage() async throws {
        let environment = GridFlowFakeEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let pageOne = (0..<LibraryQueryEngine.windowPageSize).map { makeGridFlowPhoto(libraryID: sourceID, name: "p1-\($0).ARW") }
        let pageTwo = [makeGridFlowPhoto(libraryID: sourceID, name: "p2.ARW")]
        await environment.setPages(for: query, pages: [pageOne, pageTwo])

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }

        // Simulate the grid's own "last 20 visible items" trigger firing
        // once per cell as the user scrolls near the end of page one --
        // exactly the burst `PadLibraryGrid`'s per-cell `onAppear` produces.
        for _ in (session.photos.count - 20)..<session.photos.count {
            session.loadNextPage()
        }
        try await waitUntilGridFlow { session.photos.count == pageOne.count + pageTwo.count }

        let fetchCount = await environment.fetchCallCount
        XCTAssertEqual(fetchCount, 2, "a burst of near-end sentinel calls must still only fetch page two once")
    }

    // MARK: 4. Rapid scope/search/sort burst shows only the final generation

    func testRapidScopeSearchAndSortChangesShowOnlyTheFinalGeneration() async throws {
        let environment = GridFlowFakeEnvironment()
        let sourceA = LibraryID()
        let sourceB = LibraryID()
        await environment.setSourcesResult(.success([makeGridFlowFolder(id: sourceA), makeGridFlowFolder(id: sourceB)]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setGated(true)

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlowAsync { await environment.gatedEntryCount >= 1 }

        // A rapid burst -- scope, then sort, then a search -- all before the
        // very first (startup) fetch has even resolved.
        session.select(.source(sourceA))
        session.setSort(.filenameAscending)
        session.select(.source(sourceB))
        session.updateSearchText("final")

        let finalQuery = LibraryQuery(scope: .source(sourceB), filenameSearch: "final", sort: .filenameAscending)
        let finalPhoto = makeGridFlowPhoto(libraryID: sourceB, name: "final-match.ARW")
        await environment.setPages(for: finalQuery, pages: [[finalPhoto]])

        await environment.openGate()
        try await waitUntilGridFlow(timeout: 3) { session.photos.map(\.id) == [finalPhoto.id] }

        XCTAssertEqual(session.selection, .source(sourceB), "only the final scope of the burst must be showing")
        XCTAssertEqual(session.sort, .filenameAscending, "only the final sort of the burst must be showing")
        XCTAssertEqual(session.searchText, "final", "only the final search text of the burst must be showing")
        XCTAssertEqual(session.loadState, .loaded)
    }

    // MARK: 5. Editor return restores by PhotoID

    func testEditorReturnRestoresByPhotoIDAcrossPages() async throws {
        let environment = GridFlowFakeEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let pageOne = [makeGridFlowPhoto(libraryID: sourceID, name: "p1.ARW")]
        let anchorPhoto = makeGridFlowPhoto(libraryID: sourceID, name: "anchor.ARW")
        let pageTwo = [anchorPhoto]
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: query, pages: [pageOne, pageTwo])
        await environment.setResolveResult(
            for: anchorPhoto.id,
            .success(.external(url: URL(fileURLWithPath: "/tmp/anchor.ARW"), scopeURL: URL(fileURLWithPath: "/tmp", isDirectory: true), sourceKind: .externalFolder))
        )

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }
        session.select(.source(sourceID))
        try await waitUntilGridFlow { session.photos.map(\.id) == pageOne.map(\.id) }

        // The grid's own near-end prefetch would have paged this in before
        // the user ever reached the anchor on page two.
        session.loadNextPage()
        try await waitUntilGridFlow { session.photos.map(\.id) == (pageOne + pageTwo).map(\.id) }

        _ = await session.openAsset(for: anchorPhoto)
        XCTAssertEqual(session.restorationAnchor?.anchorPhotoID, anchorPhoto.id)

        // Simulate returning from the editor: the grid resets to a
        // different scope, then restores.
        session.select(.smart(.all))
        try await waitUntilGridFlow { session.loadState == .loaded }

        session.restoreGridPosition()
        try await waitUntilGridFlow { session.photos.contains { $0.id == anchorPhoto.id } }

        XCTAssertEqual(session.selection, .source(sourceID))
        XCTAssertTrue(
            session.photos.contains { $0.id == anchorPhoto.id },
            "restoration must land on the exact PhotoID that was open, not just page one"
        )
    }

    /// Codex pre-landing review, Task 7 round, finding 2 (P1, blocking):
    /// `restoreGridPosition()` re-fetches the right page, but nothing
    /// previously told the grid to actually scroll to the anchor -- data
    /// loaded silently is not the same as the view landing on the exact
    /// photo the user had open. `pendingScrollAnchor` is the session-side
    /// signal a view consumes to do that; this proves it's set to exactly
    /// the anchor `PhotoID` once (and only once) that photo is actually
    /// present in `photos`.
    func testRestoreGridPositionSetsThePendingScrollAnchorOnceTheAnchorPageLoads() async throws {
        let environment = GridFlowFakeEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let pageOne = [makeGridFlowPhoto(libraryID: sourceID, name: "p1.ARW")]
        let anchorPhoto = makeGridFlowPhoto(libraryID: sourceID, name: "anchor.ARW")
        let pageTwo = [anchorPhoto]
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: query, pages: [pageOne, pageTwo])
        await environment.setResolveResult(
            for: anchorPhoto.id,
            .success(.external(url: URL(fileURLWithPath: "/tmp/anchor.ARW"), scopeURL: URL(fileURLWithPath: "/tmp", isDirectory: true), sourceKind: .externalFolder))
        )

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }
        session.select(.source(sourceID))
        try await waitUntilGridFlow { session.photos.map(\.id) == pageOne.map(\.id) }
        XCTAssertNil(session.pendingScrollAnchor, "nothing pending before any restoration has ever run")

        _ = await session.openAsset(for: anchorPhoto)
        session.select(.smart(.all))
        try await waitUntilGridFlow { session.loadState == .loaded }
        XCTAssertNil(session.pendingScrollAnchor, "an ordinary select(_:) must never set a pending scroll anchor")

        session.restoreGridPosition()
        try await waitUntilGridFlow { session.pendingScrollAnchor == anchorPhoto.id }

        // By the time `pendingScrollAnchor` is set, the anchor must already
        // be present in `photos` -- a view must never have to guess whether
        // it's safe to scroll yet.
        XCTAssertTrue(session.photos.contains { $0.id == anchorPhoto.id })

        session.acknowledgeScrollToAnchor()
        XCTAssertNil(session.pendingScrollAnchor, "acknowledging must clear it so a later, unrelated photos change never re-triggers the same scroll")

        // Paging further afterward must not resurrect a cleared anchor.
        session.loadNextPage()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(session.pendingScrollAnchor)
    }

    /// Same finding: when the anchor can't be found at all (falls back to a
    /// fresh page one), there is nothing to scroll to -- `pendingScrollAnchor`
    /// must never be set in that case.
    func testMissingAnchorNeverSetsAPendingScrollAnchor() async throws {
        let environment = GridFlowFakeEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let onlyPhoto = makeGridFlowPhoto(libraryID: sourceID, name: "only.ARW")
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: query, pages: [[onlyPhoto]])
        await environment.setResolveResult(
            for: onlyPhoto.id,
            .success(.external(url: URL(fileURLWithPath: "/tmp/only.ARW"), scopeURL: URL(fileURLWithPath: "/tmp", isDirectory: true), sourceKind: .externalFolder))
        )

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }
        session.select(.source(sourceID))
        try await waitUntilGridFlow { session.photos.map(\.id) == [onlyPhoto.id] }
        _ = await session.openAsset(for: onlyPhoto)

        let replacementPhoto = makeGridFlowPhoto(libraryID: sourceID, name: "different.ARW")
        await environment.setPages(for: query, pages: [[replacementPhoto]])
        session.select(.smart(.all))
        try await waitUntilGridFlow { session.loadState == .loaded }

        session.restoreGridPosition()
        try await waitUntilGridFlow { session.loadState == .loaded && !session.photos.isEmpty }

        XCTAssertNil(session.pendingScrollAnchor, "a missing anchor falling back to page one must never claim a scroll target")
    }

    /// Same finding: a query change that happens to arrive while a pending
    /// scroll anchor hasn't been consumed yet must not leave a stale anchor
    /// ID sitting there for an unrelated later scope/search/sort.
    func testStartingANewQueryClearsAnyUnconsumedPendingScrollAnchor() async throws {
        let environment = GridFlowFakeEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let anchorPhoto = makeGridFlowPhoto(libraryID: sourceID, name: "anchor.ARW")
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: query, pages: [[anchorPhoto]])
        await environment.setResolveResult(
            for: anchorPhoto.id,
            .success(.external(url: URL(fileURLWithPath: "/tmp/anchor.ARW"), scopeURL: URL(fileURLWithPath: "/tmp", isDirectory: true), sourceKind: .externalFolder))
        )

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }
        session.select(.source(sourceID))
        try await waitUntilGridFlow { session.photos.map(\.id) == [anchorPhoto.id] }
        _ = await session.openAsset(for: anchorPhoto)
        session.select(.smart(.all))
        try await waitUntilGridFlow { session.loadState == .loaded }

        session.restoreGridPosition()
        try await waitUntilGridFlow { session.pendingScrollAnchor == anchorPhoto.id }

        // The view never got a chance to acknowledge it -- the user
        // immediately picks a different scope instead.
        let otherSourceID = LibraryID()
        await environment.setPages(for: LibraryQuery(scope: .source(otherSourceID), sort: .captureDateDescending), pages: [[]])
        session.select(.source(otherSourceID))
        try await waitUntilGridFlow { session.selection == .source(otherSourceID) }

        XCTAssertNil(session.pendingScrollAnchor, "an unrelated new query must never leave a stale scroll anchor behind")
    }

    // MARK: 6. Missing anchor falls back to page one

    func testMissingAnchorFallsBackToPageOne() async throws {
        let environment = GridFlowFakeEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let onlyPhoto = makeGridFlowPhoto(libraryID: sourceID, name: "only.ARW")
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: query, pages: [[onlyPhoto]])
        await environment.setResolveResult(
            for: onlyPhoto.id,
            .success(.external(url: URL(fileURLWithPath: "/tmp/only.ARW"), scopeURL: URL(fileURLWithPath: "/tmp", isDirectory: true), sourceKind: .externalFolder))
        )

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }
        session.select(.source(sourceID))
        try await waitUntilGridFlow { session.photos.map(\.id) == [onlyPhoto.id] }
        _ = await session.openAsset(for: onlyPhoto)

        // The anchor photo is gone from the index by the time the editor
        // closes (removed, moved out of scope, or a rescan pruned it).
        let replacementPhoto = makeGridFlowPhoto(libraryID: sourceID, name: "different.ARW")
        await environment.setPages(for: query, pages: [[replacementPhoto]])
        session.select(.smart(.all))
        try await waitUntilGridFlow { session.loadState == .loaded }

        session.restoreGridPosition()
        try await waitUntilGridFlow { session.loadState == .loaded && !session.photos.isEmpty }

        XCTAssertEqual(
            session.photos.map(\.id), [replacementPhoto.id],
            "a missing anchor must fall back to a fresh page one of the same query"
        )
        if case .failed = session.loadState {
            XCTFail("a missing anchor must never surface as an error")
        }
    }

    // MARK: 7. Offline selection returns a localized, actionable alert instead of opening

    func testOfflineSelectionReturnsLocalizedActionableAlertInsteadOfOpening() async throws {
        let environment = GridFlowFakeEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeGridFlowFolder(id: sourceID, connectionState: .offline)]))
        let photo = makeGridFlowPhoto(libraryID: sourceID)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[photo]])

        let session = LibraryBrowserSession(dependencies: makeGridFlowDependencies(environment))
        session.start()
        try await waitUntilGridFlow { session.loadState == .loaded }

        let result = await session.openAsset(for: photo)

        XCTAssertNil(result, "an offline source must never actually open")
        let alert = try XCTUnwrap(session.alert, "an offline selection must surface a localized, actionable alert")
        XCTAssertFalse(alert.title.isEmpty)
        XCTAssertNotNil(alert.nextStep, "the alert must give the user an actionable next step, not just a bare failure")
        XCTAssertEqual(alert.nextStep, L10n.t("Reconnect the source, then try again."))
        let calls = await environment.resolveOpenAssetCalls
        XCTAssertTrue(calls.isEmpty, "an offline source must never even attempt to resolve the asset")
    }
}
