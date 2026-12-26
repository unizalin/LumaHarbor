import Foundation
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Oldest-first and filename paging must read the existing indexes and return
/// the same pages and cursors as the statement they replaced, which sorted the
/// whole scope for every page. `referencePage` is a frozen copy of it.
final class PhotoIndexSortPagingTests: TemporaryDirectoryTestCase {
    private struct Filter {
        var name: String
        var apply: (inout LibraryQuery) -> Void
        var sql: String?
        var parameters: [SQLiteValue] = []
    }

    private func referencePage(
        _ database: SQLiteDatabase, scope: LibraryScope, filter: Filter, sort: PhotoSort,
        after cursor: PhotoPageCursor?, limit: Int
    ) throws -> (ids: [String], next: PhotoPageCursor?) {
        var conditions: [String] = [], parameters: [SQLiteValue] = [], join = ""
        switch scope {
        case .all, .recentlyEdited: break
        case .source(let id):
            conditions.append("p.library_id = ?")
            parameters.append(.text(id.description))
        case .folder(let id, let path):
            conditions += ["p.library_id = ?", "(p.relative_directory = ? OR substr(p.relative_directory, 1, length(?)) = ?)"]
            parameters += [.text(id.description), .text(path), .text(path + "/"), .text(path + "/")]
        case .appStorage:
            join = " JOIN library l ON p.library_id = l.id"
            conditions.append("l.source_kind = 'appStorage'")
        }
        if let sql = filter.sql {
            conditions.append(sql)
            parameters += filter.parameters
        }
        let order: String
        switch sort {
        case .captureDateDescending: order = "(p.capture_date IS NULL) ASC, p.capture_date DESC, p.photo_id ASC"
        case .captureDateAscending: order = "(p.capture_date IS NULL) ASC, p.capture_date ASC, p.photo_id ASC"
        case .filenameAscending: order = "p.filename_normalized ASC, p.photo_id ASC"
        case .filenameDescending: order = "p.filename_normalized DESC, p.photo_id ASC"
        }
        if let cursor {
            let id = SQLiteValue.text(cursor.photoID.description)
            if let name = cursor.filenameKey {
                let comparison = sort == .filenameAscending ? ">" : "<"
                conditions.append(
                    "(p.filename_normalized \(comparison) ? OR (p.filename_normalized = ? AND p.photo_id > ?))"
                )
                parameters += [.text(name), .text(name), id]
            } else if let date = cursor.dateKey?.timeIntervalSince1970 {
                let comparison = sort == .captureDateAscending ? ">" : "<"
                conditions.append("""
                    ((p.capture_date IS NOT NULL AND (p.capture_date \(comparison) ? \
                    OR (p.capture_date = ? AND p.photo_id > ?))) OR p.capture_date IS NULL)
                    """)
                parameters += [.real(date), .real(date), id]
            } else {
                conditions.append("(p.capture_date IS NULL AND p.photo_id > ?)")
                parameters.append(id)
            }
        }
        let filtered = conditions.isEmpty ? "" : " WHERE " + conditions.joined(separator: " AND ")
        let rows = try database.query(
            "SELECT p.photo_id, p.capture_date, p.filename_normalized FROM photo p\(join)\(filtered) ORDER BY \(order) LIMIT ?;",
            parameters + [.integer(Int64(limit + 1))]
        ) { (id: $0.string(0), date: $0.isNull(1) ? nil : $0.double(1), name: $0.string(2)) }
        let page = rows.prefix(limit)
        guard rows.count > limit, let last = page.last, let id = PhotoID(uuidString: last.id) else {
            return (page.map(\.id), nil)
        }
        let isDate = sort == .captureDateAscending || sort == .captureDateDescending
        return (page.map(\.id), PhotoPageCursor(
            dateKey: isDate ? last.date.map { Date(timeIntervalSince1970: $0) } : nil,
            filenameKey: isDate ? nil : last.name, photoID: id
        ))
    }

    private let names = [
        "a.arw", "A.ARW", "ab.arw", "b.nef", "\u{E9}.arw", "e\u{301}.arw", "z.arw", "_x.arw", "10.arw", "9.arw", "照.arw", "📷.arw",
        "\u{C4}.arw", "b\u{E4}r.arw", "bz.arw", "가.arw", "一.arw", "\u{130}\u{323}.arw", "i\u{307}.arw"
    ]

    /// Many equal dates and names, so that ties cross page boundaries.
    private func randomize(_ photo: inout PhotoAsset, spread: Int, _ random: inout SeededGenerator) {
        let second = Int.random(in: -2...spread, using: &random)
        photo.metadata.captureDate = second % 4 == 1 ? nil : Date(timeIntervalSince1970: Double(second) / 3)
        photo.relativePath = "set\(Int.random(in: 0...2, using: &random))/sub/\(names.randomElement(using: &random)!)"
        photo.metadata.cameraModel = Bool.random(using: &random) ? "cam" : nil
    }

