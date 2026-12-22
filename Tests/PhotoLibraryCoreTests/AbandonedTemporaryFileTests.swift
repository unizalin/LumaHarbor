import XCTest
@testable import PhotoLibraryCore

/// A save that is killed between creating its temporary file and the swap
/// leaves that file behind. A scan removes old ones and nothing else.
final class AbandonedTemporaryFileTests: TemporaryDirectoryTestCase {
    private let old = Date().addingTimeInterval(-25 * 60 * 60)
    private let recent = Date().addingTimeInterval(-23 * 60 * 60)

    func testRemovesOnlyOldTemporaryFilesOfItsOwnSaves() throws {
        let root = try makeSubdirectory("Photos")
        let repository = FileSidecarRepository(libraryRootURL: root)
        let edits = repository.editsDirectoryURL
        let container = repository.containerURL
        let photo = UUID().uuidString, token = UUID().uuidString

        let abandoned = [
            edits.appendingPathComponent(".\(photo).json.\(token).tmp"),
            container.appendingPathComponent(".library.json.\(token).tmp"),
        ]
        let kept = [
            edits.appendingPathComponent("\(photo).json"),
            edits.appendingPathComponent("\(photo).json.\(token).tmp"),
            edits.appendingPathComponent(".notes.json.\(token).tmp"),
            edits.appendingPathComponent(".\(photo).json.partial.tmp"),
            edits.appendingPathComponent(".\(photo).json.\(token).tmp.bak"),
            edits.appendingPathComponent(".\(photo).xmp.\(token).tmp"),
            edits.appendingPathComponent(".library.json.\(token).tmp"),
            container.appendingPathComponent(".\(photo).json.\(token).tmp"),
            container.appendingPathComponent("library.json"),
            root.appendingPathComponent(".\(photo).json.\(token).tmp"),
            root.appendingPathComponent("DSC0001.ARW"),
        ]
        for url in abandoned + kept { try write(at: url, modified: old) }

        repository.removeAbandonedTemporaryFiles()

        for url in abandoned { XCTAssertFalse(exists(url), url.lastPathComponent) }
        for url in kept { XCTAssertTrue(exists(url), url.lastPathComponent) }
    }

    func testKeepsTemporaryFilesThatAnotherSaveMayStillBeWriting() throws {
        let repository = FileSidecarRepository(libraryRootURL: try makeSubdirectory("Photos"))
        for modified in [Date(), recent, Date().addingTimeInterval(60 * 60)] {
            let url = temporaryFile(in: repository)
            try write(at: url, modified: modified)
            repository.removeAbandonedTemporaryFiles()
            XCTAssertTrue(exists(url), "\(modified)")
        }
    }

    func testKeepsDirectoriesAndSymbolicLinksWithATemporaryName() throws {
        let repository = FileSidecarRepository(libraryRootURL: try makeSubdirectory("Photos"))
        let directory = temporaryFile(in: repository), link = temporaryFile(in: repository)
        let target = temporaryDirectory.appendingPathComponent("target")
        try write(at: target, modified: old)
        try write(at: directory.appendingPathComponent("inside"), modified: old)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        // `lutimes` dates the link itself, not its target.
        let time = timeval(tv_sec: Int(old.timeIntervalSince1970), tv_usec: 0)
        for url in [directory, link] {
            XCTAssertEqual(lutimes(url.path, [time, time]), 0)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertLessThan(try XCTUnwrap(attributes[.modificationDate] as? Date), recent)
        }

        repository.removeAbandonedTemporaryFiles()

        XCTAssertTrue(exists(directory.appendingPathComponent("inside")))
        XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertTrue(exists(target))
    }

    func testLeavesFilesBehindALinkedManagementDirectoryAlone() throws {
        for linksContainer in [true, false] {
            let elsewhere = FileSidecarRepository(libraryRootURL: try makeSubdirectory("Elsewhere-\(linksContainer)"))
            let file = temporaryFile(in: elsewhere)
            try write(at: file, modified: old)
            let root = try makeSubdirectory("Photos-\(linksContainer)")
            let repository = FileSidecarRepository(libraryRootURL: root)
            if linksContainer {
                try FileManager.default.createSymbolicLink(
                    at: repository.containerURL, withDestinationURL: elsewhere.containerURL
                )
            } else {
                try FileManager.default.createDirectory(
                    at: repository.containerURL, withIntermediateDirectories: false
                )
                try FileManager.default.createSymbolicLink(
                    at: repository.editsDirectoryURL, withDestinationURL: elsewhere.editsDirectoryURL
                )
            }

            repository.removeAbandonedTemporaryFiles()

            XCTAssertTrue(exists(file), "linksContainer: \(linksContainer)")
        }
    }

    func testACancelledCleanupRemovesNothing() async throws {
        let repository = FileSidecarRepository(libraryRootURL: try makeSubdirectory("Photos"))
        let file = temporaryFile(in: repository)
        try write(at: file, modified: old)

        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            repository.removeAbandonedTemporaryFiles()
        }.value

        XCTAssertTrue(exists(file))
    }

    func testAMissingLibraryFolderIsNotCreated() throws {
        let root = try makeSubdirectory("Photos")
        FileSidecarRepository(libraryRootURL: root).removeAbandonedTemporaryFiles()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testAScanRemovesAnAbandonedTemporaryFileAndKeepsTheEdits() async throws {
        let root = try makeSubdirectory("Photos")
        try writeFile(Data(repeating: 0x30, count: 64), at: root.appendingPathComponent("DSC0001.ARW"))
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("ApplicationSupport"))
        )
        let library: LibraryFolder
        do {
            library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        } catch LibraryError.bookmark(let error) {
            throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
        }
        for await _ in service.scan(libraryID: library.id) {}
        let photos = try await service.photos(inLibrary: library.id)
        let photo = try XCTUnwrap(photos.first)
        try await service.saveAdjustments(.init(exposure: 1), for: photo)
        let repository = FileSidecarRepository(libraryRootURL: root)
        let saved = try Data(contentsOf: repository.sidecarURL(for: photo.id))
        let abandoned = temporaryFile(in: repository, photo: photo.id.rawValue)
        try write(at: abandoned, modified: old)

        for await _ in service.scan(libraryID: library.id) {}

        XCTAssertFalse(exists(abandoned))
        XCTAssertEqual(try Data(contentsOf: repository.sidecarURL(for: photo.id)), saved)
        let adjustments = try await service.adjustments(for: photo)
        XCTAssertEqual(adjustments.exposure, 1)
    }

    private func temporaryFile(in repository: FileSidecarRepository, photo: UUID = UUID()) -> URL {
        repository.editsDirectoryURL.appendingPathComponent(".\(photo.uuidString).json.\(UUID().uuidString).tmp")
    }

    private func write(at url: URL, modified: Date) throws {
        try writeFile(Data("{".utf8), at: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}
