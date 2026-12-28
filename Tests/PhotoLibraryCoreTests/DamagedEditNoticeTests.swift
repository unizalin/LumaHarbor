import CoreGraphics
import Foundation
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

    private func makeService(store: PhotoDocumentStore? = nil) throws -> PhotoLibraryService {
        try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: makeSubdirectory("ApplicationSupport")),
            decoder: SpyRawDecoder(), indexedEditStore: store
        )
    }

    /// A folder with one photo that has edits and a rating, whose edit file is
    /// then damaged.
    private func makeDamagedPhoto(
        in service: PhotoLibraryService
    ) async throws -> (photo: PhotoAsset, repository: FileSidecarRepository) {
        let root = try makeSubdirectory("Photos")
        try writeFile(Data(repeating: 0x30, count: 64), at: root.appendingPathComponent("A.ARW"))
        let library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        await scan(service, library.id)
        let photo = try await onlyPhoto(service, library.id)
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        try await service.setRating(4, for: photo)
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
        let provider = ThumbnailProvider(
            cache: try DiskCache(directoryURL: makeSubdirectory("thumbnails"), byteBudget: 1_000_000),
            decoder: SpyRawDecoder(), pixelDimension: 128,
            edits: EditedThumbnailSource(renderer: UnusedRenderer(), loadAdjustments: loadAdjustments)
        )
        return await provider.bestThumbnailData(
            for: photo, showsEdits: true, version: PhotoEditVersion(of: photo, saves: 0), sourceURL: { url }
        )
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

    func testAThumbnailLeavesDamagedEditsForTheOpening() async throws {
        let service = try makeService()
        let (photo, repository) = try await makeDamagedPhoto(in: service)
        XCTAssertTrue(photo.hasEdits)
        let tile = try await thumbnail(
            of: photo, at: repository.libraryRootURL.appendingPathComponent("A.ARW"),
            loadAdjustments: { try await service.readAdjustments(for: $0) }
        )
        XCTAssertNotNil(tile, "The tile shows the original")
        assertInPlace(photo, repository)
        try await assertOpeningTells(service, photo, repository)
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

    func testAScanOnTheIPadLetsAPhotoWithDamagedEditsBeOpenedAgain() async throws {
        let store = PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store", isDirectory: true))
        let service = try makeService(store: store)
        let (photo, repository) = try await makeDamagedPhoto(in: service)
        for _ in 0..<2 {
            do {
                _ = try await service.adjustments(for: photo)
                XCTFail("The opening has to report the damaged file")
            } catch SidecarError.corruptSidecar(_, .none, _) {}
            assertInPlace(photo, repository)
        }
        await scan(service, photo.libraryID)
        let reopened = try await service.adjustments(for: photo)
        XCTAssertTrue(reopened.isNeutral)
    }
}