    func testPagesMatchTheReplacedStatementWhileRowsChange() throws {
        var random = SeededGenerator(state: 4)
        let filters: [Filter] = [
            Filter(name: "none", apply: { _ in }),
            Filter(name: "rating", apply: { $0.rating = .exact(5) }, sql: "p.rating = 5"),
            Filter(name: "at least", apply: { $0.rating = .atLeast(3) }, sql: "p.rating >= 3"),
            Filter(name: "unrated", apply: { $0.rating = .unrated }, sql: "p.rating = 0"),
            Filter(name: "label", apply: { $0.colorLabel = .color(.red) }, sql: "p.color_label = ?", parameters: [.text(PhotoColorLabel.red.rawValue)]),
            Filter(name: "unlabeled", apply: { $0.colorLabel = .unlabeled }, sql: "p.color_label IS NULL"),
            Filter(name: "flag", apply: { $0.flag = .pick }, sql: "p.flag = 'pick'"),
            Filter(name: "edited", apply: { $0.hasEdits = false }, sql: "p.has_edits = 0"),
            Filter(name: "format", apply: { $0.format = "nef" }, sql: "p.format_normalized = 'nef'"),
            Filter(name: "camera", apply: { $0.camera = "cam" }, sql: "lower(COALESCE(p.camera_model, '')) = 'cam'"),
            Filter(name: "search", apply: { $0.filenameSearch = "A" }, sql: "p.filename_normalized LIKE '%a%'"),
            Filter(name: "no match", apply: { $0.filenameSearch = "none" }, sql: "p.filename_normalized LIKE '%none%'"),
            Filter(name: "from", apply: { $0.captureDate = PhotoDateRange(start: Date(timeIntervalSince1970: 1), end: nil) },
                   sql: "p.capture_date >= 1"),
            Filter(name: "until", apply: { $0.captureDate = PhotoDateRange(start: nil, end: Date(timeIntervalSince1970: 2)) },
                   sql: "p.capture_date <= 2"),
            Filter(name: "keyword", apply: { $0.keyword = "trip" },
                   sql: "EXISTS (SELECT 1 FROM photo_keyword k WHERE k.photo_id = p.photo_id AND k.normalized = 'trip')")
        ]
        // Date spread: ties longer than a page, mixed, and nearly unique.
        for (round, spread) in [0, 12, 400].enumerated() {
            let url = temporaryDirectory.appendingPathComponent("pages-\(round).sqlite")
            var usedIndexOrder = 0
            let store = try PhotoIndexStore(databaseURL: url, migrationHook: {}, pageQueryHook: { sql, _ in
                if sql.contains("+p.library_id") { usedIndexOrder += 1 }
            })
            defer { store.close() }
            let reader = try SQLiteDatabase(url: url)
            defer { reader.close() }
            // One large and two small libraries: both filename plans are used.
            let kinds: [(LibrarySourceKind, Int)] = [(.externalFolder, 300), (.externalFolder, 25), (.appStorage, 40)]
            var photos: [PhotoAsset] = [], libraries: [LibraryID] = []
            for (kind, count) in kinds {
                let library = LibraryFolder(displayName: "L", rootURL: temporaryDirectory, sourceKind: kind)
                try store.upsert(library: library)
                libraries.append(library.id)
                for number in 0..<count {
                    var photo = PhotoAsset.stub(
                        id: random.photoID(), libraryID: library.id, fingerprint: .stub("\(number)")
                    )
                    randomize(&photo, spread: spread, &random)
                    photo.rating = [0, 0, 2, 3, 5, 5].randomElement(using: &random)!
                    photo.flag = [.none, .pick].randomElement(using: &random)!
                    photos.append(photo)
                }
            }
            try store.upsert(photos: photos)
            for photo in photos where Bool.random(using: &random) {
                try store.setKeywords(["trip"], for: photo.id)
                try store.setColorLabel(.red, for: photo.id)
            }

            let scopes: [LibraryScope] = [
                .all, .source(libraries[0]), .source(libraries[1]), .appStorage,
                .folder(libraryID: libraries[0], relativePath: "set1"), .source(LibraryID())
            ]
            for scope in scopes {
                for filter in filters {
                    for sort in [PhotoSort.captureDateAscending, .captureDateDescending, .filenameAscending, .filenameDescending] {
                        for (limit, changesRows) in [(7, false), (7, true), (200, false)] {
                            var query = LibraryQuery(scope: scope, sort: sort)
                            filter.apply(&query)
                            let label = "\(spread) \(scope) \(filter.name) \(sort) \(limit) changes: \(changesRows)"
                            var cursor: PhotoPageCursor?
                            var pages = 0
                            repeat {
                                let expected = try referencePage(
                                    reader, scope: scope, filter: filter, sort: sort, after: cursor, limit: limit
                                )
                                let page = try store.page(matching: query, after: cursor, limit: limit)
                                XCTAssertEqual(page.photos.map(\.id.description), expected.ids, label)
                                XCTAssertEqual(page.nextCursor, expected.next, label)
                                XCTAssertTrue(zip(page.photos, page.photos.dropFirst()).allSatisfy {
                                    sort.places($0, before: $1) && !sort.places($1, before: $0)
                                }, label)
                                if (testRun?.failureCount ?? 0) > 0 { return }
                                cursor = page.nextCursor
                                pages += 1
                                if changesRows {
                                    // Includes the row the cursor points at.
                                    var changed = (0..<3).map { _ in Int.random(in: photos.indices, using: &random) }
                                    if let id = cursor?.photoID, Bool.random(using: &random),
                                       let row = photos.firstIndex(where: { $0.id == id }) { changed.append(row) }
                                    for row in changed { randomize(&photos[row], spread: spread, &random) }
                                    try store.upsert(photos: changed.map { photos[$0] })
                                }
                            } while cursor != nil && pages < 80
                        }
                    }
                }
            }
            XCTAssertGreaterThan(usedIndexOrder, 100)
        }
    }

