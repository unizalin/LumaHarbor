import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// A scan works from the manifest it read at its start. Virtual copies made or
/// deleted before it ends must still be right afterwards, also after the index
/// is rebuilt from the drive.
final class VirtualCopyDuringScanTests: TemporaryDirectoryTestCase {
    /// Holds the scan while it reads one photo. The library stays usable.
    private final class HeldDecoder: RawDecoding, @unchecked Sendable {
        let identifier = DecoderIdentifier(kind: "held", version: "test")
        private let lock = NSLock()
        private var hold: (gate: ScanCursorGate, readsBefore: Int)?

        func holdNextScan(afterReads count: Int = 0) -> ScanCursorGate {
            let gate = ScanCursorGate()
            lock.withLock { hold = (gate, count) }
            return gate
        }

        func supportsFile(at url: URL) -> Bool { true }

        func readMetadata(at url: URL) throws -> RawMetadata {
            let gate: ScanCursorGate? = lock.withLock {
                guard let current = hold else { return nil }
                hold = current.readsBefore == 0 ? nil : (current.gate, current.readsBefore - 1)
                return current.readsBefore == 0 ? current.gate : nil
            }
            gate?.enterAndWait(timeout: 30)
            return RawMetadata(pixelWidth: 32, pixelHeight: 24)
        }

