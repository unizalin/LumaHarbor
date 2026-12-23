import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// On iPad, ratings and edits of one photo go into the same sidecar: the
/// library service writes the rating, the document store writes the edit. Each
/// reads the file, changes its part and writes it back, under the photo's lock.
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

    private struct Fixture {
        let service: PhotoLibraryService
        let store: PhotoDocumentStore
        let library: LibraryID
        let photos: [PhotoAsset]
        let repository: FileSidecarRepository
        var photo: PhotoAsset { photos[0] }

        func sidecar(_ photo: PhotoAsset) throws -> PhotoSidecar {
            try XCTUnwrap(repository.loadSidecar(for: photo.id))
        }
    }

    private func makeFixture(_ files: FileManager = .default, count: Int = 1) async throws -> Fixture {
        let name = UUID().uuidString
        let root = try makeSubdirectory("\(name)/Photos")
        for index in 1...count {
            try writeFile(Data(repeating: UInt8(index), count: 64), at: root.appendingPathComponent("\(index).ARW"))
        }
        let store = PhotoDocumentStore(rootURL: try makeSubdirectory("\(name)/Store"), fileManager: files)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("\(name)/Support")),
            indexedEditStore: store
        )
        let library: LibraryFolder
        do {
            library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        } catch LibraryError.bookmark(let error) {
            throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
        }
        for await _ in service.scan(libraryID: library.id) {}
        let photos = try await service.photos(inLibrary: library.id)
        XCTAssertEqual(photos.count, count)
        return Fixture(
            service: service, store: store, library: library.id, photos: photos,
            repository: FileSidecarRepository(libraryRootURL: root)
        )
    }

    /// Stands for another writer that has read the sidecar. It writes when the
    /// code under test waits for the lock.
    private func whileLocked(
        _ fixture: Fixture, _ change: @escaping @Sendable () throws -> Void
    ) async throws -> Task<Void, Error> {
        let (locks, id) = (fixture.store.sidecarLocks, fixture.photo.id)
        let entered = expectation(description: "locked")
        let writer = Task.detached {
            try locks.withLock(id) {
                entered.fulfill()
                let deadline = Date().addingTimeInterval(10)
                while !locks.hasWaiters, Date() < deadline { Thread.sleep(forTimeInterval: 0.002) }
                XCTAssertTrue(locks.hasWaiters)
                try change()
            }
        }
        await fulfillment(of: [entered], timeout: 10)
        return writer
    }

    func testCurationSetWhileAnEditIsBeingWrittenIsKept() async throws {
        let files = HoldingFileManager()
        let fixture = try await makeFixture(files)
        let (service, photo) = (fixture.service, fixture.photo)
        let snapshot = EditSnapshot(
            name: "Kept", adjustments: PhotoAdjustments(exposure: 3), createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let keyword = try XCTUnwrap(PhotoKeyword.make(from: "Sea"))

        let changes: [(@Sendable () async throws -> Void, PhotoCuration)] = [
            ({ try await service.setRating(5, for: photo) }, PhotoCuration(rating: 5, flag: .none, keywords: [])),
            ({ try await service.setFlag(.pick, for: photo) }, PhotoCuration(rating: 5, flag: .pick, keywords: [])),
            ({ try await service.setKeywords(["Sea"], for: photo) },
             PhotoCuration(rating: 5, flag: .pick, keywords: [keyword])),
        ]
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        for (index, change) in changes.enumerated() {
            let exposure = Double(index + 2)
            files.holdNextWrite()
            defer { files.release() }
            let edit = Task {
                if index == 1 {
                    try await service.saveSnapshots([snapshot], for: photo)
                } else {
                    try await service.saveAdjustments(PhotoAdjustments(exposure: exposure), for: photo)
                }
            }
            let held = await Task.detached { files.waitUntilHeld() }.value
            XCTAssertTrue(held)
            let curation = Task { try await change.0() }
            // It either waits now or writes before the edit does.
            try await Task.sleep(for: .milliseconds(100))
            files.release()
            try await edit.value
            try await curation.value

            let sidecar = try fixture.sidecar(photo)
            XCTAssertEqual(sidecar.curation, change.1, "\(index)")
            XCTAssertEqual(sidecar.adjustments.exposure, index == 1 ? 2 : exposure, "\(index)")
            XCTAssertEqual(sidecar.snapshots, index == 0 ? [] : [snapshot], "\(index)")
        }
    }

    func testAnEditSavedWhileARatingIsBeingWrittenIsKept() async throws {
        let fixture = try await makeFixture()
        let repository = fixture.repository
        try await fixture.service.saveAdjustments(PhotoAdjustments(exposure: 1), for: fixture.photo)
        let before = try fixture.sidecar(fixture.photo)
        let rating = try await whileLocked(fixture) {
            var sidecar = before
            sidecar.curation.rating = 4
            try repository.write(sidecar: sidecar)
        }
        try await fixture.service.saveAdjustments(PhotoAdjustments(exposure: 2), for: fixture.photo)
        try await rating.value
        let sidecar = try fixture.sidecar(fixture.photo)
        XCTAssertEqual(sidecar.adjustments.exposure, 2)
        XCTAssertEqual(sidecar.curation.rating, 4)
    }

    /// Ratings from before they were portable, for a photo without a sidecar
    /// and for one whose sidecar has no rating yet.
    func testAnEditSavedWhileAScanMovesAnOldRatingIsKept() async throws {
        for hasOldSidecar in [false, true] {
            let fixture = try await makeFixture()
            let (photo, repository) = (fixture.photo, fixture.repository)
            func sidecar(exposure: Double) -> PhotoSidecar {
                PhotoSidecar(
                    photoID: photo.id, sourceRelativePath: photo.relativePath, sourceFingerprint: photo.fingerprint,
                    adjustments: PhotoAdjustments(exposure: exposure)
                )
            }
            if hasOldSidecar {
                let url = repository.sidecarURL(for: photo.id)
                try repository.write(sidecar: sidecar(exposure: 1))
                var object = try XCTUnwrap(
                    JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
                )
                object["schemaVersion"] = 4
                object["curation"] = nil
                try JSONSerialization.data(withJSONObject: object).write(to: url)
            }
            let index = await fixture.service.indexStore
            try index.setRating(3, for: photo.id)
            let edited = sidecar(exposure: 2)
            let edit = try await whileLocked(fixture) { try repository.write(sidecar: edited) }
            for await _ in fixture.service.scan(libraryID: fixture.library) {}
            try await edit.value
            let result = try fixture.sidecar(photo)
            XCTAssertEqual(result.adjustments.exposure, 2, "\(hasOldSidecar)")
            XCTAssertEqual(result.curation.rating, 3, "\(hasOldSidecar)")
            let shown = try await fixture.service.photos(inLibrary: fixture.library)
            XCTAssertEqual(shown.map(\.rating), [3])
            XCTAssertEqual(shown.map(\.hasEdits), [true])
        }
    }

    func testAFileThatWasDamagedMeanwhileIsNotReplaced() async throws {
        for rates in [false, true] {
            let fixture = try await makeFixture()
            let (service, photo) = (fixture.service, fixture.photo)
            try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
            let url = fixture.repository.sidecarURL(for: photo.id)
            let damaged = Data("{ damaged".utf8)
            let writer = try await whileLocked(fixture) { try damaged.write(to: url) }
            do {
                if rates {
                    try await service.setRating(2, for: photo)
                } else {
                    try await service.saveAdjustments(PhotoAdjustments(exposure: 2), for: photo)
                }
                XCTFail("The save must be refused, rates: \(rates)")
            } catch {}
            try await writer.value
            // It stays in place or is set aside, and nothing takes its place.
            let folder = fixture.repository.containerURL
            let kept = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
                .compactMap { $0 as? URL }.contains { (try? Data(contentsOf: $0)) == damaged }
            XCTAssertTrue(kept, "rates: \(rates)")
            if FileManager.default.fileExists(atPath: url.path) {
                XCTAssertEqual(try Data(contentsOf: url), damaged)
            }
        }
    }

    /// For example written by a newer app version on another device.
    func testAFileThatBecameUnreadableMeanwhileIsNotOverwritten() async throws {
        let fixture = try await makeFixture()
        let (service, photo) = (fixture.service, fixture.photo)
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
        let url = fixture.repository.sidecarURL(for: photo.id)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object["schemaVersion"] = PhotoSidecar.currentSchemaVersion + 1
        let newer = try JSONSerialization.data(withJSONObject: object)
        for save in [
            { try await service.saveAdjustments(PhotoAdjustments(exposure: 2), for: photo) },
            { try await service.setRating(2, for: photo) },
        ] as [@Sendable () async throws -> Void] {
            object["schemaVersion"] = PhotoSidecar.currentSchemaVersion
            try JSONSerialization.data(withJSONObject: object).write(to: url)
            let writer = try await whileLocked(fixture) { try newer.write(to: url) }
            do {
                try await save()
                XCTFail("The save must be refused")
            } catch {}
            try await writer.value
            XCTAssertEqual(try Data(contentsOf: url), newer)
        }
    }

    /// For example because its drive does not answer.
    func testAWriteThatHangsDoesNotHoldUpOtherPhotos() async throws {
        let files = HoldingFileManager()
        let fixture = try await makeFixture(files, count: 2)
        let (service, photo, other) = (fixture.service, fixture.photo, fixture.photos[1])
        let copy = try await service.createVirtualCopy(of: other)
        files.holdNextWrite()
        defer { files.release() }
        let edit = Task { try await service.saveAdjustments(PhotoAdjustments(exposure: 2), for: photo) }
        let held = await Task.detached { files.waitUntilHeld() }.value
        XCTAssertTrue(held)

        let finished = expectation(description: "other photos")
        let others = Task {
            try await service.setRating(4, for: other)
            try await service.deleteVirtualCopy(copy)
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 5)
        files.release()
        try await others.value
        try await edit.value
        XCTAssertEqual(try fixture.sidecar(other).curation.rating, 4)
        XCTAssertEqual(try fixture.sidecar(photo).adjustments.exposure, 2)
    }

    /// `LUMAHARBOR_RACE_ROUNDS` runs it longer.
    func testNothingIsLostWhenManyPhotosAreChangedAtOnce() async throws {
        let rounds = ProcessInfo.processInfo.environment["LUMAHARBOR_RACE_ROUNDS"].flatMap(Int.init) ?? 60
        let fixture = try await makeFixture(count: 4)
        let service = fixture.service
        var lost: [String: Int] = [:]
        let start = ContinuousClock.now
        for round in 1...max(rounds, 1) {
            let rating = round % 5 + 1, exposure = Double(round % 40) / 10 + 0.1
            let flag: PhotoFlag = round % 2 == 0 ? .pick : .reject
            try await withThrowingTaskGroup(of: Void.self) { group in
                for photo in fixture.photos {
                    let snapshots = [EditSnapshot(name: "\(round)", adjustments: .neutral)]
                    group.addTask { try await service.saveAdjustments(PhotoAdjustments(exposure: exposure), for: photo) }
                    group.addTask { try await service.setRating(rating, for: photo) }
                    group.addTask { try await service.saveSnapshots(snapshots, for: photo) }
                    group.addTask { try await service.setFlag(flag, for: photo) }
                    group.addTask { try await service.setKeywords(["\(round)"], for: photo) }
                }
                let copy = try await service.createVirtualCopy(of: fixture.photo)
                group.addTask { try? await service.saveAdjustments(PhotoAdjustments(exposure: 1), for: copy) }
                group.addTask { try await service.deleteVirtualCopy(copy) }
                try await group.waitForAll()
                if try fixture.repository.loadSidecar(for: copy.id) != nil { lost["deletion", default: 0] += 1 }
            }
            for photo in fixture.photos {
                let sidecar = try fixture.sidecar(photo)
                if sidecar.curation.rating != rating { lost["rating", default: 0] += 1 }
                if sidecar.curation.flag != flag { lost["flag", default: 0] += 1 }
                if sidecar.curation.keywords.map(\.displayValue) != ["\(round)"] { lost["keywords", default: 0] += 1 }
                if sidecar.adjustments.exposure != exposure { lost["edit", default: 0] += 1 }
                if sidecar.snapshots.map(\.name) != ["\(round)"] { lost["snapshots", default: 0] += 1 }
            }
        }
        print("race: \(rounds) rounds, 4 photos, lost \(lost), \(start.duration(to: .now))")
        XCTAssertEqual(lost, [:])
    }
}
