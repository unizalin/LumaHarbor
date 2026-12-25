import Combine
import Darwin
import Foundation
import SQLite3
import XCTest
@testable import EditorCore
@testable import LumaHarborApp
@testable import PhotoLibraryCore
import RawProcessingCore

/// Opt-in measurements of scanning, querying and publishing a library.
///
/// They print numbers and assert results, never durations. Build with `-c release
/// -Xswiftc -enable-testing` for timings, and compare only runs made the same way.
///
///     LUMAHARBOR_LIBRARY_BENCHMARK=1            required
///     LUMAHARBOR_LIBRARY_BENCHMARK_SIZES=1000   comma-separated photo counts
///     LUMAHARBOR_LIBRARY_BENCHMARK_ROUNDS=5
///     LUMAHARBOR_LIBRARY_BENCHMARK_OUTPUT=path  also append every line to a file
@MainActor
final class LibraryPipelineBenchmarkTests: AppViewModelTestCase {
    private static let environment = ProcessInfo.processInfo.environment

    private var sizes: [Int] {
        (Self.environment["LUMAHARBOR_LIBRARY_BENCHMARK_SIZES"] ?? "1000")
            .split(separator: ",").compactMap { Int($0) }
    }

    private var rounds: Int {
        max(1, Int(Self.environment["LUMAHARBOR_LIBRARY_BENCHMARK_ROUNDS"] ?? "") ?? 5)
    }

