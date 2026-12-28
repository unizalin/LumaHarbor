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
        let before = try XCTUnwrap(ScanStamp(of: url))
        let file = try FileHandle(forWritingTo: url)
        try file.write(contentsOf: Data([1, 2, 3]))
        try file.close()
        let time = timespec(tv_sec: before.modified.seconds, tv_nsec: before.modified.nanoseconds)
        XCTAssertEqual(utimensat(AT_FDCWD, url.path, [time, time], 0), 0)
        let after = try XCTUnwrap(ScanStamp(of: url))
        XCTAssertEqual(after.size, before.size)
        XCTAssertEqual(after.modified, before.modified)
        XCTAssertNotEqual(after.changed, before.changed)
        let second = try await scan(service, library)
        XCTAssertNotEqual(second[0].fingerprint, first[0].fingerprint)
    }

    private func checkedFile(at url: URL) throws -> ScanStampStore.CheckedFile {
        .init(
            stamp: try XCTUnwrap(ScanStamp(of: url)),
            fingerprint: try FingerprintCalculator.fingerprint(forFileAt: url), metadata: RawMetadata()
        )
    }

    private func save(_ store: ScanStampStore, isComplete: Bool) throws {
        store.write(try XCTUnwrap(store.contents(isComplete: isComplete)))
    }

    func testAFileWrittenJustNowIsReadAgain() throws {
        let photo = temporaryDirectory.appendingPathComponent("A.ARW")
        try write(5, to: photo, ago: 0)
        let file = try checkedFile(at: photo)
        let written = Date(timeIntervalSinceNow: -file.stamp.modified.age(at: Date()))
        let url = temporaryDirectory.appendingPathComponent("stamps.plist")
        for (delay, isKept) in [(1.9, false), (2.1, true)] {
            let store = ScanStampStore(url: url, environment: "")
            store.record(file, at: "A.ARW", now: written.addingTimeInterval(delay))
            try save(store, isComplete: true)
            XCTAssertEqual(
                ScanStampStore(url: url, environment: "").file(at: "A.ARW", stamp: file.stamp) != nil, isKept,
                "Its date may not move when it changes again"
            )
        }
    }

    /// A drive from Windows can hold dates that do not fit into nanoseconds since 1970.
    func testFarAwayDatesDoNotStopTheScan() async throws {
        let (service, library) = try await makeLibrary(files: 1)
        let url = library.rootURL.appendingPathComponent("DSC0000.ARW")
        for seconds in [-11_644_473_600, -7_500_000_000, 0, 4_000_000_000, 32_503_680_000] {
            var times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
            guard utimes(url.path, &times) == 0 else { continue }
            let photos = try await scan(service, library)
            XCTAssertEqual(photos.map(\.status), [.ready], "\(seconds)")
        }
        for seconds in [Int.min, Int.max] {
            XCTAssertTrue(ScanStamp.Time(timespec(tv_sec: seconds, tv_nsec: 0)).age(at: Date()).isFinite)
        }
    }

    func testAnIncompleteScanKeepsWhatItDidNotReach() throws {
        let photo = temporaryDirectory.appendingPathComponent("A.ARW")
        try write(1, to: photo, ago: 60)
        let file = try checkedFile(at: photo)
        let url = temporaryDirectory.appendingPathComponent("stamps.plist")
        let first = ScanStampStore(url: url, environment: "")
        first.record(file, at: "A.ARW")
        first.record(file, at: "B.ARW")
        try save(first, isComplete: true)

        for isComplete in [false, true] {
            let next = ScanStampStore(url: url, environment: "")
            next.record(try XCTUnwrap(next.file(at: "A.ARW", stamp: file.stamp)), at: "A.ARW")
            try save(next, isComplete: isComplete)
            let reopened = ScanStampStore(url: url, environment: "")
            XCTAssertNotNil(reopened.file(at: "A.ARW", stamp: file.stamp))
            XCTAssertEqual(reopened.file(at: "B.ARW", stamp: file.stamp) == nil, isComplete)
        }
    }

    func testAScanThatStopsEarlyKeepsWhatItDidNotReach() async throws {
        let (service, library) = try await makeLibrary()
        _ = try await scan(service, library)
        for await event in service.scan(libraryID: library.id) {
            if case .photosIndexed = event { break }
        }
        _ = try await scan(service, library)
        XCTAssertEqual(decoder.metadataReads, 3)
    }

    func testAnUnsupportedPhotoIsCheckedAgain() async throws {
        let (service, library) = try await makeLibrary(files: 1)
        decoder.supports = false
        let first = try await scan(service, library)
        XCTAssertEqual(first.first?.status, .unsupported)
        decoder.supports = true
        let second = try await scan(service, library)
        XCTAssertEqual(second.first?.status, .ready)
    }

    func testRemovingALibraryRemovesItsStamps() async throws {
        let (service, library) = try await makeLibrary(files: 1)
        _ = try await scan(service, library)
        let url = locations.scanStampsURL.appendingPathComponent("\(library.id).plist")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try await service.removeLibrary(id: library.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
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
        try save(store, isComplete: true)
        XCTAssertNotNil(ScanStampStore(url: url, environment: "old").file(at: "A.ARW", stamp: stamp))
        XCTAssertNil(ScanStampStore(url: url, environment: "new").file(at: "A.ARW", stamp: stamp))
    }
}
