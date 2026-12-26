import Foundation
import XCTest
@testable import EditorCore
import Localization
import PhotoLibraryCore

// MARK: - Fakes

/// A configurable, in-memory stand-in for every `LibraryBrowserDependencies`
/// closure. An actor so it's safe to call from `LibraryBrowserSession`'s
/// off-main-actor `Task`s while still being freely inspectable from a
/// test's `await`-driven assertions.
private actor FakeLibraryEnvironment {
    // MARK: Sources

    var sourcesResult: Result<[LibraryFolder], Error> = .success([])
    private(set) var addSourceCalls: [(url: URL, sourceKind: LibrarySourceKind, confirmedID: LibraryID?)] = []
    var addSourceResult: Result<LibraryFolder, Error> = .failure(FakeEnvironmentError.unconfigured)
    private(set) var relinkCalls: [(libraryID: LibraryID, url: URL)] = []
    var relinkResult: Result<LibraryFolder, Error> = .failure(FakeEnvironmentError.unconfigured)
    private(set) var removeCalls: [LibraryID] = []
    var removeError: Error?

    func setSourcesResult(_ result: Result<[LibraryFolder], Error>) { sourcesResult = result }
    func setAddSourceResult(_ result: Result<LibraryFolder, Error>) { addSourceResult = result }
    func setRelinkResult(_ result: Result<LibraryFolder, Error>) { relinkResult = result }
    func setRemoveError(_ error: Error?) { removeError = error }

    /// A separate gate from `fetchPage`'s (below) so a test can hold
    /// `restoreSources()` open independently of any page fetch.
    private var isRestoreSourcesGated = false
    private var isRestoreSourcesGateOpen = false
    private var restoreSourcesGateWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var restoreSourcesEntryCount = 0

    func setRestoreSourcesGated(_ gated: Bool) { isRestoreSourcesGated = gated }

    func openRestoreSourcesGate() {
        isRestoreSourcesGateOpen = true
        for waiter in restoreSourcesGateWaiters { waiter.resume() }
        restoreSourcesGateWaiters = []
    }

    func restoreSources() async throws -> [LibraryFolder] {
        if isRestoreSourcesGated, !isRestoreSourcesGateOpen {
            restoreSourcesEntryCount += 1
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                restoreSourcesGateWaiters.append(continuation)
            }
        }
        return try sourcesResult.get()
    }

    /// Gates for `addSource`/`relinkSource`/`removeSource`, each mirroring
    /// `restoreSources`'s own gate above -- a test opens the matching gate
    /// once it has observed the in-flight `operationState` it's asserting
    /// on.
    private var isAddSourceGated = false
    private var isAddSourceGateOpen = false
    private var addSourceGateWaiters: [CheckedContinuation<Void, Never>] = []

    func setAddSourceGated(_ gated: Bool) { isAddSourceGated = gated }

    func openAddSourceGate() {
        isAddSourceGateOpen = true
        for waiter in addSourceGateWaiters { waiter.resume() }
        addSourceGateWaiters = []
    }

    func addSource(_ url: URL, _ sourceKind: LibrarySourceKind, _ confirmedID: LibraryID?) async throws -> LibraryFolder {
        addSourceCalls.append((url, sourceKind, confirmedID))
        if isAddSourceGated, !isAddSourceGateOpen {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                addSourceGateWaiters.append(continuation)
            }
        }
        return try addSourceResult.get()
    }

    private var isRelinkGated = false
    private var isRelinkGateOpen = false
    private var relinkGateWaiters: [CheckedContinuation<Void, Never>] = []

    func setRelinkGated(_ gated: Bool) { isRelinkGated = gated }

    func openRelinkGate() {
        isRelinkGateOpen = true
        for waiter in relinkGateWaiters { waiter.resume() }
        relinkGateWaiters = []
    }

    func relinkSource(_ libraryID: LibraryID, _ url: URL) async throws -> LibraryFolder {
        relinkCalls.append((libraryID, url))
        if isRelinkGated, !isRelinkGateOpen {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                relinkGateWaiters.append(continuation)
            }
        }
        return try relinkResult.get()
    }

    private var isRemoveGated = false
    private var isRemoveGateOpen = false
    private var removeGateWaiters: [CheckedContinuation<Void, Never>] = []

    func setRemoveGated(_ gated: Bool) { isRemoveGated = gated }

    func openRemoveGate() {
        isRemoveGateOpen = true
        for waiter in removeGateWaiters { waiter.resume() }
        removeGateWaiters = []
    }

    func removeSource(_ libraryID: LibraryID) async throws {
        removeCalls.append(libraryID)
        if isRemoveGated, !isRemoveGateOpen {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                removeGateWaiters.append(continuation)
            }
        }
        if let removeError { throw removeError }
    }

    // MARK: Paging

    /// Every `fetchPage` call this environment has actually seen, in order,
    /// query paired with the exact `cursor` it was called with -- so a test
    /// can assert not just *which* query was fetched but whether it was
    /// correctly paired with a `nil` (first-page) cursor or a specific
    /// prior page's cursor, never one query's cursor handed in alongside a
    /// *different* query's scope/search/sort.
    private(set) var fetchCalls: [(query: LibraryQuery, cursor: PhotoPageCursor?)] = []
    /// Scripted pages, keyed by a query's own string description (stable
    /// and distinct per distinct scope/search/sort/filter combination). Which page
    /// a call serves is decided by the `cursor` it passes, exactly like the
    /// real index -- not by how many times that signature has been queried.
    private var pagesBySignature: [String: [[PhotoAsset]]] = [:]
    var fetchError: Error?
    private var isGated = false
    private var isGateOpen = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var gatedEntryCount = 0

    func setPages(for query: LibraryQuery, pages: [[PhotoAsset]]) {
        pagesBySignature[Self.signature(for: query)] = pages
    }

    func setFetchError(_ error: Error?) { fetchError = error }

    func setGated(_ gated: Bool) { isGated = gated }

    /// Permanently opens the gate -- every already-waiting and every future
    /// call proceeds immediately from then on, matching the level-triggered
    /// `InspectionGate` pattern already used elsewhere in this codebase's
    /// tests.
    func openGate() {
        isGateOpen = true
        for waiter in gateWaiters { waiter.resume() }
        gateWaiters = []
    }

    var fetchQueries: [LibraryQuery] { fetchCalls.map(\.query) }
    var fetchCallCount: Int { fetchCalls.count }

    func fetchPage(_ query: LibraryQuery, _ cursor: PhotoPageCursor?, _ limit: Int) async throws -> PhotoPage {
        fetchCalls.append((query, cursor))
        if isGated, !isGateOpen {
            gatedEntryCount += 1
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gateWaiters.append(continuation)
            }
        }
        if let fetchError {
            self.fetchError = nil
            throw fetchError
        }
        let signature = Self.signature(for: query)
        let pages = pagesBySignature[signature] ?? []
        // Keyed by the cursor itself, like the real
        // `PhotoIndexStore.page(matching:after:limit:)` -- never a running
        // "how many times has this signature been queried" counter, which
        // would wrongly treat a *repeated* query against the same
        // scope/search/sort (a sort round-trip, a restoration re-query) as
        // continuing pagination instead of correctly restarting at page one.
        // A page also ends at `limit`, so one long page acts like the real index.
        let all = pages.flatMap { $0 }
        var start = 0
        if let cursor {
            guard let place = all.firstIndex(where: { $0.id == cursor.photoID }) else {
                return PhotoPage(photos: [], nextCursor: nil)
            }
            start = place + 1
        }
        var pageEnd = 0
        for page in pages where pageEnd <= start { pageEnd += page.count }
        guard start < pageEnd else {
            return PhotoPage(photos: [], nextCursor: nil)
        }
        let batch = Array(all[start..<min(pageEnd, start + limit)])
        let hasMore = start + batch.count < all.count
        let nextCursor = hasMore ? PhotoPageCursor(photoID: batch.last!.id) : nil
        return PhotoPage(photos: batch, nextCursor: nextCursor)
    }

    private static func signature(for query: LibraryQuery) -> String {
        String(describing: query)
    }

    // MARK: Child directories

    var childDirectoriesResult: Result<[LibraryDirectoryNode], Error> = .success([])
    func setChildDirectoriesResult(_ result: Result<[LibraryDirectoryNode], Error>) { childDirectoriesResult = result }
    func childDirectories(_ libraryID: LibraryID, _ parent: String) throws -> [LibraryDirectoryNode] {
        try childDirectoriesResult.get()
    }

    // MARK: Scanning

    private(set) var runScanCalls: [LibraryID] = []
    private var scanScripts: [LibraryID: [LibraryScanEvent]] = [:]

    func setScanScript(for libraryID: LibraryID, events: [LibraryScanEvent]) {
        scanScripts[libraryID] = events
    }

    /// Suspends before any scripted event is delivered -- a test can
    /// observe the session's `operationState` while a scan is stuck here,
    /// then open the gate to let the scripted events (including
    /// `.finished`) run to completion.
    private var isScanGated = false
    private var isScanGateOpen = false
    private var scanGateWaiters: [CheckedContinuation<Void, Never>] = []

    func setScanGated(_ gated: Bool) { isScanGated = gated }

    func openScanGate() {
        isScanGateOpen = true
        for waiter in scanGateWaiters { waiter.resume() }
        scanGateWaiters = []
    }

    private var folderChanges: [LibraryID: LibraryFolderChange] = [:]
    func setFolderChange(_ change: LibraryFolderChange, for id: LibraryID) { folderChanges[id] = change }
    func folderChange(_ id: LibraryID) -> LibraryFolderChange { folderChanges.removeValue(forKey: id) ?? .none }
    private var existing: Set<PhotoID>?
    func setExistingPhotos(_ ids: Set<PhotoID>) { existing = ids }
    private var whenAskedForPhotos: @Sendable () async -> Void = {}
    func setWhenAskedForPhotos(_ action: @escaping @Sendable () async -> Void) { whenAskedForPhotos = action }
    func existingPhotos(_ ids: Set<PhotoID>) async -> Set<PhotoID> {
        await whenAskedForPhotos()
        return existing ?? ids
    }

    func runScan(_ libraryID: LibraryID, _ handler: @Sendable (LibraryScanEvent) async -> Void) async {
        runScanCalls.append(libraryID)
        if isScanGated, !isScanGateOpen {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                scanGateWaiters.append(continuation)
            }
        }
        for event in scanScripts[libraryID] ?? [] {
            await handler(event)
        }
    }

    // MARK: Resolving an open asset

    private(set) var resolveOpenAssetCalls: [PhotoID] = []
    private var resolveResults: [PhotoID: Result<LibraryOpenAsset, Error>] = [:]

    func setResolveResult(for photoID: PhotoID, _ result: Result<LibraryOpenAsset, Error>) {
        resolveResults[photoID] = result
    }

    func resolveOpenAsset(_ photoID: PhotoID) throws -> LibraryOpenAsset {
        resolveOpenAssetCalls.append(photoID)
        guard let result = resolveResults[photoID] else { throw FakeEnvironmentError.unconfigured }
        return try result.get()
    }
}

private enum FakeEnvironmentError: Error, Equatable {
    case unconfigured
}

private func makeDependencies(_ environment: FakeLibraryEnvironment) -> LibraryBrowserDependencies {
    LibraryBrowserDependencies(
        restoreSources: { try await environment.restoreSources() },
        fetchPage: { query, cursor, limit in try await environment.fetchPage(query, cursor, limit) },
        childDirectories: { libraryID, parent in try await environment.childDirectories(libraryID, parent) },
        addSource: { url, sourceKind, confirmedID in try await environment.addSource(url, sourceKind, confirmedID) },
        relinkSource: { libraryID, url in try await environment.relinkSource(libraryID, url) },
        runScan: { libraryID, handler in await environment.runScan(libraryID, handler) },
        folderChange: { libraryID in await environment.folderChange(libraryID) },
        existingPhotos: { ids, _ in await environment.existingPhotos(ids) },
        removeSource: { libraryID in try await environment.removeSource(libraryID) },
        resolveOpenAsset: { photoID in try await environment.resolveOpenAsset(photoID) }
    )
}

