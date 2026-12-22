import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// `library.json` is what connects a photo to its edits. A scan that cannot
/// use an existing manifest must stop before it writes anything.
final class ScanManifestGuardTests: TemporaryDirectoryTestCase {
    private struct Fixture {
        let service: PhotoLibraryService
        let library: LibraryFolder
        let repository: FileSidecarRepository
        /// The iPad app's own copy of the manifest, or where it would be.
        let local: FileSidecarRepository
        let rows: [PhotoAsset]
        let edited: PhotoAsset
    }

    /// Two scanned photos. The first one has an adjustment and a rating.
    private func makeFixture(withDocumentStore: Bool = false) async throws -> Fixture {
        let root = try makeSubdirectory("Photos")
        for (index, name) in ["A.ARW", "B.ARW"].enumerated() {
            try writeFile(Data(repeating: UInt8(index + 1), count: 64), at: root.appendingPathComponent(name))
        }
        let support = try makeSubdirectory("ApplicationSupport")
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: support),
            indexedEditStore: withDocumentStore
                ? PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store")) : nil
        )
        let library: LibraryFolder
        do {
            library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        } catch LibraryError.bookmark(let error) {
            throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
        }
        let first = await scan(service, library)
        XCTAssertEqual(first.result?.indexedCount, 2)
        let scanned = try await service.photos(inLibrary: library.id)
        let photo = try XCTUnwrap(scanned.first { $0.relativePath == "A.ARW" })
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1.5), for: photo)
        _ = try await service.setRating(4, for: photo)
        let rows = try await service.photos(inLibrary: library.id).sorted { $0.relativePath < $1.relativePath }
        return Fixture(
            service: service, library: library,
            repository: FileSidecarRepository(libraryRootURL: root),
            local: FileSidecarRepository(libraryRootURL: support
                .appendingPathComponent("IndexedLibraryIdentity/\(library.id.description)", isDirectory: true)),
            rows: rows, edited: try XCTUnwrap(rows.first)
        )
    }

    private func scan(
        _ service: PhotoLibraryService, _ library: LibraryFolder,
        onEvent: (LibraryScanEvent) -> Void = { _ in }
    ) async -> (errors: [LibraryError], result: LibraryScanResult?) {
        var errors: [LibraryError] = []
        var result: LibraryScanResult?
        for await event in service.scan(libraryID: library.id) {
            onEvent(event)
            if case .failed(let error) = event { errors.append(error) }
            if case .finished(let finished) = event { result = finished }
        }
        return (errors, result)
    }

    private func rows(_ fixture: Fixture) async throws -> [PhotoAsset] {
        try await fixture.service.photos(inLibrary: fixture.library.id).sorted { $0.relativePath < $1.relativePath }
    }

    private func assertRefused(
        _ fixture: Fixture, expecting isExpected: (SidecarError) -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let before = await fixture.service.library(id: fixture.library.id)
        let outcome = await scan(fixture.service, fixture.library)
        XCTAssertEqual(outcome.errors.count, 1, file: file, line: line)
        guard case .sidecar(let error)? = outcome.errors.first, isExpected(error) else {
            return XCTFail("Unexpected errors: \(outcome.errors)", file: file, line: line)
        }
        XCTAssertNil(outcome.result, "A refused scan must not report a result", file: file, line: line)
        let after = try await rows(fixture)
        XCTAssertEqual(after, fixture.rows, "The index must stay as it was", file: file, line: line)
        let folder = await fixture.service.library(id: fixture.library.id)
        XCTAssertEqual(folder?.lastScanAt, before?.lastScanAt, file: file, line: line)
    }

    /// The next scan works, and both photos still have their original IDs and edits.
    private func assertNextScanKeepsEverything(
        _ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let outcome = await scan(fixture.service, fixture.library)
        XCTAssertEqual(outcome.errors, [], file: file, line: line)
        XCTAssertEqual(outcome.result?.indexedCount, 2, file: file, line: line)
        XCTAssertNil(outcome.result?.manifestWriteFailure, file: file, line: line)
        try await assertIdentityAndEditsSurvive(fixture, file: file, line: line)
    }

    private func assertIdentityAndEditsSurvive(
        _ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let after = try await rows(fixture)
        XCTAssertEqual(after.map(\.id), fixture.rows.map(\.id), file: file, line: line)
        let photo = try XCTUnwrap(after.first, file: file, line: line)
        XCTAssertEqual(photo.rating, 4, file: file, line: line)
        XCTAssertTrue(photo.hasEdits, file: file, line: line)
        let adjustments = try await fixture.service.adjustments(for: photo)
        XCTAssertEqual(adjustments.exposure, 1.5, file: file, line: line)
    }

    /// `decodable: false` also changes the shape of the content, as a real
    /// new format could.
    private func makeNewer(_ url: URL, decodable: Bool = true) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object["schemaVersion"] = LibraryManifest.currentSchemaVersion + 1
        if !decodable { object["photos"] = ["storage": "elsewhere"] }
        let data = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        try data.write(to: url)
        return data
    }

    private func isNewer(_ error: SidecarError) -> Bool {
        if case .unsupportedSchemaVersion = error { return true }
        return false
    }

    private func isUnavailable(_ error: SidecarError) -> Bool {
        if case .libraryUnavailable = error { return true }
        return false
    }

    // MARK: - Portable manifest

    func testANewerManifestStopsTheScanAndStaysUntouched() async throws {
        let fixture = try await makeFixture()
        let url = fixture.repository.manifestURL
        let original = try Data(contentsOf: url)

        for decodable in [true, false] {
            let newer = try makeNewer(url, decodable: decodable)
            try await assertRefused(fixture, expecting: isNewer)
            XCTAssertEqual(try Data(contentsOf: url), newer, "decodable: \(decodable)")
            try original.write(to: url)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.repository.quarantineDirectoryURL.path))
        try await assertNextScanKeepsEverything(fixture)
    }

    func testAnUnreadableManifestStopsTheScanAndStaysUntouched() async throws {
        try XCTSkipUnless(canSimulateReadOnlyDirectory, "Test must not run as root")
        let fixture = try await makeFixture()
        let url = fixture.repository.manifestURL
        let original = try Data(contentsOf: url)

        // The file itself, then the folder around it.
        for target in [url, fixture.repository.containerURL] {
            let mode = target == url ? 0o644 : 0o755
            try setPosixPermissions(0, at: target)
            defer { try? setPosixPermissions(mode, at: target) }
            try await assertRefused(fixture, expecting: isUnavailable)
            try setPosixPermissions(mode, at: target)
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
        try await assertNextScanKeepsEverything(fixture)
    }

    /// The source goes away when the scan starts and is back by the time the
    /// failure is delivered, so nothing later in the scan could notice it.
    func testASourceThatIsGoneForAMomentKeepsItsPhotos() async throws {
        let fixture = try await makeFixture()
        let root = fixture.repository.libraryRootURL
        let away = temporaryDirectory.appendingPathComponent("Away")
        let original = try Data(contentsOf: fixture.repository.manifestURL)
        var isAway = false

        let outcome = await scan(fixture.service, fixture.library) { event in
            switch event {
            case .started:
                isAway = (try? FileManager.default.moveItem(at: root, to: away)) != nil
            case .failed where isAway:
                isAway = (try? FileManager.default.moveItem(at: away, to: root)) == nil
            default: break
            }
        }

        XCTAssertFalse(isAway)
        XCTAssertEqual(outcome.errors.count, 1)
        XCTAssertNil(outcome.result)
        XCTAssertEqual(try Data(contentsOf: fixture.repository.manifestURL), original)
        try await assertIdentityAndEditsSurvive(fixture)
        try await assertNextScanKeepsEverything(fixture)
    }

    func testADamagedManifestIsQuarantinedAndRebuiltFromTheIndex() async throws {
        let fixture = try await makeFixture()
        let damaged = Data("{ not json".utf8)
        try damaged.write(to: fixture.repository.manifestURL)

        let outcome = await scan(fixture.service, fixture.library)

        guard case .sidecar(.corruptManifest(let path?, _))? = outcome.errors.first else {
            return XCTFail("Expected a quarantined manifest, got \(outcome.errors)")
        }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), damaged)
        XCTAssertEqual(outcome.result?.indexedCount, 2)
        XCTAssertEqual(try fixture.repository.loadManifest()?.photos.count, 2)
        try await assertIdentityAndEditsSurvive(fixture)
    }

    func testAnAbsentManifestIsRebuiltFromTheIndex() async throws {
        let fixture = try await makeFixture()
        try FileManager.default.removeItem(at: fixture.repository.manifestURL)

        let outcome = await scan(fixture.service, fixture.library)

        XCTAssertEqual(outcome.errors, [])
        XCTAssertEqual(outcome.result?.indexedCount, 2)
        XCTAssertEqual(try fixture.repository.loadManifest()?.photos.count, 2)
        try await assertIdentityAndEditsSurvive(fixture)
    }

    // MARK: - The iPad app's local copy

    func testTheLocalCopyDoesNotReplaceAnUnusablePortableManifest() async throws {
        let fixture = try await makeFixture(withDocumentStore: true)
        let url = fixture.repository.manifestURL
        let original = try Data(contentsOf: url)
        let local = try Data(contentsOf: fixture.local.manifestURL)

        let newer = try makeNewer(url)
        try await assertRefused(fixture, expecting: isNewer)
        XCTAssertEqual(try Data(contentsOf: url), newer)
        XCTAssertEqual(try Data(contentsOf: fixture.local.manifestURL), local)

        try original.write(to: url)
        try await assertNextScanKeepsEverything(fixture)
    }

    func testAnUnusableLocalCopyStopsTheScanBeforeThePortableManifestIsTouched() async throws {
        let fixture = try await makeFixture(withDocumentStore: true)
        let url = fixture.repository.manifestURL
        let localURL = fixture.local.manifestURL
        let original = try Data(contentsOf: url)
        let local = try Data(contentsOf: localURL)
        // Only the local copy knows the IDs, so an empty start would lose them.
        let damaged = Data("{ not json".utf8)
        try damaged.write(to: url)

        let newer = try makeNewer(localURL)
        try await assertRefused(fixture, expecting: isNewer)
        XCTAssertEqual(try Data(contentsOf: localURL), newer)
        XCTAssertEqual(try Data(contentsOf: url), damaged, "Not even quarantined")

        try local.write(to: localURL)
        if canSimulateReadOnlyDirectory {
            try setPosixPermissions(0, at: localURL)
            defer { try? setPosixPermissions(0o644, at: localURL) }
            try await assertRefused(fixture, expecting: isUnavailable)
            XCTAssertEqual(try Data(contentsOf: url), damaged)
            try setPosixPermissions(0o644, at: localURL)
        }
        XCTAssertEqual(try Data(contentsOf: localURL), local)

        try original.write(to: url)
        try await assertNextScanKeepsEverything(fixture)
    }

    func testAMissingOrDamagedPortableManifestStillUsesTheLocalCopy() async throws {
        let fixture = try await makeFixture(withDocumentStore: true)
        try FileManager.default.removeItem(at: fixture.repository.manifestURL)
        try await assertNextScanKeepsEverything(fixture)

        try Data("{ not json".utf8).write(to: fixture.repository.manifestURL)
        let outcome = await scan(fixture.service, fixture.library)
        XCTAssertEqual(outcome.errors.count, 1)
        try await assertIdentityAndEditsSurvive(fixture)
    }

    // MARK: - Other writers

    func testAVirtualCopyNeverReplacesANewerManifest() async throws {
        let fixture = try await makeFixture()
        let newer = try makeNewer(fixture.repository.manifestURL)

        let copy = try await fixture.service.createVirtualCopy(of: fixture.edited, named: "Copy")
        XCTAssertEqual(try Data(contentsOf: fixture.repository.manifestURL), newer)
        try await fixture.service.deleteVirtualCopy(copy)
        XCTAssertEqual(try Data(contentsOf: fixture.repository.manifestURL), newer)
    }

    func testWritingRefusesToReplaceANewerOrUnreadableManifest() throws {
        let repository = FileSidecarRepository(libraryRootURL: try makeSubdirectory("Direct"))
        let url = repository.manifestURL
        let manifest = LibraryManifest(photos: [.stub(relativePath: "A.ARW", fingerprint: .stub("a"))])
        try repository.write(manifest: manifest)
        let original = try Data(contentsOf: url)

        for decodable in [true, false] {
            let newer = try makeNewer(url, decodable: decodable)
            XCTAssertThrowsError(try repository.write(manifest: manifest)) {
                XCTAssertEqual($0 as? SidecarError, .unsupportedSchemaVersion(
                    found: LibraryManifest.currentSchemaVersion + 1, supported: LibraryManifest.currentSchemaVersion
                ))
            }
            XCTAssertEqual(try Data(contentsOf: url), newer)
            try original.write(to: url)
        }

        if canSimulateReadOnlyDirectory {
            try setPosixPermissions(0, at: url)
            defer { try? setPosixPermissions(0o644, at: url) }
            XCTAssertThrowsError(try repository.write(manifest: manifest)) {
                XCTAssertEqual($0 as? SidecarError, .libraryUnavailable(path: repository.libraryRootURL.path))
            }
            try setPosixPermissions(0o644, at: url)
            XCTAssertEqual(try Data(contentsOf: url), original)
        }

        try repository.write(manifest: manifest)
        XCTAssertEqual(try repository.loadManifest(), manifest)
    }
}
