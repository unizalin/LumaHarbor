import Foundation
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Newest-first paging must walk the existing capture-date indexes, and must
/// return exactly the documented order: dated photos newest first, ties by
/// `PhotoID`, undated photos last by `PhotoID`.
final class PhotoIndexCaptureDatePagingTests: TemporaryDirectoryTestCase {
    private func date(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }

    private func makePhotos(in libraryID: LibraryID, count: Int, date: (Int) -> Date?) -> [PhotoAsset] {
        var photos: [PhotoAsset] = []
        for index in 0..<count {
            // Every tenth row is a virtual copy sharing its original's file and date.
            let original = index % 10 == 9 ? photos.last : nil
            var photo = PhotoAsset.stub(
                libraryID: libraryID,
                relativePath: original?.relativePath ?? "set\(index % 4)/sub/IMG-\(index).ARW",
                fingerprint: .stub("\(index)")
            )
            photo.metadata.captureDate = original.map { $0.metadata.captureDate } ?? date(index)
            photo.variantOf = original?.id
            photo.rating = index % 6
            photos.append(photo)
        }
        return photos
    }

    private func expectedOrder(_ photos: [PhotoAsset]) -> [PhotoID] {
        photos.sorted { left, right in
            switch (left.metadata.captureDate, right.metadata.captureDate) {
            case let (leftDate?, rightDate?) where leftDate != rightDate: return leftDate > rightDate
            case (_?, nil): return true
            case (nil, _?): return false
            default: return left.id.description < right.id.description
            }
        }.map(\.id)
    }

    func testNewestFirstPagingMatchesTheDocumentedOrder() throws {
        let distributions: [(name: String, date: (Int) -> Date?)] = [
            ("unique", { self.date($0) }),
            ("all undated", { _ in nil }),
            ("all tied", { _ in self.date(5) }),
            ("ties and undated", { $0 % 4 == 0 ? nil : self.date($0 / 9) }),
            ("ties longer than a page", { $0 % 3 == 0 ? nil : self.date($0 / 90) }),
            ("one dated", { $0 == 0 ? self.date(1) : nil }),
            ("sub-second", { $0 % 7 == 0 ? nil : Date(timeIntervalSince1970: 1_700_000_000 + Double($0 / 2) / 1_000) }),
            ("before 1970", { $0 % 5 == 0 ? nil : self.date(-$0 / 3) })
        ]
        for (index, distribution) in distributions.enumerated() {
            let store = try PhotoIndexStore(
                databaseURL: temporaryDirectory.appendingPathComponent("order-\(index).sqlite")
            )
            defer { store.close() }
            let libraries = [LibrarySourceKind.externalFolder, .externalFolder, .appStorage].enumerated().map {
                LibraryFolder(displayName: "L\($0.offset)", rootURL: temporaryDirectory, sourceKind: $0.element)
            }
            var photos: [PhotoAsset] = []
            for library in libraries {
                try store.upsert(library: library)
                photos += makePhotos(in: library.id, count: 203, date: distribution.date)
            }
            try store.upsert(photos: photos)

            let first = libraries[0].id, second = libraries[1].id, app = libraries[2].id
            let range = PhotoDateRange(start: date(1), end: date(60))
            let sort = PhotoSort.captureDateDescending
            let queries: [(name: String, query: LibraryQuery, matches: (PhotoAsset) -> Bool)] = [
                ("source", LibraryQuery(scope: .source(first), sort: sort), { $0.libraryID == first }),
                ("all", LibraryQuery(scope: .all, sort: sort), { _ in true }),
                ("app storage", LibraryQuery(scope: .appStorage, sort: sort), { $0.libraryID == app }),
                ("folder", LibraryQuery(scope: .folder(libraryID: second, relativePath: "set1"), sort: sort),
                 { $0.libraryID == second && $0.relativePath.hasPrefix("set1/") }),
                ("rating", LibraryQuery(scope: .source(first), sort: sort, rating: .exact(5)),
                 { $0.libraryID == first && $0.rating == 5 }),
                ("search", LibraryQuery(scope: .all, filenameSearch: "img-1", sort: sort),
                 { $0.filename.lowercased().contains("img-1") }),
                ("date range", LibraryQuery(scope: .all, sort: sort, captureDate: range),
                 { photo in photo.metadata.captureDate.map { $0 >= self.date(1) && $0 <= self.date(60) } ?? false }),
                ("no match", LibraryQuery(scope: .all, filenameSearch: "NO_MATCH", sort: sort), { _ in false })
            ]
            for entry in queries {
                let expected = expectedOrder(photos.filter(entry.matches))
                for limit in [1, 67, 200] {
                    let label = "\(distribution.name) / \(entry.name) / \(limit)"
                    var actual: [PhotoID] = []
                    var cursor: PhotoPageCursor?
                    var pageCount = 0
                    repeat {
                        pageCount += 1
                        let page = try store.page(matching: entry.query, after: cursor, limit: limit)
                        if page.nextCursor != nil { XCTAssertEqual(page.photos.count, limit, label) }
                        actual += page.photos.map(\.id)
                        cursor = page.nextCursor
                    } while cursor != nil && pageCount <= photos.count
                    XCTAssertEqual(actual, expected, label)
                }
            }
        }
    }

