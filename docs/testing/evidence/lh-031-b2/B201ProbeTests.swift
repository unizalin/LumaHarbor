import Darwin
import Foundation
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// LH-B2-01 index-only timing probe. UI publication and scrolling are not measured here.
final class B201ProbeTests: XCTestCase {
    private let sizes = [1_000, 10_000, 20_000, 50_000]

    func testB201PagedQueriesAcrossSyntheticIndexes() async throws {
        for size in sizes {
            let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("B201-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let db = root.appendingPathComponent("index.sqlite")
            let libraryID = LibraryID()
            let folder = LibraryFolder(id: libraryID, displayName: "B201", rootURL: root)
            let photos = (0..<size).map { row in
                PhotoAsset(id: PhotoID(), libraryID: libraryID,
                    relativePath: "set\(row % 10)/IMG-\(String(format: "%06d", row)).ARW",
                    fingerprint: FileFingerprint(fileSize: 0, edgeDigest: "b201-\(row)"),
                    metadata: RawMetadata(captureDate: Date(timeIntervalSince1970: Double(row))),
                    status: .ready)
            }
            let expected = photos.sorted { $0.filename < $1.filename }
            let folderExpected = expected.filter { $0.relativePath.hasPrefix("set3/") }
            let store = try PhotoIndexStore(databaseURL: db)
            try store.upsert(library: folder)
            try store.upsert(photos: photos)
            let all = LibraryQuery(scope: .source(libraryID), sort: .filenameAscending)
            let search = LibraryQuery(scope: .source(libraryID), filenameSearch: "IMG-000",
                                      sort: .filenameAscending)
            let sameFullStart = ContinuousClock.now
            let sameFirst = try store.page(matching: all, after: nil, limit: 200)
            let sameFirstMs = millis(sameFullStart.duration(to: .now))
            let sameFull = try readAll(store, query: all, first: sameFirst)
            let sameFullMs = millis(sameFullStart.duration(to: .now))
            XCTAssertEqual(sameFirst.photos.count, 200, "B201 first \(size)")
            XCTAssertEqual(sameFull.map(\.id), expected.map(\.id), "B201 same order \(size)")
            let searchStart = ContinuousClock.now
            let searchRows = try readAll(store, query: search)
            let searchMs = millis(searchStart.duration(to: .now))
            XCTAssertEqual(searchRows.count, min(1_000, size), "B201 search \(size)")
            let emptyStart = ContinuousClock.now
            let emptyRows = try readAll(store, query: LibraryQuery(
                scope: .source(libraryID), filenameSearch: "NO_MATCH_B201", sort: .filenameAscending))
            let emptyMs = millis(emptyStart.duration(to: .now))
            XCTAssertTrue(emptyRows.isEmpty, "B201 empty search \(size)")
            let folderQuery = LibraryQuery(scope: .folder(libraryID: libraryID, relativePath: "set3"),
                                           sort: .filenameAscending)
            let folderPage = try store.page(matching: folderQuery, after: nil, limit: 200)
            XCTAssertEqual(folderPage.photos.map(\.id), folderExpected.prefix(200).map(\.id),
                           "B201 folder \(size)")
            let rssBefore = residentBytes()
            store.close()
            let reopened = try PhotoIndexStore(databaseURL: db)
            let newFullStart = ContinuousClock.now
            let newFirst = try reopened.page(matching: all, after: nil, limit: 200)
            let newFirstMs = millis(newFullStart.duration(to: .now))
            let newFull = try readAll(reopened, query: all, first: newFirst)
            let newFullMs = millis(newFullStart.duration(to: .now))
            let rssDelta = residentBytes() - rssBefore
            XCTAssertEqual(newFirst.photos.count, 200, "B201 reopened first \(size)")
            XCTAssertEqual(newFull.map(\.id), expected.map(\.id), "B201 reopened order \(size)")
            XCTAssertEqual(try reopened.childDirectories(libraryID: libraryID, parent: "").count, 10,
                           "B201 directories \(size)")
            print("B201 size=\(size) sameFirstMs=\(sameFirstMs) sameFullMs=\(sameFullMs) newFirstMs=\(newFirstMs) newFullMs=\(newFullMs) searchMs=\(searchMs) emptyMs=\(emptyMs) sameFirstCount=\(sameFirst.photos.count) sameFullCount=\(sameFull.count) newFirstCount=\(newFirst.photos.count) newFullCount=\(newFull.count) searchCount=\(searchRows.count) emptyCount=\(emptyRows.count) rssDelta=\(rssDelta)")
            reopened.close()
        }
    }

    private func readAll(_ store: PhotoIndexStore, query: LibraryQuery,
                         first: PhotoPage? = nil) throws -> [PhotoAsset] {
        var result = first?.photos ?? []
        var cursor = first?.nextCursor
        if first == nil {
            let page = try store.page(matching: query, after: nil, limit: 200)
            result += page.photos
            cursor = page.nextCursor
        }
        while let next = cursor {
            let page = try store.page(matching: query, after: next, limit: 200)
            result += page.photos
            cursor = page.nextCursor
        }
        return result
    }

    private func millis(_ duration: Duration) -> Int64 {
        let c = duration.components
        return c.seconds * 1_000 + Int64(c.attoseconds / 1_000_000_000_000_000)
    }

    private func residentBytes() -> Int {
        var info = mach_task_basic_info()
        let length = MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(length)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: length) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size) : 0
    }
}