    func testLargeSourcePagesNeverSortTheWholeSource() throws {
        let url = temporaryDirectory.appendingPathComponent("plan.sqlite")
        var statements: [(sql: String, parameters: [SQLiteValue])] = []
        let store = try PhotoIndexStore(databaseURL: url, migrationHook: {}, pageQueryHook: { statements.append(($0, $1)) })
        defer { store.close() }
        let explainer = try SQLiteDatabase(url: url)
        defer { explainer.close() }
        let large = LibraryFolder(displayName: "L", rootURL: temporaryDirectory)
        let small = LibraryFolder(displayName: "S", rootURL: temporaryDirectory)
        for (library, count) in [(large, 60), (small, 5)] {
            try store.upsert(library: library)
            try store.upsert(photos: (0..<count).map { number in
                var photo = PhotoAsset.stub(libraryID: library.id, relativePath: "\(number).arw", fingerprint: .stub("\(number)"))
                photo.metadata.captureDate = number % 5 == 4 ? nil : Date(timeIntervalSince1970: Double(number))
                return photo
            })
        }
        func plans(_ scope: LibraryScope, _ sort: PhotoSort) throws -> [String] {
            statements = []
            var cursor: PhotoPageCursor?
            repeat {
                cursor = try store.page(matching: LibraryQuery(scope: scope, sort: sort), after: cursor, limit: 4).nextCursor
            } while cursor != nil
            return try statements.map { statement in
                try explainer.query("EXPLAIN QUERY PLAN " + statement.sql, statement.parameters) { $0.string(3) }
                    .joined(separator: " | ")
            }
        }
        for scope in [LibraryScope.source(large.id), .all] {
            for sort in [PhotoSort.captureDateAscending, .filenameAscending, .filenameDescending] {
                let index = sort == .captureDateAscending ? "capture" : "photo_filename_normalized"
                for (number, plan) in try plans(scope, sort).enumerated() {
                    // Sorting only rows with an equal date or name is fine.
                    XCTAssertFalse(plan.contains("TEMP B-TREE FOR ORDER BY"), "\(scope) \(sort): \(plan)")
                    XCTAssertTrue(plan.contains(index), "\(scope) \(sort): \(plan)")
                    if number > 0 { XCTAssertTrue(plan.hasPrefix("SEARCH"), "\(scope) \(sort): \(plan)") }
                }
            }
        }
        // A small source is found through its own index, not by walking the names of every library.
        for plan in try plans(.source(small.id), .filenameAscending) {
            XCTAssertTrue(plan.contains("library_id=?"), plan)
        }
    }

    func testOldestFirstPageCrossingIntoUndatedPhotosReadsOneSnapshot() throws {
        let url = temporaryDirectory.appendingPathComponent("snapshot.sqlite")
        let writer = try PhotoIndexStore(databaseURL: url)
        defer { writer.close() }
        let library = LibraryFolder(displayName: "L", rootURL: temporaryDirectory)
        try writer.upsert(library: library)
        var dated = PhotoAsset.stub(libraryID: library.id, relativePath: "a.arw")
        dated.metadata.captureDate = Date(timeIntervalSince1970: 1)
        let undated = PhotoAsset.stub(libraryID: library.id, relativePath: "b.arw")
        try writer.upsert(photos: [dated, undated])

        var reads = 0
        var writeError: Error?
        let store = try PhotoIndexStore(databaseURL: url, migrationHook: {}, pageQueryHook: { _, _ in
            reads += 1
            guard reads == 2 else { return }
            // Between the two reads the dated photo loses its date.
            var changed = dated
            changed.metadata.captureDate = nil
            do { try writer.upsert(photo: changed) } catch { writeError = error }
        })
        defer { store.close() }
        let page = try store.page(
            matching: LibraryQuery(scope: .source(library.id), sort: .captureDateAscending), after: nil, limit: 10
        )
        XCTAssertNil(writeError)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(page.photos.map(\.id), [dated.id, undated.id])
    }
}
