import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Virtual copies follow their original, and a duplicated file is a photo of
/// its own. Rules 1 to 3 of the decision list of 2026-12-23.
final class CopyIdentityRuleTests: TemporaryDirectoryTestCase {
    private var root: URL { temporaryDirectory.appendingPathComponent("Photos", isDirectory: true) }
    private var repository: FileSidecarRepository { FileSidecarRepository(libraryRootURL: root) }

    private func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    private func write(_ path: String, _ byte: UInt8 = 1) throws {
        try FileManager.default.createDirectory(
            at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try writeFile(Data(repeating: byte, count: 64), at: url(path))
    }

    private func move(_ from: String, _ to: String) throws {
        try FileManager.default.createDirectory(
            at: url(to).deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.moveItem(at: url(from), to: url(to))
    }

    private func makeLibrary(_ paths: [String]) async throws -> (PhotoLibraryService, LibraryID) {
        for path in paths { try write(path) }
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: temporaryDirectory.appendingPathComponent("Support")),
            resourceIdentityResolver: SystemResourceIdentityResolver()
        )
        do {
            let library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
            try await scan(service, library.id)
            return (service, library.id)
        } catch LibraryError.bookmark(let error) {
            throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
        }
    }

    @discardableResult
    private func scan(_ service: PhotoLibraryService, _ id: LibraryID) async throws -> LibraryScanResult {
        var result: LibraryScanResult?
        for await event in service.scan(libraryID: id) {
            if case .finished(let finished) = event { result = finished }
        }
        let finished = try XCTUnwrap(result)
        XCTAssertFalse(finished.wasCancelled)
        XCTAssertNil(finished.manifestWriteFailure)
        return finished
    }

    private func photo(_ id: PhotoID, _ service: PhotoLibraryService, _ library: LibraryID) async throws -> PhotoAsset {
        let all = try await service.photos(inLibrary: library)
        return try XCTUnwrap(all.first { $0.id == id })
    }

    private func original(_ path: String, _ service: PhotoLibraryService, _ library: LibraryID) async throws -> PhotoAsset {
        let all = try await service.photos(inLibrary: library).filter { $0.relativePath == path && !$0.isVirtualCopy }
        XCTAssertEqual(all.count, 1, path)
        return try XCTUnwrap(all.first, path)
    }

    private func edit(_ photo: PhotoAsset, _ exposure: Double, _ service: PhotoLibraryService) async throws {
        try await service.saveAdjustments(PhotoAdjustments(exposure: exposure), for: photo)
    }

    private func exposure(_ photo: PhotoAsset, _ service: PhotoLibraryService) async throws -> Double {
        try await service.adjustments(for: photo).exposure
    }

    // MARK: - 1. A copy follows its original

    func testCopiesFollowARenamedOriginal() async throws {
        let (service, library) = try await makeLibrary(["A.ARW"])
        let first = try await original("A.ARW", service, library)
        let copy = try await service.createVirtualCopy(of: first, named: "One")
        let nested = try await service.createVirtualCopy(of: copy, named: "Two")
        try await edit(copy, 1, service)
        try await edit(nested, 2, service)

        for path in ["Renamed.ARW", "Trip/Moved.ARW", "trip/moved.arw"] {
            let previous = try await photo(first.id, service, library).relativePath
            try move(previous, "tmp.dat")
            try move("tmp.dat", path)
            try await scan(service, library)
            for rebuilt in [false, true] {
                if rebuilt {
                    try await service.resetRebuildableLocalData()
                    try await scan(service, library)
                }
                for (id, value, parent) in [(copy.id, 1.0, first.id), (nested.id, 2.0, copy.id)] {
                    let found = try await photo(id, service, library)
                    let actual = try await photo(first.id, service, library).relativePath
                    XCTAssertEqual(found.relativePath, actual)
                    XCTAssertEqual(found.variantOf, parent)
                    XCTAssertEqual(try repository.loadManifest()?.record(for: id)?.relativePath, actual)
                    let opened = try await exposure(found, service)
                    XCTAssertEqual(opened, value)
                    try await edit(found, value, service)
                    _ = try await service.setRating(3, for: found)
                }
            }
        }
    }

