import CoreImage
import Foundation
import os
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Reads each file in a different time, so that the reads end out of order.
private final class UnevenDecoder: RawDecoding, Sendable {
    private struct State {
        var running: Set<String> = []
        var mostAtOnce = 0
        var readTogether: Set<String> = []
        var started: [String] = []
        var startedAlone: Set<String> = []
    }

    let identifier = DecoderIdentifier(kind: "uneven", version: "test")
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let hanging: String?
    private let gate: InspectionGate?
    private let slow: String?

    /// Without a name every file waits at the gate.
    init(hanging: String? = nil, gate: InspectionGate? = nil, slow: String? = nil) {
        self.hanging = hanging
        self.gate = gate
        self.slow = slow
    }

    var mostAtOnce: Int { state.withLock { $0.mostAtOnce } }
    var started: [String] { state.withLock { $0.started } }
    /// The files that began while no other one was read, except the hanging one.
    var startedAlone: Set<String> { state.withLock { $0.startedAlone } }
    /// The files that were read while another one was read too.
    var readTogether: Set<String> { state.withLock { $0.readTogether } }

    func supportsFile(at url: URL) -> Bool { !url.lastPathComponent.contains("unsupported") }

    func readMetadata(at url: URL) throws -> RawMetadata {
        let name = url.lastPathComponent
        state.withLock {
            if $0.running.subtracting([hanging ?? ""]).isEmpty { $0.startedAlone.insert(name) }
            $0.running.insert(name)
            $0.mostAtOnce = max($0.mostAtOnce, $0.running.count)
            if $0.running.count > 1 { $0.readTogether.formUnion($0.running) }
            $0.started.append(name)
        }
        defer { state.withLock { _ = $0.running.remove(name) } }
        if hanging == nil || name == hanging { gate?.enterAndWait(ignoringCancellation: true) }
        if name == slow { Thread.sleep(forTimeInterval: 2.1) }
        let number = Int(name.filter(\.isNumber)) ?? 0
        Thread.sleep(forTimeInterval: Double((number * 7) % 5) / 1_000)
        if name.contains("damaged") { throw RawDecodingError.corruptedFile(path: name) }
        return RawMetadata(pixelWidth: 64 + number, pixelHeight: 48, isoSpeed: number)
    }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        throw RawDecodingError.unsupportedFormat(path: request.url.path)
    }
}

/// The real walk. Files named "cloud" count as not downloaded yet, which a test
/// cannot do to a real file.
private final class CloudCursor: FolderScanCursor, Sendable {
    struct Factory: FolderScanCursorFactory {
        func makeCursor(root: URL, supportedExtensions: Set<String>, batchSize: Int) -> any FolderScanCursor {
            CloudCursor(FileManagerFolderScanCursorFactory().makeCursor(
                root: root, supportedExtensions: supportedExtensions, batchSize: batchSize
            ))
        }
    }

    private let walk: any FolderScanCursor

    init(_ walk: any FolderScanCursor) { self.walk = walk }

    func nextPage() -> FolderScanPage {
        var page = walk.nextPage()
        for index in page.files.indices where page.files[index].relativePath.contains("cloud") {
            page.files[index].mustBeDownloaded = true
        }
        return page
    }

    func close() { walk.close() }
}

final class ScanSideBySideTests: TemporaryDirectoryTestCase {
    private struct Photo: Equatable {
        var id: PhotoID?
        var path: String
        var fingerprint: FileFingerprint
        var metadata: RawMetadata
        var status: PhotoStatus
        var failureReason: String?
        var label: PhotoColorLabel?
        var rating: Int
        var hasEdits: Bool
    }

    private struct Outcome: Equatable {
        var batches: [[Photo]] = []
        var failures: [String] = []
        var counts: [Int] = []
    }