    nonisolated override func setUpWithError() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["LUMAHARBOR_LIBRARY_BENCHMARK"] == "1",
            "Set LUMAHARBOR_LIBRARY_BENCHMARK=1 to run the library measurements."
        )
        try super.setUpWithError()
    }

    // MARK: - Scanning real files, no user interface

    func testScanPhases() async throws {
        for size in sizes {
            try writePhotoFiles(size)
            var samples = Samples()
            for round in 0..<rounds {
                try resetStoredState()
                let walk = Stopwatch(), metadata = Stopwatch()
                let services = try makeServices(
                    decoder: DatedStubDecoder(stopwatch: metadata),
                    scanner: FolderScanner(cursorFactory: TimedCursorFactory(stopwatch: walk))
                )
                let library = try await addLibrary(services)
                let index = await services.libraryService.indexStore
                let monitor = try IndexMonitor(index)
                defer { monitor.stop() }

                for pass in ["first", "rescan", "rescan1pct"] {
                    if pass == "rescan1pct" { try changePhotoFiles(size, round: round) }
                    walk.reset(); metadata.reset(); monitor.reset()
                    let start = ContinuousClock.now
                    await runScan(services, libraryID: library.id)
                    samples.add("\(pass).totalMS", start.elapsedMS)
                    samples.add("\(pass).walkMS", walk.ms)
                    samples.add("\(pass).metadataMS", metadata.ms)
                    samples.add("\(pass).sqliteMS", monitor.totalMS)
                    samples.add("\(pass).commits", Double(monitor.commits))
                    if round == 0 {
                        report("sqlite.\(pass)", size, monitor.summary)
                    }
                    XCTAssertEqual(try index.photoCount(inLibrary: library.id), size)
                }
                monitor.stop()
                if round == 0 { try measureScanParts(size, index: index, library: library, into: &samples) }
            }
            report("scan", size, samples.summary)
        }
    }

    /// The parts that cannot be timed inside the service are repeated here on
    /// the same files, one after the other.
    private func measureScanParts(
        _ size: Int, index: PhotoIndexStore, library: LibraryFolder, into samples: inout Samples
    ) throws {
        let repository = FileSidecarRepository(libraryRootURL: library.rootURL)
        let photos = try index.photos(inLibrary: library.id, limit: size)
        XCTAssertEqual(photos.count, size)

        var start = ContinuousClock.now
        for photo in photos {
            _ = try FingerprintCalculator.fingerprint(forFileAt: libraryRoot.appendingPathComponent(photo.relativePath))
        }
        samples.add("part.fingerprintMS", start.elapsedMS)

        start = .now
        for photo in photos { _ = try repository.loadSidecar(for: photo.id) }
        samples.add("part.editSidecarMS", start.elapsedMS)

        start = .now
        for photo in photos {
            _ = try PhotoLabelSidecar(rawURL: libraryRoot.appendingPathComponent(photo.relativePath)).read()
        }
        samples.add("part.labelSidecarMS", start.elapsedMS)

        for (name, known) in [("first", false), ("rescan", true)] {
            var manifest = LibraryManifest(libraryID: library.id)
            if known { manifest = try XCTUnwrap(repository.loadManifest()) }
            let scanManifest = ScanManifest(manifest)
            var resolve = Duration.zero, upsert = Duration.zero
            for photo in photos {
                let began = ContinuousClock.now
                _ = scanManifest.resolve(relativePath: photo.relativePath, fingerprint: photo.fingerprint)
                let resolved = ContinuousClock.now
                scanManifest.upsert(PhotoRecord(
                    photoID: photo.id, relativePath: photo.relativePath, fingerprint: photo.fingerprint
                ))
                resolve += began.duration(to: resolved)
                upsert += resolved.duration(to: .now)
            }
            samples.add("part.\(name).resolveIdentityMS", resolve.ms)
            samples.add("part.\(name).manifestUpsertMS", upsert.ms)
        }
        start = .now
        try repository.write(manifest: XCTUnwrap(repository.loadManifest()))
        samples.add("part.manifestReadWriteMS", start.elapsedMS)
    }

    // MARK: - Scanning while the grid shows the library

    func testScanPublishing() async throws {
        for size in sizes {
            try writePhotoFiles(size)
            var samples = Samples()
            for _ in 0..<rounds {
                try resetStoredState()
                let services = try makeServices(decoder: DatedStubDecoder(stopwatch: Stopwatch()), scanner: FolderScanner())
                let library = try await addLibrary(services)
                let fetches = FetchLog()
                samples.add("footprintBeforeMiB", footprintMiB())
                var owner: LibraryViewModel? = LibraryViewModel { index, query, cursor, limit in
                    let page = try index.page(matching: query, after: cursor, limit: limit)
                    fetches.record(first: cursor == nil, last: page.nextCursor == nil, rows: page.photos.count)
                    return page
                }
                await owner?.attachForTesting(services: services)
                await owner?.selectForTesting(libraryID: library.id)
                for pass in ["first", "rescan", "rescanClearingFilter"] {
                    let model = try XCTUnwrap(owner)
                    let clearsFilter = pass == "rescanClearingFilter"
                    if clearsFilter {
                        // No photo has a rating, so the grid starts out empty.
                        model.ratingFilter = .exact(5)
                        await waitUntilAppCondition("filtered result", timeout: 60) {
                            await MainActor.run { model.visiblePhotos.isEmpty }
                        }
                    }
                    fetches.reset()
                    var sourceRebuilds = 0, sourceRows = 0, gridPublications = 0
                    var lastPublication = ContinuousClock.now
                    var clearedAt: ContinuousClock.Instant?, firstPageMS: Double?, longestFreezeMS = 0.0
                    var firstPhotosMS: Double?, first200MS: Double?
                    // The model reloads once more after it reports the end of a scan.
                    // Its query must complete and stay quiet before the pass ends.
                    var rebuildsAtFinish: Int?, queriesAtLastRebuild: Int?, settledSince: ContinuousClock.Instant?
                    let start = ContinuousClock.now
                    let observations = [
                        model.$photos.dropFirst().sink {
                            sourceRebuilds += 1; sourceRows += $0.count
                            if rebuildsAtFinish != nil { queriesAtLastRebuild = fetches.snapshot.completed }
                        },
                        model.$scanProgress.dropFirst().sink {
                            if $0?.isFinished == true, rebuildsAtFinish == nil { rebuildsAtFinish = sourceRebuilds }
                        },
                        model.libraryQuery.$photos.dropFirst().sink { photos in
                            let now = ContinuousClock.now
                            gridPublications += 1
                            longestFreezeMS = max(longestFreezeMS, lastPublication.duration(to: now).ms)
                            lastPublication = now
                            if firstPhotosMS == nil, !photos.isEmpty { firstPhotosMS = start.duration(to: now).ms }
                            if first200MS == nil, photos.count >= min(200, size) { first200MS = start.duration(to: now).ms }
                            if let clearedAt, firstPageMS == nil, photos.count >= min(200, size) {
                                firstPageMS = clearedAt.duration(to: now).ms
                            }
                        }
                    ]
                    let main = MainThreadMonitor()
                    model.leavesArrivingFiles = false; model.startScan(libraryID: library.id)
                    let deadline = start.advanced(by: .seconds(1_800))
                    while ContinuousClock.now < deadline {
                        if clearsFilter, clearedAt == nil,
                           (model.scanProgress?.indexedCount ?? 0) >= size * 3 / 10 {
                            clearedAt = .now
                            model.ratingFilter = nil
                        }
                        if let queriesAtLastRebuild, fetches.snapshot.completed > queriesAtLastRebuild,
                           fetches.isIdle, model.visiblePhotos.count == size,
                           lastPublication.duration(to: .now) > .milliseconds(300) {
                            let since = settledSince ?? .now
                            settledSince = since
                            if since.duration(to: .now) > .milliseconds(300) { break }
                        } else {
                            settledSince = nil
                        }
                        try await Task.sleep(for: .milliseconds(5))
                    }
                    let result = main.stop()
                    observations.forEach { $0.cancel() }
                    XCTAssertNotNil(settledSince, "The scan and its last query did not finish in time.")
                    XCTAssertEqual(model.photos.count, size)
                    XCTAssertEqual(model.visiblePhotos.count, size)
                    XCTAssertEqual(Set(model.visiblePhotos.map(\.id)), Set(model.photos.map(\.id)))

                    let log = fetches.snapshot
                    samples.add("\(pass).totalMS", start.duration(to: lastPublication).ms)
                    samples.add("\(pass).sourceArrayRebuilds", Double(sourceRebuilds))
                    samples.add("\(pass).sourceRowsRebuilt", Double(sourceRows))
                    samples.add("\(pass).gridPublications", Double(gridPublications))
                    samples.add("\(pass).queriesStarted", Double(log.started))
                    samples.add("\(pass).queriesCompleted", Double(log.completed))
                    samples.add("\(pass).pages", Double(log.pages))
                    samples.add("\(pass).rowsFetched", Double(log.rows))
                    samples.add("\(pass).longestGridFreezeMS", longestFreezeMS)
                    samples.add("\(pass).mainGapMS", result.longestGapMS)
                    samples.add("\(pass).mainCPUMS", result.cpuMS)
                    samples.add("\(pass).footprintPeakMiB", result.peakFootprintMiB)
                    if pass == "first" {
                        samples.add("\(pass).firstPhotosMS", try XCTUnwrap(firstPhotosMS))
                        samples.add("\(pass).first200MS", try XCTUnwrap(first200MS))
                    }
                    if let firstPageMS { samples.add("\(pass).clearToFirstPageMS", firstPageMS) }
                    if let clearedAt { samples.add("\(pass).clearToFinalMS", clearedAt.duration(to: lastPublication).ms) }
                }
                samples.add("footprintScannedMiB", footprintMiB())
                // Freed memory can stay with the allocator; ask for it back to tell that from memory in use.
                malloc_zone_pressure_relief(nil, 0)
                samples.add("footprintScannedAfterReliefMiB", footprintMiB())
                await owner?.selectForTesting(libraryID: nil)
                owner = nil
                try await Task.sleep(for: .milliseconds(500))
                malloc_zone_pressure_relief(nil, 0)
                samples.add("footprintReleasedMiB", footprintMiB())
            }
            report("publish", size, samples.summary)
        }
    }

    // MARK: - Queries over an index without files

    func testClearFilterBySort() async throws {
        let sorts: [(String, PhotoSort)] = [
            ("dateDescending", .captureDateDescending), ("dateAscending", .captureDateAscending),
            ("filenameAscending", .filenameAscending), ("filenameDescending", .filenameDescending)
        ]
        for size in sizes {
            try resetStoredState()
            let services = try makeServices()
            let library = try await addLibrary(services)
            try await seedIndex(services, library: library, count: size)
            try reportQueryPlans(size, databaseURL: services.locations.databaseURL, library: library.id, sorts: sorts)

            for (name, sort) in sorts {
                var samples = Samples()
                let fetches = FetchLog()
                let model = LibraryViewModel { index, query, cursor, limit in
                    let start = ContinuousClock.now
                    let page = try index.page(matching: query, after: cursor, limit: limit)
                    fetches.record(
                        first: cursor == nil, last: page.nextCursor == nil,
                        rows: page.photos.count, ms: start.elapsedMS
                    )
                    return page
                }
                await model.attachForTesting(services: services)
                model.sort = sort
                await model.selectForTesting(libraryID: library.id)
                for _ in 0..<rounds {
                    model.ratingFilter = .exact(5)
                    await waitUntilAppCondition("filtered result", timeout: 120) {
                        await MainActor.run { model.visiblePhotos.count == 1 }
                    }
                    fetches.reset()
                    let load = try await measureLoad(model, count: size) { model.ratingFilter = nil }
                    samples.add("firstPageMS", load.firstPageMS)
                    samples.add("fullMS", load.fullMS)
                    samples.add("publications", Double(load.publications))
                    samples.add("mainGapMS", load.main.longestGapMS)
                    samples.add("mainCPUMS", load.main.cpuMS)
                    samples.add("pageFetchMS", fetches.snapshot.totalMS)
                    samples.add("longestPageMS", fetches.snapshot.longestMS)
                    XCTAssertEqual(Set(model.visiblePhotos.map(\.id)).count, size)
                }
                report("clearFilter.\(name)", size, samples.summary)
            }
        }
    }

    func testSourceSwitchingAndMemory() async throws {
        for size in sizes {
            try resetStoredState()
            let services = try makeServices()
            let first = try await addLibrary(services)
            let secondRoot = temporaryDirectory.appendingPathComponent("Second-\(size)", isDirectory: true)
            try FileManager.default.createDirectory(at: secondRoot, withIntermediateDirectories: true)
            let second = try await services.libraryService.addLibrary(at: secondRoot, displayName: "Second")
            try await seedIndex(services, library: first, count: size)
            try await seedIndex(services, library: second, count: size)

            var samples = Samples()
            try await Task.sleep(for: .milliseconds(300))
            samples.add("footprintBeforeMiB", footprintMiB())
            var model: LibraryViewModel? = LibraryViewModel()
            await model?.attachForTesting(services: services)
            for _ in 0..<rounds {
                for library in [first, second] {
                    let current = try XCTUnwrap(model)
                    let load = try await measureLoad(current, count: size) {
                        Task { await current.selectForTesting(libraryID: library.id) }
                    }
                    samples.add("firstPageMS", load.firstPageMS)
                    samples.add("fullMS", load.fullMS)
                    samples.add("mainGapMS", load.main.longestGapMS)
                    samples.add("mainCPUMS", load.main.cpuMS)
                    samples.add("footprintPeakMiB", load.main.peakFootprintMiB)
                    XCTAssertTrue(current.visiblePhotos.allSatisfy { $0.libraryID == library.id })
                }
            }
            // Two changes in a row: only the last source may appear.
            if let current = model {
                _ = try await measureLoad(current, count: size) {
                    Task { await current.selectForTesting(libraryID: first.id) }
                    Task { await current.selectForTesting(libraryID: second.id) }
                }
                XCTAssertEqual(current.selectedLibraryID, second.id)
                XCTAssertTrue(current.visiblePhotos.allSatisfy { $0.libraryID == second.id })
                await current.selectForTesting(libraryID: nil)
            }
            try await Task.sleep(for: .milliseconds(500))
            samples.add("footprintDeselectedMiB", footprintMiB())
            weak let released = model
            model = nil
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertNil(released, "The view model must not outlive its last use.")
            samples.add("footprintReleasedMiB", footprintMiB())
            // Freed memory can stay with the allocator; ask for it back to tell that from a leak.
            malloc_zone_pressure_relief(nil, 0)
            samples.add("footprintAfterReliefMiB", footprintMiB())
            report("switch", size, samples.summary)
        }
    }

    func testSelectionCommands() async throws {
        for size in sizes {
            try resetStoredState()
            let services = try makeServices()
            let library = try await addLibrary(services)
            try await seedIndex(services, library: library, count: size)
            var samples = Samples()
            for _ in 0..<rounds {
                let model = LibraryViewModel()
                await model.attachForTesting(services: services)
                var requestedAt = ContinuousClock.now, selectedMS: Double?, selectTask: Task<Void, Never>?
                defer { selectTask?.cancel() }
                let observation = model.libraryQuery.$selectedPhotoIDs.sink {
                    if $0.count == size { selectedMS = requestedAt.elapsedMS }
                }
                // Select all before the result is complete.
                _ = try await measureLoad(model, count: size) {
                    Task { await model.selectForTesting(libraryID: library.id) }
                    selectTask = Task {
                        while model.visiblePhotos.isEmpty, !Task.isCancelled {
                            try? await Task.sleep(for: .milliseconds(1))
                        }
                        guard !Task.isCancelled else { return }
                        // A small library can be complete already, then this is an ordinary select all.
                        samples.add("selectAllStartedWhileLoading", model.visiblePhotos.count < size ? 1 : 0)
                        requestedAt = .now
                        model.selectAllVisible()
                    }
                }
                await waitUntilAppCondition("pending select all", timeout: 60) {
                    await MainActor.run { model.selectedPhotoIDs.count == size }
                }
                observation.cancel()
                samples.add("selectAllWhileLoadingMS", try XCTUnwrap(selectedMS))

                let first = try XCTUnwrap(model.visiblePhotos.first?.id)
                let last = try XCTUnwrap(model.visiblePhotos.last?.id)
                func time(_ name: String, _ body: () -> Void) {
                    let start = ContinuousClock.now
                    body()
                    samples.add(name, start.elapsedMS)
                }
                time("clearMS") { model.clearSelection() }
                time("selectAllMS") { model.selectAllVisible() }
                model.clearSelection()
                time("toggleMS") { model.toggleMultiSelect(first) }
                time("rangeAllMS") { model.selectRange(to: last) }
                XCTAssertEqual(model.selectedPhotoIDs.count, size)
                time("toggleInFullSelectionMS") { model.toggleMultiSelect(last) }
                time("returnToLastMS") { model.libraryQuery.returnToGrid(at: last) }
                XCTAssertEqual(model.pendingScrollAnchor, last)
            }
            report("selection", size, samples.summary)
        }
    }

    // MARK: - Synthetic data

    private func relativePath(_ row: Int) -> String {
        String(format: "set%02d/IMG-%06d.ARW", row / 1_000, row)
    }

    private func writePhotoFiles(_ count: Int) throws {
        try FileManager.default.removeItem(at: libraryRoot)
        for start in stride(from: 0, to: count, by: 1_000) {
            let url = libraryRoot.appendingPathComponent(relativePath(start)).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let label = Data("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF \
            xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" \
            xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Label="Green"/></rdf:RDF></x:xmpmeta>
            """.utf8)
        for row in 0..<count {
            let url = libraryRoot.appendingPathComponent(relativePath(row))
            try photoBytes(row, version: 0).write(to: url)
            // One photo in ten has an XMP file next to it.
            if row % 10 == 0 {
                try label.write(to: url.deletingPathExtension().appendingPathExtension("xmp"))
            }
        }
    }

    private func changePhotoFiles(_ count: Int, round: Int) throws {
        for row in stride(from: 0, to: count, by: 100) {
            try photoBytes(row, version: round + 1).write(to: libraryRoot.appendingPathComponent(relativePath(row)))
        }
    }

    private func photoBytes(_ row: Int, version: Int) -> Data {
        var data = Data(repeating: 0x30, count: 256)
        data.replaceSubrange(0..<24, with: Data(String(format: "%012d%012d", row, version).utf8))
        return data
    }

    /// Forgets the index and the portable library file, so the next scan is a first scan.
    private func resetStoredState() throws {
        for url in [supportDirectory!, libraryRoot.appendingPathComponent(FileSidecarRepository.directoryName)]
        where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
    }

    /// Row 0 is the only photo with five stars; one photo in fifty has no date.
    private func seedIndex(_ services: AppServices, library: LibraryFolder, count: Int) async throws {
        let index = await services.libraryService.indexStore
        let photos = (0..<count).map { row in
            PhotoAsset(
                id: PhotoID(), libraryID: library.id, relativePath: relativePath(row),
                fingerprint: FileFingerprint(fileSize: 256, edgeDigest: "benchmark-\(row)"),
                metadata: RawMetadata(captureDate: row % 50 == 49 ? nil : DatedStubDecoder.date(row)),
                status: .ready, rating: row == 0 ? 5 : 0
            )
        }
        try index.upsert(photos: photos)
    }

    // MARK: - Measuring

    private struct Load {
        var firstPageMS = 0.0, fullMS = 0.0, publications = 0
        var main = MainThreadMonitor.Result()
    }

    /// Runs `change` and waits until the grid has all `count` rows.
    private func measureLoad(_ model: LibraryViewModel, count: Int, _ change: () -> Void) async throws -> Load {
        var load = Load(), firstPageMS: Double?, fullMS: Double?
        let start = ContinuousClock.now
        let observation = model.libraryQuery.$photos.dropFirst().sink { photos in
            load.publications += 1
            if firstPageMS == nil, photos.count >= min(200, count) { firstPageMS = start.elapsedMS }
            if photos.count == count { fullMS = start.elapsedMS }
        }
        defer { observation.cancel() }
        let main = MainThreadMonitor()
        change()
        while fullMS == nil, start.elapsedMS < 300_000 {
            try await Task.sleep(for: .milliseconds(2))
        }
        load.main = main.stop()
        load.firstPageMS = try XCTUnwrap(firstPageMS)
        load.fullMS = try XCTUnwrap(fullMS)
        return load
    }

    private func reportQueryPlans(
        _ size: Int, databaseURL: URL, library: LibraryID, sorts: [(String, PhotoSort)]
    ) throws {
        var statements: [(sql: String, parameters: [SQLiteValue])] = []
        let store = try PhotoIndexStore(databaseURL: databaseURL, migrationHook: {}, pageQueryHook: {
            statements.append(($0, $1))
        })
        defer { store.close() }
        let explainer = try SQLiteDatabase(url: databaseURL)
        defer { explainer.close() }
        for (name, sort) in sorts {
            for (kind, rating) in [("all", nil), ("fiveStars", PhotoRatingFilter.exact(5))] {
                let query = LibraryQuery(scope: .source(library), sort: sort, rating: rating)
                var cursor: PhotoPageCursor?
                for page in ["first", "next"] where page == "first" || cursor != nil {
                    statements = []
                    cursor = try store.page(matching: query, after: cursor, limit: 200).nextCursor
                    for statement in statements {
                        let plan = try explainer.query("EXPLAIN QUERY PLAN " + statement.sql, statement.parameters) {
                            $0.string(3)
                        }
                        report("plan.\(name).\(kind).\(page)", size, plan.joined(separator: " | "))
                    }
                }
            }
        }
    }

    private func report(_ name: String, _ size: Int, _ values: String) {
        #if DEBUG
        let build = "debug"
        #else
        let build = "release"
        #endif
        let line = "BENCHMARK \(name) photos=\(size) build=\(build) \(values)"
        print(line)
        guard let path = Self.environment["LUMAHARBOR_LIBRARY_BENCHMARK_OUTPUT"],
              let file = fopen(path, "a") else { return }
        fputs(line + "\n", file)
        fclose(file)
    }
}

/// `median/maximum` of every value, in the order the names first appeared.
private struct Samples {
    private var names: [String] = []
    private var values: [String: [Double]] = [:]

    mutating func add(_ name: String, _ value: Double) {
        if values[name] == nil { names.append(name) }
        values[name, default: []].append(value)
    }

    var summary: String {
        names.map { name in
            let sorted = values[name]!.sorted()
            let middle = sorted.count / 2
            let median = sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
            return String(format: "%@=%.1f/%.1f(n%d)", name, median, sorted.last!, sorted.count)
        }.joined(separator: " ")
    }
}

private extension Duration {
    var ms: Double {
        Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }
}

private extension ContinuousClock.Instant {
    var elapsedMS: Double { duration(to: .now).ms }
}

private final class Stopwatch: @unchecked Sendable {
    private let lock = NSLock()
    private var total = Duration.zero

    var ms: Double { lock.withLock { total.ms } }
    func reset() { lock.withLock { total = .zero } }
    func measure<T>(_ body: () -> T) -> T {
        let start = ContinuousClock.now
        let result = body()
        let elapsed = start.duration(to: .now)
        lock.withLock { total += elapsed }
        return result
    }
}

private final class FetchLog: @unchecked Sendable {
    struct Snapshot {
        var started = 0, completed = 0, pages = 0, rows = 0
        var totalMS = 0.0, longestMS = 0.0
        var last = ContinuousClock.now
    }
    private let lock = NSLock()
    private var values = Snapshot()

    var snapshot: Snapshot { lock.withLock { values } }
    var isIdle: Bool { snapshot.last.duration(to: .now) > .milliseconds(300) }
    func reset() { lock.withLock { values = Snapshot() } }
    func record(first: Bool, last: Bool, rows: Int, ms: Double = 0) {
        lock.withLock {
            values.started += first ? 1 : 0
            values.completed += last ? 1 : 0
            values.pages += 1
            values.rows += rows
            values.totalMS += ms
            values.longestMS = max(values.longestMS, ms)
            values.last = .now
        }
    }
}

/// Reads a capture date from the file name, so sorting has real work to do.
private struct DatedStubDecoder: RawDecoding {
    let identifier = DecoderIdentifier(kind: "benchmark", version: "1")
    let stopwatch: Stopwatch

    static func date(_ row: Int) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + Double(row * 7)) }

    func supportsFile(at url: URL) -> Bool { true }
    func readMetadata(at url: URL) throws -> RawMetadata {
        stopwatch.measure {
            let row = Int(url.deletingPathExtension().lastPathComponent.suffix(6)) ?? 0
            return RawMetadata(pixelWidth: 64, pixelHeight: 48, captureDate: Self.date(row))
        }
    }
    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        throw RawDecodingError.unsupportedFormat(path: request.url.path)
    }
}

private struct TimedCursorFactory: FolderScanCursorFactory {
    let stopwatch: Stopwatch

    func makeCursor(root: URL, supportedExtensions: Set<String>, batchSize: Int) -> any FolderScanCursor {
        TimedCursor(
            base: FileManagerFolderScanCursorFactory().makeCursor(
                root: root, supportedExtensions: supportedExtensions, batchSize: batchSize
            ),
            stopwatch: stopwatch
        )
    }
}

private final class TimedCursor: FolderScanCursor {
    private let base: any FolderScanCursor
    private let stopwatch: Stopwatch

    init(base: any FolderScanCursor, stopwatch: Stopwatch) {
        self.base = base
        self.stopwatch = stopwatch
    }

    func nextPage() -> FolderScanPage { stopwatch.measure { base.nextPage() } }
    func close() { base.close() }
}

/// Counts commits and adds up statement times on the store's own connection.
/// The connection is private, so it is reached by reflection.
private final class IndexMonitor {
    private(set) var commits = 0
    private var statements: [String: (count: Int, ns: Int64)] = [:]
    private let handle: OpaquePointer

    init(_ store: PhotoIndexStore) throws {
        let database = try XCTUnwrap(Mirror(reflecting: store).descendant("database"))
        handle = try XCTUnwrap(Mirror(reflecting: database).descendant("handle") as? OpaquePointer)
        let context = Unmanaged.passUnretained(self).toOpaque()
        sqlite3_commit_hook(handle, { context in
            Unmanaged<IndexMonitor>.fromOpaque(context!).takeUnretainedValue().commits += 1
            return 0
        }, context)
        sqlite3_trace_v2(handle, UInt32(SQLITE_TRACE_PROFILE), { _, context, statement, duration in
            let monitor = Unmanaged<IndexMonitor>.fromOpaque(context!).takeUnretainedValue()
            let sql = sqlite3_sql(OpaquePointer(statement!)).map { String(cString: $0) } ?? ""
            let name = sql.split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: "_")
            let old = monitor.statements[name] ?? (0, 0)
            monitor.statements[name] = (old.count + 1, old.ns + duration!.load(as: Int64.self))
            return 0
        }, context)
    }

    func reset() { commits = 0; statements = [:] }
    func stop() {
        sqlite3_commit_hook(handle, nil, nil)
        sqlite3_trace_v2(handle, 0, nil, nil)
    }

    var totalMS: Double { Double(statements.values.reduce(0) { $0 + $1.ns }) / 1e6 }
    var summary: String {
        statements.sorted { $0.value.ns > $1.value.ns }.prefix(9).map {
            String(format: "%@:%d:%.1fms", $0.key, $0.value.count, Double($0.value.ns) / 1e6)
        }.joined(separator: " ")
    }
}

private func footprintMiB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

/// Wakes the main actor every 2 ms and keeps the longest wait between two turns.
@MainActor
private final class MainThreadMonitor {
    struct Result { var longestGapMS = 0.0, cpuMS = 0.0, peakFootprintMiB = 0.0 }

    private var result = Result()
    private var lastTurn = ContinuousClock.now
    private let startCPU = threadCPUMS()
    private var task: Task<Void, Never>?

    init() {
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self {
                self.sample()
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
    }

    private func sample() {
        let now = ContinuousClock.now
        result.longestGapMS = max(result.longestGapMS, lastTurn.duration(to: now).ms)
        result.peakFootprintMiB = max(result.peakFootprintMiB, footprintMiB())
        lastTurn = now
    }

    func stop() -> Result {
        task?.cancel()
        sample()
        result.cpuMS = Self.threadCPUMS() - startCPU
        return result
    }

    private static func threadCPUMS() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6
    }
}