    func testACopyOfAReplacedFileKeepsItsOwnContent() async throws {
        let (service, library) = try await makeLibrary(["A.ARW"])
        let first = try await original("A.ARW", service, library)
        let copy = try await service.createVirtualCopy(of: first)
        try write("A.ARW", 9)
        try await scan(service, library)
        try move("A.ARW", "B.ARW")
        try await scan(service, library)

        let found = try await photo(copy.id, service, library)
        XCTAssertEqual(found.fingerprint, first.fingerprint)
        XCTAssertEqual(found.relativePath, "A.ARW")
    }

    // MARK: - 2. A duplicated file is a photo of its own

    func testADuplicatedFileIsANewPhotoWithoutEdits() async throws {
        // Names before and after the original: the order of the walk must not matter.
        let (service, library) = try await makeLibrary(["M.ARW"])
        let first = try await original("M.ARW", service, library)
        try await edit(first, 1.5, service)
        _ = try await service.setRating(4, for: first)
        let copy = try await service.createVirtualCopy(of: first)
        for path in ["A.ARW", "Z.ARW", "Backup/M.ARW"] {
            try FileManager.default.createDirectory(at: url("Backup"), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url("M.ARW"), to: url(path))
        }

        var ids: [String: PhotoID] = ["M.ARW": first.id]
        for round in 0..<3 {
            if round == 2 { try await service.resetRebuildableLocalData() }
            let result = try await scan(service, library)
            XCTAssertEqual(result.movedCount, 0)
            XCTAssertEqual(result.ambiguousCount, 0)
            let all = try await service.photos(inLibrary: library)
            XCTAssertEqual(all.count, 5)
            for path in ["M.ARW", "A.ARW", "Z.ARW", "Backup/M.ARW"] {
                let found = try await original(path, service, library)
                XCTAssertEqual(found.id, ids[path] ?? found.id)
                ids[path] = found.id
                let value = try await exposure(found, service)
                XCTAssertEqual(value, path == "M.ARW" ? 1.5 : 0, path)
                XCTAssertEqual(found.rating, path == "M.ARW" ? 4 : 0, path)
            }
            let kept = try await photo(copy.id, service, library)
            XCTAssertEqual(kept.relativePath, "M.ARW")
        }
        XCTAssertEqual(Set(ids.values).count, 4)
    }

    func testTheFirstScanShowsEveryDuplicate() async throws {
        let (service, library) = try await makeLibrary(["A.ARW", "B.ARW", "C.ARW"])
        let all = try await service.photos(inLibrary: library)
        XCTAssertEqual(all.map(\.relativePath).sorted(), ["A.ARW", "B.ARW", "C.ARW"])
        XCTAssertEqual(Set(all.map(\.id)).count, 3)
    }

    func testRenamedDuplicatesKeepTheirOwnEdits() async throws {
        let (service, library) = try await makeLibrary(["Trip/1.ARW", "Trip/2.ARW", "Trip/Sub/1.ARW"])
        var ids: [String: PhotoID] = [:]
        for (index, path) in ["1.ARW", "2.ARW", "Sub/1.ARW"].enumerated() {
            let found = try await original("Trip/" + path, service, library)
            ids[path] = found.id
            try await edit(found, Double(index + 1), service)
        }
        func assertAll(_ folder: String, line: UInt = #line) async throws {
            for (index, path) in ["1.ARW", "2.ARW", "Sub/1.ARW"].enumerated() {
                let found = try await original(folder + path, service, library)
                XCTAssertEqual(found.id, ids[path], path, line: line)
                let value = try await exposure(found, service)
                XCTAssertEqual(value, Double(index + 1), path, line: line)
            }
        }
        // One of them: the others are still in place.
        try move("Trip/2.ARW", "Trip/0.ARW")
        try await scan(service, library)
        let renamed = try await original("Trip/0.ARW", service, library)
        XCTAssertEqual(renamed.id, ids["2.ARW"])
        try move("Trip/0.ARW", "Trip/2.ARW")
        try await scan(service, library)
        try await assertAll("Trip/")
        // All of them at once, with their folder and one file moved on: a match by
        // name could swap edits, so nothing is picked and no edit is lost.
        try move("Trip", "Album")
        try move("Album/1.ARW", "Album/Archive/1.ARW")
        try await scan(service, library)
        for path in ["Album/Archive/1.ARW", "Album/2.ARW", "Album/Sub/1.ARW"] {
            let found = try await original(path, service, library)
            XCTAssertFalse(ids.values.contains(found.id), path)
            XCTAssertEqual(try repository.loadManifest()?.record(for: found.id)?.needsConfirmation, true, path)
        }
        try move("Album/Archive/1.ARW", "Album/1.ARW")
        try move("Album", "Trip")
        try await scan(service, library)
        try await assertAll("Trip/")
    }

