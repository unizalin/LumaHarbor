import Foundation
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// A synthetic, in-memory walk for one root: no real directory enumeration,
/// no real files on disk. `nextPage()` only ever hands back what was built
/// up front, capped at the scanner's own batch size upstream (`FolderScanner`
/// slices `pages` before this type ever sees them isn't required here since
/// each page is already pre-sized).
private final class SyntheticCursor: FolderScanCursor, @unchecked Sendable {
    private let lock = NSLock()
    private var pages: [FolderScanPage]
    private var pageCallCount = 0

    init(pages: [FolderScanPage]) {
        self.pages = pages
    }

    var nextPageCallCount: Int {
        lock.lock(); defer { lock.unlock() }
        return pageCallCount
    }

    func nextPage() -> FolderScanPage {
        lock.lock()
        defer { lock.unlock() }
        pageCallCount += 1
        return pages.isEmpty ? FolderScanPage(isAtEnd: true) : pages.removeFirst()
    }

    func close() {}
}

/// Dispatches to one `SyntheticCursor` per root, so a single `FolderScanner`
/// shared by every library in the service can still drive several distinct
/// 10,000-entry synthetic walks concurrently.
private struct SyntheticCursorFactory: FolderScanCursorFactory {
    let cursorsByRoot: [URL: SyntheticCursor]

    func makeCursor(root: URL, supportedExtensions: Set<String>, batchSize: Int) -> any FolderScanCursor {
        cursorsByRoot[root] ?? SyntheticCursor(pages: [FolderScanPage(isAtEnd: true)])
    }
}

/// Task 3 §13: three sources, 10,000 synthetic entries apiece, routed through
/// `PhotoLibraryService.scanLibraries` and the new `MultiSourceScanCoordinator`
/// -- proving volume, exactly-once delivery, the two-slot budget, and that
/// prune/`lastScanAt` safety survives being routed through the new
/// multi-source plumbing instead of a single `scan(libraryID:)` call.
///
/// Every synthetic entry's `url` points at a path that was never created on
/// disk. `FingerprintCalculator` therefore fails it, and it becomes a
/// `.photoFailed` event -- a real, individually-accounted-for per-photo
/// outcome through the unmodified production pipeline (spec §10), not a
/// shortcut around it. That is what makes 30,000 entries cheap: no file I/O,
/// no RAW decode, just 30,000 real (fast) failed `stat` calls plus 30,000
/// real backpressured send/receive round trips through the exact same
/// `AcknowledgedAsyncChannel` a single-source scan already uses. A scan
/// completing this way is still a *successful* scan (`wasCancelled == false`)
/// -- that only depends on whether the run was cancelled or superseded, not
/// on how many individual files failed -- so `lastScanAt` and pruning both
/// still exercise their real, unmodified gates.
final class MultiSourceBoundedScanTests: TemporaryDirectoryTestCase {
    private func waitUntil(
        _ description: String,
        timeout: TimeInterval = 10,
        _ condition: @Sendable () async -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for \(description)")
    }

    private func addLibrary(
        _ service: PhotoLibraryService,
        at url: URL,
        displayName: String
    ) async throws -> LibraryFolder {
        do {
            return try await service.addLibrary(at: url, displayName: displayName)
        } catch let error as LibraryError {
            if case .bookmark = error {
                throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
            }
            throw error
        }
    }

    /// `count` synthetic `ScannedFile`s under `root`, chunked into
    /// `FolderScanPage`s of `pageSize`, terminated by an empty `isAtEnd` page
    /// -- exactly the shape `FileManagerFolderScanCursor` itself produces.
    private func syntheticPages(root: URL, sourceTag: String, count: Int, pageSize: Int) -> [FolderScanPage] {
        var pages: [FolderScanPage] = []
        var remaining = count
        var index = 0
        while remaining > 0 {
            let thisPageCount = min(pageSize, remaining)
            var files: [ScannedFile] = []
            files.reserveCapacity(thisPageCount)
            for _ in 0..<thisPageCount {
                let relativePath = "\(sourceTag)/file-\(String(format: "%05d", index)).ARW"
                files.append(ScannedFile(
                    url: root.appendingPathComponent(relativePath),
                    relativePath: relativePath,
                    fileSize: 128
                ))
                index += 1
            }
            pages.append(FolderScanPage(files: files))
            remaining -= thisPageCount
        }
        pages.append(FolderScanPage(isAtEnd: true))
        return pages
    }

