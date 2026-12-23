import Foundation
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Photos appear in the app, and can be edited, while a scan is still running.
/// If that scan never finishes, the next one must still know those photos.
final class InterruptedScanIdentityTests: TemporaryDirectoryTestCase {
    private enum Interruption: CaseIterable { case killed, superseded, sourceGone }

    /// Reads the first file at once and holds the second until released.
    private final class Decoder: RawDecoding, @unchecked Sendable {
        let identifier = DecoderIdentifier(kind: "held", version: "test")
        private let condition = NSCondition()
        private var reads = 0
        private var isReleased = false

        var isHolding: Bool { condition.withLock { reads > 1 && !isReleased } }

        func release() {
            condition.withLock {
                isReleased = true
                condition.broadcast()
            }
        }

        func supportsFile(at url: URL) -> Bool { true }

        func readMetadata(at url: URL) throws -> RawMetadata {
            condition.withLock {
                reads += 1
                let deadline = Date().addingTimeInterval(60)
                while reads > 1, !isReleased, condition.wait(until: deadline) {}
            }
            return RawMetadata(pixelWidth: 64, pixelHeight: 48)
        }

        func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage { throw CancellationError() }
    }

    private var root: URL { temporaryDirectory.appendingPathComponent("Photos", isDirectory: true) }
    private var repository: FileSidecarRepository { FileSidecarRepository(libraryRootURL: root) }

    private func write(_ name: String, _ byte: UInt8, in folder: URL? = nil) throws {
        try writeFile(Data(repeating: byte, count: 64), at: (folder ?? root).appendingPathComponent(name))
    }