    func testAPhotoMovedIntoAFolderOfItsOldNameIsFound() async throws {
        let (service, library) = try await makeLibrary(["A.ARW"])
        let first = try await original("A.ARW", service, library)
        try move("A.ARW", "B.ARW")
        try move("B.ARW", "A.ARW/1.ARW")
        try await scan(service, library)
        let moved = try await original("A.ARW/1.ARW", service, library)
        XCTAssertEqual(moved.id, first.id)
    }

    func testAHardLinkIsANewPhoto() async throws {
        let (service, library) = try await makeLibrary(["M.ARW"])
        let first = try await original("M.ARW", service, library)
        try FileManager.default.linkItem(at: url("M.ARW"), to: url("A.ARW"))
        for _ in 0..<2 {
            try await scan(service, library)
            let kept = try await original("M.ARW", service, library)
            let link = try await original("A.ARW", service, library)
            XCTAssertEqual(kept.id, first.id)
            XCTAssertNotEqual(link.id, first.id)
        }
    }

    func testTwoRenamedDuplicatesAreNotGuessed() async throws {
        let (service, library) = try await makeLibrary(["1.ARW", "2.ARW"])
        let known = try await service.photos(inLibrary: library).map(\.id)
        try move("1.ARW", "8.ARW")
        try move("2.ARW", "9.ARW")
        try await scan(service, library)
        for path in ["8.ARW", "9.ARW"] {
            let found = try await original(path, service, library)
            XCTAssertFalse(known.contains(found.id))
            XCTAssertEqual(found.status == .ready, false)
        }
    }

    func testAnUnreadableOldFolderDoesNotLoseTheOriginalToADuplicate() async throws {
        try XCTSkipIf(getuid() == 0, "root can read every folder")
        let (service, library) = try await makeLibrary(["Closed/A.ARW"])
        let first = try await original("Closed/A.ARW", service, library)
        try FileManager.default.copyItem(at: url("Closed/A.ARW"), to: url("B.ARW"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url("Closed").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url("Closed").path) }
        try await scan(service, library)
        let duplicate = try await original("B.ARW", service, library)
        XCTAssertNotEqual(duplicate.id, first.id)
    }

    func testAMovedPhotoIsFoundWhenAnotherOneTookItsPlace() async throws {
        let (service, library) = try await makeLibrary(["A.ARW"])
        let first = try await original("A.ARW", service, library)
        try move("A.ARW", "0.ARW")
        try write("A.ARW", 9)
        try await scan(service, library)
        let moved = try await original("0.ARW", service, library)
        XCTAssertEqual(moved.id, first.id)
    }

    // MARK: - 3. A copy of a deleted copy moves to the original

