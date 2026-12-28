import CoreGraphics
import Foundation
import os
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Opening a photo sets its damaged edit file aside and tells the user. That
/// is the only message, so nothing that works silently may use it up.
final class DamagedEditNoticeTests: TemporaryDirectoryTestCase {
    private struct UnusedRenderer: PreviewRendering {
        func render(_ request: PreviewRequest) async throws -> PreviewImage { throw CocoaError(.featureUnsupported) }
    }

    private let damaged = Data("{ damaged".utf8)

    private func makeService(
        named name: String = "ApplicationSupport", store: PhotoDocumentStore? = nil
    ) throws -> PhotoLibraryService {
        try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: makeSubdirectory(name)),
            decoder: SpyRawDecoder(), indexedEditStore: store
        )
    }

    /// A folder with one photo that has edits, a rating, a flag and a keyword,
    /// whose edit file is then damaged.
    private func makeDamagedPhoto(
        in service: PhotoLibraryService, folder: String = "Photos"
    ) async throws -> (photo: PhotoAsset, repository: FileSidecarRepository) {
        let root = try makeSubdirectory(folder)
        try writeFile(Data(repeating: 0x30, count: 64), at: root.appendingPathComponent("A.ARW"))
        let library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        await scan(service, library.id)
        let photo = try await onlyPhoto(service, library.id)
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        try await service.setRating(4, for: photo)
        try await service.setFlag(.pick, for: photo)
        try await service.setKeywords(["Harbor"], for: photo)
        let repository = FileSidecarRepository(libraryRootURL: root)
        try damaged.write(to: repository.sidecarURL(for: photo.id))
        return (try await onlyPhoto(service, library.id), repository)
    }

    private func scan(_ service: PhotoLibraryService, _ id: LibraryID) async {
        for await _ in service.scan(libraryID: id) {}
    }

    private func onlyPhoto(_ service: PhotoLibraryService, _ id: LibraryID) async throws -> PhotoAsset {
        let photos = try await service.photos(inLibrary: id)
        XCTAssertEqual(photos.count, 1)
        return try XCTUnwrap(photos.first)
    }

    /// Shows the tile of a photo, with the edits read like the app does.
    private func thumbnail(
        of photo: PhotoAsset, at url: URL,
        loadAdjustments: @escaping @Sendable (PhotoAsset) async throws -> PhotoAdjustments
    ) async throws -> Data? {
        let refusals = OSAllocatedUnfairLock(initialState: 0)
        let provider = ThumbnailProvider(
            cache: try DiskCache(directoryURL: makeSubdirectory("thumbnails"), byteBudget: 1_000_000),
            decoder: SpyRawDecoder(), pixelDimension: 128,
            edits: EditedThumbnailSource(renderer: UnusedRenderer(), loadAdjustments: { photo in
                do { return try await loadAdjustments(photo) } catch {
                    refusals.withLock { $0 += 1 }
                    throw error
                }
            })
        )
        let data = await provider.bestThumbnailData(
            for: photo, showsEdits: true, version: PhotoEditVersion(of: photo, saves: 0), sourceURL: { url }
        )
        XCTAssertEqual(refusals.withLock { $0 }, 1, "The tile has asked for the damaged edits")
        return data
    }

    private func assertInPlace(
        _ photo: PhotoAsset, _ repository: FileSidecarRepository, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(try? Data(contentsOf: repository.sidecarURL(for: photo.id)), damaged, file: file, line: line)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: repository.quarantineDirectoryURL.path), file: file, line: line
        )
    }

    /// The first opening tells, and the file is kept aside.
    private func assertOpeningTells(
        _ service: PhotoLibraryService, _ photo: PhotoAsset, _ repository: FileSidecarRepository,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        do {
            _ = try await service.adjustments(for: photo)
            XCTFail("The opening has to report the damaged file", file: file, line: line)
        } catch LibraryError.sidecar(.corruptSidecar(_, .some(let path), _)) {
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), damaged, file: file, line: line)
        }
        let again = try await service.adjustments(for: photo)
        XCTAssertTrue(again.isNeutral, file: file, line: line)
    }

    func testReadingWithoutMovingFindsTheSavedEdits() async throws {
        let service = try makeService()
        let (photo, repository) = try await makeDamagedPhoto(in: service)
        try FileManager.default.removeItem(at: repository.sidecarURL(for: photo.id))
        try await service.saveAdjustments(PhotoAdjustments(exposure: 2), for: photo)
        let saved = try await service.readAdjustments(for: photo)
        XCTAssertEqual(saved.exposure, 2)
    }

    func testAThumbnailLeavesDamagedEditsForTheOpening() async throws {
        let service = try makeService()
        let (photo, repository) = try await makeDamagedPhoto(in: service)
        XCTAssertTrue(photo.hasEdits)
        do {
            _ = try await service.readAdjustments(for: photo)
            XCTFail("The file is damaged")
        } catch LibraryError.sidecar(.corruptSidecar(_, .none, _)) {}
        let tile = try await thumbnail(
            of: photo, at: repository.libraryRootURL.appendingPathComponent("A.ARW"),
            loadAdjustments: { try await service.readAdjustments(for: $0) }
        )
        XCTAssertNotNil(tile, "The tile shows the original")
        assertInPlace(photo, repository)
        try await assertOpeningTells(service, photo, repository)
    }

    /// The new edit file must not start without them: the next scan would take
    /// that as the user's choice.
    func testSavingAfterDamagedEditsKeepsTheRatingTheFlagAndTheKeywords() async throws {
        let snapshot = EditSnapshot(name: "New", adjustments: .neutral)
        let saves: [@Sendable (PhotoLibraryService, PhotoAsset) async throws -> Void] = [
            { try await $0.saveAdjustments(PhotoAdjustments(exposure: 2), for: $1) },
            { try await $0.saveSnapshots([snapshot], for: $1) },
            { try await $0.setFlag(.reject, for: $1) },
        ]
        for (number, save) in saves.enumerated() {
            let service = try makeService(named: "Support\(number)")
            let (photo, repository) = try await makeDamagedPhoto(in: service, folder: "Photos\(number)")
            try await assertOpeningTells(service, photo, repository)
            try await save(service, photo)
            await scan(service, photo.libraryID)
            let scanned = try await onlyPhoto(service, photo.libraryID)
            XCTAssertEqual(scanned.rating, 4, "\(number)")
            XCTAssertEqual(scanned.keywords.map(\.displayValue), ["Harbor"], "\(number)")
            XCTAssertEqual(scanned.flag, number == 2 ? .reject : .pick, "\(number)")
        }
    }

    func testAScanLeavesDamagedEditsForTheOpening() async throws {
        let service = try makeService()
        let (photo, repository) = try await makeDamagedPhoto(in: service)
        for _ in 0..<2 {
            await scan(service, photo.libraryID)
            let scanned = try await onlyPhoto(service, photo.libraryID)
            XCTAssertTrue(scanned.hasEdits, "The mark stays until the user knows")
            XCTAssertEqual(scanned.rating, 4)
            assertInPlace(photo, repository)
        }
        try await assertOpeningTells(service, photo, repository)
    }

    func testAThumbnailOfAnAppPhotoLeavesDamagedEditsForTheOpening() async throws {
        let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store", isDirectory: true))
        let source = try writeFile(Data(repeating: 0x30, count: 64), at: temporaryDirectory.appendingPathComponent("A.ARW"))
        let creation = try await store.importCopy(of: source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let document = creation.document
        try await store.saveAdjustments(PhotoAdjustments(exposure: 1), documentID: document.id)
        let healthy = try await store.readAppCopyAdjustments(documentID: document.id)
        XCTAssertEqual(healthy.exposure, 1)
        let repository = FileSidecarRepository(
            libraryRootURL: temporaryDirectory.appendingPathComponent("Store/Sidecars/\(document.id.uuidString)")
        )
        let photo = PhotoAsset(
            id: PhotoID(document.id), libraryID: .appStorage, relativePath: "A.ARW",
            fingerprint: document.workingFingerprint, status: .ready, hasEdits: true
        )
        try damaged.write(to: repository.sidecarURL(for: photo.id))

        let tile = try await thumbnail(
            of: photo, at: document.workingURL,
            loadAdjustments: { try await store.readAppCopyAdjustments(documentID: $0.id.rawValue) }
        )
        XCTAssertNotNil(tile, "The tile shows the original")
        assertInPlace(photo, repository)
        do {
            _ = try await store.loadEditState(documentID: document.id)
            XCTFail("The opening has to report the damaged file")
        } catch SidecarError.corruptSidecar(_, .some, _) {}
        let again = try await store.loadEditState(documentID: document.id)
        XCTAssertTrue(again.adjustments.isNeutral)
    }

    func testAScanOnTheIPadLeavesDamagedEditsForTheOpening() async throws {
        let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store", isDirectory: true))
        let service = try makeService(store: store)
        let (photo, repository) = try await makeDamagedPhoto(in: service)
        for _ in 0..<2 {
            await scan(service, photo.libraryID)
            let scanned = try await onlyPhoto(service, photo.libraryID)
            XCTAssertTrue(scanned.hasEdits)
            XCTAssertEqual(scanned.rating, 4)
            assertInPlace(photo, repository)
        }
        // A batch edit or a comparison reports a failure, and moves nothing.
        do {
            _ = try await service.adjustments(for: photo)
            XCTFail("The file is damaged")
        } catch SidecarError.corruptSidecar(_, .none, _) {}
        assertInPlace(photo, repository)
        guard case .corruptSidecar(_, .some, _)? = try await store.setAsideDamagedEdits(
            of: photo, libraryRoot: repository.libraryRootURL
        ) else { return XCTFail("The file is damaged") }
        let again = try await store.setAsideDamagedEdits(of: photo, libraryRoot: repository.libraryRootURL)
        XCTAssertNil(again, "Told once")
        let reopened = try await service.adjustments(for: photo)
        XCTAssertTrue(reopened.isNeutral)
    }

    func testDamagedEditsStayInPlaceWhenTheNewFileCannotBeWritten() async throws {
        let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store", isDirectory: true))
        let service = try makeService(store: store)
        let (photo, repository) = try await makeDamagedPhoto(in: service)
        // The folder belongs to another library now, so a save is refused.
        try repository.write(manifest: LibraryManifest(libraryID: LibraryID()))
        do {
            _ = try await store.setAsideDamagedEdits(
                of: photo, libraryRoot: repository.libraryRootURL, replacingWith: (PhotoAdjustments(exposure: 2), [])
            )
            XCTFail("The save has to be refused")
        } catch SidecarError.sourceMismatch {}
        XCTAssertEqual(try Data(contentsOf: repository.sidecarURL(for: photo.id)), damaged)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: repository.quarantineDirectoryURL.path), [])
    }

    /// Without an edit file, the next rebuild of the index takes a copy as deleted.
    func testAVirtualCopyWithDamagedEditsIsKept() async throws {
        let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store", isDirectory: true))
        let service = try makeService(store: store)
        let root = try makeSubdirectory("Photos")
        try writeFile(Data(repeating: 0x30, count: 64), at: root.appendingPathComponent("A.ARW"))
        let library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        await scan(service, library.id)
        let original = try await onlyPhoto(service, library.id)
        let copy = try await service.createVirtualCopy(of: original, named: "Copy")
        let repository = FileSidecarRepository(libraryRootURL: root)
        try damaged.write(to: repository.sidecarURL(for: copy.id))
        let moved = try await store.setAsideDamagedEdits(of: copy, libraryRoot: root)
        XCTAssertNotNil(moved)
        try await service.resetRebuildableLocalData()
        await scan(service, library.id)
        let photos = try await service.photos(inLibrary: library.id)
        XCTAssertEqual(photos.first { $0.id == copy.id }?.variantOf, original.id)
    }

    /// The iPad still has newer edits, which a read-only folder refused.
    func testDamagedEditsOfTheFolderDoNotHideTheEditsOnTheIPad() async throws {
        let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store", isDirectory: true))
        let service = try makeService(store: store)
        let (photo, repository) = try await makeDamagedPhoto(in: service)
        let local = FileSidecarRepository(libraryRootURL: temporaryDirectory.appendingPathComponent("Store/IndexedEdits"))
        try FileManager.default.createDirectory(at: local.libraryRootURL, withIntermediateDirectories: true)
        try local.write(sidecar: PhotoSidecar(
            photoID: photo.id, sourceRelativePath: photo.relativePath, sourceFingerprint: photo.fingerprint,
            adjustments: PhotoAdjustments(exposure: 3)
        ))
        let moved = try await store.setAsideDamagedEdits(of: photo, libraryRoot: repository.libraryRootURL)
        XCTAssertNotNil(moved)
        let opened = try await service.adjustments(for: photo)
        XCTAssertEqual(opened.exposure, 3)
        await scan(service, photo.libraryID)
        let scanned = try await onlyPhoto(service, photo.libraryID)
        XCTAssertEqual(scanned.rating, 4)
        XCTAssertTrue(scanned.hasEdits)
    }

    /// Only the iPad had edits, because the folder refused them.
    func testDamagedEditsOnTheIPadAloneKeepTheRatingTheFlagAndTheKeywords() async throws {
        let cases = [(false, false), (true, false), (false, true), (true, true)]
        for (number, (isOpen, isReadOnly)) in cases.enumerated() {
            let label = "open \(isOpen), read-only \(isReadOnly)"
            let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store\(number)"))
            let service = try makeService(named: "Support\(number)", store: store)
            let (photo, repository) = try await makeDamagedPhoto(in: service, folder: "Photos\(number)")
            let local = FileSidecarRepository(
                libraryRootURL: temporaryDirectory.appendingPathComponent("Store\(number)/IndexedEdits")
            )
            try FileManager.default.createDirectory(at: local.editsDirectoryURL, withIntermediateDirectories: true)
            try FileManager.default.moveItem(
                at: repository.sidecarURL(for: photo.id), to: local.sidecarURL(for: photo.id)
            )
            let edits = repository.editsDirectoryURL.path
            if isReadOnly { try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: edits) }
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: edits) }

            let moved = try await store.setAsideDamagedEdits(
                of: photo, libraryRoot: repository.libraryRootURL,
                replacingWith: isOpen ? (PhotoAdjustments(exposure: 2), []) : nil
            )
            guard case .corruptSidecar(_, .some, _)? = moved else { return XCTFail(label) }
            if !isOpen { try await service.saveAdjustments(PhotoAdjustments(exposure: 2), for: photo) }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: edits)

            let opened = try await service.adjustments(for: photo)
            XCTAssertEqual(opened.exposure, 2, label)
            await scan(service, photo.libraryID)
            let scanned = try await onlyPhoto(service, photo.libraryID)
            XCTAssertEqual(scanned.rating, 4, label)
            XCTAssertEqual(scanned.flag, .pick, label)
            XCTAssertEqual(scanned.keywords.map(\.displayValue), ["Harbor"], label)
            XCTAssertTrue(scanned.hasEdits, label)
        }
    }

    /// Each attempt has to get further, or the photo stays closed forever.
    func testAPhotoOpensAlthoughTheFileOfTheLibraryIsDamagedToo() async throws {
        for isRated in [false, true] {
            let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store-\(isRated)"))
            let service = try makeService(named: "Support-\(isRated)", store: store)
            var (photo, repository) = try await makeDamagedPhoto(in: service, folder: "Photos-\(isRated)")
            if !isRated {
                photo.rating = 0
                photo.flag = .none
                photo.keywords = []
            }
            try damaged.write(to: repository.manifestURL)
            var hasOpened = false
            for _ in 0..<4 where !hasOpened {
                do {
                    _ = try await service.adjustments(for: photo)
                    hasOpened = true
                } catch SidecarError.corruptSidecar(_, .none, _) {
                    _ = try? await store.setAsideDamagedEdits(of: photo, libraryRoot: repository.libraryRootURL)
                } catch {}
            }
            XCTAssertTrue(hasOpened, "rated \(isRated)")
        }
    }

    // MARK: - Ratings of App photos

    /// A photo that was never opened or edited has no folder for its edits yet.
    /// That is not an error, but a folder that cannot be read is one. Reading
    /// must not create the folder: with an empty one, the library would drop
    /// the rating that it keeps while the folder is missing.
    func testAnAppPhotoWithoutAnyEditsReadsAsUneditedAndTakesABatchEdit() async throws {
        let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store", isDirectory: true))
        let source = try writeFile(Data(repeating: 0x30, count: 64), at: temporaryDirectory.appendingPathComponent("A.ARW"))
        let creation = try await store.importCopy(of: source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let id = creation.document.id
        let sidecars = temporaryDirectory.appendingPathComponent("Store/Sidecars")
        let folder = sidecars.appendingPathComponent(id.uuidString)

        let unedited = try await store.readAppCopyAdjustments(documentID: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let opened = try await store.loadAdjustments(documentID: id)
        XCTAssertEqual(unedited, opened, "The opening shows the same")

        try FileManager.default.removeItem(at: folder)
        let batch = BatchAdjustmentSyncService(
            loadAdjustments: { try await store.readAppCopyAdjustments(documentID: $0.rawValue) },
            saveAdjustments: { try await store.saveAdjustments($0, documentID: $1.rawValue) },
            cameraKelvin: { _ in nil }
        )
        let synced = await batch.syncPatch(
            .extracting([.basicContrast], from: PhotoAdjustments(contrast: 20)),
            sourcePhotoID: PhotoID(), targetPhotoIDs: [PhotoID(id)]
        )
        XCTAssertEqual(synced.results[PhotoID(id)], .success)
        let edited = try await store.readAppCopyAdjustments(documentID: id)
        XCTAssertEqual(edited.contrast, 20)

        try XCTSkipIf(getuid() == 0, "Directory permissions do not restrict root")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: sidecars.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sidecars.path) }
        let unreadable = try? await store.readAppCopyAdjustments(documentID: id)
        XCTAssertNil(unreadable, "An export would go out without the edits")
    }

    func testReadingAnAppPhotoKeepsTheRatingWhileTheFolderOfItsEditsIsMissing() async throws {
        let (service, store, document) = try await makeDamagedAppPhoto("missing")
        try FileManager.default.removeItem(at: appPhotoFiles("missing", document).libraryRootURL)
        _ = try await store.readAppCopyAdjustments(documentID: document.id)
        try await service.refreshAppStorageProjection(from: [document])
        let kept = try await appPhoto(service, document)
        XCTAssertEqual(kept.rating, 4)
        XCTAssertEqual(kept.flag, .pick)
        XCTAssertEqual(kept.keywords.count, 1)
    }

    /// A copy in the App with edits, a rating, a flag and a keyword, whose
    /// edit file is then damaged.
    private func makeDamagedAppPhoto(
        _ name: String, afterRebuildingTheIndex: Bool = false, isRated: Bool = true, fileManager: FileManager = .default
    ) async throws -> (service: PhotoLibraryService, store: PhotoDocumentStore, document: PhotoDocument) {
        let store = PhotoDocumentStore(
            rootURL: temporaryDirectory.appendingPathComponent("Store-\(name)"), fileManager: fileManager
        )
        let service = try makeService(named: "Support-\(name)", store: store)
        let source = try writeFile(
            Data(repeating: 0x30, count: 64), at: temporaryDirectory.appendingPathComponent("\(name).ARW")
        )
        let creation = try await store.importCopy(of: source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let document = creation.document
        try await store.saveAdjustments(PhotoAdjustments(exposure: 1), documentID: document.id)
        if afterRebuildingTheIndex { try await service.resetRebuildableLocalData() }
        try await service.refreshAppStorageProjection(from: [document])
        let photo = try await appPhoto(service, document)
        if isRated {
            try await service.setRating(4, for: photo)
            try await service.setFlag(.pick, for: photo)
            try await service.setKeywords(["Harbor"], for: photo)
        }
        try damaged.write(to: appPhotoFiles(name, document).sidecarURL(for: photo.id))
        return (service, store, document)
    }

    private func appPhotoFiles(_ name: String, _ document: PhotoDocument) -> FileSidecarRepository {
        FileSidecarRepository(
            libraryRootURL: temporaryDirectory.appendingPathComponent("Store-\(name)/Sidecars/\(document.id.uuidString)")
        )
    }

    private func appPhoto(_ service: PhotoLibraryService, _ document: PhotoDocument) async throws -> PhotoAsset {
        let index = await service.indexStore
        return try XCTUnwrap(index.photo(id: PhotoID(document.id)))
    }

    private func assertTells(_ work: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async throws {
        do {
            try await work()
            XCTFail("The user has to be told", file: file, line: line)
        } catch SidecarError.corruptSidecar(_, .some, _) {}
    }

    /// On the main actor, or XCTest loses some of the failures of this loop.
    @MainActor
    func testAnAppPhotoKeepsItsRatingFlagAndKeywordsAfterDamagedEdits() async throws {
        let snapshot = EditSnapshot(name: "New", adjustments: .neutral)
        typealias Step = (PhotoLibraryService, PhotoDocumentStore, PhotoDocument) async throws -> Void
        let steps: [(name: String, run: Step)] = [
            ("opened", { _, store, document in
                try await self.assertTells { _ = try await store.loadEditState(documentID: document.id) }
            }),
            ("opened-saved", { _, store, document in
                try await self.assertTells { _ = try await store.loadEditState(documentID: document.id) }
                try await store.saveAdjustments(PhotoAdjustments(exposure: 2), documentID: document.id)
            }),
            ("opened-snapshot", { _, store, document in
                try await self.assertTells { _ = try await store.loadEditState(documentID: document.id) }
                try await store.saveSnapshots([snapshot], documentID: document.id)
            }),
            ("opened-refreshed-flag", { service, store, document in
                try await self.assertTells { _ = try await store.loadEditState(documentID: document.id) }
                try await service.refreshAppStorageProjection(from: [document])
                try await service.setFlag(.reject, for: self.appPhoto(service, document))
            }),
            ("lost-saved", { _, store, document in
                try FileManager.default.removeItem(at: self.temporaryDirectory.appendingPathComponent(
                    "Store-lost-saved-false/Sidecars/\(document.id.uuidString)/.lumaharbor"
                ))
                try await store.saveAdjustments(PhotoAdjustments(exposure: 2), documentID: document.id)
            }),
            ("damaged-while-open", { _, store, document in
                try await self.assertTells {
                    try await store.saveAdjustments(
                        PhotoAdjustments(exposure: 2), documentID: document.id, snapshotsForRecovery: [snapshot]
                    )
                }
            }),
        ]
        for step in steps {
            for rebuildsTheIndex in [false, true] where step.name != "lost-saved" || !rebuildsTheIndex {
                let label = "\(step.name), index rebuilt \(rebuildsTheIndex)"
                let (service, store, document) = try await makeDamagedAppPhoto("\(step.name)-\(rebuildsTheIndex)")
                try await step.run(service, store, document)
                if rebuildsTheIndex { try await service.resetRebuildableLocalData() }
                try await service.refreshAppStorageProjection(from: [document])
                let photo = try await appPhoto(service, document)
                XCTAssertEqual(photo.rating, 4, label)
                XCTAssertEqual(photo.flag, step.name.hasSuffix("flag") ? .reject : .pick, label)
                XCTAssertEqual(photo.keywords.map(\.displayValue), ["Harbor"], label)
            }
        }
    }

    /// The iPad reads App photos for a batch edit like this. The batch says only
    /// how many photos failed, so the opening still has to tell the user why.
    func testABatchEditOfAnAppPhotoLeavesDamagedEditsForTheOpening() async throws {
        let (service, store, document) = try await makeDamagedAppPhoto("batch")
        let photo = try await appPhoto(service, document)
        let repository = FileSidecarRepository(
            libraryRootURL: temporaryDirectory.appendingPathComponent("Store-batch/Sidecars/\(document.id.uuidString)")
        )
        let batch = BatchAdjustmentSyncService(
            loadAdjustments: { try await store.readAppCopyAdjustments(documentID: $0.rawValue) },
            saveAdjustments: { try await store.saveAdjustments($0, documentID: $1.rawValue) },
            cameraKelvin: { _ in nil }
        )
        func sync() async -> BatchAdjustmentTransaction {
            await batch.syncPatch(
                .extracting([.basicContrast], from: PhotoAdjustments(contrast: 20)),
                sourcePhotoID: PhotoID(), targetPhotoIDs: [photo.id]
            )
        }
        for _ in 0..<2 {
            guard case .failure? = await sync().results[photo.id] else { return XCTFail("The file is damaged") }
            assertInPlace(photo, repository)
        }
        try await assertTells { _ = try await store.loadEditState(documentID: document.id) }

        let synced = await sync()
        XCTAssertEqual(synced.results[photo.id], .success)
        let edited = try await store.readAppCopyAdjustments(documentID: document.id)
        XCTAssertEqual(edited.contrast, 20)
        try await service.refreshAppStorageProjection(from: [document])
        let kept = try await appPhoto(service, document)
        XCTAssertEqual(kept.rating, 4)

        try damaged.write(to: repository.sidecarURL(for: photo.id))
        let undone = await batch.undo(synced)
        XCTAssertEqual(undone.failed, 1)
        XCTAssertEqual(try Data(contentsOf: repository.sidecarURL(for: photo.id)), damaged)
    }

    @MainActor
    func testAnAppPhotoKeepsItsRatingWhenTheIndexWasRebuiltBefore() async throws {
        let (service, store, document) = try await makeDamagedAppPhoto("rebuilt-before", afterRebuildingTheIndex: true)
        try await assertTells { _ = try await store.loadEditState(documentID: document.id) }
        try await service.refreshAppStorageProjection(from: [document])
        let photo = try await appPhoto(service, document)
        XCTAssertEqual(photo.rating, 4)
        let reopened = try await store.loadEditState(documentID: document.id)
        XCTAssertTrue(reopened.adjustments.isNeutral)
    }

    func testAnAppPhotoWithoutARatingGetsNoNewFileAfterDamagedEdits() async throws {
        let (_, store, document) = try await makeDamagedAppPhoto("unrated", isRated: false)
        try await assertTells { _ = try await store.loadEditState(documentID: document.id) }
        let file = appPhotoFiles("unrated", document).sidecarURL(for: PhotoID(document.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// Closes the folder of the edit files after a damaged one was moved out,
    /// so that the new file cannot be written.
    private final class ClosingFileManager: FileManager, @unchecked Sendable {
        override func moveItem(at source: URL, to destination: URL) throws {
            try super.moveItem(at: source, to: destination)
            guard destination.path.contains("/quarantine/") else { return }
            try setAttributes([.posixPermissions: 0o555], ofItemAtPath: source.deletingLastPathComponent().path)
        }
    }

    /// Without a file, the library shows no rating until the save is repeated.
    func testAnAppPhotoKeepsItsRatingWhenTheNewFileIsWrittenLater() async throws {
        let (service, store, document) = try await makeDamagedAppPhoto("later", fileManager: ClosingFileManager())
        func save() async throws {
            try await store.saveAdjustments(
                PhotoAdjustments(exposure: 2), documentID: document.id, snapshotsForRecovery: []
            )
        }
        let file = appPhotoFiles("later", document).sidecarURL(for: PhotoID(document.id))
        let folder = file.deletingLastPathComponent().path
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        try await assertTells(save)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try await service.refreshAppStorageProjection(from: [document])
        let unsaved = try await appPhoto(service, document)
        XCTAssertEqual(unsaved.rating, 0)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        try await assertTells(save)
        try await service.refreshAppStorageProjection(from: [document])
        let photo = try await appPhoto(service, document)
        XCTAssertEqual(photo.rating, 4)
        XCTAssertEqual(photo.flag, .pick)
        XCTAssertEqual(photo.keywords.map(\.displayValue), ["Harbor"])
        let saved = try await store.loadAdjustments(documentID: document.id)
        XCTAssertEqual(saved.exposure, 2)
    }
}