    private func makeService(_ decoder: Decoder? = nil, withDocumentStore: Bool = false) throws -> PhotoLibraryService {
        let released = Decoder()
        released.release()
        return try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: temporaryDirectory.appendingPathComponent("Support")),
            decoder: decoder ?? released,
            scanner: FolderScanner(batchSize: 1),
            indexedEditStore: withDocumentStore
                ? PhotoDocumentStore(rootURL: temporaryDirectory.appendingPathComponent("Store")) : nil
        )
    }

    private func addLibrary(_ service: PhotoLibraryService, at url: URL? = nil) async throws -> LibraryID {
        do {
            return try await service.addLibrary(at: url ?? root, displayName: nil, sourceKind: .externalFolder).id
        } catch LibraryError.bookmark(let error) {
            throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
        }
    }

    @discardableResult
    private func scan(_ service: PhotoLibraryService, _ id: LibraryID) async -> LibraryScanResult? {
        var result: LibraryScanResult?
        for await event in service.scan(libraryID: id) {
            if case .finished(let finished) = event { result = finished }
        }
        return result
    }

    private func photo(_ path: String, _ service: PhotoLibraryService, _ id: LibraryID) async throws -> PhotoAsset? {
        let matches = try await service.photos(inLibrary: id).filter { $0.relativePath == path }
        XCTAssertLessThanOrEqual(matches.count, 1, path)
        return matches.first
    }

    private func edit(_ photo: PhotoAsset, _ service: PhotoLibraryService) async throws {
        try await service.saveAdjustments(PhotoAdjustments(exposure: 1.5), for: photo)
        try await service.saveSnapshots([EditSnapshot(name: "Mine", adjustments: .neutral)], for: photo)
        _ = try await service.setRating(4, for: photo)
    }

    private func assertEdited(
        _ path: String, is photoID: PhotoID, _ service: PhotoLibraryService, _ id: LibraryID, _ label: String = "",
        line: UInt = #line
    ) async throws {
        let found = try await photo(path, service, id)
        let photo = try XCTUnwrap(found, label, line: line)
        XCTAssertEqual(photo.id, photoID, "The photo got another ID. \(label)", line: line)
        XCTAssertEqual(photo.rating, 4, "The rating is gone. \(label)", line: line)
        XCTAssertTrue(photo.hasEdits, "The edit is gone. \(label)", line: line)
        let exposure = try await service.adjustments(for: photo).exposure
        XCTAssertEqual(exposure, 1.5, label, line: line)
        let snapshots = try await service.snapshots(for: photo)
        XCTAssertEqual(snapshots.map(\.name), ["Mine"], label, line: line)
    }

    /// A and B are indexed, A is edited, and no manifest was written: what an
    /// interrupted first scan leaves behind.
    private func makeUnfinishedLibrary(
        withDocumentStore: Bool = false
    ) async throws -> (service: PhotoLibraryService, id: LibraryID, edited: PhotoAsset) {
        try write("A.ARW", 1)
        try write("B.ARW", 2)
        let service = try makeService(withDocumentStore: withDocumentStore)
        let id = try await addLibrary(service)
        await scan(service, id)
        let found = try await photo("A.ARW", service, id)
        let edited = try XCTUnwrap(found)
        try await edit(edited, service)
        try FileManager.default.removeItem(at: repository.manifestURL)
        return (service, id, edited)
    }

    // MARK: - The loss

    func testEditsMadeDuringAnInterruptedFirstScanStayWithThePhoto() async throws {
        for interruption in Interruption.allCases {
            // Saving an edit on the iPad records the photo's ID at once, a rating does not.
            for (withDocumentStore, onlyRating) in [(false, false), (true, false), (true, true)] {
                try await assertEditsSurvive(
                    interruption, withDocumentStore: withDocumentStore, onlyRating: onlyRating
                )
                try tearDownWithError()
                try setUpWithError()
            }
        }
    }

    private func assertEditsSurvive(
        _ interruption: Interruption, withDocumentStore: Bool, onlyRating: Bool
    ) async throws {
        let label = "\(interruption), document store: \(withDocumentStore), only rating: \(onlyRating)"
        func assertKept(_ photo: PhotoAsset, _ service: PhotoLibraryService, _ id: LibraryID) async throws {
            guard onlyRating else {
                return try await assertEdited(photo.relativePath, is: photo.id, service, id, label)
            }
            let found = try await self.photo(photo.relativePath, service, id)
            XCTAssertEqual(found?.id, photo.id, label)
            XCTAssertEqual(found?.rating, 4, label)
        }
        for index in 1...3 { try write("\(index).ARW", UInt8(index)) }
        let decoder = Decoder()
        defer { decoder.release() }
        let first = try makeService(decoder, withDocumentStore: withDocumentStore)
        let id = try await addLibrary(first)
        let interrupted = Task { await scan(first, id) }

        // One photo is on screen, the next one is still being read.
        for _ in 0..<2_000 where !decoder.isHolding { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(decoder.isHolding, label)
        let visible = try await first.photos(inLibrary: id)
        let edited = try XCTUnwrap(visible.first, label)
        XCTAssertEqual(visible.count, 1, label)
        if onlyRating {
            _ = try await first.setRating(4, for: edited)
            XCTAssertNil(try repository.loadManifest()?.record(for: edited.id), label)
        } else {
            try await edit(edited, first)
        }

        var next = first
        var nextScan: Task<LibraryScanResult?, Never>?
        switch interruption {
        case .killed:
            // The first service stays stuck, so it writes nothing any more.
            next = try makeService(withDocumentStore: withDocumentStore)
            _ = try await next.restoreLibraries()
            let result = await scan(next, id)
            XCTAssertEqual(result?.indexedCount, 3, label)
            try await assertKept(edited, next, id)
        case .superseded:
            let newer = Task { await scan(first, id) }
            nextScan = newer
            try await Task.sleep(for: .milliseconds(100))
        case .sourceGone:
            let away = temporaryDirectory.appendingPathComponent("Away")
            try FileManager.default.moveItem(at: root, to: away)
            decoder.release()
            let result = await interrupted.value
            XCTAssertNil(result, "Reported as offline, \(label)")
            try FileManager.default.moveItem(at: away, to: root)
        }
        if interruption != .killed {
            decoder.release()
            _ = await interrupted.value
            let result: LibraryScanResult?
            if let nextScan { result = await nextScan.value } else { result = await scan(next, id) }
            XCTAssertEqual(result?.wasCancelled, false, label)
            XCTAssertEqual(result?.indexedCount, 3, label)
            try await assertKept(edited, next, id)
        }
        let count = try await next.photos(inLibrary: id).count
        XCTAssertEqual(count, 3, label)
        XCTAssertEqual(try repository.loadManifest()?.record(for: edited.id)?.relativePath, edited.relativePath, label)
        decoder.release()
        _ = await interrupted.value
    }

    func testARecoveredPhotoMissesOneScanWithoutLosingItsEdits() async throws {
        try XCTSkipUnless(canSimulateReadOnlyDirectory, "Test must not run as root")
        let (service, id, edited) = try await makeUnfinishedLibrary()
        let url = root.appendingPathComponent("A.ARW")
        try setPosixPermissions(0, at: url)
        defer { try? setPosixPermissions(0o644, at: url) }
        let unreadable = await scan(service, id)
        XCTAssertEqual(unreadable?.failedCount, 1)

        try setPosixPermissions(0o644, at: url)
        await scan(service, id)
        try await assertEdited("A.ARW", is: edited.id, service, id)
    }

    func testPhotosOnAReadOnlyDriveKeepTheirIDs() async throws {
        try XCTSkipUnless(canSimulateReadOnlyDirectory, "Test must not run as root")
        let (service, id, edited) = try await makeUnfinishedLibrary()
        for url in [repository.containerURL, root] { try setPosixPermissions(0o555, at: url) }
        defer { for url in [root, repository.containerURL] { try? setPosixPermissions(0o755, at: url) } }
        for _ in 0..<2 {
            let result = await scan(service, id)
            XCTAssertNotNil(result?.manifestWriteFailure)
            try await assertEdited("A.ARW", is: edited.id, service, id)
        }
    }

    /// The edits are gone with the folder. The rating also lives in the index.
    func testDeletingTheManagementFolderKeepsTheIDAndTheRating() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        try FileManager.default.removeItem(at: repository.containerURL)
        await scan(service, id)
        let photo = try await photo("A.ARW", service, id)
        XCTAssertEqual(photo?.id, edited.id)
        XCTAssertEqual(photo?.hasEdits, false)
        XCTAssertEqual(photo?.rating, 4)
    }

    // MARK: - Which file a recovered photo belongs to

    func testAReplacedFileIsANewPhoto() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        try write("A.ARW", 9)
        // Worst case: nothing on the drive says whose rating this is.
        try repository.removeSidecar(for: edited.id)
        await scan(service, id)

        for _ in 0..<2 {
            let found = try await photo("A.ARW", service, id)
            let replaced = try XCTUnwrap(found)
            XCTAssertNotEqual(replaced.id, edited.id)
            XCTAssertEqual(replaced.rating, 0)
            XCTAssertFalse(replaced.hasEdits)
            XCTAssertNil(try repository.loadManifest()?.record(for: edited.id))
            await scan(service, id)
        }
    }

    func testAMovedFileKeepsItsEditsAlsoWhenAnotherTakesItsPlace() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        try FileManager.default.moveItem(
            at: root.appendingPathComponent("A.ARW"), to: root.appendingPathComponent("Renamed.ARW")
        )
        try write("A.ARW", 9)
        await scan(service, id)

        try await assertEdited("Renamed.ARW", is: edited.id, service, id)
        let other = try await photo("A.ARW", service, id)
        XCTAssertNotNil(other)
        XCTAssertNotEqual(other?.id, edited.id)
        XCTAssertEqual(other?.rating, 0)
    }

    /// Two files with the same content and different edits, then one is renamed.
    /// The other one is still in place, so the renamed file keeps its own edits.
    func testARenamedDuplicateNeverTakesTheEditsOfTheOther() async throws {
        for isInManifest in [false, true] {
            for name in ["3.ARW", "0.ARW"] {
                let label = "in manifest: \(isInManifest), \(name)"
                try write("1.ARW", 1)
                let service = try makeService()
                let id = try await addLibrary(service)
                await scan(service, id)
                let found = try await photo("1.ARW", service, id)
                let first = try XCTUnwrap(found, label)
                try write("2.ARW", 1)
                var second = first
                second.id = PhotoID()
                second.relativePath = "2.ARW"
                try await service.indexStore.upsert(photo: second)
                try await edit(first, service)
                try await service.saveAdjustments(PhotoAdjustments(exposure: -1), for: second)
                _ = try await service.setRating(1, for: second)
                try repository.write(manifest: LibraryManifest(libraryID: id, photos: isInManifest ? [first, second].map {
                    PhotoRecord(photoID: $0.id, relativePath: $0.relativePath, fingerprint: $0.fingerprint)
                } : []))
                try FileManager.default.moveItem(
                    at: root.appendingPathComponent("2.ARW"), to: root.appendingPathComponent(name)
                )

                for _ in 0..<2 {
                    await scan(service, id)
                    try await assertEdited("1.ARW", is: first.id, service, id, label)
                    let other = try await photo(name, service, id)
                    let renamed = try XCTUnwrap(other, label)
                    XCTAssertEqual(renamed.id, second.id, label)
                    XCTAssertEqual(renamed.rating, 1, label)
                    let exposure = try await service.adjustments(for: renamed).exposure
                    XCTAssertEqual(exposure, -1, label)
                }

                // Also when it gets its old name back.
                try FileManager.default.moveItem(
                    at: root.appendingPathComponent(name), to: root.appendingPathComponent("2.ARW")
                )
                await scan(service, id)
                let restored = try await photo("2.ARW", service, id)
                XCTAssertEqual(restored?.id, second.id, label)
                XCTAssertEqual(restored?.rating, 1, label)
                XCTAssertEqual(restored?.hasEdits, true, label)
                try tearDownWithError()
                try setUpWithError()
            }
        }
    }

    func testTheManifestWinsOverTheIndex() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        let fingerprint = edited.fingerprint
        let known = PhotoID()
        // The same file, already identified by another device.
        try repository.write(manifest: LibraryManifest(libraryID: id, photos: [
            PhotoRecord(photoID: known, relativePath: "A.ARW", fingerprint: fingerprint)
        ]))
        await scan(service, id)
        let found = try await photo("A.ARW", service, id)
        XCTAssertEqual(found?.id, known)
        XCTAssertNil(try repository.loadManifest()?.record(for: edited.id))
    }

    func testADeletedFileLeavesTheAppAndComesBackWithItsEdits() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        try FileManager.default.removeItem(at: root.appendingPathComponent("A.ARW"))
        await scan(service, id)
        let gone = try await photo("A.ARW", service, id)
        XCTAssertNil(gone)

        try write("A.ARW", 1)
        await scan(service, id)
        try await assertEdited("A.ARW", is: edited.id, service, id)
    }

    func testPhotosOfAnotherLibraryAreNotUsed() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        let otherRoot = try makeSubdirectory("Other")
        try write("A.ARW", 1, in: otherRoot)
        let otherID = try await addLibrary(service, at: otherRoot)
        await scan(service, otherID)

        let other = try await photo("A.ARW", service, otherID)
        XCTAssertNotNil(other)
        XCTAssertNotEqual(other?.id, edited.id)
        XCTAssertEqual(other?.rating, 0)
        await scan(service, id)
        try await assertEdited("A.ARW", is: edited.id, service, id)
    }

    func testAVirtualCopyIsNeverRecoveredAsAnOriginal() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        let copy = try await service.createVirtualCopy(of: edited, named: "Copy")
        try? FileManager.default.removeItem(at: repository.manifestURL)
        await scan(service, id)

        let rows = try await service.photos(inLibrary: id).filter { $0.relativePath == "A.ARW" }
        XCTAssertEqual(Set(rows.map(\.id)), [edited.id, copy.id])
        XCTAssertEqual(rows.first { $0.id == copy.id }?.variantOf, edited.id)
        XCTAssertNil(try repository.loadManifest()?.record(for: copy.id))
    }

    /// Earlier versions gave a file another ID after every interrupted scan.
    func testTheIDWithEditsWinsOverALaterOneWithout() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        for offset in [-60.0, 60] {
            try await service.indexStore.upsert(photo: PhotoAsset(
                id: PhotoID(), libraryID: id, relativePath: "A.ARW", fingerprint: edited.fingerprint,
                metadata: RawMetadata(), status: .ready, lastSeenAt: Date().addingTimeInterval(offset)
            ))
        }
        let rows = try await service.indexStore.originalIdentities(inLibrary: id)
        let curation = try await service.indexStore.curationSnapshot(inLibrary: id)
        // What marks the photo as edited: the index, a sidecar, or a rating.
        func chosen(edits: Bool, curation: [PhotoID: PhotoCuration], equalDates: Bool = false) -> [PhotoID] {
            var rows = rows
            for index in rows.indices {
                if !edits { rows[index].hasEdits = false }
                if equalDates { rows[index].lastSeenAt = .distantPast }
            }
            return PhotoLibraryService.recordsMissing(
                from: LibraryManifest(libraryID: id), in: rows.shuffled(), curation: curation, repository: repository
            ).filter { $0.relativePath == "A.ARW" }.map(\.photoID)
        }
        XCTAssertEqual(chosen(edits: false, curation: [:]), [edited.id], "Its sidecar")
        try repository.removeSidecar(for: edited.id)
        XCTAssertEqual(chosen(edits: true, curation: [:]), [edited.id])
        XCTAssertEqual(chosen(edits: false, curation: curation), [edited.id], "Its rating")

        let candidates = rows.filter { $0.relativePath == "A.ARW" }
        XCTAssertEqual(candidates.count, 3)
        XCTAssertEqual(
            chosen(edits: false, curation: [:]), candidates.max { $0.lastSeenAt < $1.lastSeenAt }.map { [$0.photoID] }
        )
        let last = candidates.map(\.photoID).max { $0.description < $1.description }
        for _ in 0..<10 {
            XCTAssertEqual(chosen(edits: false, curation: [:], equalDates: true), last.map { [$0] })
        }
    }

    /// A cancelled scan has already recorded the file that took the photo's
    /// place, but had not reached the new place of the photo itself.
    func testAMovedPhotoIsFoundAfterACancelledScanRecordedItsReplacement() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary()
        try FileManager.default.moveItem(
            at: root.appendingPathComponent("A.ARW"), to: root.appendingPathComponent("Z.ARW")
        )
        try write("A.ARW", 9)
        let replacement = PhotoRecord(
            photoID: PhotoID(), relativePath: "A.ARW",
            fingerprint: try FingerprintCalculator.fingerprint(forFileAt: root.appendingPathComponent("A.ARW"))
        )
        try repository.write(manifest: LibraryManifest(libraryID: id, photos: [replacement]))
        await scan(service, id)
        try await assertEdited("Z.ARW", is: edited.id, service, id)
        let other = try await photo("A.ARW", service, id)
        XCTAssertEqual(other?.id, replacement.photoID)
        XCTAssertEqual(other?.rating, 0)
    }

    func testTheIndexIsUsedWhenBothManifestCopiesOfTheIPadAppAreGone() async throws {
        let (service, id, edited) = try await makeUnfinishedLibrary(withDocumentStore: true)
        let local = FileSidecarRepository(libraryRootURL: temporaryDirectory
            .appendingPathComponent("Support/IndexedLibraryIdentity/\(id.description)", isDirectory: true))
        try FileManager.default.removeItem(at: local.manifestURL)
        await scan(service, id)
        try await assertEdited("A.ARW", is: edited.id, service, id)
        XCTAssertNotNil(try local.loadManifest()?.record(for: edited.id))
    }

    // MARK: - Cost

    func testCostOfRecoveringTwentyThousandPhotos() async throws {
        guard ProcessInfo.processInfo.environment["LUMAHARBOR_IDENTITY_BENCHMARK"] == "1" else {
            throw XCTSkip("Set LUMAHARBOR_IDENTITY_BENCHMARK=1 to run")
        }
        let store = try PhotoIndexStore(databaseURL: temporaryDirectory.appendingPathComponent("index.sqlite"))
        defer { store.close() }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = LibraryFolder(displayName: "Large", rootURL: root)
        try store.upsert(library: folder)
        let photos = (0..<20_000).map { index in
            PhotoAsset(
                id: PhotoID(), libraryID: folder.id, relativePath: "Folder\(index / 500)/IMG_\(index).ARW",
                fingerprint: FileFingerprint(fileSize: 1_024, edgeDigest: "digest-\(index)"),
                metadata: RawMetadata(), status: .ready
            )
        }
        try store.upsert(photos: photos)
        let known = photos.map {
            PhotoRecord(photoID: $0.id, relativePath: $0.relativePath, fingerprint: $0.fingerprint)
        }
        let clock = ContinuousClock()
        for (label, records) in [("all in the manifest", known), ("none in the manifest", [])] {
            let manifest = LibraryManifest(libraryID: folder.id, photos: records)
            for _ in 0..<5 {
                var recovered: [PhotoRecord] = []
                let start = try clock.measure {
                    recovered = PhotoLibraryService.recordsMissing(
                        from: manifest, in: try store.originalIdentities(inLibrary: folder.id),
                        curation: [:], repository: repository
                    )
                }
                XCTAssertEqual(recovered.count, 20_000 - records.count)
                var scan = ScanManifest(manifest, recovered: recovered)
                let files = clock.measure {
                    for record in known {
                        XCTAssertEqual(
                            scan.resolve(relativePath: record.relativePath, fingerprint: record.fingerprint),
                            .unchanged(record.photoID)
                        )
                        scan.upsert(record)
                    }
                }
                let end = clock.measure { XCTAssertEqual(scan.manifestAfterCompleteScan.photos.count, 20_000) }
                scan = ScanManifest(manifest, recovered: recovered)
                let endWithNoneFound = clock.measure { _ = scan.manifestAfterCompleteScan }
                print("IDENTITY \(label): start \(start), files \(files), end \(end), end none found \(endWithNoneFound)")
            }
        }
    }
}