    func testCopiesOfADeletedCopyMoveToTheOriginal() async throws {
        for manifestKeepsDeletedCopy in [false, true] {
            for rebuilds in [false, true] {
                let (service, library) = try await makeLibrary(["A.ARW", "B.ARW"])
                let first = try await original("A.ARW", service, library)
                let middle = try await service.createVirtualCopy(of: first, named: "Middle")
                let nested = try await service.createVirtualCopy(of: middle, named: "Nested")
                let last = try await service.createVirtualCopy(of: nested, named: "Last")
                try await edit(nested, 2, service)
                try await edit(last, 3, service)
                let before = try XCTUnwrap(repository.loadManifest())
                try await service.deleteVirtualCopy(middle)
                if manifestKeepsDeletedCopy { try repository.write(manifest: before) }

                for _ in 0..<2 {
                    if rebuilds { try await service.resetRebuildableLocalData() }
                    try await scan(service, library)
                    let all = try await service.photos(inLibrary: library)
                    XCTAssertEqual(all.count, 4)
                    XCTAssertFalse(all.contains { $0.id == middle.id })
                    for (id, value, parent, name) in [
                        (nested.id, 2.0, first.id, "Nested"), (last.id, 3.0, nested.id, "Last")
                    ] {
                        let found = try await photo(id, service, library)
                        XCTAssertEqual(found.variantOf, parent)
                        XCTAssertEqual(found.variantName, name)
                        XCTAssertEqual(try repository.loadManifest()?.record(for: id)?.variantOf, parent)
                        let opened = try await exposure(found, service)
                        XCTAssertEqual(opened, value)
                    }
                }
                // Also after the original moves.
                try move("A.ARW", "C.ARW")
                try await scan(service, library)
                let followed = try await photo(last.id, service, library)
                XCTAssertEqual(followed.relativePath, "C.ARW")
                try tearDownWithError()
                try setUpWithError()
            }
        }
    }

    func testDeletingACopyMovesItsCopiesAtOnceAlsoWhenTheFileWasReplaced() async throws {
        // Other photos with the earlier content must not get the copy.
        for (writesOldParent, keepsDeletedCopy, others) in [
            (false, false, [String]()), (true, true, []), (true, true, ["B.ARW"]),
            (true, false, []), (true, false, ["B.ARW"]), (true, false, ["B.ARW", "C.ARW"])
        ] {
            let (service, library) = try await makeLibrary(["A.ARW"] + others)
            let first = try await original("A.ARW", service, library)
            let middle = try await service.createVirtualCopy(of: first)
            let nested = try await service.createVirtualCopy(of: middle)
            try write("A.ARW", 7)
            try await scan(service, library)
            var before = try XCTUnwrap(repository.loadManifest())
            if !keepsDeletedCopy { before.remove(photoID: middle.id) }
            try await service.deleteVirtualCopy(middle)
            let atOnce = try await photo(nested.id, service, library)
            XCTAssertEqual(atOnce.variantOf, first.id)
            XCTAssertEqual(try repository.loadManifest()?.record(for: nested.id)?.variantOf, first.id)
            if writesOldParent { try repository.write(manifest: before) }
            try await service.resetRebuildableLocalData()
            try await scan(service, library)
            let rebuilt = try await photo(nested.id, service, library)
            XCTAssertEqual(rebuilt.variantOf, first.id)
            XCTAssertEqual(rebuilt.fingerprint, nested.fingerprint)
            XCTAssertEqual(rebuilt.relativePath, "A.ARW")
            try tearDownWithError()
            try setUpWithError()
        }
    }

    func testCopiesOfAnUnreadableCopyStayItsOwn() async throws {
        let (service, library) = try await makeLibrary(["A.ARW"])
        let first = try await original("A.ARW", service, library)
        let middle = try await service.createVirtualCopy(of: first)
        let nested = try await service.createVirtualCopy(of: middle)
        let file = repository.sidecarURL(for: middle.id).path
        try XCTSkipIf(getuid() == 0, "root can read every file")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        try await service.resetRebuildableLocalData()
        try await scan(service, library)
        let found = try await photo(nested.id, service, library)
        XCTAssertEqual(found.variantOf, middle.id)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
        try await scan(service, library)
        let restored = try await photo(middle.id, service, library)
        XCTAssertEqual(restored.variantOf, first.id)
    }
}
