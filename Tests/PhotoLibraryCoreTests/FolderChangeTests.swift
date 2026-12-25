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

    func testARebuiltIndexHasNoNewPhotos() async throws {
        try await makeLibrary()
        try await waitUntilWritten()
        _ = try await scan()
        try await service.resetRebuildableLocalData()
        let state = await change()
        XCTAssertEqual(state, .changed)
        let result = try await scan()
        XCTAssertEqual(result.indexedCount, 2)
        XCTAssertEqual(result.addedPhotoIDs, [])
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
