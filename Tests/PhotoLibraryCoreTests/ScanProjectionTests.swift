import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// What the user changes, or what cannot be read, while a scan is running must
/// not be replaced in the index by what the scan read earlier.
final class ScanProjectionTests: TemporaryDirectoryTestCase {
    /// Holds one photo of a batch in the document store. The photos before it
    /// have already been read, and nothing has been committed.
    private final class HoldingFileManager: FileManager, @unchecked Sendable {
        private let lock = NSLock()
        private var photosToPass: Int?
        private var passedPath: String?
        let held = XCTestExpectation(description: "a photo is held")
        let release = DispatchSemaphore(value: 0)

        func arm(passing count: Int) { lock.withLock { photosToPass = count } }
        var passedPhotoID: PhotoID? {
            lock.withLock { passedPath }.flatMap {
                PhotoID(uuidString: URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent)
            }
        }

        override func fileExists(atPath path: String) -> Bool {
            let holds = lock.withLock {
                guard let count = photosToPass else { return false }
                photosToPass = count > 0 ? count - 1 : nil
                if count > 0 { passedPath = path }
                return count == 0
            }
            if holds {
                held.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 20), .success)
            }
            return super.fileExists(atPath: path)
        }
    }

    private func makeLibrary(
        _ names: [String], fileManager: FileManager = .default
    ) async throws -> (service: PhotoLibraryService, library: LibraryFolder) {
        let root = try makeSubdirectory("Photos")
        for (offset, name) in names.enumerated() {
            try writeFile(Data(repeating: UInt8(offset + 1), count: 64), at: root.appendingPathComponent(name))
        }
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("ApplicationSupport")),
            indexedEditStore: PhotoDocumentStore(
                rootURL: try makeSubdirectory("Documents"), fileManager: fileManager
            )
        )
        let library: LibraryFolder
        do {
            library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        } catch LibraryError.bookmark {
            throw XCTSkip("This host can't create security-scoped bookmarks.")
        }
        await scan(service, library)
        return (service, library)
    }

    @discardableResult
    private func scan(_ service: PhotoLibraryService, _ library: LibraryFolder) async -> [LibraryScanEvent] {
        var events: [LibraryScanEvent] = []
        for await event in service.scan(libraryID: library.id) { events.append(event) }
        return events
    }

    private func emittedPhoto(_ id: PhotoID, in events: [LibraryScanEvent]) -> PhotoAsset? {
        events.lazy.compactMap { event -> PhotoAsset? in
            guard case .photosIndexed(let photos) = event else { return nil }
            return photos.first { $0.id == id }
        }.first
    }

    /// Runs `change` on a photo that the scan has read but not committed.
    /// Returns that photo as the scan reported it and as the index holds it.
    private func changeBetweenReadAndCommit(
        before: (PhotoLibraryService, PhotoAsset) async throws -> Void = { _, _ in },
        _ change: (PhotoLibraryService, PhotoAsset, FileSidecarRepository) async throws -> Void
    ) async throws -> (emitted: PhotoAsset, indexed: PhotoAsset) {
        let files = HoldingFileManager()
        let (service, library) = try await makeLibrary(["A.ARW", "B.ARW"], fileManager: files)
        let index = await service.indexStore
        for photo in try await service.photos(inLibrary: library.id) { try await before(service, photo) }

        files.arm(passing: 1)
        let running = Task { await self.scan(service, library) }
        await fulfillment(of: [files.held], timeout: 10)
        do {
            let id = try XCTUnwrap(files.passedPhotoID)
            let photo = try XCTUnwrap(index.photo(id: id))
            try await change(service, photo, FileSidecarRepository(libraryRootURL: library.rootURL))
            files.release.signal()
            let events = await running.value
            return (try XCTUnwrap(emittedPhoto(id, in: events)), try XCTUnwrap(index.photo(id: id)))
        } catch {
            files.release.signal()
            _ = await running.value
            throw error
        }
    }

    // MARK: - Changes between reading and committing a batch

    func testARatingSetBeforeTheBatchIsCommittedSurvives() async throws {
        let photo = try await changeBetweenReadAndCommit { service, photo, _ in
            try await service.setRating(4, for: photo)
        }
        XCTAssertEqual(photo.emitted.rating, 4)
        XCTAssertEqual(photo.indexed.rating, 4)
    }

    func testAFlagSetBeforeTheBatchIsCommittedSurvives() async throws {
        let photo = try await changeBetweenReadAndCommit { service, photo, _ in
            try await service.setFlag(.pick, for: photo)
        }
        XCTAssertEqual(photo.emitted.flag, .pick)
        XCTAssertEqual(photo.indexed.flag, .pick)
    }

    func testKeywordsSetBeforeTheBatchIsCommittedSurvive() async throws {
        let photo = try await changeBetweenReadAndCommit { service, photo, _ in
            try await service.setKeywords(["Harbor"], for: photo)
        }
        XCTAssertEqual(photo.emitted.keywords.map(\.displayValue), ["Harbor"])
        XCTAssertEqual(photo.indexed.keywords.map(\.displayValue), ["Harbor"])
    }

    func testClearingCurationBeforeTheBatchIsCommittedSurvives() async throws {
        let photo = try await changeBetweenReadAndCommit { service, photo in
            try await service.setRating(5, for: photo)
            try await service.setKeywords(["Old"], for: photo)
        } _: { service, photo, _ in
            try await service.setRating(0, for: photo)
            try await service.setKeywords([], for: photo)
        }
        XCTAssertEqual(photo.emitted.rating, 0)
        XCTAssertEqual(photo.indexed.rating, 0)
        XCTAssertEqual(photo.emitted.keywords, [])
        XCTAssertEqual(photo.indexed.keywords, [])
    }

    func testAnEditSavedBeforeTheBatchIsCommittedKeepsItsBadge() async throws {
        let savedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let adjustments = PhotoAdjustments(exposure: 1)
        // The held store cannot save. These are the two steps of a save: the
        // sidecar, then the projection.
        let photo = try await changeBetweenReadAndCommit { service, photo, repository in
            try repository.write(sidecar: PhotoSidecar(
                photoID: photo.id, sourceRelativePath: photo.relativePath,
                sourceFingerprint: photo.fingerprint, adjustments: adjustments, modifiedAt: savedAt
            ))
            await service.projectDocumentEditState(adjustments, for: photo.id, at: savedAt)
        }
        for photo in [photo.emitted, photo.indexed] {
            XCTAssertTrue(photo.hasEdits)
            XCTAssertEqual(photo.lastEditAt, savedAt)
        }
    }

    func testAResetSavedBeforeTheBatchIsCommittedClearsTheBadgeAndKeepsTheRating() async throws {
        let photo = try await changeBetweenReadAndCommit { service, photo in
            try await service.setRating(3, for: photo)
            try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        } _: { service, photo, _ in
            await service.projectDocumentEditState(.neutral, for: photo.id)
        }
        for photo in [photo.emitted, photo.indexed] {
            XCTAssertFalse(photo.hasEdits)
            XCTAssertNil(photo.lastEditAt)
            XCTAssertEqual(photo.rating, 3)
        }
    }

    /// Only a change made after the scan read the photo is newer than the scan.
    func testAScanStillPicksUpASidecarChangedElsewhereAfterALocalRating() async throws {
        let files = HoldingFileManager()
        let (service, library) = try await makeLibrary(["A.ARW"], fileManager: files)
        let photos = try await service.photos(inLibrary: library.id)
        let photo = try XCTUnwrap(photos.first)

        files.arm(passing: 0)
        let running = Task { await self.scan(service, library) }
        await fulfillment(of: [files.held], timeout: 10)
        defer { files.release.signal() }
        try await service.setRating(2, for: photo)
        try FileSidecarRepository(libraryRootURL: library.rootURL).write(sidecar: PhotoSidecar(
            photoID: photo.id, sourceRelativePath: photo.relativePath,
            sourceFingerprint: photo.fingerprint, curation: PhotoCuration(rating: 5)
        ))
        files.release.signal()
        let events = await running.value

        XCTAssertEqual(emittedPhoto(photo.id, in: events)?.rating, 5)
        let index = await service.indexStore
        XCTAssertEqual(try index.photo(id: photo.id)?.rating, 5)
    }

    // MARK: - Sidecars that cannot be read

    func testAnUnreadableSidecarKeepsTheLastKnownBadgeAndRating() async throws {
        let (service, library) = try await makeLibrary(["A.ARW"])
        let photos = try await service.photos(inLibrary: library.id)
        let photo = try XCTUnwrap(photos.first)
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        try await service.setRating(4, for: photo)
        let index = await service.indexStore
        let saved = try XCTUnwrap(index.photo(id: photo.id))
        XCTAssertTrue(saved.hasEdits)

        let url = FileSidecarRepository(libraryRootURL: library.rootURL).sidecarURL(for: photo.id)
        let newer = LegacySidecarFixture.newerSchemaJSON(
            photoID: photo.id, schemaVersion: PhotoSidecar.currentSchemaVersion + 1
        )
        try newer.write(to: url)
        let events = await scan(service, library)

        for photo in [try XCTUnwrap(emittedPhoto(photo.id, in: events)), try XCTUnwrap(index.photo(id: photo.id))] {
            XCTAssertTrue(photo.hasEdits)
            XCTAssertEqual(photo.lastEditAt, saved.lastEditAt)
            XCTAssertEqual(photo.rating, 4)
            XCTAssertTrue(photo.curationMigrationPending)
        }
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    /// The edits belong to the previous content of the file.
    func testAReplacedFileDoesNotKeepTheBadge() async throws {
        let (service, library) = try await makeLibrary(["A.ARW"])
        let photos = try await service.photos(inLibrary: library.id)
        let photo = try XCTUnwrap(photos.first)
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        try writeFile(Data(repeating: 0x7F, count: 99), at: library.rootURL.appendingPathComponent("A.ARW"))
        await scan(service, library)

        let index = await service.indexStore
        XCTAssertEqual(try index.photo(id: photo.id)?.hasEdits, false)
    }

    // MARK: - Files that cannot be read

    func testOnlyMissingFilesLeaveTheIndex() async throws {
        let names = ["Day/A.ARW", "Day/B.ARW", "Day 2/C.ARW", "D.ARW", "E.ARW"]
        let (service, library) = try await makeLibrary(names)
        let index = await service.indexStore
        for photo in try await service.photos(inLibrary: library.id) { try index.setRating(4, for: photo.id) }

        let folder = library.rootURL.appendingPathComponent("Day")
        let file = library.rootURL.appendingPathComponent("D.ARW")
        try setPosixPermissions(0o000, at: folder)
        try setPosixPermissions(0o000, at: file)
        defer {
            try? setPosixPermissions(0o755, at: folder)
            try? setPosixPermissions(0o644, at: file)
        }
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: file.path), "This user can read every file.")
        for name in ["Day 2/C.ARW", "E.ARW"] {
            try FileManager.default.removeItem(at: library.rootURL.appendingPathComponent(name))
        }
        await scan(service, library)

        let left = try await service.photos(inLibrary: library.id)
        XCTAssertEqual(left.map(\.relativePath).sorted(), ["D.ARW", "Day/A.ARW", "Day/B.ARW"])
        XCTAssertEqual(left.map(\.rating), [4, 4, 4])
    }
}
