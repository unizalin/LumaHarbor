import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// On iPad, ratings and edits of one photo go into the same sidecar: the
/// library service writes the rating, the document store writes the edit. Each
/// reads the file, changes its part and writes it back, without a common lock.
/// These tests record what is lost. They describe a known defect, not a rule.
final class SidecarWriteRaceTests: TemporaryDirectoryTestCase {
    /// Stops the store right before it replaces a sidecar it has already read.
    private final class HoldingFileManager: FileManager, @unchecked Sendable {
        private let condition = NSCondition()
        private var holds = false
        private var isHolding = false

        func holdNextWrite() { condition.withLock { holds = true } }
        func waitUntilHeld() -> Bool {
            condition.withLock {
                let deadline = Date().addingTimeInterval(10)
                while !isHolding { guard condition.wait(until: deadline) else { return false } }
                return true
            }
        }
        func release() {
            condition.withLock {
                holds = false
                isHolding = false
                condition.broadcast()
            }
        }
        /// The writer prepares the folder after the sidecar was read and before it is replaced.
        override func createDirectory(
            at url: URL, withIntermediateDirectories: Bool, attributes: [FileAttributeKey: Any]? = nil
        ) throws {
            condition.withLock {
                guard holds, url.lastPathComponent == "edits" else { return }
                isHolding = true
                condition.broadcast()
                let deadline = Date().addingTimeInterval(20)
                while holds, condition.wait(until: deadline) {}
            }
            try super.createDirectory(
                at: url, withIntermediateDirectories: withIntermediateDirectories, attributes: attributes
            )
        }
    }

    private func makePhoto(
        _ files: FileManager = .default
    ) async throws -> (service: PhotoLibraryService, photo: PhotoAsset, repository: FileSidecarRepository) {
        let root = try makeSubdirectory("Photos")
        try writeFile(Data(repeating: 1, count: 64), at: root.appendingPathComponent("A.ARW"))
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("Support")),
            indexedEditStore: PhotoDocumentStore(rootURL: try makeSubdirectory("Store"), fileManager: files)
        )
        let library: LibraryFolder
        do {
            library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        } catch LibraryError.bookmark(let error) {
            throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
        }
        for await _ in service.scan(libraryID: library.id) {}
        let photos = try await service.photos(inLibrary: library.id)
        return (service, try XCTUnwrap(photos.first), FileSidecarRepository(libraryRootURL: root))
    }

    func testARatingSetWhileAnEditIsBeingWrittenIsLost() async throws {
        let files = HoldingFileManager()
        let (service, photo, repository) = try await makePhoto(files)
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)

        files.holdNextWrite()
        defer { files.release() }
        let edit = Task { try await service.saveAdjustments(PhotoAdjustments(exposure: 2), for: photo) }
        let held = await Task.detached { files.waitUntilHeld() }.value
        XCTAssertTrue(held)
        try await service.setRating(5, for: photo)
        XCTAssertEqual(try repository.loadSidecar(for: photo.id)?.curation.rating, 5)
        files.release()
        try await edit.value

        let sidecar = try XCTUnwrap(repository.loadSidecar(for: photo.id))
        XCTAssertEqual(sidecar.adjustments.exposure, 2)
        XCTExpectFailure("Known defect: the edit writes back the rating it read earlier")
        XCTAssertEqual(sidecar.curation.rating, 5)
    }

    /// How often it happens without help. Set `LUMAHARBOR_RACE_ROUNDS` to run it.
    func testHowOftenRatingsAndEditsAreLost() async throws {
        guard let rounds = ProcessInfo.processInfo.environment["LUMAHARBOR_RACE_ROUNDS"].flatMap(Int.init),
              rounds > 0 else {
            throw XCTSkip("Set LUMAHARBOR_RACE_ROUNDS to measure")
        }
        let (service, photo, repository) = try await makePhoto()
        var lostRatings = 0, lostEdits = 0
        for round in 1...rounds {
            let rating = round % 5 + 1, exposure = Double(round % 40) / 10 + 0.1
            async let edit: Void = service.saveAdjustments(PhotoAdjustments(exposure: exposure), for: photo)
            async let rate: Void = service.setRating(rating, for: photo)
            _ = try await (edit, rate)
            let sidecar = try XCTUnwrap(repository.loadSidecar(for: photo.id))
            if sidecar.curation.rating != rating { lostRatings += 1 }
            if sidecar.adjustments.exposure != exposure { lostEdits += 1 }
        }
        print("race: \(rounds) rounds, lost ratings \(lostRatings), lost edits \(lostEdits)")
    }
}