    // MARK: - 3 x 10,000 volume, concurrency and backpressure

    func testThreeSourcesTenThousandEachArriveExactlyOnceWithBoundedConcurrency() async throws {
        let perSourceCount = 10_000
        let rootA = try makeSubdirectory("VolumeRootA")
        let rootB = try makeSubdirectory("VolumeRootB")
        let rootC = try makeSubdirectory("VolumeRootC")

        let cursorA = SyntheticCursor(pages: syntheticPages(root: rootA, sourceTag: "A", count: perSourceCount, pageSize: 100))
        let cursorB = SyntheticCursor(pages: syntheticPages(root: rootB, sourceTag: "B", count: perSourceCount, pageSize: 100))
        let cursorC = SyntheticCursor(pages: syntheticPages(root: rootC, sourceTag: "C", count: perSourceCount, pageSize: 100))
        let factory = SyntheticCursorFactory(cursorsByRoot: [rootA: cursorA, rootB: cursorB, rootC: cursorC])

        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("VolumeAppSupport")),
            decoder: GatedScanDecoder(),
            scanner: FolderScanner(batchSize: 100, cursorFactory: factory)
        )

        let libraryA = try await addLibrary(service, at: rootA, displayName: "Volume A")
        let libraryB = try await addLibrary(service, at: rootB, displayName: "Volume B")
        let libraryC = try await addLibrary(service, at: rootC, displayName: "Volume C")

        // A stale row pre-existing in A's index, never re-seen by any of A's
        // 10,000 synthetic entries: a *successfully completing* scan (spec
        // §9) must still prune it, exactly as an unmodified single-source
        // scan would.
        let staleAssetID = PhotoID()
        let indexStore = await service.indexStore
        try indexStore.upsert(photos: [
            PhotoAsset(
                id: staleAssetID,
                libraryID: libraryA.id,
                relativePath: "A/deleted-before-rescan.ARW",
                fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "stale"),
                lastSeenAt: Date().addingTimeInterval(-3600)
            )
        ])

        actor Collector {
            private var seen: Set<String> = []
            private(set) var duplicateCount = 0
            private var activeSources: Set<LibraryID> = []
            private(set) var maximumActiveSources = 0
            private var finishedResults: [LibraryID: LibraryScanResult] = [:]

            func record(libraryID: LibraryID, event: LibraryScanEvent) {
                switch event {
                case .started:
                    activeSources.insert(libraryID)
                    maximumActiveSources = max(maximumActiveSources, activeSources.count)
                case .photoFailed(let relativePath, _):
                    let key = "\(libraryID.description)/\(relativePath)"
                    if !seen.insert(key).inserted { duplicateCount += 1 }
                case .photosIndexed:
                    break
                case .finished(let result):
                    finishedResults[libraryID] = result
                    activeSources.remove(libraryID)
                case .failed:
                    activeSources.remove(libraryID)
                }
            }

            var seenCount: Int { seen.count }
            var results: [LibraryID: LibraryScanResult] { finishedResults }
        }

        let collector = Collector()
        await service.scanLibraries(
            [libraryA.id, libraryB.id, libraryC.id],
            selectedLibraryID: libraryA.id
        ) { libraryID, event in
            await collector.record(libraryID: libraryID, event: event)
        }

        // 1 & 2: every (LibraryID, relativePath) arrived exactly once.
        let seenCount = await collector.seenCount
        let duplicateCount = await collector.duplicateCount
        XCTAssertEqual(seenCount, perSourceCount * 3, "Not every synthetic entry arrived exactly once")
        XCTAssertEqual(duplicateCount, 0, "A synthetic entry arrived more than once")

        // 3 & 5: the coordinator's two-slot budget was honoured -- the third
        // source could only ever have started once one of the first two
        // slots freed.
        let maximumActiveSources = await collector.maximumActiveSources
        XCTAssertLessThanOrEqual(maximumActiveSources, 2, "More than two sources scanned concurrently")

        // 4: each underlying pipeline's own retained-batch bound is
        // untouched -- `AcknowledgedAsyncChannel` still holds at most one
        // parked, undelivered event per source, since `scanLibraries` awaits
        // `onEvent` for every event before requesting the next one (no
        // buffering bridge of its own).
        for cursor in [cursorA, cursorB, cursorC] {
            // Every page was actually consumed to the terminal `isAtEnd`
            // page -- proof the walk ran to completion under backpressure
            // rather than silently truncating.
            XCTAssertGreaterThanOrEqual(
                cursor.nextPageCallCount, perSourceCount / 100 + 1,
                "A source's cursor was not driven to completion"
            )
        }

        // 9: every source completed successfully (none cancelled), so each
        // must have its own `lastScanAt` recorded.
        let results = await collector.results
        for libraryID in [libraryA.id, libraryB.id, libraryC.id] {
            let result = try XCTUnwrap(results[libraryID], "Missing a finished event for \(libraryID)")
            XCTAssertFalse(result.wasCancelled)
            XCTAssertEqual(result.failedCount, perSourceCount)
            let folder = await service.library(id: libraryID)
            XCTAssertNotNil(folder?.lastScanAt, "A successfully completed source did not record lastScanAt")
        }

        // The stale pre-existing row in A, never re-seen by any of the
        // 30,000 synthetic entries, must have been pruned by A's successful
        // completion.
        let survivorsInA = try await service.photos(inLibrary: libraryA.id)
        XCTAssertFalse(
            survivorsInA.contains { $0.id == staleAssetID },
            "A successfully completed scan failed to prune a row it never saw again"
        )
    }

    // MARK: - Cancellation never prunes

    func testCancellingAMultiSourceScanNeverPrunesTheStillInFlightSources() async throws {
        let rootB = try makeSubdirectory("CancelRootB")
        let rootC = try makeSubdirectory("CancelRootC")

        let gate = InspectionGate()
        let decoder = GatedScanDecoder()
        decoder.gate = gate
        // Every file across both sources stalls: this test only cares that
        // cancelling the whole multi-source run leaves both still-in-flight
        // sources untouched, not about partial progress within either.
        decoder.gateAfterFileCount = 0

        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("CancelAppSupport")),
            decoder: decoder,
            scanner: FolderScanner(batchSize: 1)
        )

        for name in ["one.ARW", "two.ARW"] {
            try writeFile(Data("cancel test bytes".utf8), at: rootB.appendingPathComponent(name))
            try writeFile(Data("cancel test bytes".utf8), at: rootC.appendingPathComponent(name))
        }

        let libraryB = try await addLibrary(service, at: rootB, displayName: "Cancel B")
        let libraryC = try await addLibrary(service, at: rootC, displayName: "Cancel C")

        // A stale row in each: cancellation must leave both exactly as they
        // are, never mistaking "not re-seen because the scan never got that
        // far" for "genuinely gone" (spec §11).
        let indexStore = await service.indexStore
        for libraryID in [libraryB.id, libraryC.id] {
            try indexStore.upsert(photos: [
                PhotoAsset(
                    id: PhotoID(),
                    libraryID: libraryID,
                    relativePath: "pre-existing.ARW",
                    fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "stale"),
                    lastSeenAt: Date().addingTimeInterval(-3600)
                )
            ])
        }
        let beforeB = try await service.photos(inLibrary: libraryB.id)
        let beforeC = try await service.photos(inLibrary: libraryC.id)

        let runTask = Task {
            await service.scanLibraries([libraryB.id, libraryC.id], selectedLibraryID: nil) { _, _ in }
        }

        await waitUntil("both sources to stall inside inspection") { gate.started >= 2 }
        runTask.cancel()
        gate.release()
        await runTask.value

        for (libraryID, before) in [(libraryB.id, beforeB), (libraryC.id, beforeC)] {
            let after = try await service.photos(inLibrary: libraryID)
            XCTAssertEqual(
                Set(after.map(\.id)), Set(before.map(\.id)),
                "A cancelled multi-source scan pruned or altered rows for \(libraryID)"
            )
            let folder = await service.library(id: libraryID)
            XCTAssertNil(folder?.lastScanAt, "A cancelled scan recorded a successful lastScanAt")
        }
    }

    // MARK: - Selected-source priority, end to end

    func testSelectedSourcePriorityIsHonoredThroughScanLibraries() async throws {
        let rootBlockerA = try makeSubdirectory("PriorityBlockerA")
        let rootBlockerB = try makeSubdirectory("PriorityBlockerB")
        let rootNormal = try makeSubdirectory("PriorityNormal")
        let rootSelected = try makeSubdirectory("PrioritySelected")

        let gate = InspectionGate()
        let decoder = GatedScanDecoder()
        decoder.gate = gate
        decoder.gateAfterFileCount = 0

        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("PriorityAppSupport")),
            decoder: decoder,
            scanner: FolderScanner(batchSize: 1)
        )

        for root in [rootBlockerA, rootBlockerB, rootNormal, rootSelected] {
            try writeFile(Data("priority test bytes".utf8), at: root.appendingPathComponent("one.ARW"))
        }

        let blockerA = try await addLibrary(service, at: rootBlockerA, displayName: "Blocker A")
        let blockerB = try await addLibrary(service, at: rootBlockerB, displayName: "Blocker B")
        let normalSource = try await addLibrary(service, at: rootNormal, displayName: "Normal")
        let selectedSource = try await addLibrary(service, at: rootSelected, displayName: "Selected")

        actor StartOrder {
            private(set) var order: [LibraryID] = []
            func record(_ id: LibraryID) { order.append(id) }
        }
        let startOrder = StartOrder()

        func run(_ libraryID: LibraryID, selected: LibraryID?) -> Task<Void, Never> {
            Task {
                await service.scanLibraries([libraryID], selectedLibraryID: selected) { id, event in
                    if case .started = event { await startOrder.record(id) }
                }
            }
        }

        // Occupy both slots first, sequentially, so their relative order is
        // deterministic before the priority pair ever arrives.
        let blockerTaskA = run(blockerA.id, selected: nil)
        await waitUntil("blocker A to start") { gate.started >= 1 }
        let blockerTaskB = run(blockerB.id, selected: nil)
        await waitUntil("blocker B to start") { gate.started >= 2 }

        // `normalSource` queues first; `selectedSource` arrives afterwards
        // but with priority, and must still be scheduled first once a slot
        // frees.
        let coordinator = await service.scanCoordinator
        let normalTask = run(normalSource.id, selected: nil)
        try await waitForQueue([normalSource.id], in: coordinator)
        let selectedTask = run(selectedSource.id, selected: selectedSource.id)
        try await waitForQueue([normalSource.id, selectedSource.id], in: coordinator)

        // Free one slot only. With both free, both sources start at once and
        // their order says nothing about priority.
        blockerTaskA.cancel()
        await waitUntil("one queued source to start") { gate.started >= 3 }
        let active = await coordinator.activeLibraryIDs
        XCTAssertEqual(
            active, [blockerB.id, selectedSource.id],
            "The selected-priority source must start before the earlier-queued normal source"
        )
        let queued = await coordinator.queuedLibraryIDs
        XCTAssertEqual(queued, [normalSource.id])
        // The event must be recorded before the next source may start.
        for _ in 0..<5_000 where await !startOrder.order.contains(selectedSource.id) {
            try await Task.sleep(for: .milliseconds(1))
        }
        let recorded = await startOrder.order
        XCTAssertTrue(recorded.contains(selectedSource.id))
        gate.release()

        await blockerTaskA.value
        await blockerTaskB.value
        await normalTask.value
        await selectedTask.value

        let order = await startOrder.order
        // A blocker can record late, so only these two are compared.
        XCTAssertEqual(
            order.filter { [normalSource.id, selectedSource.id].contains($0) },
            [selectedSource.id, normalSource.id]
        )
    }

    private func waitForQueue(
        _ expected: Set<LibraryID>, in coordinator: MultiSourceScanCoordinator,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            if await Set(coordinator.queuedLibraryIDs) == expected { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("Timed out waiting for the scan queue", file: file, line: line)
    }

    /// Codex pre-landing review round 1, finding 2 (P2): the previous
    /// implementation gave each listed source its own concurrent `TaskGroup`
    /// child task, and which child actually reached the coordinator first was
    /// a race -- so within a *single* `scanLibraries([normalA, normalB,
    /// selectedC], selectedLibraryID: selectedC)` call, two normal sources
    /// listed earlier in the array could win both scan slots before the
    /// selected one ever registered. This proves one batch call always
    /// starts the selected source within the two-slot budget, never leaving
    /// it to wait for a third slot.
    func testSelectedSourceStartsWithinTwoSlotBudgetInASingleScanLibrariesBatch() async throws {
        let rootA = try makeSubdirectory("BatchPriorityNormalA")
        let rootB = try makeSubdirectory("BatchPriorityNormalB")
        let rootC = try makeSubdirectory("BatchPrioritySelectedC")

        let gate = InspectionGate()
        let decoder = GatedScanDecoder()
        decoder.gate = gate
        decoder.gateAfterFileCount = 0

        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("BatchPriorityAppSupport")),
            decoder: decoder,
            scanner: FolderScanner(batchSize: 1)
        )

        for root in [rootA, rootB, rootC] {
            try writeFile(Data("batch priority test bytes".utf8), at: root.appendingPathComponent("one.ARW"))
        }

        let normalA = try await addLibrary(service, at: rootA, displayName: "Normal A")
        let normalB = try await addLibrary(service, at: rootB, displayName: "Normal B")
        let selectedC = try await addLibrary(service, at: rootC, displayName: "Selected C")

        actor StartOrder {
            private(set) var order: [LibraryID] = []
            func record(_ id: LibraryID) { order.append(id) }
        }
        let startOrder = StartOrder()

        let runTask = Task {
            await service.scanLibraries(
                [normalA.id, normalB.id, selectedC.id],
                selectedLibraryID: selectedC.id
            ) { id, event in
                if case .started = event { await startOrder.record(id) }
            }
        }

        await waitUntil("two sources to start under the slot budget") { gate.started >= 2 }
        let orderAfterTwo = await startOrder.order
        XCTAssertEqual(orderAfterTwo.count, 2, "Exactly two sources may start under the two-slot budget")
        XCTAssertTrue(
            orderAfterTwo.contains(selectedC.id),
            "The selected source must start within the two-slot budget, listed last or not"
        )

        gate.release()
        await runTask.value

        let finalOrder = await startOrder.order
        XCTAssertEqual(Set(finalOrder), [normalA.id, normalB.id, selectedC.id])
    }

    // MARK: - Duplicate libraryID within one scanLibraries call

    /// Codex pre-landing review round 1, finding 1 (P1): before the fix, the
    /// coordinator could let a `libraryID` be simultaneously active and
    /// queued, so `scanLibraries([id, id], selectedLibraryID: nil)` could run
    /// the same source's scan twice -- doubling delivered `.started`/
    /// `.finished` events and re-running the index/manifest/`lastScanAt`
    /// commit a second time on top of the first. This proves a repeated id
    /// in one call scans exactly once, end to end.
    func testScanLibrariesDeduplicatesARepeatedLibraryIDWithinOneCall() async throws {
        let root = try makeSubdirectory("DuplicateIDRoot")
        try writeFile(Data("duplicate id test bytes".utf8), at: root.appendingPathComponent("one.ARW"))

        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("DuplicateIDAppSupport"))
        )
        let library = try await addLibrary(service, at: root, displayName: "Duplicate")

        actor Collector {
            private(set) var startedCount = 0
            private(set) var finishedCount = 0
            func record(_ event: LibraryScanEvent) {
                switch event {
                case .started: startedCount += 1
                case .finished: finishedCount += 1
                default: break
                }
            }
        }
        let collector = Collector()

        await service.scanLibraries([library.id, library.id], selectedLibraryID: nil) { _, event in
            await collector.record(event)
        }

        let startedCount = await collector.startedCount
        let finishedCount = await collector.finishedCount
        XCTAssertEqual(startedCount, 1, "A repeated libraryID in one call must only start one scan")
        XCTAssertEqual(finishedCount, 1, "A repeated libraryID in one call must only finish one scan")

        let libraryAfterScan = await service.library(id: library.id)
        let folder = try XCTUnwrap(libraryAfterScan)
        XCTAssertNotNil(folder.lastScanAt, "The single scan must still record lastScanAt")
    }

    // MARK: - Concurrent caller cancellation must not cancel another caller's scan

    /// Codex pre-landing re-review round 2, finding 1 (P1, blocking),
    /// end to end: two independent `scanLibraries` callers for the same
    /// `libraryID` are exactly the scenario the coordinator-level rider tests
    /// exercise directly, and exactly what Task 5's UI-driven scans (a query
    /// change re-triggering a scan while the previous one is still running)
    /// would hit in practice. Cancelling the second, later caller must never
    /// cancel the first caller's already-running scan.
    func testCancellingAConcurrentScanLibrariesCallerDoesNotCancelTheOriginalScan() async throws {
        let root = try makeSubdirectory("ConcurrentCallerRoot")
        try writeFile(Data("concurrent caller test bytes".utf8), at: root.appendingPathComponent("one.ARW"))

        let gate = InspectionGate()
        let decoder = GatedScanDecoder()
        decoder.gate = gate
        decoder.gateAfterFileCount = 0

        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("ConcurrentCallerAppSupport")),
            decoder: decoder,
            scanner: FolderScanner(batchSize: 1)
        )
        let library = try await addLibrary(service, at: root, displayName: "Concurrent")

        actor Collector {
            private(set) var startedCount = 0
            private(set) var finishedCount = 0
            private(set) var lastResult: LibraryScanResult?
            func record(_ event: LibraryScanEvent) {
                switch event {
                case .started:
                    startedCount += 1
                case .finished(let result):
                    finishedCount += 1
                    lastResult = result
                default:
                    break
                }
            }
        }

        let collectorA = Collector()
        let callerA = Task {
            await service.scanLibraries([library.id], selectedLibraryID: nil) { _, event in
                await collectorA.record(event)
            }
        }
        await waitUntil("caller A to start scanning") { gate.started >= 1 }

        let collectorB = Collector()
        let callerB = Task {
            await service.scanLibraries([library.id], selectedLibraryID: nil) { _, event in
                await collectorB.record(event)
            }
        }
        // Give caller B a moment to actually register (as a rider on caller
        // A's already-active scan) before cancelling it.
        try? await Task.sleep(for: .milliseconds(50))

        callerB.cancel()
        await callerB.value

        // Caller A's scan must be completely unaffected by caller B's
        // cancellation: still gated, not finished, not cancelled.
        let startedCountA = await collectorA.startedCount
        XCTAssertEqual(startedCountA, 1)
        let finishedCountABeforeRelease = await collectorA.finishedCount
        XCTAssertEqual(
            finishedCountABeforeRelease, 0,
            "Cancelling caller B must not finish or cancel caller A's still-running scan"
        )

        gate.release()
        await callerA.value

        let finishedCountA = await collectorA.finishedCount
        XCTAssertEqual(finishedCountA, 1, "Caller A must receive exactly one .finished event")
        let lastResultA = await collectorA.lastResult
        let resultA = try XCTUnwrap(lastResultA)
        XCTAssertFalse(
            resultA.wasCancelled,
            "Caller A's scan must complete successfully, unaffected by caller B's cancellation"
        )

        // Caller B rode on caller A's scan and was cancelled before that
        // scan finished, so it never ran its own operation and never
        // observed either event.
        let startedCountB = await collectorB.startedCount
        XCTAssertEqual(startedCountB, 0)
        let finishedCountB = await collectorB.finishedCount
        XCTAssertEqual(finishedCountB, 0)

        let libraryAfterScan = await service.library(id: library.id)
        XCTAssertNotNil(libraryAfterScan?.lastScanAt, "The original, uninterrupted scan must still record lastScanAt")
    }
}