// MARK: - Fixtures

private func makePhoto(
    id: PhotoID = PhotoID(),
    libraryID: LibraryID,
    name: String = "IMG_0001.ARW",
    hasEdits: Bool = false,
    lastEditAt: Date? = nil
) -> PhotoAsset {
    PhotoAsset(
        id: id,
        libraryID: libraryID,
        relativePath: name,
        fingerprint: FileFingerprint(fileSize: 1_024, edgeDigest: UUID().uuidString),
        status: .ready,
        lastSeenAt: Date(timeIntervalSince1970: 1_700_000_000),
        hasEdits: hasEdits,
        lastEditAt: lastEditAt
    )
}

private func makeFolder(
    id: LibraryID = LibraryID(),
    name: String = "Source",
    connectionState: LibraryConnectionState = .ready,
    sourceKind: LibrarySourceKind = .externalFolder
) -> LibraryFolder {
    LibraryFolder(
        id: id,
        displayName: name,
        rootURL: URL(fileURLWithPath: "/tmp/\(name)", isDirectory: true),
        sourceKind: sourceKind,
        connectionState: connectionState
    )
}

private func makeScanResult(libraryID: LibraryID, indexedCount: Int = 0, failedCount: Int = 0) -> LibraryScanResult {
    LibraryScanResult(
        libraryID: libraryID,
        indexedCount: indexedCount,
        failedCount: failedCount,
        ambiguousCount: 0,
        movedCount: 0,
        wasCancelled: false,
        manifestWriteFailure: nil,
        manifestWriteRecoverySuggestion: nil,
        completedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
}

private func waitUntil(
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

private func waitUntilAsync(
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

@MainActor
final class LibraryBrowserSessionTests: XCTestCase {

    // MARK: 1. Startup restoration

    func testStartupRestoresSourcesAndLoadsFirstPage() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID, name: "Trip")]))
        let photo = makePhoto(libraryID: sourceID)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[photo]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        XCTAssertEqual(session.sources.map(\.id), [sourceID])
        XCTAssertEqual(session.photos.map(\.id), [photo.id])
        XCTAssertEqual(session.selection, .smart(.all), "the default selection loads first")
    }

    func testStartupRestorationFailureSetsFailedLoadStateWithAPathFreeAlert() async throws {
        struct FakeRestoreError: Error {}
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.failure(FakeRestoreError()))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil {
            if case .failed = session.loadState { return true }
            return false
        }

        guard case .failed(let alert) = session.loadState else {
            return XCTFail("expected .failed load state")
        }
        XCTAssertFalse(alert.title.contains("/"))
        XCTAssertFalse(alert.message.contains("/"))
        XCTAssertTrue(session.photos.isEmpty)
        XCTAssertTrue(session.sources.isEmpty)
    }

    func testCallingStartTwiceOnlyRestoresOnce() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        session.start()
        try await waitUntil { session.loadState == .loaded }
        try? await Task.sleep(for: .milliseconds(50))

        let fetchCount = await environment.fetchCallCount
        XCTAssertEqual(fetchCount, 1, "a second start() must be a no-op")
    }

    /// Codex pre-landing re-review, finding 1 (P1, blocking): `sources`
    /// must never be dropped just because the user acted (selected a
    /// different scope) before `restoreSources()` itself returned. Since
    /// `start()` is a one-shot no-op after its first call, gating `sources`
    /// on the same `queryGeneration` check used for page results could
    /// leave it permanently empty -- with nothing left to ever populate it.
    func testStartupPublishesSourcesEvenWhenAQueryChangeArrivesWhileRestoringSources() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID, name: "Trip")]))
        await environment.setRestoreSourcesGated(true)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let sourceScopedQuery = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let sourcePhoto = makePhoto(libraryID: sourceID)
        await environment.setPages(for: sourceScopedQuery, pages: [[sourcePhoto]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntilAsync { await environment.restoreSourcesEntryCount >= 1 }
        XCTAssertTrue(session.sources.isEmpty, "restoreSources() is still stuck -- nothing to publish yet")

        // The user acts before restoreSources() ever returns.
        session.select(.source(sourceID))
        try await waitUntil { session.photos.map(\.id) == [sourcePhoto.id] }
        XCTAssertEqual(session.selection, .source(sourceID))

        // restoreSources() finally resolves -- its sources must still
        // publish, and must not resurrect the stale default-query page over
        // the selection the user already made in the meantime.
        await environment.openRestoreSourcesGate()
        try await waitUntil { !session.sources.isEmpty }

        XCTAssertEqual(session.sources.map(\.id), [sourceID], "a delayed restoreSources() must still publish its sources")
        XCTAssertEqual(session.selection, .source(sourceID), "the newer selection must not be clobbered by the delayed startup load")
        XCTAssertEqual(session.photos.map(\.id), [sourcePhoto.id], "the newer query's own results must survive")
        XCTAssertEqual(session.loadState, .loaded)

        // The stale default query must never even have been fetched, since
        // a newer query had already taken over by the time restoreSources()
        // resolved.
        let defaultQueryFetchCount = await environment.fetchQueries.filter { $0.scope == .all }.count
        XCTAssertEqual(defaultQueryFetchCount, 0, "the superseded default first page must never be fetched at all")
    }

    /// Same finding: a startup *failure* that resolves after being
    /// superseded must not overwrite the newer query's own (successful)
    /// `loadState` either.
    func testStartupRestorationFailureAfterBeingSupersededDoesNotOverwriteTheNewerLoadState() async throws {
        struct FakeRestoreError: Error {}
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.failure(FakeRestoreError()))
        await environment.setRestoreSourcesGated(true)
        let sourceID = LibraryID()
        let sourceQuery = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let photo = makePhoto(libraryID: sourceID)
        await environment.setPages(for: sourceQuery, pages: [[photo]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntilAsync { await environment.restoreSourcesEntryCount >= 1 }

        session.select(.source(sourceID))
        try await waitUntil { session.photos.map(\.id) == [photo.id] }

        await environment.openRestoreSourcesGate()
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(session.loadState, .loaded, "a stale startup failure must not overwrite the newer query's successful loadState")
        XCTAssertEqual(session.photos.map(\.id), [photo.id])
        XCTAssertTrue(session.sources.isEmpty, "the failed restore still produced no sources")
    }

    // MARK: 2. Paging

    func testLoadNextPageAppendsToPhotos() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let pageOne = [makePhoto(libraryID: sourceID, name: "a.ARW")]
        let pageTwo = [makePhoto(libraryID: sourceID, name: "b.ARW")]
        await environment.setPages(for: query, pages: [pageOne, pageTwo])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), pageOne.map(\.id))
        XCTAssertNotNil(session.nextCursor)

        session.loadNextPage()
        try await waitUntil { session.photos.count == pageOne.count + pageTwo.count }

        XCTAssertEqual(session.photos.map(\.id), (pageOne + pageTwo).map(\.id))
        XCTAssertNil(session.nextCursor, "the second (last) page has no further cursor")
    }

    func testDuplicateConcurrentLoadNextPageCallsFetchOnlyOnce() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let pageOne = [makePhoto(libraryID: sourceID, name: "a.ARW")]
        let pageTwo = [makePhoto(libraryID: sourceID, name: "b.ARW")]
        await environment.setPages(for: query, pages: [pageOne, pageTwo])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        await environment.setGated(true)
        session.loadNextPage()
        session.loadNextPage() // duplicate, while the first is still in flight
        session.loadNextPage() // duplicate again
        try await waitUntilAsync { await environment.gatedEntryCount >= 1 }
        try? await Task.sleep(for: .milliseconds(50))
        let gatedEntriesWhileStuck = await environment.gatedEntryCount
        await environment.openGate()
        try await waitUntil { session.photos.count == pageOne.count + pageTwo.count }

        XCTAssertEqual(gatedEntriesWhileStuck, 1, "duplicate concurrent loadNextPage() calls must never start a second fetch")
        let fetchCount = await environment.fetchCallCount
        XCTAssertEqual(fetchCount, 2, "exactly one first-page fetch and one next-page fetch")
    }

    func testLoadNextPageIsANoOpWhenThereIsNoNextCursor() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let onlyPage = [makePhoto(libraryID: LibraryID())]
        await environment.setPages(for: query, pages: [onlyPage])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertNil(session.nextCursor)

        session.loadNextPage()
        try? await Task.sleep(for: .milliseconds(100))

        let fetchCount = await environment.fetchCallCount
        XCTAssertEqual(fetchCount, 1, "loadNextPage() must not fetch again once there is no nextCursor")
    }

    // MARK: 3. Query generation / stale response discard

    func testSwitchingSelectionDuringAnOutstandingFetchDiscardsTheStaleResult() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceA = LibraryID()
        let sourceB = LibraryID()
        let queryA = LibraryQuery(scope: .source(sourceA), sort: .captureDateDescending)
        let queryB = LibraryQuery(scope: .source(sourceB), sort: .captureDateDescending)
        let photoA = makePhoto(libraryID: sourceA)
        let photoB = makePhoto(libraryID: sourceB)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: queryA, pages: [[photoA]])
        await environment.setPages(for: queryB, pages: [[photoB]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        await environment.setGated(true)
        session.select(.source(sourceA))
        try await waitUntilAsync { await environment.gatedEntryCount >= 1 }

        // Supersede A before its stuck fetch ever resolves.
        session.select(.source(sourceB))
        await environment.openGate()
        try await waitUntil { session.photos.map(\.id) == [photoB.id] }

        XCTAssertEqual(session.selection, .source(sourceB))
        XCTAssertEqual(session.photos.map(\.id), [photoB.id], "A's stale result must never overwrite B's")
        XCTAssertEqual(session.loadState, .loaded)
    }

    func testChangingSortDuringAnOutstandingFetchDiscardsTheStaleResult() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let queryAscending = LibraryQuery(scope: .all, sort: .captureDateAscending)
        let queryDescending = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let photoAscending = makePhoto(libraryID: sourceID, name: "ascending.ARW")
        let photoDescending = makePhoto(libraryID: sourceID, name: "descending.ARW")
        await environment.setPages(for: queryDescending, pages: [[photoDescending]])
        await environment.setPages(for: queryAscending, pages: [[photoAscending]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), [photoDescending.id])

        await environment.setGated(true)
        session.setSort(.captureDateAscending)
        try await waitUntilAsync { await environment.gatedEntryCount >= 1 }

        // A second sort change supersedes the first before it resolves.
        session.setSort(.captureDateDescending)
        await environment.openGate()
        try await waitUntil { session.sort == .captureDateDescending && session.loadState == .loaded }

        XCTAssertEqual(session.photos.map(\.id), [photoDescending.id], "the superseded ascending fetch must never apply")
    }

    // MARK: 4. Search debounce cancellation

    func testSearchDebounceOnlyLetsTheLastUpdateReachTheIndex() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let finalQuery = LibraryQuery(scope: .all, filenameSearch: "final", sort: .captureDateDescending)
        let matched = [makePhoto(libraryID: LibraryID(), name: "final-match.ARW")]
        await environment.setPages(for: finalQuery, pages: [matched])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        session.updateSearchText("f")
        session.updateSearchText("fi")
        session.updateSearchText("fin")
        session.updateSearchText("final")
        XCTAssertEqual(session.searchText, "final", "the text itself updates immediately, even though the query is debounced")

        try await waitUntil(timeout: 3) { session.photos.map(\.id) == matched.map(\.id) }

        let searchTermsFetched = await environment.fetchQueries.compactMap(\.filenameSearch)
        XCTAssertEqual(searchTermsFetched, ["final"], "only the last debounced search must ever reach fetchPage")
    }

    func testUpdatingSearchTextToTheSameValueDoesNotRequery() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        session.updateSearchText("")
        try? await Task.sleep(for: .milliseconds(350))

        let fetchCount = await environment.fetchCallCount
        XCTAssertEqual(fetchCount, 1, "re-setting the same (empty) search text must not trigger a second fetch")
    }

    /// Codex pre-landing re-review, finding 2 (P1, blocking): a stale fetch
    /// already in flight when `updateSearchText(_:)` is called must be
    /// invalidated *immediately* -- not only once the 250 ms debounce timer
    /// itself fires `beginNewQuery()`. Otherwise, if that stale fetch
    /// resolves during the debounce window, it still carries the
    /// (unchanged, until debounce fires) generation and can commit its
    /// result even though `searchText` has already visibly moved on.
    func testUpdatingSearchTextDuringAnOutstandingFirstPageFetchDiscardsItEvenBeforeDebounceFires() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        // A fresh selection's first-page fetch is stuck in flight.
        await environment.setGated(true)
        let staleSourceQuery = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let stalePhoto = makePhoto(libraryID: sourceID, name: "stale.ARW")
        await environment.setPages(for: staleSourceQuery, pages: [[stalePhoto]])
        session.select(.source(sourceID))
        try await waitUntilAsync { await environment.gatedEntryCount >= 1 }

        // The user types a search query before that stuck fetch -- or the
        // debounce timer -- has had any chance to resolve.
        let finalQuery = LibraryQuery(scope: .source(sourceID), filenameSearch: "final", sort: .captureDateDescending)
        let finalPhoto = makePhoto(libraryID: sourceID, name: "final-match.ARW")
        await environment.setPages(for: finalQuery, pages: [[finalPhoto]])
        session.updateSearchText("final")

        // Release the stale, stuck first-page fetch well *before* the
        // 250 ms debounce could possibly have fired -- it must never be
        // allowed to commit, even though it's the only thing released.
        await environment.openGate()
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertNotEqual(session.photos.map(\.id), [stalePhoto.id], "the stale pre-search-text fetch must never commit its result")

        // Once the debounce actually fires, the *new* search's own fetch
        // must still apply normally.
        try await waitUntil(timeout: 3) { session.photos.map(\.id) == [finalPhoto.id] }
    }

    /// Same finding, for a *next*-page fetch in flight rather than a first
    /// page one.
    func testUpdatingSearchTextDuringAnOutstandingNextPageFetchDiscardsItEvenBeforeDebounceFires() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let pageOne = [makePhoto(libraryID: sourceID, name: "p1.ARW")]
        let pageTwoStale = [makePhoto(libraryID: sourceID, name: "p2-stale.ARW")]
        await environment.setPages(for: query, pages: [pageOne, pageTwoStale])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), pageOne.map(\.id))

        await environment.setGated(true)
        session.loadNextPage()
        try await waitUntilAsync { await environment.gatedEntryCount >= 1 }

        let finalQuery = LibraryQuery(scope: .all, filenameSearch: "final", sort: .captureDateDescending)
        let finalPhoto = makePhoto(libraryID: sourceID, name: "final-match.ARW")
        await environment.setPages(for: finalQuery, pages: [[finalPhoto]])
        session.updateSearchText("final")

        await environment.openGate()
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(session.photos.map(\.id), pageOne.map(\.id), "the stale next-page fetch must never append to photos")
        XCTAssertFalse(session.photos.contains { $0.id == pageTwoStale[0].id })

        try await waitUntil(timeout: 3) { session.photos.map(\.id) == [finalPhoto.id] }
    }

    /// Codex pre-landing re-review round 2, finding 1 (P1, blocking): the
    /// round-1 fix bumped `queryGeneration` synchronously on a search-text
    /// change, but left `nextCursor` (the *outgoing* query's paging
    /// position) sitting there, still non-nil, until the debounce fired.
    /// `PhotoPageCursor` is only valid for the exact query shape that
    /// produced it -- if `loadNextPage()` is called during that window, its
    /// own guards would both pass (`nextCursor != nil`, `loadState ==
    /// .loaded`), and it would fetch the *new* query (already reflecting
    /// the new search text) paired with the *old* query's cursor: a
    /// malformed keyset request that generation-checking alone cannot
    /// catch, since it starts under the already-bumped generation. This
    /// proves the cursor (and paging capability) is invalidated
    /// synchronously too, not just the generation counter.
    func testUpdatingSearchTextImmediatelyInvalidatesTheCursorSoLoadNextPageCannotMixQueries() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let queryA = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let pageOneA = [makePhoto(libraryID: sourceID, name: "a1.ARW")]
        let pageTwoA = [makePhoto(libraryID: sourceID, name: "a2.ARW")]
        await environment.setPages(for: queryA, pages: [pageOneA, pageTwoA])
        let finalQuery = LibraryQuery(scope: .all, filenameSearch: "final", sort: .captureDateDescending)
        let finalPhoto = makePhoto(libraryID: sourceID, name: "final-match.ARW")
        await environment.setPages(for: finalQuery, pages: [[finalPhoto]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), pageOneA.map(\.id))
        XCTAssertNotNil(session.nextCursor, "premise: query A has a next page to paginate into")

        session.updateSearchText("final")

        // Immediately -- before the 250 ms debounce has had any chance to
        // fire -- the outgoing query's cursor must already be gone, and
        // loadState must already read as a pending first-page load (which
        // blocks loadNextPage() on its own).
        XCTAssertNil(session.nextCursor, "the outgoing query's cursor must never survive a search-text change")
        XCTAssertEqual(session.loadState, .loadingFirstPage, "a pending first-page load must block loadNextPage() immediately")

        // A caller (scroll/prefetch) tries to page during the debounce
        // window anyway -- must be a complete no-op, not a malformed
        // request mixing the new query with the old cursor.
        session.loadNextPage()
        try? await Task.sleep(for: .milliseconds(80))

        let callsSoFar = await environment.fetchCalls
        XCTAssertFalse(
            callsSoFar.contains { $0.query.filenameSearch == "final" },
            "no fetch for the new search text may have gone out yet, still within the debounce window"
        )
        XCTAssertFalse(
            callsSoFar.contains { $0.cursor != nil && $0.query.filenameSearch == "final" },
            "fetchPage must never be called with the new search query paired with the old query's cursor"
        )

        // Once the debounce actually fires, exactly one first-page (cursor
        // == nil) request for the new search text must go out.
        try await waitUntil(timeout: 3) { session.photos.map(\.id) == [finalPhoto.id] }
        let finalCalls = await environment.fetchCalls.filter { $0.query.filenameSearch == "final" }
        XCTAssertEqual(finalCalls.count, 1)
        XCTAssertNil(finalCalls.first?.cursor, "the new search's first fetch must use a nil cursor, never the old query's")
    }

    // MARK: 5. Page window bound

    func testPageSizeDefaultsToOneHundredAndNeverExceedsTwoHundred() {
        XCTAssertEqual(LibraryQueryEngine.windowPageSize, 100)
        XCTAssertLessThanOrEqual(LibraryQueryEngine.windowPageSize, 200)
    }

    func testPhotosArrayStaysBoundedToTheCurrentWindowPlusTwoPrefetchedPages() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending)
        // 5 pages of `pageSize` rows each -- the window must cap at 3 pages.
        let pages: [[PhotoAsset]] = (0..<5).map { pageIndex in
            (0..<LibraryQueryEngine.windowPageSize).map { rowIndex in
                makePhoto(libraryID: LibraryID(), name: "p\(pageIndex)-r\(rowIndex).ARW")
            }
        }
        await environment.setPages(for: query, pages: pages)

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        let firstPhotoID = try XCTUnwrap(pages.first?.first?.id)
        session.togglePhotoSelection(firstPhotoID)

        for _ in 0..<4 {
            session.loadNextPage()
            try await waitUntil { session.loadState == .loaded }
            XCTAssertLessThanOrEqual(session.photos.count, LibraryQueryEngine.windowPageSize * 3)
        }

        let expectedWindow = pages.suffix(3).flatMap { $0.map(\.id) }
        XCTAssertEqual(session.photos.map(\.id), expectedWindow)
        session.selectAllVisiblePhotos()
        XCTAssertEqual(session.selectedPhotoIDs, Set(expectedWindow).union([firstPhotoID]))
    }

    // MARK: 6. openAsset(for:)

    func testOpenAssetForAnOnlineExternalSourceResolvesViaTheDependency() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID, connectionState: .ready, sourceKind: .externalFolder)]))
        let photo = makePhoto(libraryID: sourceID)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[photo]])
        let resolvedURL = URL(fileURLWithPath: "/Volumes/Drive/photo.ARW")
        await environment.setResolveResult(for: photo.id, .success(.external(url: resolvedURL, scopeURL: resolvedURL.deletingLastPathComponent(), sourceKind: .externalFolder)))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        let result = await session.openAsset(for: photo)
        guard case .external(let url, _, let sourceKind, _) = result else {
            return XCTFail("expected .external, got \(String(describing: result))")
        }
        XCTAssertEqual(url, resolvedURL)
        XCTAssertEqual(sourceKind, .externalFolder)
        let calls = await environment.resolveOpenAssetCalls
        XCTAssertEqual(calls, [photo.id])
        XCTAssertEqual(session.restorationAnchor?.anchorPhotoID, photo.id, "a successful open records a restoration anchor")
    }

    func testOpenAssetForAnAppStorageAssetResolvesToAnAppCopy() async throws {
        let environment = FakeLibraryEnvironment()
        // `.appStorage` is a synthetic library `restoreSources()` (bookmark-
        // backed) never returns -- deliberately left out of `sourcesResult`.
        await environment.setSourcesResult(.success([]))
        let appStorageID = LibraryID.appStorage
        let photo = makePhoto(libraryID: appStorageID)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[photo]])
        let documentID = photo.id.rawValue
        await environment.setResolveResult(for: photo.id, .success(.appCopy(documentID: documentID)))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        let result = await session.openAsset(for: photo)
        guard case .appCopy(let resolvedID) = result else {
            return XCTFail("expected .appCopy, got \(String(describing: result))")
        }
        XCTAssertEqual(resolvedID, documentID)
    }

    func testOpenAssetGatesAnOfflineSourceWithoutCallingResolveOpenAsset() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID, connectionState: .offline)]))
        let photo = makePhoto(libraryID: sourceID)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[photo]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        let result = await session.openAsset(for: photo)
        XCTAssertNil(result)
        XCTAssertNotNil(session.alert)
        XCTAssertEqual(session.alert?.nextStep, L10n.t("Reconnect the source, then try again."))
        let calls = await environment.resolveOpenAssetCalls
        XCTAssertTrue(calls.isEmpty, "an offline source must never even call resolveOpenAsset")
        XCTAssertNil(session.restorationAnchor)
    }

    func testOpenAssetGatesANeedsAuthorizationSourceWithoutCallingResolveOpenAsset() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID, connectionState: .needsAuthorization)]))
        let photo = makePhoto(libraryID: sourceID)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[photo]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        let result = await session.openAsset(for: photo)
        XCTAssertNil(result)
        XCTAssertNotNil(session.alert)
        let calls = await environment.resolveOpenAssetCalls
        XCTAssertTrue(calls.isEmpty, "a needsAuthorization source must never even call resolveOpenAsset")
    }

    /// Bounded concern (see the Task 5 report): `LibraryOpenAsset` has no
    /// read-only case, so a read-only source's photos are still allowed to
    /// open -- this session cannot invent a way to carry that intent
    /// through Task 4's existing interface.
    func testOpenAssetAllowsAReadOnlySourceThrough() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID, connectionState: .readOnly)]))
        let photo = makePhoto(libraryID: sourceID)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[photo]])
        let url = URL(fileURLWithPath: "/Volumes/ReadOnlyDrive/photo.ARW")
        await environment.setResolveResult(for: photo.id, .success(.external(url: url, scopeURL: url.deletingLastPathComponent(), sourceKind: .externalFolder)))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        let result = await session.openAsset(for: photo)
        XCTAssertNotNil(result, "a read-only source must still be allowed to open")
        let calls = await environment.resolveOpenAssetCalls
        XCTAssertEqual(calls, [photo.id])
    }

    func testOpenAssetSurfacesASafeAlertWhenResolutionFails() async throws {
        struct FakeResolveError: Error {}
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID, connectionState: .ready)]))
        let photo = makePhoto(libraryID: sourceID)
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[photo]])
        await environment.setResolveResult(for: photo.id, .failure(FakeResolveError()))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        let result = await session.openAsset(for: photo)
        XCTAssertNil(result)
        XCTAssertNotNil(session.alert)
        XCTAssertFalse(session.alert?.message.contains("/") ?? true)
        XCTAssertNil(session.restorationAnchor, "a failed resolution must never record a restoration anchor")
    }

    // MARK: 7. Per-source progress

    func testScanEventsUpdatePerSourceProgress() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let sourceID = LibraryID()
        let batch = [makePhoto(libraryID: sourceID, name: "a.ARW"), makePhoto(libraryID: sourceID, name: "b.ARW")]
        await environment.setScanScript(for: sourceID, events: [
            .started(sourceID),
            .photosIndexed(batch),
            .photoFailed(relativePath: "bad.ARW", reason: "corrupt"),
        ])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        session.scanSource(sourceID)
        try await waitUntil { session.sourceProgress[sourceID]?.indexedCount == 2 }

        let progress = try XCTUnwrap(session.sourceProgress[sourceID])
        XCTAssertEqual(progress.indexedCount, 2)
        XCTAssertEqual(progress.failedCount, 1)
        XCTAssertEqual(progress.phase, .scanning)
        let calls = await environment.runScanCalls
        XCTAssertEqual(calls, [sourceID])
    }

    func testScanFailureUpdatesProgressWithASafeAlertAndPathFreeMessage() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let sourceID = LibraryID()
        await environment.setScanScript(for: sourceID, events: [
            .started(sourceID),
            .failed(.offline(path: "/private/var/some/absolute/path")),
        ])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        session.scanSource(sourceID)
        try await waitUntil {
            if case .failed = session.sourceProgress[sourceID]?.phase { return true }
            return false
        }

        guard case .failed(let alert) = session.sourceProgress[sourceID]?.phase else {
            return XCTFail("expected .failed phase")
        }
        XCTAssertFalse(alert.message.contains("/private"))
        XCTAssertFalse(alert.message.contains("/"))
    }

    /// Codex pre-landing review, Task 6 blocking finding: a source added and
    /// scanned while `.smart(.all)` is showing must not sit permanently
    /// empty -- the scan actually indexed a photo into the store, so once it
    /// finishes, the currently showing `.all` query must be reloaded and
    /// pick that photo up, with no further user action required.
    func testScanFinishingRefreshesTheCurrentAllQueryFromEmptyToVisible() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let allQuery = LibraryQuery(scope: .all, sort: .captureDateDescending)
        await environment.setPages(for: allQuery, pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertTrue(session.photos.isEmpty, "premise: nothing indexed yet")

        let sourceID = LibraryID()
        let indexedPhoto = makePhoto(libraryID: sourceID, name: "fresh.ARW")
        // The scan itself is what would have written this photo into the
        // index -- simulating that here by re-scripting the same `.all`
        // query's page to now include it, exactly as a real re-fetch after
        // an actual SQLite write would see.
        await environment.setPages(for: allQuery, pages: [[indexedPhoto]])
        await environment.setScanScript(for: sourceID, events: [
            .started(sourceID),
            .photosIndexed([indexedPhoto]),
            .finished(makeScanResult(libraryID: sourceID, indexedCount: 1)),
        ])

        session.scanSource(sourceID)
        try await waitUntil { session.photos.map(\.id) == [indexedPhoto.id] }

        XCTAssertEqual(session.loadState, .loaded)
        XCTAssertEqual(session.selection, .smart(.all), "the reload must not itself change the selection")
        let allQueryFetchCount = await environment.fetchQueries.filter { $0.scope == .all }.count
        XCTAssertEqual(allQueryFetchCount, 2, "startup's first page plus exactly one reload after the scan finished")
    }

    /// Codex re-review round 2, blocking finding: a scan doesn't only index
    /// new photos -- it also re-reads each photo's sidecar and rewrites
    /// `hasEdits`/`lastEditAt` on the indexed row (`PhotoLibraryService`'s
    /// rescan path treats those SQLite columns as a rebuildable projection
    /// of the sidecar). `.recentlyEdited` filters/sorts on exactly those two
    /// columns, so a source with pre-existing sidecar edits can turn
    /// `.recentlyEdited` from empty to populated purely by finishing a scan
    /// -- round 1's fix wrongly excluded this scope from the reload.
    func testScanFinishingRefreshesTheCurrentRecentlyEditedQueryFromEmptyToVisible() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let recentlyEditedQuery = LibraryQuery(scope: .recentlyEdited, sort: .captureDateDescending)
        await environment.setPages(for: recentlyEditedQuery, pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        session.select(.smart(.recentlyEdited))
        try await waitUntil { session.selection == .smart(.recentlyEdited) && session.loadState == .loaded }
        XCTAssertTrue(session.photos.isEmpty, "premise: no edited photo surfaces yet")

        let sourceID = LibraryID()
        let editedPhoto = makePhoto(
            libraryID: sourceID,
            name: "edited.ARW",
            hasEdits: true,
            lastEditAt: Date(timeIntervalSince1970: 1_700_000_500)
        )
        // The scan's edit-state rebuild (from the sidecar) is what would
        // have written this row's hasEdits/lastEditAt -- simulated here by
        // re-scripting the same `.recentlyEdited` query's page to now
        // include it.
        await environment.setPages(for: recentlyEditedQuery, pages: [[editedPhoto]])
        await environment.setScanScript(for: sourceID, events: [
            .started(sourceID),
            .finished(makeScanResult(libraryID: sourceID, indexedCount: 0)),
        ])

        session.scanSource(sourceID)
        try await waitUntil { session.photos.map(\.id) == [editedPhoto.id] }

        XCTAssertEqual(session.loadState, .loaded)
        XCTAssertEqual(session.selection, .smart(.recentlyEdited), "the reload must not itself change the selection")
        let recentlyEditedFetchCount = await environment.fetchQueries.filter { $0.scope == .recentlyEdited }.count
        XCTAssertEqual(recentlyEditedFetchCount, 2, "the initial select(_:)'s fetch plus exactly one reload after the scan finished")
    }

    /// Same finding: a scope the scan does not affect -- `.appStorage`,
    /// populated only by app-copy imports, never by an external source's
    /// scan -- must never be disrupted by that scan's completion.
    func testScanFinishingDoesNotDisruptAnUnaffectedSelection() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let appStorageQuery = LibraryQuery(scope: .appStorage, sort: .captureDateDescending)
        let appCopyPhoto = makePhoto(libraryID: .appStorage, name: "copy.ARW")
        await environment.setPages(for: appStorageQuery, pages: [[appCopyPhoto]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        session.select(.smart(.appStorage))
        try await waitUntil { session.photos.map(\.id) == [appCopyPhoto.id] }

        let sourceID = LibraryID()
        await environment.setScanScript(for: sourceID, events: [
            .started(sourceID),
            .finished(makeScanResult(libraryID: sourceID, indexedCount: 0)),
        ])
        session.scanSource(sourceID)
        try await waitUntil {
            if case .finished = session.sourceProgress[sourceID]?.phase { return true }
            return false
        }
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(session.selection, .smart(.appStorage))
        XCTAssertEqual(session.photos.map(\.id), [appCopyPhoto.id], "an unaffected selection must survive an unrelated source's scan completion")
        let appStorageFetchCount = await environment.fetchQueries.filter { $0.scope == .appStorage }.count
        XCTAssertEqual(appStorageFetchCount, 1, "no reload must have been triggered for a scope the scan doesn't affect")
    }

    /// Same finding: a scan's completion reload racing against the user
    /// switching selection must lose exactly like any other superseded
    /// query -- the scan-triggered reload of the outgoing scope must never
    /// overwrite the newer selection's own result.
    func testUserSwitchingSelectionDuringAScanCompletionReloadDiscardsTheStaleResult() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let sourceID = LibraryID()
        let otherSourceID = LibraryID()
        let otherQuery = LibraryQuery(scope: .source(otherSourceID), sort: .captureDateDescending)
        let otherPhoto = makePhoto(libraryID: otherSourceID, name: "other.ARW")
        await environment.setPages(for: otherQuery, pages: [[otherPhoto]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.selection, .smart(.all))

        await environment.setScanScript(for: sourceID, events: [
            .started(sourceID),
            .finished(makeScanResult(libraryID: sourceID, indexedCount: 1)),
        ])
        await environment.setGated(true)
        session.scanSource(sourceID)
        try await waitUntilAsync { await environment.gatedEntryCount >= 1 }

        // The user switches away from `.all` before the scan's own reload
        // fetch has resolved.
        session.select(.source(otherSourceID))
        await environment.openGate()
        try await waitUntil { session.photos.map(\.id) == [otherPhoto.id] }

        XCTAssertEqual(session.selection, .source(otherSourceID))
        XCTAssertEqual(session.photos.map(\.id), [otherPhoto.id], "the stale scan-triggered reload of .all must never overwrite the newer selection's result")
        XCTAssertEqual(session.loadState, .loaded)
    }

    func testScanningAnAlreadyScanningSourceIsANoOp() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let sourceID = LibraryID()
        await environment.setScanScript(for: sourceID, events: [.started(sourceID)])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        session.scanSource(sourceID)
        session.scanSource(sourceID)
        try? await Task.sleep(for: .milliseconds(50))

        let calls = await environment.runScanCalls
        XCTAssertEqual(calls, [sourceID], "a duplicate scanSource(_:) call for an already-scanning source must be a no-op")
    }

    // MARK: 8. Restoration anchor

    func testRestoreGridPositionFindsTheAnchorAcrossMultiplePages() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let pageOne = [makePhoto(libraryID: sourceID, name: "p1.ARW")]
        let anchorPhoto = makePhoto(libraryID: sourceID, name: "anchor.ARW")
        let pageTwo = [anchorPhoto]
        let pageThree = [makePhoto(libraryID: sourceID, name: "p3.ARW")]
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: query, pages: [pageOne, pageTwo, pageThree])
        await environment.setResolveResult(
            for: anchorPhoto.id,
            .success(.external(url: URL(fileURLWithPath: "/tmp/anchor.ARW"), scopeURL: URL(fileURLWithPath: "/tmp", isDirectory: true), sourceKind: .externalFolder))
        )

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        session.select(.source(sourceID))
        try await waitUntil { session.photos.map(\.id) == pageOne.map(\.id) }

        // "Enter the editor" on the anchor photo -- still on page one, so
        // this also proves `openAsset(for:)` records the anchor before the
        // grid has ever paged past it.
        _ = await session.openAsset(for: anchorPhoto)
        XCTAssertEqual(session.restorationAnchor?.anchorPhotoID, anchorPhoto.id)

        // Simulate having navigated away (e.g. into the editor) by resetting
        // the visible state, then restoring.
        session.select(.smart(.all))
        try await waitUntil { session.loadState == .loaded }

        session.restoreGridPosition()
        try await waitUntil { session.photos.contains { $0.id == anchorPhoto.id } }

        XCTAssertEqual(session.selection, .source(sourceID))
        XCTAssertTrue(session.photos.contains { $0.id == pageOne[0].id })
        XCTAssertTrue(session.photos.contains { $0.id == anchorPhoto.id })
        XCTAssertFalse(session.photos.contains { $0.id == pageThree[0].id }, "must stop at the page containing the anchor, not walk further")
    }

    func testRestoredCatalogQueryAlsoLoadsItsNextPage() async throws {
        let environment = FakeLibraryEnvironment()
        let photo = makePhoto(libraryID: LibraryID(), name: "Anchor.ARW")
        let nextPhoto = makePhoto(libraryID: photo.libraryID, name: "Next.ARW")
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending, rating: .exact(4))
        await environment.setPages(for: query, pages: [[photo], [nextPhoto]])
        await environment.setResolveResult(for: photo.id, .success(.appCopy(documentID: UUID())))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.setRatingFilter(.exact(4))
        try await waitUntil { session.photos.map(\.id) == [photo.id] }
        _ = await session.openAsset(for: photo)

        session.clearCatalogFilters()
        try await waitUntil { session.loadState == .loaded }
        session.restoreGridPosition()
        try await waitUntil { session.pendingScrollAnchor == photo.id }

        XCTAssertEqual(session.currentQuery, query)
        session.loadNextPage()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), [photo.id, nextPhoto.id])
        let lastQuery = await environment.fetchQueries.last
        XCTAssertEqual(lastQuery, query)
    }

    func testRestoringGridCancelsTheSupersededSearchDebounce() async throws {
        let environment = FakeLibraryEnvironment()
        let photo = makePhoto(libraryID: LibraryID(), name: "Anchor.ARW")
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending)
        await environment.setPages(for: query, pages: [[photo]])
        await environment.setResolveResult(for: photo.id, .success(.appCopy(documentID: UUID())))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        _ = await session.openAsset(for: photo)

        session.updateSearchText("pending search")
        session.restoreGridPosition()
        try await waitUntil { session.pendingScrollAnchor == photo.id }

        try await Task.sleep(for: .milliseconds(350))
        let queries = await environment.fetchQueries
        XCTAssertEqual(queries, [query, query])
        XCTAssertEqual(session.pendingScrollAnchor, photo.id)
    }

    /// The genuinely-not-found case: the anchor query has fewer pages than
    /// the restoration budget and never contains the anchor id at all --
    /// must fall back to page one without ever reporting an error.
    func testRestoreGridPositionFallsBackToPageOneWhenQueryRunsOutOfPages() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let sourceID = LibraryID()
        let query = LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending)
        let onlyPhoto = makePhoto(libraryID: sourceID, name: "only.ARW")
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: query, pages: [[onlyPhoto]])
        await environment.setResolveResult(for: onlyPhoto.id, .success(.external(url: URL(fileURLWithPath: "/tmp/only.ARW"), scopeURL: URL(fileURLWithPath: "/tmp", isDirectory: true), sourceKind: .externalFolder)))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        session.select(.source(sourceID))
        try await waitUntil { session.photos.map(\.id) == [onlyPhoto.id] }
        _ = await session.openAsset(for: onlyPhoto)

        // Re-script the same query to no longer contain the anchor at all
        // (as if the photo had been removed from the index while the
        // editor was open), then restore.
        await environment.setPages(for: query, pages: [[makePhoto(libraryID: sourceID, name: "different.ARW")]])
        session.select(.smart(.all))
        try await waitUntil { session.loadState == .loaded }

        session.restoreGridPosition()
        try await waitUntil { session.loadState == .loaded && !session.photos.isEmpty }

        XCTAssertNotEqual(session.photos.map(\.id), [onlyPhoto.id], "the anchor is gone -- page one of the same query must show instead")
        if case .failed = session.loadState {
            XCTFail("an anchor that can't be found must never be surfaced as an error")
        }
    }

    func testRestoreGridPositionIsANoOpWithNoRecordedAnchor() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        session.restoreGridPosition()
        try? await Task.sleep(for: .milliseconds(50))

        let fetchCount = await environment.fetchCallCount
        XCTAssertEqual(fetchCount, 1, "with no restoration anchor, restoreGridPosition() must not re-query at all")
    }

    // MARK: Source lifecycle (light coverage)

    func testAddSourceAppendsToSourcesOnSuccess() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let newFolder = makeFolder(name: "New Drive")
        await environment.setAddSourceResult(.success(newFolder))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        await session.addSource(at: URL(fileURLWithPath: "/Volumes/NewDrive"), sourceKind: .externalFolder)

        XCTAssertEqual(session.sources.map(\.id), [newFolder.id])
    }

    func testAmbiguousAddRequestsConfirmationBeforeRetryingWithThePickedFolder() async throws {
        let environment = FakeLibraryEnvironment()
        let existingID = LibraryID()
        await environment.setAddSourceResult(.failure(LibraryError.ambiguousSource(existingID)))
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        let url = URL(fileURLWithPath: "/Volumes/Candidate")

        await session.addSource(at: url, sourceKind: .externalFolder)

        let confirmation = try XCTUnwrap(session.sourceAddConfirmation)
        XCTAssertNil(session.alert)
        XCTAssertTrue(session.sources.isEmpty)
        XCTAssertEqual(confirmation.url, url)
        XCTAssertEqual(confirmation.ambiguousLibraryID, existingID)
        let initialCalls = await environment.addSourceCalls
        XCTAssertEqual(initialCalls.count, 1)
        XCTAssertNil(initialCalls.first?.confirmedID)

        let added = makeFolder(name: "New Drive")
        await environment.setAddSourceResult(.success(added))
        await session.addSource(at: confirmation.url, sourceKind: .externalFolder,
                                confirmAmbiguousSource: confirmation.ambiguousLibraryID)

        let calls = await environment.addSourceCalls
        XCTAssertEqual(calls.last?.url, url)
        XCTAssertEqual(calls.last?.confirmedID, existingID)
        XCTAssertEqual(session.sources.map(\.id), [added.id])
    }

    func testRemoveSourceClearsSelectionWhenTheRemovedSourceWasSelected() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID)]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setPages(for: LibraryQuery(scope: .source(sourceID), sort: .captureDateDescending), pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        session.select(.source(sourceID))
        try await waitUntil { session.selection == .source(sourceID) }

        await session.removeSource(sourceID)
        try await waitUntil { session.selection == .smart(.all) }

        XCTAssertTrue(session.sources.isEmpty)
    }

    func testASourceRemovedAtTheEndOfItsScanLeavesNothingBehind() async throws {
        let environment = FakeLibraryEnvironment()
        let folder = makeFolder()
        await environment.setSourcesResult(.success([folder]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        var result = makeScanResult(libraryID: folder.id)
        result.addedPhotoIDs = [PhotoID()]
        await environment.setScanScript(for: folder.id, events: [.finished(result)])
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        session.scanSource(folder.id)
        try await waitUntil { session.sourceProgress[folder.id]?.phase == .finished && session.operationState == .idle }

        await environment.setWhenAskedForPhotos { await session.removeSource(folder.id) }
        session.scanSource(folder.id)
        try await waitUntil { session.sources.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(session.sourceProgress[folder.id])
        XCTAssertTrue(session.updater.newPhotos.isEmpty)
        XCTAssertTrue(session.updater.status.isEmpty)
    }

    // MARK: 9. Operation state

    func testAddSourcePublishesAddingSourceWhileDependencyIsSuspended() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let newFolder = makeFolder(name: "New Drive")
        await environment.setAddSourceResult(.success(newFolder))
        await environment.setAddSourceGated(true)

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.operationState, .idle)

        let addTask = Task { await session.addSource(at: URL(fileURLWithPath: "/Volumes/NewDrive"), sourceKind: .externalFolder) }
        try await waitUntil { session.operationState == .addingSource }

        await environment.openAddSourceGate()
        await addTask.value
        XCTAssertEqual(session.operationState, .idle)
        XCTAssertEqual(session.sources.map(\.id), [newFolder.id])
    }

    func testAddSourceReturnsToIdleAfterFailure() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setAddSourceResult(.failure(FakeEnvironmentError.unconfigured))

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        await session.addSource(at: URL(fileURLWithPath: "/Volumes/NewDrive"), sourceKind: .externalFolder)

        XCTAssertEqual(session.operationState, .idle)
        XCTAssertNotNil(session.alert)
    }

    func testRelinkAndRemovePublishDistinctOperationStates() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        let source = makeFolder(id: sourceID, connectionState: .needsAuthorization)
        await environment.setSourcesResult(.success([source]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setRelinkResult(.success(makeFolder(id: sourceID, connectionState: .ready)))
        await environment.setRelinkGated(true)
        await environment.setRemoveGated(true)

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.sources.count == 1 }

        let relinkTask = Task { await session.relinkSource(sourceID, to: source.rootURL) }
        try await waitUntil { session.operationState == .reconnectingSource(sourceID) }
        await environment.openRelinkGate()
        await relinkTask.value
        XCTAssertEqual(session.operationState, .idle)

        let removeTask = Task { await session.removeSource(sourceID) }
        try await waitUntil { session.operationState == .removingSource(sourceID) }
        await environment.openRemoveGate()
        await removeTask.value
        XCTAssertEqual(session.operationState, .idle)
        XCTAssertTrue(session.sources.isEmpty)
    }

    func testRelinkAndRemoveReturnToIdleAfterFailure() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID)]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setRelinkResult(.failure(FakeEnvironmentError.unconfigured))
        await environment.setRemoveError(FakeEnvironmentError.unconfigured)

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.sources.count == 1 }

        await session.relinkSource(sourceID, to: URL(fileURLWithPath: "/Volumes/Drive"))
        XCTAssertEqual(session.operationState, .idle)
        XCTAssertNotNil(session.alert)

        session.alert = nil
        await session.removeSource(sourceID)
        XCTAssertEqual(session.operationState, .idle)
        XCTAssertNotNil(session.alert)
    }

    func testScanPublishesScanningSourceOperationState() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID)]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setScanScript(for: sourceID, events: [.started(sourceID), .finished(makeScanResult(libraryID: sourceID))])
        await environment.setScanGated(true)

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.sources.count == 1 }
        XCTAssertEqual(session.operationState, .idle)

        session.scanSource(sourceID)
        try await waitUntil { session.operationState == .scanningSource(sourceID) }

        await environment.openScanGate()
        try await waitUntil { session.operationState == .idle }
        XCTAssertEqual(session.sourceProgress[sourceID]?.phase, .finished)
    }

    func testScanReturnsToIdleAfterFailure() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID)]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setScanScript(for: sourceID, events: [.failed(.indexUnavailable("fixture"))])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.sources.count == 1 }

        session.scanSource(sourceID)
        try await waitUntil { session.operationState == .idle }

        guard case .failed = session.sourceProgress[sourceID]?.phase else {
            return XCTFail("expected a failed scan phase")
        }
    }

    /// Reproduces the stale-`defer` bug: `addSource` and `relinkSource` used
    /// to unconditionally reset `operationState = .idle` when they finished,
    /// even if a newer operation (started after them) had already
    /// overwritten `operationState` with its own value. This asserts that an
    /// `addSource` call that finishes late does not clobber a
    /// `relinkSource` call for a different source that started later and is
    /// still in flight -- only the operation that actually set the current
    /// state may clear it, mirroring `scanSource(_:)`'s own completion
    /// guard.
    func testAddSourceCompletionDoesNotClobberNewerReconnectOperationState() async throws {
        let environment = FakeLibraryEnvironment()
        let existingSourceID = LibraryID()
        let existingSource = makeFolder(id: existingSourceID, connectionState: .needsAuthorization)
        await environment.setSourcesResult(.success([existingSource]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        let newFolder = makeFolder(name: "New Drive")
        await environment.setAddSourceResult(.success(newFolder))
        await environment.setAddSourceGated(true)
        await environment.setRelinkResult(.success(makeFolder(id: existingSourceID, connectionState: .ready)))
        await environment.setRelinkGated(true)

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.sources.count == 1 }

        let addTask = Task { await session.addSource(at: URL(fileURLWithPath: "/Volumes/NewDrive"), sourceKind: .externalFolder) }
        try await waitUntil { session.operationState == .addingSource }

        let relinkTask = Task { await session.relinkSource(existingSourceID, to: existingSource.rootURL) }
        try await waitUntil { session.operationState == .reconnectingSource(existingSourceID) }

        await environment.openAddSourceGate()
        await addTask.value
        XCTAssertEqual(
            session.operationState,
            .reconnectingSource(existingSourceID),
            "addSource finishing must not clobber the still in-flight relinkSource's operation state"
        )

        await environment.openRelinkGate()
        await relinkTask.value
        XCTAssertEqual(session.operationState, .idle)
    }

    func testOperationStateDoesNotChangeSourceProgressSemantics() async throws {
        let environment = FakeLibraryEnvironment()
        let sourceID = LibraryID()
        await environment.setSourcesResult(.success([makeFolder(id: sourceID)]))
        await environment.setPages(for: LibraryQuery(scope: .all, sort: .captureDateDescending), pages: [[]])
        await environment.setScanScript(
            for: sourceID,
            events: [.started(sourceID), .photosIndexed([makePhoto(libraryID: sourceID)]), .finished(makeScanResult(libraryID: sourceID))]
        )

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.sources.count == 1 }

        session.scanSource(sourceID)
        try await waitUntil { session.operationState == .idle }

        XCTAssertEqual(session.sourceProgress[sourceID]?.indexedCount, 1)
        XCTAssertEqual(session.sourceProgress[sourceID]?.phase, .finished)
    }

    // MARK: 8. iPad curation and touch selection

    func testCatalogFiltersReloadThroughTheSharedLibraryQuery() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))

        let defaultQuery = LibraryQuery(scope: .all, sort: .captureDateDescending)
        await environment.setPages(for: defaultQuery, pages: [[]])

        let captureDate = PhotoDateRange(
            start: Date(timeIntervalSince1970: 1_700_000_000),
            end: Date(timeIntervalSince1970: 1_700_100_000)
        )
        let filteredQuery = LibraryQuery(
            scope: .all,
            sort: .captureDateDescending,
            rating: .exact(4),
            flag: .pick,
            hasEdits: true,
            format: "arw",
            camera: "Sony",
            lens: "35mm",
            captureDate: captureDate,
            keyword: "Selects"
        )
        let filteredPhoto = makePhoto(libraryID: LibraryID(), name: "Select.ARW", hasEdits: true)
        await environment.setPages(for: filteredQuery, pages: [[filteredPhoto]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        session.setCatalogFilters(
            rating: .exact(4),
            flag: .pick,
            hasEdits: true,
            format: "arw",
            camera: "Sony",
            lens: "35mm",
            captureDate: captureDate,
            keyword: " Selects "
        )

        try await waitUntil { session.photos.map(\.id) == [filteredPhoto.id] }
        XCTAssertEqual(session.currentQuery, filteredQuery)
        XCTAssertEqual(session.keywordFilter, "Selects")
    }

    func testCatalogFilterClearRestoresUnfilteredQuery() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))

        let defaultQuery = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let photo = makePhoto(libraryID: LibraryID(), name: "All.ARW")
        await environment.setPages(for: defaultQuery, pages: [[photo]])

        let filteredQuery = LibraryQuery(scope: .all, sort: .captureDateDescending, rating: .unrated)
        await environment.setPages(for: filteredQuery, pages: [[]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.photos.map(\.id) == [photo.id] }

        session.setCatalogFilters(rating: .unrated)
        try await waitUntil { session.currentQuery == filteredQuery }
        session.clearCatalogFilters()
        try await waitUntil { session.currentQuery == defaultQuery && session.photos.map(\.id) == [photo.id] }

        XCTAssertNil(session.ratingFilter)
        XCTAssertNil(session.keywordFilter)
    }

    func testQuickFilterUpdatesPreserveTheOtherCatalogFilters() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))

        session.setCatalogFilters(
            rating: .exact(2),
            flag: .pick,
            hasEdits: true,
            format: "ARW",
            camera: "ILCE",
            lens: "35mm",
            captureDate: PhotoDateRange(
                start: Date(timeIntervalSince1970: 1_700_000_000),
                end: Date(timeIntervalSince1970: 1_700_100_000)
            ),
            keyword: "Trip"
        )

        session.setRatingFilter(.exact(5))
        session.setFlagFilter(.reject)
        session.setHasEditsFilter(nil)

        XCTAssertEqual(session.ratingFilter, .exact(5))
        XCTAssertEqual(session.flagFilter, .reject)
        XCTAssertNil(session.hasEditsFilter)
        XCTAssertEqual(session.formatFilter, "ARW")
        XCTAssertEqual(session.cameraFilter, "ILCE")
        XCTAssertEqual(session.lensFilter, "35mm")
        XCTAssertEqual(session.keywordFilter, "Trip")
        XCTAssertNotNil(session.captureDateFilter)
    }

    func testTouchSelectionSupportsToggleSelectAllAndClear() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let first = makePhoto(libraryID: LibraryID(), name: "First.ARW")
        let second = makePhoto(libraryID: LibraryID(), name: "Second.ARW")
        await environment.setPages(
            for: LibraryQuery(scope: .all, sort: .captureDateDescending),
            pages: [[first, second]]
        )

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.photos.count == 2 }

        session.togglePhotoSelection(first.id)
        XCTAssertEqual(session.selectedPhotoIDs, [first.id])
        session.selectAllVisiblePhotos()
        XCTAssertEqual(session.selectedPhotoIDs, Set([first.id, second.id]))
        session.togglePhotoSelection(second.id)
        XCTAssertEqual(session.selectedPhotoIDs, [first.id])
        session.clearPhotoSelection()
        XCTAssertTrue(session.selectedPhotoIDs.isEmpty)
    }

    func testOnlyAPhotoInsideASelectionOfTwoOrMoreIsEditedTogether() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        let (first, second, other) = (PhotoID(), PhotoID(), PhotoID())
        session.togglePhotoSelection(first)
        XCTAssertEqual(session.photosEditedTogether(with: first), [])

        session.togglePhotoSelection(second)

        XCTAssertEqual(session.photosEditedTogether(with: first), [first, second])
        XCTAssertEqual(session.photosEditedTogether(with: other), [], "a photo outside the selection stays alone")
        XCTAssertEqual(session.photosEditedTogether(with: nil), [])
        session.clearPhotoSelection()
        XCTAssertEqual(session.photosEditedTogether(with: first), [])
    }

    func testMarkPhotoEditedUpdatesLoadedBadgeWithoutClearingSelection() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let photo = makePhoto(libraryID: LibraryID(), name: "Edited.ARW")
        await environment.setPages(
            for: LibraryQuery(scope: .all, sort: .captureDateDescending),
            pages: [[photo]]
        )

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.photos.map(\.id) == [photo.id] }
        session.togglePhotoSelection(photo.id)

        session.markPhotoHasEdits(photo.id, hasEdits: true)

        XCTAssertTrue(session.photos[0].hasEdits)
        XCTAssertEqual(session.selectedPhotoIDs, [photo.id])
    }

    func testUpdatePhotoCurationPreservesSelectionAndUpdatesLoadedProjection() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.success([]))
        let photo = makePhoto(libraryID: LibraryID(), name: "Curation.ARW")
        await environment.setPages(
            for: LibraryQuery(scope: .all, sort: .captureDateDescending),
            pages: [[photo]]
        )

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.photos.map(\.id) == [photo.id] }
        session.togglePhotoSelection(photo.id)

        let keyword = PhotoKeyword.make(from: "Trip")!
        session.updatePhotoCuration(
            photoID: photo.id,
            rating: 4,
            flag: .pick,
            keywords: [keyword]
        )

        XCTAssertEqual(session.photos[0].rating, 4)
        XCTAssertEqual(session.photos[0].flag, .pick)
        XCTAssertEqual(session.photos[0].keywords, [keyword])
        XCTAssertEqual(session.selectedPhotoIDs, [photo.id])
    }

    func testFlaggedPhotosLeaveTheFlagFilterAndTheNextPageFollows() async throws {
        let environment = FakeLibraryEnvironment()
        let photos = (0..<3).map { makePhoto(libraryID: LibraryID(), name: "\($0).ARW") }
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending, flag: PhotoFlag.none)
        await environment.setPages(for: query, pages: [Array(photos[0...1]), [photos[2]]])
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.setFlagFilter(PhotoFlag.none)
        try await waitUntil { session.photos.count == 2 }

        session.updatePhotoCuration(photoID: photos[0].id, flag: .reject)
        XCTAssertEqual(session.photos.count, 2, "undo still finds the photo")
        session.removePhotosHiddenByFlagFilter()
        XCTAssertEqual(session.photos.map(\.id), [photos[1].id])
        try await waitUntil { session.photos.map(\.id) == [photos[1].id, photos[2].id] }
        session.removePhotosHiddenByFlagFilter()
        XCTAssertEqual(session.photos.count, 2)
    }

    func testAWindowThatDroppedRowsNeverCountsAsTheWholeResult() async throws {
        let environment = FakeLibraryEnvironment()
        let photos = (0..<350).map { makePhoto(libraryID: LibraryID(), name: "\($0).ARW") }
        let pages = stride(from: 0, to: 350, by: 100).map { Array(photos[$0..<min($0 + 100, 350)]) }
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending, flag: PhotoFlag.none)
        await environment.setPages(for: query, pages: pages)
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.setFlagFilter(PhotoFlag.none)
        for count in [100, 200, 300] {
            try await waitUntil { session.loadState == .loaded && session.photos.count == count }
            XCTAssertFalse(session.holdsWholeResult)
            session.loadNextPage()
        }
        try await waitUntil { session.loadState == .loaded && session.photos.last?.id == photos[349].id }
        XCTAssertEqual(session.photos.count, 300)
        XCTAssertFalse(session.holdsWholeResult)

        session.updatePhotoCuration(photoID: photos[349].id, flag: .pick)
        session.removePhotosHiddenByFlagFilter()
        XCTAssertEqual(session.photos.count, 299)
        XCTAssertFalse(session.holdsWholeResult, "the first 50 photos are still missing")

        await environment.setPages(for: query, pages: [pages[0]])
        session.refresh()
        try await waitUntil { session.loadState == .loaded && session.photos.count == 100 }
        XCTAssertTrue(session.holdsWholeResult)
    }

    func testAppCopyChangesReloadOnlyListsThatShowThem() async throws {
        let environment = FakeLibraryEnvironment()
        let folderID = LibraryID()
        let photo = makePhoto(libraryID: folderID, name: "Folder.ARW")
        let copy = makePhoto(libraryID: .appStorage, name: "Copy.ARW")
        let all = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let folder = LibraryQuery(scope: .source(folderID), sort: .captureDateDescending)
        await environment.setPages(for: folder, pages: [[photo]])
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.select(.source(folderID))
        try await waitUntil { session.loadState == .loaded && session.photos.map(\.id) == [photo.id] }
        session.togglePhotoSelection(photo.id)
        session.appCopiesDidChange()
        XCTAssertEqual(session.loadState, .loaded)

        await environment.setPages(for: all, pages: [[photo]])
        session.select(.smart(.all))
        try await waitUntil { session.loadState == .loaded }
        await environment.setPages(for: all, pages: [[photo, copy]])
        session.appCopiesDidChange()
        try await waitUntil { session.loadState == .loaded && session.photos.map(\.id) == [photo.id, copy.id] }
        XCTAssertEqual(session.selectedPhotoIDs, [photo.id], "new photos do not end a selection")
    }

    /// Pages one by one, so the loaded rows span more than the first page.
    private func loadAllPages(of session: LibraryBrowserSession, count: Int) async throws {
        try await waitUntil { session.loadState == .loaded }
        while session.photos.count < count {
            let loaded = session.photos.count
            session.loadNextPage()
            try await waitUntil { session.loadState == .loaded && session.photos.count > loaded }
        }
    }

    func testAppCopyChangesKeepTheLoadedRowsAndTheScrollPosition() async throws {
        let environment = FakeLibraryEnvironment()
        let photos = (1...3).map { makePhoto(libraryID: .appStorage, name: "\($0).ARW") }
        let added = makePhoto(libraryID: .appStorage, name: "New.ARW")
        let all = LibraryQuery(scope: .all, sort: .captureDateDescending)
        await environment.setPages(for: all, pages: photos.map { [$0] })
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await loadAllPages(of: session, count: 2)

        var shown: [Int] = []
        let observation = session.objectWillChange.sink { _ in shown.append(session.photos.count) }
        await environment.setPages(for: all, pages: [[added, photos[0]], [photos[1]], [photos[2]]])
        session.appCopiesDidChange()
        // The end of the list is reached while the rows are read again.
        session.loadNextPage()
        try await waitUntil { session.photos.count == 4 && session.loadState == .loaded }
        observation.cancel()
        XCTAssertEqual(session.photos.map(\.id), [added.id] + photos.map(\.id))
        XCTAssertFalse(shown.contains(0), "the rows stay visible")
        XCTAssertNil(session.pendingScrollAnchor)

        // The last row is gone: the list ends where the library ends.
        await environment.setPages(for: all, pages: [[added, photos[0]], [photos[1]]])
        session.appCopiesDidChange()
        try await waitUntil { session.loadState == .loaded && session.photos.count == 3 }
        XCTAssertEqual(session.photos.map(\.id), [added.id, photos[0].id, photos[1].id])
    }

    /// Full pages, as many as the window holds and more.
    private func makePages(_ count: Int) -> [[PhotoAsset]] {
        (0..<count).map { page in
            (0..<LibraryQueryEngine.windowPageSize).map { makePhoto(libraryID: .appStorage, name: "\(page)-\($0).ARW") }
        }
    }

    private func paged(_ photos: [PhotoAsset]) -> [[PhotoAsset]] {
        stride(from: 0, to: photos.count, by: LibraryQueryEngine.windowPageSize).map {
            Array(photos[$0..<min($0 + LibraryQueryEngine.windowPageSize, photos.count)])
        }
    }

    func testARefreshStaysOnTheFirstPageWhenItsLastPhotoMovesFarDown() async throws {
        let environment = FakeLibraryEnvironment()
        let all = LibraryQuery(scope: .all, sort: .captureDateDescending)
        var photos = makePages(5).flatMap { $0 }
        await environment.setPages(for: all, pages: paged(photos))
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        photos.insert(photos.remove(at: 99), at: 450)
        await environment.setPages(for: all, pages: paged(photos))
        session.appCopiesDidChange()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), photos.prefix(100).map(\.id))
        session.loadNextPage()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), photos.prefix(200).map(\.id))
    }

    func testARefreshAtTheEndOfALongListKeepsItsRowsAndNeverClaimsToHoldAll() async throws {
        let environment = FakeLibraryEnvironment()
        let all = LibraryQuery(scope: .all, sort: .captureDateDescending)
        var photos = makePages(5).flatMap { $0 }
        await environment.setPages(for: all, pages: paged(photos))
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        while session.photos.last?.id != photos.last?.id {
            let last = session.photos.last?.id
            session.loadNextPage()
            try await waitUntil { session.loadState == .loaded && session.photos.last?.id != last }
        }
        let shown = session.photos.map(\.id)
        XCTAssertEqual(shown, photos.suffix(300).map(\.id))
        XCTAssertFalse(session.holdsWholeResult)

        photos.insert(makePhoto(libraryID: .appStorage, name: "New.ARW"), at: 0)
        await environment.setPages(for: all, pages: paged(photos))
        await environment.setGated(true)
        session.appCopiesDidChange()
        try await waitUntilAsync { await environment.gatedEntryCount == 1 }
        XCTAssertFalse(session.holdsWholeResult, "the running read must not change what the grid says")
        await environment.openGate()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), shown)
        XCTAssertFalse(session.holdsWholeResult)
    }

    func testARefreshStillShowsRowsAfterMostOfTheListIsGone() async throws {
        let environment = FakeLibraryEnvironment()
        let all = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let photos = makePages(5).flatMap { $0 }
        await environment.setPages(for: all, pages: paged(photos))
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        for page in 2...5 {
            session.loadNextPage()
            try await waitUntil { session.loadState == .loaded && session.photos.last?.id == photos[page * 100 - 1].id }
        }

        // The first row of the window moves to the end.
        var moved = photos
        moved.append(moved.remove(at: 200))
        await environment.setPages(for: all, pages: paged(moved))
        session.appCopiesDidChange()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), moved.suffix(300).map(\.id))

        let left = Array(photos.prefix(150))
        await environment.setPages(for: all, pages: paged(left))
        session.appCopiesDidChange()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), left.map(\.id))
        XCTAssertTrue(session.holdsWholeResult)
    }

    /// Starts a session with `photos` and scrolls until `count` rows were read.
    private func scrolledSession(
        _ environment: FakeLibraryEnvironment, _ photos: [PhotoAsset], rows count: Int
    ) async throws -> LibraryBrowserSession {
        await environment.setPages(for: Self.allPhotos, pages: [photos])
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }
        for end in stride(from: 200, through: count, by: 100) {
            session.loadNextPage()
            try await waitUntil { session.loadState == .loaded && session.photos.last?.id == photos[end - 1].id }
        }
        return session
    }

    private static let allPhotos = LibraryQuery(scope: .all, sort: .captureDateDescending)

    private func refresh(
        _ session: LibraryBrowserSession, _ environment: FakeLibraryEnvironment, with photos: [PhotoAsset]
    ) async throws {
        await environment.setPages(for: Self.allPhotos, pages: [photos])
        session.appCopiesDidChange()
        try await waitUntil { session.loadState == .loaded }
    }

    func testNewPhotosAppearWithoutMovingTheGridOrTheSelection() async throws {
        let environment = FakeLibraryEnvironment()
        let folder = makeFolder()
        await environment.setSourcesResult(.success([folder]))
        let photos = (0..<800).map { makePhoto(libraryID: folder.id, name: "IMG_\($0).ARW") }
        // At the top of the list, and after the window has let its first rows go.
        for (rows, shown) in [(100, 0..<100), (500, 200..<500)] {
            let session = try await scrolledSession(environment, photos, rows: rows)
            try await waitUntil { session.updater.status[folder.id] == .upToDate }
            session.togglePhotoSelection(photos[shown.lowerBound].id)

            let new = (0..<700).map { makePhoto(libraryID: folder.id, name: "New\($0).ARW") }
            var result = makeScanResult(libraryID: folder.id)
            result.addedPhotoIDs = new.map(\.id)
            await environment.setScanScript(for: folder.id, events: [.started(folder.id), .finished(result)])
            await environment.setPages(for: Self.allPhotos, pages: [new + photos])
            await environment.setFolderChange(.changed, for: folder.id)
            await session.setActive(true)
            try await waitUntil { session.updater.status[folder.id] == .updated && session.loadState == .loaded }

            XCTAssertEqual(session.operationState, .idle, "Nothing covers the screen")
            XCTAssertNil(session.sourceProgress[folder.id])
            XCTAssertEqual(session.newPhotoIDs, Set(new.map(\.id)))
            let ids = session.photos.map(\.id)
            XCTAssertEqual(ids.suffix(shown.count), ArraySlice(photos[shown].map(\.id)))
            XCTAssertEqual(ids.count, shown.lowerBound == 0 ? 800 : shown.count)
            XCTAssertEqual(session.selectedPhotoIDs, [photos[shown.lowerBound].id])
        }
    }

    func testOnlyNewPhotosCanBeShown() async throws {
        let environment = FakeLibraryEnvironment()
        let folder = makeFolder(), other = makeFolder(name: "Other")
        await environment.setSourcesResult(.success([folder, other]))
        let old = makePhoto(libraryID: folder.id), new = makePhoto(libraryID: folder.id)
        let session = try await scrolledSession(environment, [new, old], rows: 100)
        var result = makeScanResult(libraryID: folder.id)
        result.addedPhotoIDs = [new.id]
        await session.updater.record(result)
        XCTAssertTrue(session.updater.isNew(new))
        XCTAssertFalse(session.updater.isNew(old))

        session.setShowsOnlyNewPhotos(true)
        XCTAssertEqual(session.currentQuery.photoIDs, [new.id])
        session.select(.source(other.id))
        XCTAssertFalse(session.showsOnlyNewPhotos)
        XCTAssertEqual(session.newPhotoIDs, [])
        session.select(.source(folder.id))
        session.setShowsOnlyNewPhotos(true)
        XCTAssertEqual(session.newPhotoCount, 1)
        session.select(.folder(libraryID: folder.id, relativePath: "Trip"))
        XCTAssertEqual(session.newPhotoCount, 0, "The photo can be somewhere else in the source")
        session.dismissNewPhotos()
        XCTAssertTrue(session.updater.isNew(new))
        session.select(.source(folder.id))
        session.dismissNewPhotos()
        XCTAssertFalse(session.showsOnlyNewPhotos)
        XCTAssertFalse(session.updater.isNew(new))
        session.setShowsOnlyNewPhotos(true)
        XCTAssertFalse(session.showsOnlyNewPhotos, "The last one was just seen")
    }

    /// Without this the grid would stay empty, and nothing on it leads back.
    func testOnlyNewPhotosEndsWhenNoneAreLeft() async throws {
        let environment = FakeLibraryEnvironment()
        let folder = makeFolder(), other = makeFolder(name: "Other")
        let old = makePhoto(libraryID: other.id), new = makePhoto(libraryID: folder.id)
        for removesSource in [true, false] {
            await environment.setSourcesResult(.success([folder, other]))
            await environment.setFolderChange(.none, for: folder.id)
            let session = try await scrolledSession(environment, [new, old], rows: 100)
            var result = makeScanResult(libraryID: folder.id)
            result.addedPhotoIDs = [new.id]
            await session.updater.record(result)
            session.setShowsOnlyNewPhotos(true)
            try await waitUntil { session.loadState == .loaded }

            await environment.setPages(for: Self.allPhotos, pages: [[old]])
            if removesSource {
                await session.removeSource(folder.id)
            } else {
                await environment.setExistingPhotos([])
                await environment.setScanScript(for: folder.id, events: [.finished(makeScanResult(libraryID: folder.id))])
                await environment.setFolderChange(.changed, for: folder.id)
                await session.setActive(true)
                try await waitUntil { session.updater.status[folder.id] == .updated }
            }
            XCTAssertFalse(session.showsOnlyNewPhotos)
            try await waitUntil { session.photos.map(\.id) == [old.id] }
        }
    }

    func testRepeatedRefreshesDoNotMakeTheWindowLonger() async throws {
        for (rows, shown) in [(100, 0..<100), (500, 200..<500)] {
            let environment = FakeLibraryEnvironment()
            var photos = makePages(8).flatMap { $0 }
            let session = try await scrolledSession(environment, photos, rows: rows)
            let before = photos[shown].map(\.id)
            for added in 1...3 {
                photos.insert(makePhoto(libraryID: .appStorage, name: "New\(added).ARW"), at: 0)
                for _ in 1...2 {
                    try await refresh(session, environment, with: photos)
                    let new = shown.lowerBound == 0 ? photos.prefix(added).map(\.id) : []
                    XCTAssertEqual(session.photos.map(\.id), new + before)
                }
            }
            // The cursor still belongs to the last row.
            session.loadNextPage()
            try await waitUntil { session.loadState == .loaded }
            let end = shown.upperBound + 3
            XCTAssertEqual(session.photos.last?.id, photos[end + 99].id)
            XCTAssertEqual(Set(session.photos.map(\.id)).count, session.photos.count)
        }
    }

    /// Many photos arrive at once, and the last one of them a little later.
    func testManyNewPhotosDoNotPushTheShownOnesAway() async throws {
        let environment = FakeLibraryEnvironment()
        var photos = makePages(8).flatMap { $0 }
        let session = try await scrolledSession(environment, photos, rows: 100)
        let before = photos[0..<100].map(\.id)
        for count in [700, 1, 0] {
            let new = (0..<count).map { makePhoto(libraryID: .appStorage, name: "New\(count)-\($0).ARW") }
            photos = new + photos
            await environment.setPages(for: Self.allPhotos, pages: [photos])
            session.refreshLoadedPhotos(adding: count)
            try await waitUntil { session.loadState == .loaded }
            XCTAssertEqual(session.photos.map(\.id), photos.prefix(session.photos.count).map(\.id))
            XCTAssertTrue(Set(session.photos.map(\.id)).isSuperset(of: before), "after \(count) more")
        }
    }

    func testARefreshKeepsTheWindowWhenManyRowsBeforeItAreGone() async throws {
        let environment = FakeLibraryEnvironment()
        let photos = makePages(20).flatMap { $0 }
        let session = try await scrolledSession(environment, photos, rows: 1_300)
        let shown = photos[1_000..<1_300].map(\.id)
        XCTAssertEqual(session.photos.map(\.id), shown)

        let left = Array(photos.dropFirst(900))
        for _ in 1...2 {
            try await refresh(session, environment, with: left)
            XCTAssertEqual(session.photos.map(\.id), shown)
        }
        session.loadNextPage()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), left[200..<500].map(\.id))
    }

    /// "Recently edited" moves a photo to the top when its edit is saved.
    func testARefreshDoesNotFollowOnePhotoThatMoves() async throws {
        for moved in [200, 350, 499] {
            for place in [0, 180, 560, 790] {
                let environment = FakeLibraryEnvironment()
                var photos = makePages(8).flatMap { $0 }
                let session = try await scrolledSession(environment, photos, rows: 500)
                let others = photos[200..<500].map(\.id).filter { $0 != photos[moved].id }
                photos.insert(photos.remove(at: moved), at: place)
                try await refresh(session, environment, with: photos)
                let shown = session.photos.map(\.id)
                XCTAssertEqual(shown.first, others.first, "\(moved) to \(place)")
                XCTAssertTrue(Set(others).isSubset(of: shown), "\(moved) to \(place)")
                XCTAssertTrue((300...400).contains(shown.count), "\(moved) to \(place): \(shown.count)")
            }
        }
    }

    func testARefreshKeepsTheRowsThatNewOnesPushDown() async throws {
        let environment = FakeLibraryEnvironment()
        var photos = makePages(3).flatMap { $0 }
        let session = try await scrolledSession(environment, photos, rows: 100)
        photos.insert(contentsOf: (0..<50).map { makePhoto(libraryID: .appStorage, name: "New\($0).ARW") }, at: 60)
        try await refresh(session, environment, with: photos)
        XCTAssertEqual(session.photos.map(\.id), photos.prefix(150).map(\.id))
    }

    func testARefreshStaysInPlaceWhenABatchMovesToTheTop() async throws {
        let environment = FakeLibraryEnvironment()
        let photos = makePages(8).flatMap { $0 }
        let session = try await scrolledSession(environment, photos, rows: 500)
        let batch = Array(photos[260..<310])
        let ids = Set(batch.map(\.id))
        try await refresh(session, environment, with: batch + photos.filter { !ids.contains($0.id) })
        let shown = session.photos.map(\.id)
        XCTAssertEqual(shown.first, photos[200].id)
        XCTAssertTrue(Set(photos[200..<500].map(\.id)).subtracting(ids).isSubset(of: shown))
        XCTAssertEqual(shown.count, 300)
    }

    func testTheWindowNeverHoldsMoreThanOneExtraPage() async throws {
        for (rows, total) in [(100, 1_000), (500, 500), (300, 300)] {
            let environment = FakeLibraryEnvironment()
            var photos = Array(makePages(10).flatMap { $0 }.prefix(total))
            let session = try await scrolledSession(environment, photos, rows: rows)
            for round in 0..<9 {
                let added = (0..<50).map { makePhoto(libraryID: .appStorage, name: "New\(round)-\($0).ARW") }
                photos.insert(contentsOf: added, at: rows == 500 ? photos.count : 0)
                try await refresh(session, environment, with: photos)
                let start = try XCTUnwrap(photos.firstIndex { $0.id == session.photos[0].id })
                XCTAssertEqual(session.photos.map(\.id), photos[start...].prefix(session.photos.count).map(\.id))
                XCTAssertLessThanOrEqual(session.photos.count, 400)
            }
            // The rest is one page away.
            let last = session.photos.last?.id
            session.loadNextPage()
            try await waitUntil { session.loadState == .loaded && session.photos.last?.id != last }
            XCTAssertEqual(session.photos.count, 300)
        }
    }

    func testARefreshShowsNewRowsAfterTheEndOfTheList() async throws {
        let environment = FakeLibraryEnvironment()
        let photos = makePages(2).flatMap { $0 }
        let session = try await scrolledSession(environment, Array(photos.prefix(3)), rows: 3)
        try await refresh(session, environment, with: Array(photos.prefix(5)))
        XCTAssertEqual(session.photos.map(\.id), photos.prefix(5).map(\.id))
        XCTAssertTrue(session.holdsWholeResult)
        try await refresh(session, environment, with: photos)
        XCTAssertEqual(session.photos.count, 200)
    }

    func testARefreshReadsAsFarAsTheUserScrolled() async throws {
        let environment = FakeLibraryEnvironment()
        let all = LibraryQuery(scope: .all, sort: .captureDateDescending)
        let photos = (0..<25).map { makePhoto(libraryID: .appStorage, name: "\($0).ARW") }
        await environment.setPages(for: all, pages: photos.map { [$0] })
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await loadAllPages(of: session, count: 24)
        session.appCopiesDidChange()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.map(\.id), photos.prefix(24).map(\.id))
    }

    func testAChangeDuringAnAppCopyRefreshIsNotReplacedByOlderRows() async throws {
        let environment = FakeLibraryEnvironment()
        let photo = makePhoto(libraryID: .appStorage, name: "Copy.ARW")
        var picked = photo
        picked.flag = .pick
        let all = LibraryQuery(scope: .all, sort: .captureDateDescending)
        await environment.setPages(for: all, pages: [[photo]])
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntil { session.loadState == .loaded }

        await environment.setGated(true)
        session.appCopiesDidChange()
        try await waitUntilAsync { await environment.gatedEntryCount == 1 }
        session.updatePhotoCuration(photoID: photo.id, flag: .pick)
        try await waitUntilAsync { await environment.gatedEntryCount == 2 }
        await environment.setPages(for: all, pages: [[picked]])
        await environment.openGate()
        try await waitUntil { session.loadState == .loaded }
        XCTAssertEqual(session.photos.first?.flag, .pick)
    }

    func testAppCopyChangesDoNotDisturbTheReturnToTheOpenedPhoto() async throws {
        let environment = FakeLibraryEnvironment()
        let photos = (1...3).map { makePhoto(libraryID: .appStorage, name: "\($0).ARW") }
        let all = LibraryQuery(scope: .all, sort: .captureDateDescending)
        await environment.setPages(for: all, pages: photos.map { [$0] })
        await environment.setResolveResult(for: photos[1].id, .success(.appCopy(documentID: UUID())))
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await loadAllPages(of: session, count: 2)
        _ = await session.openAsset(for: photos[1])

        // While the position is being restored, and before the grid used it.
        session.restoreGridPosition()
        session.appCopiesDidChange()
        try await waitUntil { session.pendingScrollAnchor == photos[1].id }
        XCTAssertEqual(session.photos.map(\.id), photos.prefix(2).map(\.id))
        session.appCopiesDidChange()
        try await waitUntil { session.loadState == .loaded && session.pendingScrollAnchor == photos[1].id }
        XCTAssertEqual(session.photos.map(\.id), photos.prefix(2).map(\.id))
    }

    func testAppCopyChangesDoNotHideAStartupFailure() async throws {
        let environment = FakeLibraryEnvironment()
        await environment.setSourcesResult(.failure(FakeEnvironmentError.unconfigured))
        await environment.setRestoreSourcesGated(true)
        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.start()
        try await waitUntilAsync { await environment.restoreSourcesEntryCount == 1 }
        session.appCopiesDidChange()
        await environment.openRestoreSourcesGate()
        try await waitUntil { if case .failed = session.loadState { true } else { false } }
        session.appCopiesDidChange()
        guard case .failed = session.loadState else { return XCTFail("the failure must stay visible") }
    }

    func testAppCopyChangesReloadEveryListOfAppCopies() async throws {
        for selection in [LibrarySelection.smart(.appStorage), .smart(.recentlyEdited), .source(.appStorage)] {
            let environment = FakeLibraryEnvironment()
            let copy = makePhoto(libraryID: .appStorage, name: "Copy.ARW")
            let added = makePhoto(libraryID: .appStorage, name: "New.ARW")
            let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
            session.select(selection)
            await environment.setPages(for: session.currentQuery, pages: [[copy]])
            session.refresh()
            try await waitUntil { session.photos.map(\.id) == [copy.id] }
            await environment.setPages(for: session.currentQuery, pages: [[copy, added]])
            session.appCopiesDidChange()
            try await waitUntil { session.photos.map(\.id) == [copy.id, added.id] }
        }
    }

    func testRefreshReloadsTheFilteredPageAndClearsSelection() async throws {
        let environment = FakeLibraryEnvironment()
        let libraryID = LibraryID()
        let photo = makePhoto(libraryID: libraryID, name: "Original.ARW")
        let copy = makePhoto(libraryID: libraryID, name: "Virtual Copy.ARW")
        let query = LibraryQuery(scope: .all, sort: .captureDateDescending, rating: .exact(4))
        await environment.setPages(for: query, pages: [[photo]])

        let session = LibraryBrowserSession(dependencies: makeDependencies(environment))
        session.setRatingFilter(.exact(4))
        try await waitUntil { session.photos.map(\.id) == [photo.id] }
        session.togglePhotoSelection(photo.id)
        await environment.setPages(for: query, pages: [[photo, copy]])

        session.refresh()
        XCTAssertTrue(session.selectedPhotoIDs.isEmpty)
        try await waitUntil { session.loadState == .loaded && session.photos.map(\.id) == [photo.id, copy.id] }
        let queries = await environment.fetchQueries
        XCTAssertEqual(queries, [query, query])
    }
}