    private func makeService(
        _ name: String, decoder: any RawDecoding, atOnce: Int, batchSize: Int = 8,
        cursors: any FolderScanCursorFactory = FileManagerFolderScanCursorFactory(),
        timeout: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) throws -> PhotoLibraryService {
        try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: temporaryDirectory.appendingPathComponent(name)),
            decoder: decoder, scanner: FolderScanner(batchSize: batchSize, cursorFactory: cursors), registryTransactionStore: nil,
            providerTimeoutSleep: timeout, filesReadAtOnce: atOnce
        )
    }

    private func addLibrary(_ service: PhotoLibraryService, at root: URL) async throws -> LibraryID {
        do {
            return try await service.addLibrary(at: root, displayName: "Photos").id
        } catch LibraryError.bookmark(let reason) {
            throw XCTSkip("This host can't create security-scoped bookmarks: \(reason)")
        }
    }

    private func scan(_ service: PhotoLibraryService, _ id: LibraryID, withIDs: Bool) async -> Outcome {
        var outcome = Outcome()
        for await event in service.scan(libraryID: id) {
            switch event {
            case .photosIndexed(let photos):
                outcome.batches.append(photos.map {
                    Photo(id: withIDs ? $0.id : nil, path: $0.relativePath, fingerprint: $0.fingerprint,
                          metadata: $0.metadata, status: $0.status, failureReason: $0.failureReason,
                          label: $0.colorLabel, rating: $0.rating, hasEdits: $0.hasEdits)
                })
            case .photoFailed(let path, _):
                outcome.failures.append(path)
            case .finished(let result):
                outcome.counts = [result.indexedCount, result.failedCount, result.ambiguousCount, result.movedCount, result.wasCancelled ? 1 : 0]
            case .started, .failed:
                break
            }
        }
        return outcome
    }

    private func seed(_ root: URL, count: Int = 40) throws {
        for number in 0..<count {
            let kind = number % 13 == 5 ? "damaged" : number % 13 == 9 ? "unsupported" : "photo"
            var data = Data(repeating: 0x30, count: 2_048)
            data[0] = UInt8(number)
            let url = root.appendingPathComponent("day\(number % 3)/\(kind)-\(number).ARW")
            try writeFile(data, at: url)
            if number % 4 == 0 {
                try writeFile(Data("""
                <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
                <rdf:Description xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Label="Red"/></rdf:RDF></x:xmpmeta>
                """.utf8), at: url.deletingPathExtension().appendingPathExtension("xmp"))
            }
        }
        // The same photo twice, which only the order can tell apart.
        try FileManager.default.copyItem(
            at: root.appendingPathComponent("day0/photo-0.ARW"), to: root.appendingPathComponent("day2/twin.ARW")
        )
    }

    /// Files with different content. Returns them in the order of the walk.
    private func seedNumbered(_ root: URL, count: Int) async throws -> [String] {
        for number in 0..<count {
            try writeFile(Data(repeating: UInt8(number), count: 512), at: root.appendingPathComponent(String(format: "P%02d.ARW", number)))
        }
        var walk: [String] = []
        for await case .discovered(let files) in FolderScanner().scan(root: root) { walk += files.map(\.relativePath) }
        XCTAssertEqual(walk.count, count)
        return walk
    }

    /// The first scan, and a second one after files were moved, copied and changed.
    func testTheResultIsTheSameAsReadingOneFileAfterTheOther() async throws {
        let root = try makeSubdirectory("Photos")
        try seed(root)
        let alone = UnevenDecoder(), together = UnevenDecoder()
        let one = try makeService("one", decoder: alone, atOnce: 1)
        let first = await scan(one, try await addLibrary(one, at: root), withIDs: false)
        XCTAssertEqual(alone.mostAtOnce, 1)
        XCTAssertEqual(first.counts.first, 41)

        // Without the identities that the first service left in the folder.
        try FileManager.default.moveItem(
            at: root.appendingPathComponent(".lumaharbor"), to: temporaryDirectory.appendingPathComponent("identities")
        )
        let six = try makeService("six", decoder: together, atOnce: 6)
        let sixID = try await addLibrary(six, at: root)
        let firstOfSix = await scan(six, sixID, withIDs: false)
        XCTAssertEqual(firstOfSix, first)
        XCTAssertGreaterThan(together.mostAtOnce, 1)
        XCTAssertLessThanOrEqual(together.mostAtOnce, 6)
        let known = try await six.photos(inLibrary: sixID)
        try await six.setRating(4, for: try XCTUnwrap(known.first { $0.relativePath == "day1/photo-1.ARW" }))

        let files = FileManager.default
        func at(_ path: String) -> URL { root.appendingPathComponent(path) }
        try files.moveItem(at: at("day1/photo-1.ARW"), to: at("day2/moved-1.ARW"))
        try files.moveItem(at: at("day0/photo-0.ARW"), to: at("day1/renamed-0.ARW"))
        try files.removeItem(at: at("day2/twin.ARW"))
        try files.copyItem(at: at("day2/photo-2.ARW"), to: at("day0/copy-of-2.ARW"))
        try writeFile(Data(repeating: 0x31, count: 4_096), at: at("day1/photo-4.ARW"))

        // Both scan the same state: the same folder, index and identities.
        let state = temporaryDirectory.appendingPathComponent("state")
        try files.copyItem(at: root, to: state)
        for name in ["rescan-one", "rescan-six"] {
            try files.copyItem(at: temporaryDirectory.appendingPathComponent("six"), to: temporaryDirectory.appendingPathComponent(name))
        }
        var outcomes: [Outcome] = []
        for (name, atOnce) in [("rescan-one", 1), ("rescan-six", 6)] {
            try files.removeItem(at: root)
            try files.copyItem(at: state, to: root)
            let service = try makeService(name, decoder: UnevenDecoder(), atOnce: atOnce)
            _ = try await service.restoreLibraries()
            var outcome = await scan(service, sixID, withIDs: true)
            // New photos get a random identity.
            let before = Set(known.map(\.id))
            for batch in outcome.batches.indices {
                for photo in outcome.batches[batch].indices where !before.contains(outcome.batches[batch][photo].id!) {
                    outcome.batches[batch][photo].id = nil
                }
            }
            outcomes.append(outcome)
        }
        XCTAssertEqual(outcomes[0], outcomes[1])
        let moved = outcomes[1].batches.joined().first { $0.path == "day2/moved-1.ARW" }
        XCTAssertEqual(moved?.rating, 4, "A moved photo keeps its identity")
    }

    func testCancellingStartsNoOtherFileAndIndexesNothingOfTheBatch() async throws {
        let root = try makeSubdirectory("Photos")
        try seed(root, count: 30)
        let decoder = GatedScanDecoder()
        let gate = InspectionGate()
        decoder.gate = gate
        decoder.gateIgnoresCancellation = true
        decoder.gateAfterFileCount = 10
        let service = try makeService("support", decoder: decoder, atOnce: 3)
        let id = try await addLibrary(service, at: root)
        let scan = Task { await self.scan(service, id, withIDs: false) }
        try await waitUntil { gate.started > 0 }
        // The reads that began next to it come to their end or to the gate.
        try await Task.sleep(for: .milliseconds(200))
        let started = decoder.metadataReads
        scan.cancel()
        _ = await scan.value
        gate.release()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(decoder.metadataReads, started, "The scan started another file after cancellation")
        let indexed = try await service.photos(inLibrary: id)
        XCTAssertEqual(indexed.count, 8, "Only the batch that was read completely")
        let library = await service.library(id: id)
        XCTAssertNil(library?.lastScanAt)
    }

    func testRemovingTheDriveWhileManyFilesAreReadKeepsEveryKnownPhoto() async throws {
        let root = try makeSubdirectory("Photos")
        try seed(root)
        let decoder = GatedScanDecoder()
        let service = try makeService("support", decoder: decoder, atOnce: 6)
        let id = try await addLibrary(service, at: root)
        _ = await scan(service, id, withIDs: false)
        let known = try await service.photos(inLibrary: id)
        XCTAssertEqual(known.count, 41)
        let scannedAt = await service.library(id: id)?.lastScanAt
        XCTAssertNotNil(scannedAt)

        // New dates, so that the second scan reads the files again.
        for photo in known {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_000_000)],
                ofItemAtPath: root.appendingPathComponent(photo.relativePath).path
            )
        }
        let gate = InspectionGate()
        decoder.gateAfterFileCount = decoder.metadataReads + 10
        decoder.gate = gate
        let events = Task {
            var events: [LibraryScanEvent] = []
            for await event in service.scan(libraryID: id) { events.append(event) }
            return events
        }
        try await waitUntil { gate.started > 0 }
        try FileManager.default.moveItem(at: root, to: temporaryDirectory.appendingPathComponent("unplugged"))
        gate.release()
        var endings: [String] = []
        for event in await events.value {
            if case .failed(.offline) = event { endings.append("offline") }
            if case .finished = event { endings.append("finished") }
        }
        XCTAssertEqual(endings, ["offline"])
        let left = try await service.photos(inLibrary: id)
        XCTAssertEqual(Set(left.map(\.id)), Set(known.map(\.id)))
        let scannedAtAfter = await service.library(id: id)?.lastScanAt
        XCTAssertEqual(scannedAtAfter, scannedAt)
    }

    func testAFileThatHangsFailsAloneAndTheRestIsReadOneByOne() async throws {
        let root = try makeSubdirectory("Photos")
        let walk = try await seedNumbered(root, count: 20)
        let gate = InspectionGate()
        defer { gate.release() }
        let decoder = UnevenDecoder(hanging: walk[3], gate: gate)
        // Ends the waits that run now, not the later ones.
        let timeouts = OSAllocatedUnfairLock(initialState: 0)
        let service = try makeService("support", decoder: decoder, atOnce: 4, batchSize: 20) { _ in
            let before = timeouts.withLock { $0 }
            while timeouts.withLock({ $0 }) == before { try await Task.sleep(for: .milliseconds(5)) }
        }
        let id = try await addLibrary(service, at: root)
        let scan = Task { await self.scan(service, id, withIDs: false) }
        // Three more files are read behind the hanging one. Then they wait for it.
        try await waitUntil { decoder.started.count == 7 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(Set(decoder.started), Set(walk[..<7]))
        timeouts.withLock { $0 += 1 }
        let outcome = await scan.value
        XCTAssertEqual(outcome.failures, [walk[3]])
        XCTAssertEqual(outcome.batches.joined().map(\.path), walk.filter { $0 != walk[3] })
        XCTAssertEqual(decoder.started.suffix(13), walk.suffix(13))
        XCTAssertTrue(decoder.startedAlone.isSuperset(of: walk.suffix(13)), "One after the other")
    }

    /// Six files that share a slow drive could all take longer than the limit.
    func testASlowDriveGetsOneFileAfterTheOther() async throws {
        let root = try makeSubdirectory("Photos")
        let walk = try await seedNumbered(root, count: 12)
        let decoder = UnevenDecoder(slow: walk[0])
        let service = try makeService("support", decoder: decoder, atOnce: 6)
        let outcome = await scan(service, try await addLibrary(service, at: root), withIDs: false)
        XCTAssertEqual(outcome.counts.first, 12)
        XCTAssertEqual(decoder.mostAtOnce, 1)
    }

    /// A copy that goes on after the read may not count as a complete file,
    /// only because the file before it took long.
    func testAFileThatWasReadTooEarlyIsLeftForALaterScan() async throws {
        let root = try makeSubdirectory("Photos")
        let walk = try await seedNumbered(root, count: 3)
        let gate = InspectionGate()
        let decoder = UnevenDecoder(hanging: walk[1], gate: gate)
        let service = try makeService("support", decoder: decoder, atOnce: 6)
        let id = try await addLibrary(service, at: root)
        for (number, path) in walk.enumerated() {
            try writeFile(Data(repeating: UInt8(number), count: 1_024), at: root.appendingPathComponent(path))
        }
        let events = Task {
            var arriving: Int?
            for await event in service.scan(libraryID: id, leavesArrivingFiles: true) {
                if case .finished(let result) = event { arriving = result.arrivingCount }
            }
            return arriving
        }
        try await waitUntil { decoder.started.count == 3 }
        // Longer than a file that opens counts as arriving.
        try await Task.sleep(for: .milliseconds(3_100))
        gate.release()
        let arriving = await events.value
        XCTAssertEqual(arriving, 2)
        let indexed = try await service.photos(inLibrary: id)
        XCTAssertEqual(indexed.map(\.relativePath), [walk[1]])
    }

    func testAScanThatStopsRemembersNothingOfTheFilesBehind() async throws {
        let root = try makeSubdirectory("Photos")
        let walk = try await seedNumbered(root, count: 20)
        for path in walk {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: root.appendingPathComponent(path).path
            )
        }
        let gate = InspectionGate()
        defer { gate.release() }
        let stopped = UnevenDecoder(hanging: walk[3], gate: gate)
        let service = try makeService("support", decoder: stopped, atOnce: 4, batchSize: 20)
        let id = try await addLibrary(service, at: root)
        let scan = Task { await self.scan(service, id, withIDs: false) }
        try await waitUntil { stopped.started.count == 7 }
        try await Task.sleep(for: .milliseconds(100))
        scan.cancel()
        _ = await scan.value
        let stamps = ApplicationSupportLocations(baseURL: temporaryDirectory.appendingPathComponent("support"))
            .scanStampsURL.appendingPathComponent("\(id).plist")
        try await waitUntil { FileManager.default.fileExists(atPath: stamps.path) }
        let store = ScanStampStore(url: stamps, environment: ScanStampStore.currentEnvironment(decoder: stopped.identifier))
        XCTAssertEqual(Set(store.knownStamps.keys), Set(walk[..<3]))
    }

    func testScansThatRunTogetherShareTheNumberOfFiles() async throws {
        let gate = InspectionGate()
        let decoder = UnevenDecoder(gate: gate)
        let service = try makeService("support", decoder: decoder, atOnce: 3, batchSize: 32)
        var ids: [LibraryID] = []
        for name in ["A", "B", "C"] {
            let root = try makeSubdirectory(name)
            for number in 0..<60 {
                try writeFile(Data((name + String(number)).utf8), at: root.appendingPathComponent("\(name)-\(number).ARW"))
            }
            ids.append(try await addLibrary(service, at: root))
        }
        async let a = scan(service, ids[0], withIDs: false)
        async let b = scan(service, ids[1], withIDs: false)
        async let c = scan(service, ids[2], withIDs: false)
        // From here on all three run. Each one would read three files alone.
        try await waitUntil { gate.started == 3 }
        gate.release()
        let counts = await [a, b, c].map(\.counts.first)
        XCTAssertEqual(counts, [60, 60, 60])
        XCTAssertEqual(decoder.mostAtOnce, 3)
    }

    /// Downloads share the connection, and each file has the same limit of time.
    func testAFileThatMustBeDownloadedIsReadAlone() async throws {
        let root = try makeSubdirectory("Photos")
        for number in 0..<40 {
            let kind = [3, 4].contains(number % 8) ? "cloud" : "local"
            try writeFile(Data(repeating: UInt8(number), count: 512), at: root.appendingPathComponent("\(kind)-\(number).ARW"))
        }
        var walk: [String] = []
        for await case .discovered(let files) in FolderScanner().scan(root: root) { walk += files.map(\.relativePath) }
        // A slow connection says nothing about the drive.
        let firstCloud = try XCTUnwrap(walk.firstIndex { $0.hasPrefix("cloud") })
        let decoder = UnevenDecoder(slow: walk[firstCloud])
        let service = try makeService("support", decoder: decoder, atOnce: 6, batchSize: 40, cursors: CloudCursor.Factory())
        let outcome = await scan(service, try await addLibrary(service, at: root), withIDs: false)
        XCTAssertEqual(outcome.counts.first, 40)
        XCTAssertFalse(decoder.readTogether.isDisjoint(with: walk[firstCloud...]))
        XCTAssertEqual(decoder.readTogether.filter { $0.hasPrefix("cloud") }, [])
    }

    func testTheWalkKnowsWhichFilesMustBeDownloaded() throws {
        XCTAssertTrue(ScannedFile.mustBeDownloaded(flags: UInt32(SF_DATALESS) | UInt32(UF_TRACKED)))
        XCTAssertFalse(ScannedFile.mustBeDownloaded(flags: UInt32(UF_TRACKED) | UInt32(UF_HIDDEN)))
        let root = try makeSubdirectory("Photos")
        try writeFile(Data(repeating: 1, count: 512), at: root.appendingPathComponent("P.ARW"))
        let page = FolderScanner().makeCursor(root: root).nextPage()
        XCTAssertEqual(page.files.map(\.mustBeDownloaded), [false])
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