        func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
            throw RawDecodingError.cancelled
        }
    }

    /// Holds the document store the first time it looks for one file.
    private final class HeldFileManager: FileManager, @unchecked Sendable {
        private let lock = NSLock()
        private var hold: (path: String, gate: ScanCursorGate)?

        func holdNextLookup(of url: URL) -> ScanCursorGate {
            let gate = ScanCursorGate()
            lock.withLock { hold = (url.path, gate) }
            return gate
        }

        override func fileExists(atPath path: String) -> Bool {
            let gate: ScanCursorGate? = lock.withLock {
                guard let current = hold, current.path == path else { return nil }
                hold = nil
                return current.gate
            }
            gate?.enterAndWait(timeout: 30)
            return super.fileExists(atPath: path)
        }
    }

    private struct Fixture {
        let service: PhotoLibraryService
        let library: LibraryFolder
        let decoder: HeldDecoder
        let repository: FileSidecarRepository
        let local: FileSidecarRepository
        /// Edits the iPad app kept for itself while the source was read-only.
        let localEdits: FileSidecarRepository
    }

    private struct Copy {
        let photo: PhotoAsset
        let exposure: Double
        var id: PhotoID { photo.id }
    }

    private struct Outcome {
        var errors: [LibraryError] = []
        var result: LibraryScanResult?
    }

    /// Two photos. `withDocumentStore` is how the iPad app is set up.
    private func makeFixture(
        withDocumentStore: Bool = false, batchSize: Int = 32, scanned: Bool = true,
        fileManager: FileManager = .default
    ) async throws -> Fixture {
        let root = try makeSubdirectory("Photos-\(UUID().uuidString)")
        for (index, name) in ["A.ARW", "B.ARW"].enumerated() {
            try writeFile(Data(repeating: UInt8(index + 1), count: 64), at: root.appendingPathComponent(name))
        }
        let support = try makeSubdirectory("Support-\(UUID().uuidString)")
        let decoder = HeldDecoder()
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: support),
            decoder: decoder, scanner: FolderScanner(batchSize: batchSize),
            indexedEditStore: withDocumentStore
                ? PhotoDocumentStore(rootURL: support.appendingPathComponent("Store"), fileManager: fileManager) : nil
        )
        let library: LibraryFolder
        do {
            library = try await service.addLibrary(at: root, displayName: nil, sourceKind: .externalFolder)
        } catch LibraryError.bookmark(let error) {
            throw XCTSkip("This host can't create security-scoped bookmarks: \(error)")
        }
        let fixture = Fixture(
            service: service, library: library, decoder: decoder,
            repository: FileSidecarRepository(libraryRootURL: root),
            local: FileSidecarRepository(libraryRootURL: support
                .appendingPathComponent("IndexedLibraryIdentity/\(library.id.description)", isDirectory: true)),
            localEdits: FileSidecarRepository(libraryRootURL: support
                .appendingPathComponent("Store/IndexedEdits", isDirectory: true))
        )
        if scanned {
            let first = await startScan(fixture).value
            XCTAssertEqual(first.result?.indexedCount, 2)
        }
        return fixture
    }

    private func startScan(_ fixture: Fixture) -> Task<Outcome, Never> {
        let (service, id) = (fixture.service, fixture.library.id)
        return Task {
            var outcome = Outcome()
            for await event in service.scan(libraryID: id) {
                if case .failed(let error) = event { outcome.errors.append(error) }
                if case .finished(let result) = event { outcome.result = result }
            }
            return outcome
        }
    }

    /// Runs `change` while the scan has read the manifest but not yet written it.
    @discardableResult
    private func duringScan(
        _ fixture: Fixture, afterReads count: Int = 0, _ change: () async throws -> Void
    ) async throws -> Outcome {
        let gate = fixture.decoder.holdNextScan(afterReads: count)
        let scan = startScan(fixture)
        try await waitUntilHeld(gate)
        do { try await change() } catch {
            gate.open()
            _ = await scan.value
            throw error
        }
        gate.open()
        return await scan.value
    }

    private func waitUntilHeld(_ gate: ScanCursorGate) async throws {
        let deadline = Date().addingTimeInterval(10)
        while gate.enteredCount == 0 {
            guard Date() < deadline else { gate.open(); throw XCTestError(.timeoutWhileWaiting) }
            await Task.yield()
        }
    }

    private func rows(_ fixture: Fixture) async throws -> [PhotoAsset] {
        try await fixture.service.photos(inLibrary: fixture.library.id)
    }

    private func original(_ fixture: Fixture, _ name: String = "A.ARW") async throws -> PhotoAsset {
        let all = try await rows(fixture)
        return try XCTUnwrap(all.first { $0.relativePath == name && $0.variantOf == nil })
    }

    private func recordedCopies(_ repository: FileSidecarRepository) throws -> Set<PhotoID> {
        Set(try XCTUnwrap(repository.loadManifest()).photos.filter { $0.variantOf != nil }.map(\.photoID))
    }

    /// The index is gone, as on another device. Waits for a scan that is
    /// still winding down after its consumer left.
    private func rebuildIndex(_ fixture: Fixture) async throws {
        let deadline = Date().addingTimeInterval(10)
        while true {
            do { try await fixture.service.resetRebuildableLocalData(); break } catch LibraryError.resetRefusedWhileScanning {
                guard Date() < deadline else { throw LibraryError.resetRefusedWhileScanning }
                await Task.yield()
            }
        }
        let empty = try await rows(fixture)
        XCTAssertEqual(empty, [])
        let outcome = await startScan(fixture).value
        XCTAssertEqual(outcome.errors, [])
    }

    /// Exactly these copies exist, before and after a rebuild, with their edits.
    private func assertCopies(
        _ expected: [Copy], _ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        for step in ["before the rebuild", "after the rebuild"] {
            let copies = try await rows(fixture).filter { $0.variantOf != nil }
            XCTAssertEqual(Set(copies.map(\.id)), Set(expected.map(\.id)), step, file: file, line: line)
            XCTAssertEqual(
                try recordedCopies(fixture.repository), Set(expected.map(\.id)), step, file: file, line: line
            )
            for copy in expected {
                guard let found = copies.first(where: { $0.id == copy.id }) else { continue }
                XCTAssertEqual(found.variantOf, copy.photo.variantOf, step, file: file, line: line)
                XCTAssertEqual(found.variantName, copy.photo.variantName, step, file: file, line: line)
                XCTAssertTrue(found.hasEdits, step, file: file, line: line)
                let adjustments = try await fixture.service.adjustments(for: found)
                XCTAssertEqual(adjustments.exposure, copy.exposure, step, file: file, line: line)
            }
            if step == "before the rebuild" { try await rebuildIndex(fixture) }
        }
        let all = try await rows(fixture)
        XCTAssertEqual(all.filter { $0.variantOf == nil }.count, 2, file: file, line: line)
    }

    private func makeCopy(
        of photo: PhotoAsset, named name: String, exposure: Double, _ fixture: Fixture
    ) async throws -> Copy {
        let copy = try await fixture.service.createVirtualCopy(of: photo, named: name)
        try await fixture.service.saveAdjustments(PhotoAdjustments(exposure: exposure), for: copy)
        return Copy(photo: copy, exposure: exposure)
    }

    // MARK: - Created during a scan

    func testCopiesMadeDuringAScanSurviveAnIndexRebuild() async throws {
        for withDocumentStore in [false, true] {
            let fixture = try await makeFixture(withDocumentStore: withDocumentStore)
            let a = try await original(fixture, "A.ARW"), b = try await original(fixture, "B.ARW")
            let earlier = try await makeCopy(of: a, named: "Earlier", exposure: 0.5, fixture)
            var copies = [earlier]

            let outcome = try await duringScan(fixture) {
                let first = try await makeCopy(of: a, named: "First", exposure: 1, fixture)
                copies.append(first)
                copies.append(try await makeCopy(of: b, named: "Second", exposure: 2, fixture))
                copies.append(try await makeCopy(of: first.photo, named: "Nested", exposure: 3, fixture))
            }

            XCTAssertNil(outcome.result?.manifestWriteFailure)
            XCTAssertEqual(outcome.result?.wasCancelled, false)
            if withDocumentStore {
                XCTAssertEqual(try recordedCopies(fixture.local), Set(copies.map(\.id)))
            }
            try await assertCopies(copies, fixture)
        }
    }

    /// The scan has read the old parents already, or has a copy made meanwhile.
    func testDeletingACopyDuringAScanMovesItsCopiesToTheOriginal() async throws {
        for (batchSize, reads) in [(32, 0), (32, 1), (1, 1)] {
            for madeDuringScan in [false, true] {
                let fixture = try await makeFixture(batchSize: batchSize)
                let a = try await original(fixture)
                let middle = try await fixture.service.createVirtualCopy(of: a)
                let second = try await fixture.service.createVirtualCopy(of: middle)
                var nested: PhotoAsset?
                if !madeDuringScan { nested = try await fixture.service.createVirtualCopy(of: second) }
                try await duringScan(fixture, afterReads: reads) {
                    if madeDuringScan { nested = try await fixture.service.createVirtualCopy(of: second) }
                    // `second` still names `middle` as its parent here.
                    try await fixture.service.deleteVirtualCopy(middle)
                    try await fixture.service.deleteVirtualCopy(second)
                }
                let id = try XCTUnwrap(nested?.id)
                let label = "\(batchSize) \(reads) \(madeDuringScan)"
                let copies = try await rows(fixture).filter { $0.variantOf != nil }
                XCTAssertEqual(copies.map(\.id), [id], label)
                XCTAssertEqual(copies.first?.variantOf, a.id, label)
                XCTAssertEqual(try recordedCopies(fixture.repository), [id], label)
                XCTAssertEqual(try fixture.repository.loadManifest()?.record(for: id)?.variantOf, a.id, label)
            }
        }
    }

    /// The original itself is not in `library.json` yet.
    func testACopyOfAPhotoFoundByTheRunningFirstScanSurvives() async throws {
        let fixture = try await makeFixture(batchSize: 1, scanned: false)
        var copies: [Copy] = []
        try await duringScan(fixture, afterReads: 1) {
            let found = try await rows(fixture)
            let photo = try XCTUnwrap(found.first, "The first batch is already shown")
            copies.append(try await makeCopy(of: photo, named: "Copy", exposure: 1, fixture))
        }
        try await assertCopies(copies, fixture)
    }

    func testACopyMadeDuringACancelledScanSurvives() async throws {
        let fixture = try await makeFixture()
        let a = try await original(fixture)
        let gate = fixture.decoder.holdNextScan()
        let scan = startScan(fixture)
        try await waitUntilHeld(gate)
        let copy = try await makeCopy(of: a, named: "Copy", exposure: 1, fixture)
        scan.cancel()
        gate.open()
        _ = await scan.value
        try await rebuildIndex(fixture)
        try await assertCopies([copy], fixture)
    }

    /// The first scan has moved a damaged manifest away, so the copy could not
    /// be recorded on disk, and the second scan starts without knowing it.
    func testACopyMadeDuringAReplacedScanSurvives() async throws {
        let fixture = try await makeFixture(withDocumentStore: true)
        let a = try await original(fixture)
        try Data("{ not json".utf8).write(to: fixture.repository.manifestURL)

        let gate = fixture.decoder.holdNextScan()
        let replaced = startScan(fixture)
        try await waitUntilHeld(gate)
        let copy = try await fixture.service.createVirtualCopy(of: a, named: "Copy")
        XCTAssertNil(try fixture.repository.loadManifest())
        let current = await startScan(fixture).value
        XCTAssertEqual(current.result?.wasCancelled, false)
        gate.open()
        let old = await replaced.value
        XCTAssertEqual(old.result?.wasCancelled, true)

        XCTAssertEqual(try recordedCopies(fixture.repository), [copy.id])
        try await fixture.service.saveAdjustments(PhotoAdjustments(exposure: 1), for: copy)
        try await assertCopies([Copy(photo: copy, exposure: 1)], fixture)
    }

    func testACopyRecordedByAnotherWriterDuringAScanIsKept() async throws {
        let fixture = try await makeFixture()
        let a = try await original(fixture)
        let id = PhotoID()
        try await duringScan(fixture) {
            try fixture.repository.write(sidecar: PhotoSidecar(
                photoID: id, sourceRelativePath: a.relativePath, sourceFingerprint: a.fingerprint,
                decoder: DecoderDescriptor(fixture.decoder.identifier),
                adjustments: PhotoAdjustments(exposure: 1), variantOf: a.id
            ))
            var manifest = try XCTUnwrap(fixture.repository.loadManifest())
            manifest.upsert(PhotoRecord(
                photoID: id, relativePath: a.relativePath, fingerprint: a.fingerprint, variantOf: a.id
            ))
            try fixture.repository.write(manifest: manifest)
        }
        XCTAssertEqual(try recordedCopies(fixture.repository), [id])
        try await rebuildIndex(fixture)
        let all = try await rows(fixture)
        XCTAssertEqual(all.first { $0.id == id }?.hasEdits, true)
    }

    // MARK: - Deleted during a scan

    func testACopyDeletedDuringAScanStaysDeleted() async throws {
        for withDocumentStore in [false, true] {
            // Before the scan reads any photo, and after it has read one of two.
            for reads in [0, 1] {
                let fixture = try await makeFixture(withDocumentStore: withDocumentStore)
                let a = try await original(fixture, "A.ARW"), b = try await original(fixture, "B.ARW")
                let kept = try await makeCopy(of: a, named: "Kept", exposure: 1, fixture)
                let copies = [
                    try await makeCopy(of: a, named: "Gone A", exposure: 2, fixture),
                    try await makeCopy(of: b, named: "Gone B", exposure: 2, fixture)
                ]
                // A rated copy could get its sidecar back from the index.
                for copy in copies { try await fixture.service.setRating(4, for: copy.photo) }

                try await duringScan(fixture, afterReads: reads) {
                    for copy in copies { try await fixture.service.deleteVirtualCopy(copy.photo) }
                    let brief = try await makeCopy(of: b, named: "Brief", exposure: 2, fixture)
                    try await fixture.service.deleteVirtualCopy(brief.photo)
                }

                XCTAssertEqual(Set(try fixture.repository.storedSidecarIDs()).intersection(copies.map(\.id)), [])
                if withDocumentStore { XCTAssertEqual(try recordedCopies(fixture.local), [kept.id]) }
                try await assertCopies([kept], fixture)
            }
        }
    }

    /// Newer edits in the app's own folder, which a scan moves to the source.
    private func keepLocalEdits(of copy: Copy, _ fixture: Fixture) throws {
        var sidecar = try XCTUnwrap(fixture.repository.loadSidecar(for: copy.id))
        sidecar.modifiedAt = Date().addingTimeInterval(60)
        try FileManager.default.createDirectory(
            at: fixture.localEdits.libraryRootURL, withIntermediateDirectories: true
        )
        try fixture.localEdits.write(sidecar: sidecar)
    }

    func testLocalEditsDoNotBringADeletedCopyBack() async throws {
        let fixture = try await makeFixture(withDocumentStore: true)
        var copies: [Copy] = []
        for name in ["A.ARW", "B.ARW"] {
            let photo = try await original(fixture, name)
            copies.append(try await makeCopy(of: photo, named: name, exposure: 1, fixture))
        }
        for copy in copies { try keepLocalEdits(of: copy, fixture) }

        try await duringScan(fixture, afterReads: 1) {
            for copy in copies { try await fixture.service.deleteVirtualCopy(copy.photo) }
        }

        XCTAssertEqual(try fixture.repository.storedSidecarIDs(), [])
        try await assertCopies([], fixture)
    }

    /// Here the document store is already working on the copy.
    func testACopyDeletedWhileItsLocalEditsAreMovedStaysDeleted() async throws {
        let fileManager = HeldFileManager()
        let fixture = try await makeFixture(withDocumentStore: true, fileManager: fileManager)
        let copy = try await makeCopy(of: try await original(fixture), named: "Copy", exposure: 1, fixture)
        try keepLocalEdits(of: copy, fixture)

        let gate = fileManager.holdNextLookup(of: fixture.localEdits.sidecarURL(for: copy.id))
        let scan = startScan(fixture)
        try await waitUntilHeld(gate)
        try await fixture.service.deleteVirtualCopy(copy.photo)
        gate.open()
        _ = await scan.value

        XCTAssertEqual(try fixture.repository.storedSidecarIDs(), [])
        try await assertCopies([], fixture)
    }

    // MARK: - Scans that end without writing

    /// Replaces the held scan with one whose consumer has already left.
    private func replaceWithAScanThatNeverStarts(_ fixture: Fixture) async {
        let channel = AcknowledgedAsyncChannel<LibraryScanEvent>()
        await channel.cancel()
        await fixture.service.performScan(libraryID: fixture.library.id, emitter: channel)
    }

    func testCopyChangesWaitForAScanThatWritesTheManifest() async throws {
        let fixture = try await makeFixture(withDocumentStore: true)
        let a = try await original(fixture)
        try Data("{ not json".utf8).write(to: fixture.repository.manifestURL)

        var first: PhotoAsset?, later: PhotoAsset?
        let replaced = try await duringScan(fixture) {
            first = try await fixture.service.createVirtualCopy(of: a, named: "First")
            await replaceWithAScanThatNeverStarts(fixture)
        }
        XCTAssertEqual(replaced.result?.wasCancelled, true)
        XCTAssertNil(try fixture.repository.loadManifest(), "Neither scan wrote it")

        // No scan is running now, and there is still no file to record a copy in.
        later = try await fixture.service.createVirtualCopy(of: a, named: "Later")
        let brief = try await fixture.service.createVirtualCopy(of: a, named: "Brief")
        try await fixture.service.deleteVirtualCopy(brief)

        try await rebuildIndex(fixture)
        var copies: [Copy] = []
        for photo in [try XCTUnwrap(first), try XCTUnwrap(later)] {
            try await fixture.service.saveAdjustments(PhotoAdjustments(exposure: 1), for: photo)
            copies.append(Copy(photo: photo, exposure: 1))
        }
        try await assertCopies(copies, fixture)
    }

    /// The deletion reached the disk, so nothing is left to repeat. A copy the
    /// user then restores from a backup is not deleted a second time.
    func testAFinishedDeletionIsNotRepeatedByALaterScan() async throws {
        let fixture = try await makeFixture()
        let copy = try await makeCopy(of: try await original(fixture), named: "Copy", exposure: 1, fixture)
        let manifest = try XCTUnwrap(fixture.repository.loadManifest())
        let sidecar = try XCTUnwrap(fixture.repository.loadSidecar(for: copy.id))
        try await duringScan(fixture) {
            try await fixture.service.deleteVirtualCopy(copy.photo)
            await replaceWithAScanThatNeverStarts(fixture)
        }

        try fixture.repository.write(sidecar: sidecar)
        try fixture.repository.write(manifest: manifest)
        let outcome = await startScan(fixture).value
        XCTAssertEqual(outcome.result?.wasCancelled, false)
        try await assertCopies([copy], fixture)
    }

    /// The document store can publish a copy without its name.
    func testANamelessRecordOnDiskDoesNotReplaceTheNameOfANewCopy() async throws {
        let fixture = try await makeFixture()
        let a = try await original(fixture)
        var copies: [Copy] = []
        try await duringScan(fixture) {
            let copy = try await makeCopy(of: a, named: "Copy", exposure: 1, fixture)
            copies = [copy]
            var manifest = try XCTUnwrap(fixture.repository.loadManifest())
            manifest.upsert(PhotoRecord(
                photoID: copy.id, relativePath: a.relativePath, fingerprint: a.fingerprint, variantOf: a.id
            ))
            try fixture.repository.write(manifest: manifest)
        }
        try await assertCopies(copies, fixture)
    }

    /// The first scan is inside the document store while the copy is deleted
    /// and another scan starts and ends. It must not bring the copy back.
    func testAReplacedScanDoesNotBringADeletedCopyBack() async throws {
        for secondScanCompletes in [false, true] {
            let fileManager = HeldFileManager()
            let fixture = try await makeFixture(withDocumentStore: true, fileManager: fileManager)
            let copy = try await makeCopy(of: try await original(fixture), named: "Copy", exposure: 1, fixture)
            try keepLocalEdits(of: copy, fixture)

            let gate = fileManager.holdNextLookup(of: fixture.localEdits.sidecarURL(for: copy.id))
            let replaced = startScan(fixture)
            try await waitUntilHeld(gate)
            try await fixture.service.deleteVirtualCopy(copy.photo)
            if secondScanCompletes {
                // Without photos the second scan does not wait for the store.
                let root = fixture.repository.libraryRootURL
                let away = try makeSubdirectory("Away-\(UUID().uuidString)")
                for name in ["A.ARW", "B.ARW"] {
                    try FileManager.default.moveItem(
                        at: root.appendingPathComponent(name), to: away.appendingPathComponent(name)
                    )
                }
                let second = await startScan(fixture).value
                XCTAssertEqual(second.result?.wasCancelled, false)
                for name in ["A.ARW", "B.ARW"] {
                    try FileManager.default.moveItem(
                        at: away.appendingPathComponent(name), to: root.appendingPathComponent(name)
                    )
                }
            } else {
                await replaceWithAScanThatNeverStarts(fixture)
            }
            gate.open()
            let old = await replaced.value
            XCTAssertEqual(old.result?.wasCancelled, true)

            XCTAssertEqual(try fixture.repository.storedSidecarIDs(), [], "completes: \(secondScanCompletes)")
            XCTAssertEqual(try recordedCopies(fixture.repository), [], "completes: \(secondScanCompletes)")
            _ = await startScan(fixture).value
            try await assertCopies([], fixture)
        }
    }

    /// One copy waits for a scan. Meanwhile the manifest is there again.
    func testAWaitingListKeepsNamesAndForgetsFinishedDeletions() async throws {
        let fixture = try await makeFixture()
        let a = try await original(fixture)
        let restored = try await makeCopy(of: a, named: "Restored", exposure: 1, fixture)
        let sidecar = try XCTUnwrap(fixture.repository.loadSidecar(for: restored.id))
        let manifest = try XCTUnwrap(fixture.repository.loadManifest())
        var waiting: Copy?, nameless: Copy?
        try await duringScan(fixture) {
            try FileManager.default.removeItem(at: fixture.repository.manifestURL)
            waiting = try await makeCopy(of: a, named: "Waiting", exposure: 2, fixture)
            nameless = try await makeCopy(of: a, named: "Named", exposure: 3, fixture)
            var published = manifest
            published.upsert(PhotoRecord(
                photoID: try XCTUnwrap(nameless).id, relativePath: a.relativePath,
                fingerprint: a.fingerprint, variantOf: a.id
            ))
            try fixture.repository.write(manifest: published)
            await replaceWithAScanThatNeverStarts(fixture)
        }

        try await fixture.service.deleteVirtualCopy(restored.photo)
        try fixture.repository.write(sidecar: sidecar)
        var backup = try XCTUnwrap(fixture.repository.loadManifest())
        backup.upsert(try XCTUnwrap(manifest.record(for: restored.id)))
        try fixture.repository.write(manifest: backup)

        _ = await startScan(fixture).value
        try await assertCopies([restored, try XCTUnwrap(waiting), try XCTUnwrap(nameless)], fixture)
    }

    /// Editing it again after it was restored from a backup must work.
    func testTheDocumentStoreOnlyRefusesACopyThatIsStillDeleted() async throws {
        let fixture = try await makeFixture(withDocumentStore: true)
        let copy = try await makeCopy(of: try await original(fixture), named: "Copy", exposure: 1, fixture)
        let sidecar = try XCTUnwrap(fixture.repository.loadSidecar(for: copy.id))
        try await fixture.service.deleteVirtualCopy(copy.photo)
        do {
            try await fixture.service.saveAdjustments(PhotoAdjustments(exposure: 2), for: copy.photo)
            XCTFail("A late save must not bring the copy back")
        } catch {}
        XCTAssertEqual(try fixture.repository.storedSidecarIDs(), [])

        try fixture.repository.write(sidecar: sidecar)
        try await fixture.service.saveAdjustments(PhotoAdjustments(exposure: 2), for: copy.photo)
        XCTAssertEqual(try fixture.repository.loadSidecar(for: copy.id)?.adjustments.exposure, 2)
    }

    // MARK: - The manifest changes in another way during the scan

    func testANewerOrUnreadableManifestIsNotReplacedAtTheEndOfAScan() async throws {
        for makesNewer in [true, false] {
            if !makesNewer { try XCTSkipUnless(canSimulateReadOnlyDirectory, "Test must not run as root") }
            let fixture = try await makeFixture()
            let a = try await original(fixture)
            let url = fixture.repository.manifestURL
            var expected = Data()
            let outcome = try await duringScan(fixture) {
                _ = try await fixture.service.createVirtualCopy(of: a, named: "Copy")
                if makesNewer {
                    var object = try XCTUnwrap(
                        JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
                    )
                    object["schemaVersion"] = LibraryManifest.currentSchemaVersion + 1
                    try JSONSerialization.data(withJSONObject: object).write(to: url)
                }
                expected = try Data(contentsOf: url)
                if !makesNewer { try setPosixPermissions(0, at: url) }
            }
            if !makesNewer { try setPosixPermissions(0o644, at: url) }
            XCTAssertNotNil(outcome.result?.manifestWriteFailure)
            XCTAssertEqual(try Data(contentsOf: url), expected)
        }
    }

    func testACopySurvivesWhenTheManifestIsDamagedDuringTheScan() async throws {
        let fixture = try await makeFixture()
        let a = try await original(fixture)
        var copies: [Copy] = []
        try await duringScan(fixture) {
            copies.append(try await makeCopy(of: a, named: "Copy", exposure: 1, fixture))
            try Data("{ not json".utf8).write(to: fixture.repository.manifestURL)
        }
        try await assertCopies(copies, fixture)
    }

    /// For example the rest of a rating given to several photos.
    func testALateChangeDoesNotBringADeletedCopyBack() async throws {
        for withDocumentStore in [false, true] {
            let fixture = try await makeFixture(withDocumentStore: withDocumentStore)
            let service = fixture.service
            let copy = try await makeCopy(of: try await original(fixture), named: "Copy", exposure: 1, fixture)
            let photo = copy.photo
            let file = fixture.repository.sidecarURL(for: copy.id)
            let saved = try Data(contentsOf: file)
            let changes: [(String, @Sendable () async throws -> Void)] = [
                ("rating", { try await service.setRating(4, for: photo) }),
                ("flag", { try await service.setFlag(.pick, for: photo) }),
                ("keywords", { try await service.setKeywords(["Sea"], for: photo) }),
                ("edit", { try await service.saveAdjustments(PhotoAdjustments(exposure: 2), for: photo) }),
                ("snapshots", {
                    try await service.saveSnapshots([EditSnapshot(name: "S", adjustments: .neutral)], for: photo)
                }),
            ]
            try await service.deleteVirtualCopy(photo)
            for (name, change) in changes {
                do {
                    try await change()
                    XCTFail("\(name) of a deleted copy was accepted, store: \(withDocumentStore)")
                } catch {}
                XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "\(name) \(withDocumentStore)")
                try? FileManager.default.removeItem(at: file)
            }
            try await assertCopies([], fixture)

            // A file that is there again was restored, for example from a backup.
            try saved.write(to: file)
            for (_, change) in changes { try await change() }
            let restored = try XCTUnwrap(fixture.repository.loadSidecar(for: copy.id))
            XCTAssertEqual(restored.curation.rating, 4)
            XCTAssertEqual(restored.adjustments.exposure, 2)
        }
    }
}