    func testNewestFirstPagingNeverSortsAndSeeksToTheCursor() throws {
        let databaseURL = temporaryDirectory.appendingPathComponent("plan.sqlite")
        var statements: [(sql: String, parameters: [SQLiteValue])] = []
        let store = try PhotoIndexStore(databaseURL: databaseURL, migrationHook: {}, pageQueryHook: {
            statements.append(($0, $1))
        })
        defer { store.close() }
        let library = LibraryFolder(displayName: "L", rootURL: temporaryDirectory)
        try store.upsert(library: library)
        // Five dated then five undated photos: with two per page, page three
        // is the one that crosses into the undated tail.
        try store.upsert(photos: makePhotos(in: library.id, count: 10) { $0 < 5 ? self.date($0) : nil })
        let explainer = try SQLiteDatabase(url: databaseURL)
        defer { explainer.close() }

        func plansForNextPage(_ query: LibraryQuery, _ cursor: inout PhotoPageCursor?) throws -> [String] {
            statements = []
            cursor = try store.page(matching: query, after: cursor, limit: 2).nextCursor
            return try statements.map { statement in
                try explainer.query("EXPLAIN QUERY PLAN " + statement.sql, statement.parameters) { $0.string(3) }
                    .joined(separator: " | ")
            }
        }
        for scope in [LibraryScope.source(library.id), .all] {
            let query = LibraryQuery(scope: scope, sort: .captureDateDescending)
            var cursor: PhotoPageCursor?
            let first = try plansForNextPage(query, &cursor)
            let dated = try plansForNextPage(query, &cursor)
            let crossing = try plansForNextPage(query, &cursor)
            let undated = try plansForNextPage(query, &cursor)

            XCTAssertEqual([first, dated, crossing, undated].map(\.count), [1, 1, 2, 1], "\(scope)")
            for plan in first + dated + crossing + undated {
                XCTAssertFalse(plan.contains("TEMP B-TREE"), "\(scope): \(plan)")
                XCTAssertTrue(plan.contains("capture_desc"), "\(scope): \(plan)")
            }
            for plan in dated + crossing.prefix(1) {
                XCTAssertTrue(plan.contains("capture_date<?"), "\(scope): \(plan)")
            }
            for plan in crossing.dropFirst() {
                XCTAssertTrue(plan.contains("capture_date=?"), "\(scope): \(plan)")
            }
        }

        // A date range can never match an undated photo, so it needs no tail query.
        let ranged = LibraryQuery(
            scope: .all, sort: .captureDateDescending, captureDate: PhotoDateRange(start: date(0), end: nil)
        )
        var cursor: PhotoPageCursor?
        for _ in 0..<3 { XCTAssertEqual(try plansForNextPage(ranged, &cursor).count, 1) }
        XCTAssertNil(cursor)
    }

    func testPageCrossingIntoUndatedPhotosReadsOneSnapshot() throws {
        let databaseURL = temporaryDirectory.appendingPathComponent("snapshot.sqlite")
        let writer = try PhotoIndexStore(databaseURL: databaseURL)
        defer { writer.close() }
        let library = LibraryFolder(displayName: "L", rootURL: temporaryDirectory)
        try writer.upsert(library: library)
        // Newest first: photos 2, 1, 0, then undated 3 and 4 in PhotoID order.
        let photos = makePhotos(in: library.id, count: 5) { $0 < 3 ? self.date($0) : nil }
        try writer.upsert(photos: photos)

        var queriesUntilWrite = Int.max
        var writeError: Error?
        let store = try PhotoIndexStore(databaseURL: databaseURL, migrationHook: {}, pageQueryHook: { _, _ in
            queriesUntilWrite -= 1
            guard queriesUntilWrite == 0 else { return }
            // Between the two reads, one photo loses its date and one gains it.
            var lostDate = photos[0], gainedDate = photos[3]
            lostDate.metadata.captureDate = nil
            gainedDate.metadata.captureDate = self.date(1)
            do { try writer.upsert(photos: [lostDate, gainedDate]) } catch { writeError = error }
        })
        defer { store.close() }
        let query = LibraryQuery(scope: .source(library.id), sort: .captureDateDescending)
        let first = try store.page(matching: query, after: nil, limit: 2)
        XCTAssertEqual(first.photos.map(\.id), [photos[2].id, photos[1].id])

        queriesUntilWrite = 2
        let crossing = try store.page(matching: query, after: try XCTUnwrap(first.nextCursor), limit: 10)

        XCTAssertNil(writeError)
        XCTAssertEqual(queriesUntilWrite, 0, "the write must land between the two reads")
        XCTAssertEqual(crossing.photos.map(\.id), Array(expectedOrder(photos).dropFirst(2)))
        XCTAssertNil(crossing.nextCursor)

        // The snapshot is released: the next read sees the write.
        let after = try store.page(matching: query, after: nil, limit: 10)
        XCTAssertNil(try XCTUnwrap(after.photos.first { $0.id == photos[0].id }).metadata.captureDate)
    }
}
