import XCTest
@testable import PhotoLibraryCore

final class LibraryRemovalSafetyTests: TemporaryDirectoryTestCase {
    private var locations: ApplicationSupportLocations!
    private var libraryRoot: URL!
    private var repository: FileSidecarRepository!
    private var bookmarkStore: FileBookmarkStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        locations = ApplicationSupportLocations(baseURL: try makeSubdirectory("ApplicationSupport"))
        libraryRoot = try makeSubdirectory("Photos")
        repository = FileSidecarRepository(libraryRootURL: libraryRoot)
        bookmarkStore = FileBookmarkStore(directoryURL: locations.bookmarksDirectoryURL)
    }

    private func makeService() throws -> PhotoLibraryService {
        try PhotoLibraryService(locations: locations, bookmarkStore: bookmarkStore)
    }

    private func addLibrary(_ service: PhotoLibraryService, at url: URL) async throws -> LibraryFolder {
        do {
            return try await service.addLibrary(at: url)
        } catch let error as LibraryError {
            if case .bookmark = error {
                throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
            }
            throw error
        }
    }

    private func removeAndVerifyLocalState(
        _ libraryID: LibraryID, from service: PhotoLibraryService,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        try await service.removeLibrary(id: libraryID)

        let knownLibrary = await service.library(id: libraryID)
        let index = await service.indexStore
        XCTAssertNil(knownLibrary, file: file, line: line)
        XCTAssertNil(try index.library(id: libraryID), file: file, line: line)
        XCTAssertNil(try bookmarkStore.load(libraryID: libraryID), file: file, line: line)
    }

    func testRemoveLibraryDeletesEmptyManifestAndKeepsRAWBytes() async throws {
        let rawFile = libraryRoot.appendingPathComponent("DSC0001.ARW")
        let rawBytes = Data(repeating: 0x2A, count: 4_096)
        try writeFile(rawBytes, at: rawFile)
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        XCTAssertEqual(try repository.loadManifest(), LibraryManifest(libraryID: library.id))

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.containerURL.path))
        XCTAssertEqual(try Data(contentsOf: rawFile), rawBytes)
    }

    func testRemoveLibraryDeletesEmptyManifestWithAppleDouble() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let appleDouble = repository.containerURL.appendingPathComponent("._library.json")
        // AppleDouble magic, version 2, filler and zero entries.
        let header = Data([0, 5, 22, 7, 0, 2, 0, 0] + Array(repeating: 0, count: 18))
        try writeFile(header, at: appleDouble)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.containerURL.path))
    }

    func testRemoveLibraryKeepsManifestWithPhotos() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let record = PhotoRecord.stub(relativePath: "DSC0001.ARW", fingerprint: .stub("abc"))
        try repository.write(manifest: LibraryManifest(libraryID: library.id, photos: [record]))
        let manifestBytes = try Data(contentsOf: repository.manifestURL)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertEqual(try Data(contentsOf: repository.manifestURL), manifestBytes)
    }

    func testRemoveLibraryKeepsEditsWithEmptyManifest() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let photoID = PhotoID()
        let edit = repository.sidecarURL(for: photoID)
        let editBytes = LegacySidecarFixture.schemaV1JSON(photoID: photoID)
        try writeFile(editBytes, at: edit)
        let manifestBytes = try Data(contentsOf: repository.manifestURL)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertEqual(try Data(contentsOf: repository.manifestURL), manifestBytes)
        XCTAssertEqual(try Data(contentsOf: edit), editBytes)
    }

    func testRemoveLibraryKeepsOtherFilesAndDirectoriesWithEmptyManifest() async throws {
        let service = try makeService()
        let entries = [
            ".DS_Store", "._notes.txt", "snapshots/snapshot.json", "library.json.bak",
            "quarantine/library-damaged.json", "._folder/nested.txt",
        ]
        let extraBytes = Data("Keep this content".utf8)

        for (index, entry) in entries.enumerated() {
            let root = try makeSubdirectory("OtherContent-\(index)")
            let repository = FileSidecarRepository(libraryRootURL: root)
            let library = try await addLibrary(service, at: root)
            let extraFile = repository.containerURL.appendingPathComponent(entry)
            try writeFile(extraBytes, at: extraFile)
            let manifestBytes = try Data(contentsOf: repository.manifestURL)

            try await removeAndVerifyLocalState(library.id, from: service)

            XCTAssertEqual(try Data(contentsOf: repository.manifestURL), manifestBytes, entry)
            XCTAssertEqual(try Data(contentsOf: extraFile), extraBytes, entry)
        }
    }

    func testRemoveLibraryKeepsManifestWithDifferentLibraryID() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        try repository.write(manifest: LibraryManifest())
        let manifestBytes = try Data(contentsOf: repository.manifestURL)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertEqual(try Data(contentsOf: repository.manifestURL), manifestBytes)
    }

    func testRemoveLibraryLeavesCorruptManifestInPlace() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let corruptBytes = Data("{".utf8)
        try writeFile(corruptBytes, at: repository.manifestURL)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertEqual(try Data(contentsOf: repository.manifestURL), corruptBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.quarantineDirectoryURL.path))
    }

    func testRemoveLibraryKeepsManifestOnReadOnlySource() async throws {
        guard canSimulateReadOnlyDirectory else {
            throw XCTSkip("Cannot simulate a read-only source as root")
        }
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let manifestBytes = try Data(contentsOf: repository.manifestURL)
        try setPosixPermissions(0o555, at: libraryRoot)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertEqual(try Data(contentsOf: repository.manifestURL), manifestBytes)
    }

    func testRemoveLibraryKeepsManifestInReadOnlySidecarDirectory() async throws {
        guard canSimulateReadOnlyDirectory else {
            throw XCTSkip("Cannot simulate a read-only directory as root")
        }
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let manifestBytes = try Data(contentsOf: repository.manifestURL)
        try setPosixPermissions(0o555, at: repository.containerURL)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertEqual(try Data(contentsOf: repository.manifestURL), manifestBytes)
    }

    func testRemoveLibrarySucceedsWhenSourceIsOffline() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let manifestBytes = try Data(contentsOf: repository.manifestURL)
        let detachedRoot = temporaryDirectory.appendingPathComponent("Detached")
        try FileManager.default.moveItem(at: libraryRoot, to: detachedRoot)

        try await removeAndVerifyLocalState(library.id, from: service)

        let detachedRepository = FileSidecarRepository(libraryRootURL: detachedRoot)
        XCTAssertEqual(try Data(contentsOf: detachedRepository.manifestURL), manifestBytes)
    }

    func testRemoveLibraryPreventsAnInFlightScanFromRecreatingTheManifest() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let events = AcknowledgedAsyncChannel<LibraryScanEvent>()
        let scan = Task {
            await service.performScan(libraryID: library.id, emitter: events)
            await events.finish()
        }
        defer { scan.cancel() }

        // Leave the started event pending so the scan cannot yet read or write
        // the manifest. Let the scan continue only after removal has finished.
        let deadline = ContinuousClock.now + .seconds(2)
        while await !events.hasSuspendedSender, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard await events.hasSuspendedSender else { return XCTFail("Scan did not start") }

        try await removeAndVerifyLocalState(library.id, from: service)

        guard case .started = try await events.next() else { return XCTFail("Expected scan start") }
        guard case .finished(let result) = try await events.next() else { return XCTFail("Expected scan result") }
        await scan.value
        XCTAssertTrue(result.wasCancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.containerURL.path))
    }

    func testRemoveLibraryPreventsAnInFlightScanFromCleaningTheFolder() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let abandoned = repository.editsDirectoryURL
            .appendingPathComponent(".\(UUID().uuidString).json.\(UUID().uuidString).tmp")
        try writeFile(Data("{".utf8), at: abandoned)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-48 * 60 * 60)], ofItemAtPath: abandoned.path
        )
        let events = AcknowledgedAsyncChannel<LibraryScanEvent>()
        let scan = Task {
            await service.performScan(libraryID: library.id, emitter: events)
            await events.finish()
        }
        defer { scan.cancel() }
        let deadline = ContinuousClock.now + .seconds(2)
        while await !events.hasSuspendedSender, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard await events.hasSuspendedSender else { return XCTFail("Scan did not start") }

        try await service.removeLibrary(id: library.id)
        while try await events.next() != nil {}
        await scan.value

        XCTAssertTrue(FileManager.default.fileExists(atPath: abandoned.path))
    }

    func testRemoveLibraryDoesNotFollowSidecarDirectorySymlink() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let manifestBytes = try Data(contentsOf: repository.manifestURL)
        let otherContainer = temporaryDirectory.appendingPathComponent("OtherContainer")
        let fileManager = FileManager.default
        try fileManager.moveItem(at: repository.containerURL, to: otherContainer)
        try fileManager.createSymbolicLink(at: repository.containerURL, withDestinationURL: otherContainer)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertEqual(try fileManager.destinationOfSymbolicLink(atPath: repository.containerURL.path), otherContainer.path)
        let otherManifest = otherContainer.appendingPathComponent(FileSidecarRepository.manifestFilename)
        XCTAssertEqual(try Data(contentsOf: otherManifest), manifestBytes)
    }

    func testRemoveLibraryDoesNotFollowManifestSymlink() async throws {
        let service = try makeService()
        let library = try await addLibrary(service, at: libraryRoot)
        let manifestBytes = try Data(contentsOf: repository.manifestURL)
        let otherManifest = temporaryDirectory.appendingPathComponent("OtherManifest.json")
        let fileManager = FileManager.default
        try fileManager.moveItem(at: repository.manifestURL, to: otherManifest)
        try fileManager.createSymbolicLink(at: repository.manifestURL, withDestinationURL: otherManifest)

        try await removeAndVerifyLocalState(library.id, from: service)

        XCTAssertEqual(try fileManager.destinationOfSymbolicLink(atPath: repository.manifestURL.path), otherManifest.path)
        XCTAssertEqual(try Data(contentsOf: otherManifest), manifestBytes)
    }

    func testRemoveLibraryDoesNotDisturbAnUnrelatedLibrary() async throws {
        let service = try makeService()
        let removed = try await addLibrary(service, at: libraryRoot)
        let otherRoot = try makeSubdirectory("OtherPhotos")
        let kept = try await addLibrary(service, at: otherRoot)

        try await removeAndVerifyLocalState(removed.id, from: service)

        let afterKept = await service.library(id: kept.id)
        XCTAssertNotNil(afterKept)
        let otherRepository = FileSidecarRepository(libraryRootURL: otherRoot)
        XCTAssertEqual(try otherRepository.loadManifest(), LibraryManifest(libraryID: kept.id))
    }
}
