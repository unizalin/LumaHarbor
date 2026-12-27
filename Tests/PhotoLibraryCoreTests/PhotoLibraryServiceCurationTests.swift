import XCTest
import PresetCore
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Spec §6.1 rule 5: only a successful sidecar write may update SQLite and
/// the UI. `PhotoLibraryService.setRating/setFlag/setKeywords` are the
/// sidecar-first mutation API this plan's Task 6 wires the Mac UI onto,
/// replacing the pre-existing direct `PhotoIndexStore.setRating/setFlag/
/// setKeywords` calls that never touched a sidecar at all.
final class PhotoLibraryServiceCurationTests: TemporaryDirectoryTestCase {
    private func makeService(supportName: String = "ApplicationSupport") throws -> PhotoLibraryService {
        let supportDirectory = try makeSubdirectory(supportName)
        return try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: supportDirectory),
            resourceIdentityResolver: SystemResourceIdentityResolver()
        )
    }

    private func addLibrary(_ service: PhotoLibraryService, at url: URL) async throws -> LibraryFolder {
        do {
            return try await service.addLibrary(at: url, displayName: nil, sourceKind: .externalFolder)
        } catch let error as LibraryError {
            if case .bookmark = error {
                throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
            }
            throw error
        }
    }

    @discardableResult
    private func runScan(_ service: PhotoLibraryService, libraryID: LibraryID) async throws -> LibraryScanResult {
        var result: LibraryScanResult?
        for await event in service.scan(libraryID: libraryID) {
            if case .finished(let scanResult) = event { result = scanResult }
        }
        return try XCTUnwrap(result)
    }

    private func makeLibraryWithOnePhoto() async throws -> (service: PhotoLibraryService, root: URL, photo: PhotoAsset) {
        let service = try makeService()
        let root = try makeSubdirectory("Photos")
        try writeFile(Data(repeating: 0x30, count: 64), at: root.appendingPathComponent("DSC0001.ARW"))
        let library = try await addLibrary(service, at: root)
        try await runScan(service, libraryID: library.id)
        let seeded = try await service.photos(inLibrary: library.id)
        let photo = try XCTUnwrap(seeded.first)
        return (service, root, photo)
    }

    /// Seeds foreign input without asking the production writer to create an
    /// unsupported schema. The writer must reject v6 before touching disk;
    /// these tests exercise the service paths that encounter such a file.
    private func injectNewerSchemaSidecar(
        _ sidecar: PhotoSidecar,
        repository: FileSidecarRepository
    ) throws {
        // Establish the normal sidecar directory and a valid v5 file first.
        try repository.write(sidecar: sidecar)
        let url = repository.sidecarURL(for: sidecar.photoID)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        )
        object["schemaVersion"] = PhotoSidecar.currentSchemaVersion + 1
        let bytes = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try bytes.write(to: url, options: .atomic)
    }

    func testLightroomLabelImportsAndRoundTripsWithOtherProperties() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        let url = root.appendingPathComponent("DSC0001.xmp")
        let original = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about=""
              xmlns:xmp="http://ns.adobe.com/xap/1.0/"
              xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
              xmlns:dc="http://purl.org/dc/elements/1.1/"
              xmp:Label="Yellow" xmp:Rating="4" crs:Exposure2012="+0.50">
              <dc:subject><rdf:Bag><rdf:li>Landscape</rdf:li></rdf:Bag></dc:subject>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
        try writeFile(original, at: url)
        try await runScan(service, libraryID: photo.libraryID)
        let index = await service.indexStore
        XCTAssertEqual(try index.photo(id: photo.id)?.colorLabel, .yellow)

        let codec = XMPCodec()
        var expected = try codec.parse(original)
        let key = XMPPropertyID(namespaceURI: XMPNamespace.xmpBasic, localName: "Label")
        for color in PhotoColorLabel.allCases {
            try await service.setColorLabel(color, for: photo)
            expected.properties[key] = .text(color.rawValue)
            XCTAssertEqual(try codec.parse(Data(contentsOf: url)), expected)
            XCTAssertEqual(try index.photo(id: photo.id)?.colorLabel, color)
        }

        try await service.setColorLabel(nil, for: photo)
        expected.properties.removeValue(forKey: key)
        XCTAssertEqual(try codec.parse(Data(contentsOf: url)), expected)
        XCTAssertNil(try index.photo(id: photo.id)?.colorLabel)
    }

    func testUnknownXMPLabelRemainsAfterScanAndClear() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        let url = root.appendingPathComponent("DSC0001.XMP")
        let key = XMPPropertyID(namespaceURI: XMPNamespace.xmpBasic, localName: "Label")
        let original = try XMPCodec().serialize(XMPDocument(properties: [key: .text("Client & proof")]))
        try writeFile(original, at: url)
        try await runScan(service, libraryID: photo.libraryID)
        try await service.setRating(3, for: photo)
        try await service.setColorLabel(nil, for: photo)

        let index = await service.indexStore
        XCTAssertNil(try index.photo(id: photo.id)?.colorLabel)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testUnreadableXMPIsNotOverwrittenAndIndexDoesNotChange() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        let url = root.appendingPathComponent("DSC0001.xmp")
        let original = Data("<invalid".utf8)
        try await service.setColorLabel(.blue, for: photo)
        try original.write(to: url)
        do {
            try await service.setColorLabel(.red, for: photo)
            XCTFail("An unreadable sidecar must not be overwritten")
        } catch is PresetError {}
        try await runScan(service, libraryID: photo.libraryID)

        let index = await service.indexStore
        XCTAssertEqual(try index.photo(id: photo.id)?.colorLabel, .blue)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testSetRatingWritesSidecarFirstThenProjectsIntoSQLite() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()

        try await service.setRating(5, for: photo)

        let sidecar = try FileSidecarRepository(libraryRootURL: root).loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.curation.rating, 5)
        XCTAssertEqual(sidecar?.schemaVersion, PhotoSidecar.currentSchemaVersion)
        let projected = try await service.indexStore.photo(id: photo.id)
        XCTAssertEqual(projected?.rating, 5)
    }

    func testSetRatingRejectsOutOfRangeValue() async throws {
        let (service, _, photo) = try await makeLibraryWithOnePhoto()

        do {
            try await service.setRating(9, for: photo)
            XCTFail("must reject an out-of-range rating")
        } catch LibraryQueryError.invalidRating(let value) {
            XCTAssertEqual(value, 9)
        }

        let projected = try await service.indexStore.photo(id: photo.id)
        XCTAssertEqual(projected?.rating, 0, "a rejected mutation must not have written anything")
    }

    func testSetFlagPreservesRatingAndKeywordsAlreadySet() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        try await service.setRating(3, for: photo)
        try await service.setKeywords(["Dog"], for: photo)

        try await service.setFlag(.pick, for: photo)

        let sidecar = try FileSidecarRepository(libraryRootURL: root).loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.curation.rating, 3)
        XCTAssertEqual(sidecar?.curation.flag, .pick)
        XCTAssertEqual(sidecar?.curation.keywords.map(\.displayValue), ["Dog"])
    }

    func testSetKeywordsRejectsABlankKeyword() async throws {
        let (service, _, photo) = try await makeLibraryWithOnePhoto()

        do {
            try await service.setKeywords([""], for: photo)
            XCTFail("must reject a blank keyword")
        } catch LibraryQueryError.invalidKeyword {
            // expected
        }
    }

    func testSetKeywordsReplacesThePreviousSet() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        try await service.setKeywords(["Dog", "Beach"], for: photo)

        try await service.setKeywords(["Sunset"], for: photo)

        let sidecar = try FileSidecarRepository(libraryRootURL: root).loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.curation.keywords.map(\.displayValue), ["Sunset"])
        let projected = try await service.indexStore.photo(id: photo.id)
        XCTAssertEqual(projected?.keywords.map(\.displayValue), ["Sunset"])
    }

    func testAddKeywordsKeepsThePreviousSetRatingAndFlag() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        try await service.setKeywords(["Dog", "Beach"], for: photo)
        try await service.setRating(4, for: photo)
        try await service.setFlag(.pick, for: photo)

        // `photo` is the copy from before the other changes.
        try await service.addKeywords(["Sunset", "DOG"], for: photo)

        let sidecar = try FileSidecarRepository(libraryRootURL: root).loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.curation.keywords.map(\.displayValue), ["Beach", "Dog", "Sunset"])
        XCTAssertEqual(sidecar?.curation.rating, 4)
        XCTAssertEqual(sidecar?.curation.flag, .pick)
        let projected = try await service.indexStore.photo(id: photo.id)
        XCTAssertEqual(projected?.keywords.map(\.displayValue), ["Beach", "Dog", "Sunset"])
    }

    func testAddKeywordsRejectsABlankKeyword() async throws {
        let (service, _, photo) = try await makeLibraryWithOnePhoto()
        try await service.setKeywords(["Dog"], for: photo)

        do {
            try await service.addKeywords(["Sea", " "], for: photo)
            XCTFail("must reject a blank keyword")
        } catch LibraryQueryError.invalidKeyword {
            let projected = try await service.indexStore.photo(id: photo.id)
            XCTAssertEqual(projected?.keywords.map(\.displayValue), ["Dog"])
        }
    }

    func testSetKeywordsDeduplicatesAndSortsThePersistedCuration() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()

        try await service.setKeywords(["Sunset", "Beach", "sunset"], for: photo)

        let sidecar = try FileSidecarRepository(libraryRootURL: root).loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.curation.keywords.map(\.normalized), ["beach", "sunset"])
        XCTAssertEqual(sidecar?.curation.keywords.last?.displayValue, "Sunset")
        let projected = try await service.indexStore.photo(id: photo.id)
        XCTAssertEqual(projected?.keywords.map(\.normalized), ["beach", "sunset"])
    }

    func testCurationForPhotoReadsSidecarNotSQLite() async throws {
        let (service, _, photo) = try await makeLibraryWithOnePhoto()
        // Write a mismatched value directly through the SQLite-only API,
        // bypassing the sidecar entirely -- the legacy path this plan
        // replaces. `curation(for:)` must not be fooled by it.
        let indexStore = await service.indexStore
        try indexStore.setRating(5, for: photo.id)

        let curation = try await service.curation(for: photo)

        XCTAssertEqual(curation.rating, 0, "the sidecar (absent -> neutral) is authoritative, not the SQLite-only value")
    }

    func testCurationMutationsNeverChangeAdjustmentsOrLastEditAt() async throws {
        let (service, _, photo) = try await makeLibraryWithOnePhoto()

        try await service.setRating(4, for: photo)

        let adjustments = try await service.adjustments(for: photo)
        XCTAssertEqual(adjustments, .neutral, "a curation-only mutation must never create a fake edit")
        let projected = try await service.indexStore.photo(id: photo.id)
        XCTAssertEqual(projected?.hasEdits, false)
        XCTAssertNil(projected?.lastEditAt)
    }

    func testReadingAheadFindsTheSavedAdjustments() async throws {
        let (service, _, photo) = try await makeLibraryWithOnePhoto()
        let untouched = await service.undamagedAdjustments(for: photo)
        let openedUntouched = try await service.adjustments(for: photo)
        XCTAssertEqual(untouched, openedUntouched)
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        let saved = await service.undamagedAdjustments(for: photo)
        let opened = try await service.adjustments(for: photo)
        XCTAssertEqual(saved, opened)
        XCTAssertEqual(saved?.exposure, 1)
    }

    /// Opening a photo moves its damaged edits away and tells the user. A read
    /// ahead of that must not use up this only message.
    func testReadingAheadLeavesDamagedAdjustmentsForTheOpening() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        let repository = FileSidecarRepository(libraryRootURL: root)
        let sidecar = repository.sidecarURL(for: photo.id)
        try Data("damaged".utf8).write(to: sidecar)

        let ahead = await service.undamagedAdjustments(for: photo)
        XCTAssertNil(ahead)
        XCTAssertEqual(try Data(contentsOf: sidecar), Data("damaged".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.quarantineDirectoryURL.path))
        do {
            _ = try await service.adjustments(for: photo)
            XCTFail("The opening has to report the damaged file")
        } catch LibraryError.sidecar(.corruptSidecar) {}
    }

    func testReadingAheadReportsNothingForAPhotoThatIsGone() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        try FileManager.default.removeItem(at: root.appendingPathComponent("DSC0001.ARW"))
        let ahead = await service.undamagedAdjustments(for: photo)
        XCTAssertNil(ahead)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: FileSidecarRepository(libraryRootURL: root).quarantineDirectoryURL.path
        ))
    }

    func testSavingAdjustmentsPreservesExistingCuration() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        try await service.setRating(4, for: photo)

        try await service.saveAdjustments(PhotoAdjustments(exposure: 1.0), for: photo)

        let sidecar = try FileSidecarRepository(libraryRootURL: root).loadSidecar(for: photo.id)
        XCTAssertEqual(sidecar?.curation.rating, 4, "an adjustment save must never silently reset curation to neutral")
        XCTAssertEqual(sidecar?.adjustments.exposure, 1.0)
    }

    func testSavingAdjustmentsRejectsNewerSchemaSidecarWithoutOverwriting() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        let repository = FileSidecarRepository(libraryRootURL: root)
        let newerSidecar = PhotoSidecar(
            photoID: photo.id,
            sourceRelativePath: photo.relativePath,
            sourceFingerprint: photo.fingerprint,
            adjustments: PhotoAdjustments(exposure: 1.0),
            curation: PhotoCuration(rating: 4)
        )
        try injectNewerSchemaSidecar(newerSidecar, repository: repository)
        let sidecarURL = repository.sidecarURL(for: photo.id)
        let bytesBeforeSave = try Data(contentsOf: sidecarURL)

        do {
            try await service.saveAdjustments(PhotoAdjustments(exposure: 2.0), for: photo)
            XCTFail("a newer-schema sidecar must reject adjustment writes")
        } catch let error as LibraryError {
            guard case .sidecar(.unsupportedSchemaVersion(let found, let supported)) = error else {
                return XCTFail("expected unsupported schema, got \(error)")
            }
            XCTAssertEqual(found, PhotoSidecar.currentSchemaVersion + 1)
            XCTAssertEqual(supported, PhotoSidecar.currentSchemaVersion)
        }

        XCTAssertEqual(try Data(contentsOf: sidecarURL), bytesBeforeSave)
    }

    func testCurationMutationRejectsNewerSchemaSidecarWithoutOverwriting() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        let repository = FileSidecarRepository(libraryRootURL: root)
        let newerSidecar = PhotoSidecar(
            photoID: photo.id,
            sourceRelativePath: photo.relativePath,
            sourceFingerprint: photo.fingerprint,
            adjustments: PhotoAdjustments(exposure: 1.0),
            curation: PhotoCuration(rating: 2)
        )
        try injectNewerSchemaSidecar(newerSidecar, repository: repository)
        let sidecarURL = repository.sidecarURL(for: photo.id)
        let bytesBeforeSave = try Data(contentsOf: sidecarURL)

        do {
            try await service.setRating(5, for: photo)
            XCTFail("a newer-schema sidecar must reject curation writes")
        } catch let error as LibraryError {
            guard case .sidecar(.unsupportedSchemaVersion(let found, let supported)) = error else {
                return XCTFail("expected unsupported schema, got \(error)")
            }
            XCTAssertEqual(found, PhotoSidecar.currentSchemaVersion + 1)
            XCTAssertEqual(supported, PhotoSidecar.currentSchemaVersion)
        }

        XCTAssertEqual(try Data(contentsOf: sidecarURL), bytesBeforeSave)
    }

    func testRescanDoesNotOverwriteNewerSchemaSidecar() async throws {
        let (service, root, photo) = try await makeLibraryWithOnePhoto()
        let indexStore = await service.indexStore
        try indexStore.setRating(5, for: photo.id)

        let repository = FileSidecarRepository(libraryRootURL: root)
        let newerSidecar = PhotoSidecar(
            photoID: photo.id,
            sourceRelativePath: photo.relativePath,
            sourceFingerprint: photo.fingerprint,
            adjustments: PhotoAdjustments(exposure: 1.0),
            curation: PhotoCuration(rating: 2)
        )
        try injectNewerSchemaSidecar(newerSidecar, repository: repository)
        let sidecarURL = repository.sidecarURL(for: photo.id)
        let bytesBeforeScan = try Data(contentsOf: sidecarURL)

        try await runScan(service, libraryID: photo.libraryID)

        XCTAssertEqual(try Data(contentsOf: sidecarURL), bytesBeforeScan)
        let projected = try await service.indexStore.photo(id: photo.id)
        XCTAssertEqual(projected?.rating, 5, "the last known SQLite value must be preserved")
        XCTAssertEqual(projected?.curationMigrationPending, true)
    }

    func testSetRatingThrowsForAPhotoWhoseLibraryIsNotRegistered() async throws {
        let (service, _, _) = try await makeLibraryWithOnePhoto()
        let unknownPhoto = PhotoAsset.stub(libraryID: LibraryID(), relativePath: "Ghost.ARW")

        do {
            try await service.setRating(5, for: unknownPhoto)
            XCTFail("must throw for a library this service never registered")
        } catch let error as LibraryError {
            guard case .notFound = error else {
                return XCTFail("expected .notFound, got \(error)")
            }
        }
    }
}
