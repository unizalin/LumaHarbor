import RawProcessingCore
import XCTest
@testable import PhotoLibraryCore

final class ScanStampTests: TemporaryDirectoryTestCase {
    private let decoder = SpyRawDecoder()

    /// Photos that were last written a minute ago.
    private func makeLibrary(files: Int = 3) async throws -> (PhotoLibraryService, LibraryFolder) {
        let root = try makeSubdirectory("Photos")
        for index in 0..<files {
            try write(UInt8(index), to: root.appendingPathComponent("DSC000\(index).ARW"), ago: 60)
        }
        let service = try PhotoLibraryService(locations: locations, decoder: decoder)
        return (service, try await service.addLibrary(at: root))
    }

    private var locations: ApplicationSupportLocations {
        ApplicationSupportLocations(baseURL: temporaryDirectory.appendingPathComponent("Support"))
    }

    private func write(_ byte: UInt8, to url: URL, ago seconds: TimeInterval) throws {
        let date = Date(timeIntervalSinceNow: -seconds)
        try Data(repeating: byte, count: 4_096).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    private func scan(_ service: PhotoLibraryService, _ library: LibraryFolder) async throws -> [PhotoAsset] {
        for await event in service.scan(libraryID: library.id) {
            if case .failed(let error) = event { throw error }
        }
        return try await service.photos(inLibrary: library.id).sorted { $0.relativePath < $1.relativePath }.map {
            var photo = $0
            photo.lastSeenAt = .distantPast
            return photo
        }
    }

    func testARescanReadsOnlyFilesThatChanged() async throws {
        let (service, library) = try await makeLibrary()
        let first = try await scan(service, library)
        XCTAssertEqual(decoder.metadataReads, 3)

        let second = try await scan(service, library)
        XCTAssertEqual(decoder.metadataReads, 3, "Nothing changed, so no file is opened again")
        XCTAssertEqual(second, first)

        try write(9, to: library.rootURL.appendingPathComponent("DSC0001.ARW"), ago: 30)
        let third = try await scan(service, library)
        XCTAssertEqual(decoder.metadataReads, 4)
        XCTAssertEqual(third.map(\.id), first.map(\.id))
        XCTAssertNotEqual(third[1].fingerprint, first[1].fingerprint)
        XCTAssertEqual([third[0], third[2]], [first[0], first[2]])
    }

    func testStampsOutliveTheApp() async throws {
        let (service, library) = try await makeLibrary()
        _ = try await scan(service, library)
        let next = try PhotoLibraryService(locations: locations, decoder: decoder)
        let restored = try await next.restoreLibraries()
        _ = try await scan(next, try XCTUnwrap(restored.first))
        XCTAssertEqual(decoder.metadataReads, 3)
    }

    func testNewContentWithTheOldSizeAndDateIsNoticedOnAPFS() async throws {
        let (service, library) = try await makeLibrary()
        let first = try await scan(service, library)
        let url = library.rootURL.appendingPathComponent("DSC0000.ARW")
        let date = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        let file = try FileHandle(forWritingTo: url)
        try file.write(contentsOf: Data([1, 2, 3]))
        try file.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let second = try await scan(service, library)
        XCTAssertNotEqual(second[0].fingerprint, first[0].fingerprint)
    }

    func testAFileWrittenJustNowIsReadAgain() async throws {
        let (service, library) = try await makeLibrary(files: 1)
        try write(5, to: library.rootURL.appendingPathComponent("DSC0000.ARW"), ago: 0)
        _ = try await scan(service, library)
        _ = try await scan(service, library)
        XCTAssertEqual(decoder.metadataReads, 2, "Its date may not move when it changes again")
    }

    func testAPhotoThatDidNotOpenIsTriedAgain() async throws {
        let (service, library) = try await makeLibrary(files: 1)
        decoder.failure = .corruptedFile(path: "")
        let failed = try await scan(service, library)
        XCTAssertNotEqual(failed.first?.status, .ready)
        decoder.failure = nil
        let ready = try await scan(service, library)
        XCTAssertEqual(ready.first?.status, .ready)
    }

    func testAnUnusableStampFileMeansAFullCheck() async throws {
        let (service, library) = try await makeLibrary()
        let first = try await scan(service, library)
        let url = locations.scanStampsURL.appendingPathComponent("\(library.id).plist")
        try Data("damaged".utf8).write(to: url)
        let second = try await scan(service, library)
        XCTAssertEqual(second, first)
        XCTAssertEqual(decoder.metadataReads, 6)

        try await service.resetRebuildableLocalData()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAnotherSystemVersionMeansAFullCheck() throws {
        let photo = try makeSubdirectory("Photos").appendingPathComponent("A.ARW")
        try write(1, to: photo, ago: 60)
        let stamp = try XCTUnwrap(ScanStamp(of: photo))
        let url = temporaryDirectory.appendingPathComponent("stamps.plist")
        let store = ScanStampStore(url: url, environment: "old")
        let fingerprint = try FingerprintCalculator.fingerprint(forFileAt: photo)
        store.record(.init(stamp: stamp, fingerprint: fingerprint, metadata: RawMetadata()), at: "A.ARW")
        store.save(isComplete: true)
        XCTAssertNotNil(ScanStampStore(url: url, environment: "old").file(at: "A.ARW", stamp: stamp))
        XCTAssertNil(ScanStampStore(url: url, environment: "new").file(at: "A.ARW", stamp: stamp))
    }
}
