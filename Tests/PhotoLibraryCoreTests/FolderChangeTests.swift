import Foundation
import RawProcessingCore
import XCTest
@testable import PhotoLibraryCore

/// Noticing that a folder changed, and leaving files alone that are still being copied.
final class FolderChangeTests: TemporaryDirectoryTestCase {
    private let decoder = SpyRawDecoder()
    private var root: URL!
    private var service: PhotoLibraryService!
    private var library: LibraryFolder!

    private var locations: ApplicationSupportLocations {
        ApplicationSupportLocations(baseURL: temporaryDirectory.appendingPathComponent("Support"))
    }

    /// Two scanned photos from an hour ago.
    private func makeLibrary() async throws {
        root = try makeSubdirectory("Photos")
        try write(1, "A.ARW")
        try write(2, "B.ARW")
        service = try PhotoLibraryService(locations: locations, decoder: decoder)
        library = try await service.addLibrary(at: root)
        let result = try await scan()
        XCTAssertEqual(result.addedPhotoIDs, [], "Nothing is new in the first scan")
    }

    private func write(_ byte: UInt8, _ name: String) throws {
        let url = root.appendingPathComponent(name)
        try Data(repeating: byte, count: 4_096).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3_600)], ofItemAtPath: url.path
        )
    }

    private func scan() async throws -> LibraryScanResult {
        var finished: LibraryScanResult?
        for await event in service.scan(libraryID: library.id, leavesArrivingFiles: true) {
            switch event {
            case .finished(let result): finished = result
            case .failed(let error): throw error
            default: continue
            }
        }
        return try XCTUnwrap(finished)
    }

    private func change() async -> LibraryFolderChange { await service.folderChange(libraryID: library.id) }

    private func photos() async throws -> [String: PhotoAsset] {
        Dictionary(uniqueKeysWithValues: try await service.photos(inLibrary: library.id).map { ($0.relativePath, $0) })
    }

    /// Longer than a file counts as just written.
    private func waitUntilWritten() async throws { try await Task.sleep(for: .seconds(3.1)) }

    func testAFileIsShownOnceNothingIsWrittenToItAnymore() async throws {
        try await makeLibrary()
        let settled = try await photos()
        XCTAssertEqual(settled.count, 0, "The first files were written just now as well")
        try await waitUntilWritten()
        var state = await change()
        XCTAssertEqual(state, .changed)
        var result = try await scan()
        XCTAssertEqual(result.arrivingCount, 0)
        XCTAssertEqual(result.addedPhotoIDs.count, 2)
        state = await change()
        XCTAssertEqual(state, .none)

        try write(3, "C.ARW")
        state = await change()
        XCTAssertEqual(state, .settling)
        result = try await scan()
        XCTAssertEqual(result.arrivingCount, 1)
        XCTAssertEqual(result.addedPhotoIDs, [])
        var shown = try await photos()
        XCTAssertEqual(shown.keys.sorted(), ["A.ARW", "B.ARW"])

        try await waitUntilWritten()
        state = await change()
        XCTAssertEqual(state, .changed)
        result = try await scan()
        shown = try await photos()
        XCTAssertEqual(result.addedPhotoIDs, [try XCTUnwrap(shown["C.ARW"]).id])

        // A new name is not a new photo, and the photo is not gone for a moment.
        let id = shown["C.ARW"]?.id
        try FileManager.default.moveItem(at: root.appendingPathComponent("C.ARW"), to: root.appendingPathComponent("D.ARW"))
        state = await change()
        XCTAssertEqual(state, .changed)
        result = try await scan()
        shown = try await photos()
        XCTAssertEqual(shown["D.ARW"]?.id, id)
        XCTAssertEqual(result.addedPhotoIDs, [])
        XCTAssertEqual(result.arrivingCount, 0)

        try FileManager.default.removeItem(at: root.appendingPathComponent("D.ARW"))
        state = await change()
        XCTAssertEqual(state, .changed)
        _ = try await scan()

        // Another start of the app compares with what the last scan recorded.
        let next = try PhotoLibraryService(locations: locations, decoder: decoder)
        _ = try await next.restoreLibraries()
        state = await next.folderChange(libraryID: library.id)
        XCTAssertEqual(state, .none)

        // An empty folder can be a drive that is not there.
        for name in ["A.ARW", "B.ARW"] { try FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
        state = await change()
        XCTAssertEqual(state, .unavailable)
    }

    func testAHalfCopiedFileIsNotShownAsDamaged() async throws {
        try await makeLibrary()
        decoder.failure = .corruptedFile(path: "")
        try await waitUntilWritten()
        var result = try await scan()
        XCTAssertEqual(result.arrivingCount, 2, "A copy that pauses still does not open")
        let shown = try await photos()
        XCTAssertEqual(shown.count, 0)
        let state = await change()
        XCTAssertEqual(state, .settling, "The same unfinished files are no reason to scan again")
        decoder.failure = nil
        result = try await scan()
        XCTAssertEqual(result.addedPhotoIDs.count, 2)
    }

    func testAPhotoStaysWhileItsFileIsReplaced() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        let before = try await photos()
        decoder.failure = .corruptedFile(path: "")
        try write(9, "A.ARW")
        _ = try await scan()
        var after = try await photos()
        XCTAssertEqual(after["A.ARW"]?.status, .ready)
        XCTAssertEqual(after["A.ARW"]?.id, before["A.ARW"]?.id)
        decoder.failure = nil
        try await waitUntilWritten()
        _ = try await scan()
        after = try await photos()
        XCTAssertEqual(after["A.ARW"]?.id, before["A.ARW"]?.id)
        XCTAssertNotEqual(after["A.ARW"]?.fingerprint, before["A.ARW"]?.fingerprint)
    }

    func testAPhotoThatDisappearsWhileItIsReplacedIsRemoved() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        decoder.failure = .corruptedFile(path: "")
        try write(9, "A.ARW")
        _ = try await scan()
        try FileManager.default.removeItem(at: root.appendingPathComponent("A.ARW"))
        var state = await change()
        XCTAssertEqual(state, .changed)
        _ = try await scan()
        let shown = try await photos()
        XCTAssertEqual(Array(shown.keys), ["B.ARW"])

        try write(9, "B.ARW")
        _ = try await scan()
        try FileManager.default.removeItem(at: root.appendingPathComponent("B.ARW"))
        state = await change()
        XCTAssertEqual(state, .unavailable, "The folder is empty now")
    }

    /// A folder that the user empties before the next import.
    func testPhotosInAFolderThatWasEmptiedAreNew() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        for name in ["A.ARW", "B.ARW"] { try FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
        _ = try await scan()
        try write(3, "C.ARW")
        try await waitUntilWritten()
        let result = try await scan()
        XCTAssertEqual(result.addedPhotoIDs.count, 1)
    }

    /// The user stops a scan, or scans another folder, before it is done.
    func testPhotosOfAStoppedScanAreStillReported() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        for number in 0..<60 { try write(UInt8(number + 3), String(format: "C%02d.ARW", number)) }
        try await waitUntilWritten()
        for await event in service.scan(libraryID: library.id, leavesArrivingFiles: true) {
            if case .photosIndexed = event { break }
        }
        for _ in 0..<500 {
            if await change() != .settling { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let state = await change()
        XCTAssertEqual(state, .changed)
        let result = try await scan()
        XCTAssertEqual(result.addedPhotoIDs.count, 60)
        let after = await change()
        XCTAssertEqual(after, .none)
    }

    /// Nobody hears the end of a scan, because the user starts another one.
    func testPhotosAreReportedAgainWhenNobodyHeardOfThem() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        try write(3, "C.ARW")
        try await waitUntilWritten()
        let service = service!, id = library.id
        let before = await service.library(id: id)?.lastScanAt
        do {
            let events = service.scan(libraryID: id, leavesArrivingFiles: true).makeAsyncIterator()
            while let event = await events.next() {
                if case .photosIndexed = event { break }
            }
            // It is done, and only its last message is still waiting.
            for _ in 0..<500 {
                if await service.library(id: id)?.lastScanAt != before { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let after = await service.library(id: id)?.lastScanAt
            XCTAssertNotEqual(after, before)
            withExtendedLifetime(events) {}
        }
        for _ in 0..<500 {
            if await change() == .changed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let result = try await scan()
        XCTAssertEqual(result.addedPhotoIDs.count, 1)
    }

    /// The decoder of a stopped scan can answer after the next one is done.
    func testALateAnswerDoesNotMakeAPhotoNewAgain() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        try write(3, "C.ARW")
        try await waitUntilWritten()
        let gate = DispatchSemaphore(value: 0)
        let isHeld = expectation(description: "the first scan reads the new photo")
        decoder.whenRead = { isHeld.fulfill(); gate.wait() }
        let service = service!, id = library.id
        let first = Task { for await _ in service.scan(libraryID: id, leavesArrivingFiles: true) {} }
        await fulfillment(of: [isHeld], timeout: 10)
        decoder.whenRead = nil
        first.cancel()
        let result = try await scan()
        XCTAssertEqual(result.addedPhotoIDs.count, 1)
        gate.signal()
        await first.value
        try await Task.sleep(for: .milliseconds(200))
        let again = try await scan()
        XCTAssertEqual(again.addedPhotoIDs, [])
    }

    /// The user can start a scan while a quiet one is running.
    func testPhotosOfAScanThatWasReplacedAreStillNew() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        for number in 3..<203 { try write(UInt8(number), "N\(number).ARW") }
        try await waitUntilWritten()
        for await event in service.scan(libraryID: library.id, leavesArrivingFiles: true) {
            if case .photosIndexed = event { break }
        }
        let result = try await scan()
        XCTAssertEqual(result.addedPhotoIDs.count, 200)
        let again = try await scan()
        XCTAssertEqual(again.addedPhotoIDs, [])
    }

    func testAnUnreachableFolderKeepsItsPhotos() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        try FileManager.default.moveItem(at: root, to: temporaryDirectory.appendingPathComponent("Elsewhere"))
        let state = await change()
        XCTAssertEqual(state, .unavailable)
        let shown = try await photos()
        XCTAssertEqual(shown.count, 2)
    }

    func testAFolderThatCannotBeListedIsNotUpToDate() throws {
        let folder = try makeSubdirectory("Locked")
        let listing = FolderListing(files: [:])
        XCTAssertEqual(try listing.change(in: folder, scanner: FolderScanner()), .none)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        XCTAssertEqual(try listing.change(in: folder, scanner: FolderScanner()), .unavailable)
    }

    func testARebuiltIndexHasNoNewPhotos() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        // Also when the folder cannot keep a list of its photos, such as a
        // locked card.
        for removesManifest in [false, true] {
            try await service.resetRebuildableLocalData()
            if removesManifest {
                try FileManager.default.removeItem(at: root.appendingPathComponent(".lumaharbor"))
            }
            let state = await change()
            XCTAssertEqual(state, .changed)
            // Writes the folder to the new index before it was scanned.
            _ = try await service.refreshAvailability(libraryID: library.id)
            let index = await service.indexStore
            XCTAssertNil(try index.libraries().first { $0.id == library.id }?.lastScanAt)
            let result = try await scan()
            XCTAssertEqual(result.indexedCount, 2)
            XCTAssertEqual(result.addedPhotoIDs, [])
        }
    }

    func testOnlyThePhotosAskedForAreListed() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        let ids = Set(try await photos().values.map(\.id))
        let one = try XCTUnwrap(ids.first)
        let index = await service.indexStore
        let page = try index.page(
            matching: LibraryQuery(scope: .source(library.id), sort: .filenameAscending, photoIDs: [one, PhotoID()]),
            after: nil, limit: 100
        )
        XCTAssertEqual(page.photos.map(\.id), [one])
        XCTAssertEqual(try index.existingPhotos(among: ids.union([PhotoID()]), inLibrary: library.id), ids)
        XCTAssertEqual(try index.existingPhotos(among: ids, inLibrary: LibraryID()), [])
        let two = [PhotoID(), PhotoID()]
        let queries = (0..<20).map { count in
            // Different capacities give different orders.
            var set = Set<PhotoID>(minimumCapacity: 1 << (count % 10))
            for id in count.isMultiple(of: 2) ? two : two.reversed() { set.insert(id) }
            return LibraryQuery(scope: .all, sort: .filenameAscending, photoIDs: set).fingerprint
        }
        XCTAssertEqual(Set(queries).count, 1)
        let sorted = ([nil, []] as [Set<PhotoID>?]).map { LibraryQuery(scope: .all, sort: .filenameAscending, photoIDs: $0) }
        XCTAssertNotEqual(sorted[0].fingerprint, sorted[1].fingerprint, "All photos, and none")
        XCTAssertNotEqual(queries[0], LibraryQuery(scope: .all, sort: .filenameAscending, photoIDs: [two[0]]).fingerprint)
    }

    func testHowLongAFileCountsAsArriving() throws {
        root = temporaryDirectory
        try write(1, "A.ARW")
        let stamp = try XCTUnwrap(ScanStamp(of: root.appendingPathComponent("A.ARW")))
        let written = Date(timeIntervalSinceNow: -stamp.changed.age(at: Date()))
        for (age, opened, isArriving) in [
            (2.9, true, true), (3.1, true, false), (119, false, true), (121, false, false),
            // A camera clock or a server that is ahead says nothing.
            (-60, false, false)
        ] {
            XCTAssertEqual(
                stamp.isArriving(opened: opened, now: written.addingTimeInterval(age)), isArriving, "\(age) \(opened)"
            )
        }
    }
}
