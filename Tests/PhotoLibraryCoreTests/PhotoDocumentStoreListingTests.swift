import Foundation
import os
import XCTest
@testable import PhotoLibraryCore
import RawProcessingCore

/// Task 4: `PhotoDocumentStore.committedDocuments()` and
/// `PhotoLibraryService.refreshAppStorageProjection(from:)`.
final class PhotoDocumentStoreListingTests: TemporaryDirectoryTestCase {

    // MARK: - Fixtures

    @discardableResult
    private func makeSourceFile(
        named name: String = "fixture.ARW",
        byteCount: Int = 4_096,
        pattern: UInt8 = 0x5A
    ) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent(name)
        try Data(repeating: pattern, count: byteCount).write(to: url)
        return url
    }

    private func makeStore(subdirectory: String = "Store") -> (store: PhotoDocumentStore, rootURL: URL) {
        let rootURL = temporaryDirectory.appendingPathComponent(subdirectory, isDirectory: true)
        return (PhotoDocumentStore(rootURL: rootURL), rootURL)
    }

    private func writeCorruptRecord(id: UUID, at rootURL: URL) throws {
        let recordURL = rootURL.appendingPathComponent("Records/\(id.uuidString).json")
        try FileManager.default.createDirectory(
            at: recordURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("not valid json {".utf8).write(to: recordURL)
    }

    private func recordJSON(id: UUID, rootURL: URL) throws -> [String: Any]? {
        let recordURL = rootURL.appendingPathComponent("Records/\(id.uuidString).json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: recordURL)) as? [String: Any]
    }

    // MARK: - committedDocuments()

    /// The exact scenario the Task 4 plan calls for: one committed App
    /// copy, one committed in-place record, one still-`.pending` record,
    /// and one corrupt record file. Only the two committed, readable
    /// records come back, in stable UUID order; the corrupt one is
    /// reported separately; the pending one is neither promoted nor
    /// deleted.
    func testCommittedDocumentsReturnsOnlyCommittedReadableRecordsInStableUUIDOrder() async throws {
        let (store, rootURL) = makeStore()

        let appCopySource = try makeSourceFile(named: "copy-source.ARW", pattern: 0xAA)
        let appCopyCreation = try await store.importCopy(of: appCopySource, bookmarkData: nil)
        await store.finalizeCreation(appCopyCreation)

        let inPlaceSource = try makeSourceFile(named: "in-place-source.ARW", pattern: 0xBB)
        let inPlaceCreation = try await store.openInPlace(inPlaceSource, bookmarkData: nil)
        await store.finalizeCreation(inPlaceCreation)

        // Left `.pending` on purpose -- never finalized.
        let pendingSource = try makeSourceFile(named: "pending-source.ARW", pattern: 0xCC)
        let pendingCreation = try await store.importCopy(of: pendingSource, bookmarkData: nil)

        let corruptID = UUID()
        try writeCorruptRecord(id: corruptID, at: rootURL)

        let listing = try await store.committedDocuments()

        let committedIDs = Set(listing.documents.map(\.id))
        XCTAssertEqual(committedIDs, [appCopyCreation.document.id, inPlaceCreation.document.id])
        XCTAssertEqual(
            listing.documents.map(\.id.uuidString),
            listing.documents.map(\.id.uuidString).sorted(),
            "committedDocuments() must return documents in stable ascending UUID order"
        )
        XCTAssertFalse(
            listing.documents.contains { $0.id == pendingCreation.document.id },
            "a still-pending record must never appear among committed documents"
        )

        XCTAssertEqual(Array(listing.failures.keys), [corruptID], "the corrupt record must be reported, and only it")
        XCTAssertNotNil(listing.failures[corruptID])
        XCTAssertNil(listing.failures[pendingCreation.document.id], "a pending record is skipped, not reported as a failure")

        // The pending record's data itself is untouched: still on disk,
        // still `.pending` -- neither promoted nor deleted by this listing.
        let pendingJSON = try recordJSON(id: pendingCreation.document.id, rootURL: rootURL)
        XCTAssertEqual(pendingJSON?["lifecycleState"] as? String, "pending")
        let documentsDirectory = rootURL.appendingPathComponent("Documents")
            .appendingPathComponent(pendingCreation.document.id.uuidString)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: documentsDirectory.path),
            "a pending app-copy's working file must not be deleted by committedDocuments()"
        )
    }

    /// Calling `committedDocuments()` is a pure read -- doing it (even
    /// repeatedly) must never itself change a pending record's state.
    func testCommittedDocumentsNeverPromotesOrDeletesAPendingRecordAcrossRepeatedCalls() async throws {
        let (store, rootURL) = makeStore()
        let source = try makeSourceFile()
        let pendingCreation = try await store.openInPlace(source, bookmarkData: nil)

        _ = try await store.committedDocuments()
        _ = try await store.committedDocuments()
        let listing = try await store.committedDocuments()

        XCTAssertTrue(listing.documents.isEmpty)
        XCTAssertTrue(listing.failures.isEmpty)
        let pendingJSON = try recordJSON(id: pendingCreation.document.id, rootURL: rootURL)
        XCTAssertEqual(pendingJSON?["lifecycleState"] as? String, "pending")
    }

    /// A committed App-copy record whose working file has since gone
    /// missing (disk corruption, manual tampering) must be reported as a
    /// failure, not silently dropped and not silently listed as if it were
    /// still readable.
    func testCommittedDocumentsReportsAMissingWorkingFileAsAFailureNotADocument() async throws {
        let (store, rootURL) = makeStore()
        let source = try makeSourceFile()
        let creation = try await store.importCopy(of: source, bookmarkData: nil)
        await store.finalizeCreation(creation)

        let copyDirectory = rootURL.appendingPathComponent("Documents")
            .appendingPathComponent(creation.document.id.uuidString)
        try FileManager.default.removeItem(at: copyDirectory)

        let listing = try await store.committedDocuments()

        XCTAssertTrue(listing.documents.isEmpty, "a document whose working file is gone must not be listed as readable")
        XCTAssertNotNil(listing.failures[creation.document.id])
    }

    /// A store with no `Records/` directory yet (nothing has ever been
    /// created) must report an empty listing, not throw.
    func testCommittedDocumentsReturnsEmptyBeforeAnythingHasEverBeenCreated() async throws {
        let (store, _) = makeStore()
        let listing = try await store.committedDocuments()
        XCTAssertTrue(listing.documents.isEmpty)
        XCTAssertTrue(listing.failures.isEmpty)
    }

    // MARK: - PhotoLibraryService.refreshAppStorageProjection(from:)

    private func makeService(subdirectory: String = "AppSupport") throws -> PhotoLibraryService {
        try PhotoLibraryService(locations: ApplicationSupportLocations(baseURL: try makeSubdirectory(subdirectory)))
    }

    private func makeDocument(storageMode: PhotoDocumentStorageMode, workingURL: URL) -> PhotoDocument {
        let fingerprint = FileFingerprint(fileSize: 1_024, edgeDigest: UUID().uuidString)
        return PhotoDocument(
            storageMode: storageMode,
            workingURL: workingURL,
            sourceURL: workingURL,
            sourceBookmarkData: nil,
            sourceFingerprint: fingerprint,
            workingFingerprint: fingerprint
        )
    }

    func testAppCopyColorAndRatingSurviveLibraryRebuild() async throws {
        let (store, _) = makeStore()
        let source = try makeSourceFile(named: "selected.ARW")
        let creation = try await store.importCopy(of: source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let document = creation.document

        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("CullingIndex")),
            indexedEditStore: store
        )

        // The editor can label a newly opened App copy before projection.
        try await service.setColorLabel(.purple, forDocumentID: document.id)
        let savedLabel = try await service.colorLabel(forDocumentID: document.id)
        XCTAssertEqual(savedLabel, .purple)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.deletingPathExtension().appendingPathExtension("xmp").path))

        try await service.refreshAppStorageProjection(from: [document])
        let index = await service.indexStore
        let photo = try XCTUnwrap(index.photo(id: PhotoID(document.id)))
        XCTAssertEqual(photo.colorLabel, .purple)
        try await service.setRating(4, for: photo)

        let rebuilt = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("RebuiltCullingIndex")),
            indexedEditStore: store
        )
        try await rebuilt.refreshAppStorageProjection(from: [document])
        let after = await rebuilt.indexStore
        XCTAssertEqual(try after.photo(id: photo.id)?.colorLabel, .purple)
        XCTAssertEqual(try after.photo(id: photo.id)?.rating, 4)
    }

    func testAppCopyEditedMarkSurvivesRefreshAndLibraryRebuild() async throws {
        let (store, _) = makeStore()
        let creation = try await store.importCopy(of: try makeSourceFile(named: "edited.ARW"), bookmarkData: nil)
        await store.finalizeCreation(creation)
        let document = creation.document
        let id = PhotoID(document.id)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("EditedIndex")),
            indexedEditStore: store
        )
        try await service.refreshAppStorageProjection(from: [document])
        let index = await service.indexStore
        XCTAssertEqual(try index.photo(id: id)?.hasEdits, false)

        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1
        try await store.saveAdjustments(adjustments, documentID: document.id)
        await service.projectDocumentEditState(adjustments, for: id)
        try await service.refreshAppStorageProjection(from: [document])
        let edited = try XCTUnwrap(index.photo(id: id))
        XCTAssertTrue(edited.hasEdits)
        let editedAt = try XCTUnwrap(edited.lastEditAt)
        XCTAssertEqual(editedAt.timeIntervalSinceNow, 0, accuracy: 60)

        // A rating is not an edit: it keeps the date.
        try await service.setRating(3, for: edited)
        try await service.refreshAppStorageProjection(from: [document])
        XCTAssertEqual(try index.photo(id: id)?.rating, 3)
        XCTAssertEqual(try index.photo(id: id)?.lastEditAt, editedAt)

        let rebuilt = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("RebuiltEditedIndex")),
            indexedEditStore: store
        )
        try await rebuilt.refreshAppStorageProjection(from: [document])
        let after = await rebuilt.indexStore
        XCTAssertEqual(try after.photo(id: id)?.hasEdits, true)
        XCTAssertEqual(try after.photo(id: id)?.lastEditAt, editedAt)

        // Back to neutral: no mark and no date.
        try await store.saveAdjustments(.neutral, documentID: document.id)
        try await rebuilt.refreshAppStorageProjection(from: [document])
        XCTAssertEqual(try after.photo(id: id)?.hasEdits, false)
        XCTAssertNil(try after.photo(id: id)?.lastEditAt)
    }

    func testARefreshThatChangesTheEditOrderMakesTheListOutOfDate() async throws {
        let (store, _) = makeStore()
        let documents = [
            try await importAppCopy(named: "one.ARW", into: store),
            try await importAppCopy(named: "two.ARW", into: store)
        ]
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1
        for document in documents { try await store.saveAdjustments(adjustments, documentID: document.id) }
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("EditOrderIndex")),
            indexedEditStore: store
        )
        try await service.refreshAppStorageProjection(from: documents)
        let index = await service.indexStore
        let edited = LibraryQuery(scope: .recentlyEdited, sort: .captureDateDescending)
        let order = try index.page(matching: edited, after: nil, limit: 10).photos.map(\.id)
        XCTAssertEqual(order.count, 2)

        // Other dates in the same order show the same list.
        for (id, age) in zip(order, [100.0, 200]) {
            try index.setEditState(for: id, hasEdits: true, lastEditAt: Date(timeIntervalSinceNow: -age))
        }
        let sameOrder = try await service.refreshAppStorageProjection(from: documents)
        XCTAssertFalse(sameOrder)

        for (id, age) in zip(order, [200.0, 100]) {
            try index.setEditState(for: id, hasEdits: true, lastEditAt: Date(timeIntervalSinceNow: -age))
        }
        let otherOrder = try await service.refreshAppStorageProjection(from: documents)
        XCTAssertTrue(otherOrder)
        XCTAssertEqual(try index.page(matching: edited, after: nil, limit: 10).photos.map(\.id), order)
    }

    /// "Recently edited" also shows the photos of folders.
    func testARefreshThatMovesAnEditPastAFolderPhotoMakesTheListOutOfDate() async throws {
        let (store, _) = makeStore()
        let document = try await importAppCopy(named: "copy.ARW", into: store)
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1
        try await store.saveAdjustments(adjustments, documentID: document.id)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("MixedEditIndex")),
            indexedEditStore: store
        )
        try await service.refreshAppStorageProjection(from: [document])
        let index = await service.indexStore
        let id = PhotoID(document.id)
        let savedAt = try XCTUnwrap(index.photo(id: id)?.lastEditAt)

        let folder = LibraryFolder(displayName: "Folder", rootURL: try makeSubdirectory("Folder"))
        try index.upsert(library: folder)
        let other = PhotoAsset.stub(libraryID: folder.id, relativePath: "other.ARW", fingerprint: .stub("other"))
        try index.upsert(photo: other)

        for (age, isOutOfDate) in [(150.0, true), (250, false)] {
            try index.setEditState(for: other.id, hasEdits: true, lastEditAt: savedAt.addingTimeInterval(-age))
            try index.setEditState(for: id, hasEdits: true, lastEditAt: savedAt.addingTimeInterval(-200))
            let changed = try await service.refreshAppStorageProjection(from: [document])
            XCTAssertEqual(changed, isOutOfDate, "\(age)")
            XCTAssertEqual(try index.photo(id: id)?.lastEditAt, savedAt)
        }
    }

    func testAppCopyKeepsItsEditedMarkWhileTheEditFileCannotBeRead() async throws {
        let (store, root) = makeStore()
        let creation = try await store.importCopy(of: try makeSourceFile(named: "damaged.ARW"), bookmarkData: nil)
        await store.finalizeCreation(creation)
        let document = creation.document
        let id = PhotoID(document.id)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("DamagedIndex")),
            indexedEditStore: store
        )
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1
        try await store.saveAdjustments(adjustments, documentID: document.id)
        try await service.refreshAppStorageProjection(from: [document])
        let index = await service.indexStore
        let editedAt = try XCTUnwrap(index.photo(id: id)?.lastEditAt)

        let sidecars = root.appendingPathComponent("Sidecars/\(document.id.uuidString)", isDirectory: true)
        let files = FileManager.default.enumerator(at: sidecars, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "json" } ?? []
        XCTAssertEqual(files.count, 1)
        try await service.setRating(4, for: try XCTUnwrap(index.photo(id: id)))
        try await service.setKeywords(["Harbor"], for: try XCTUnwrap(index.photo(id: id)))
        let damaged = Data("{ damaged".utf8)
        try damaged.write(to: try XCTUnwrap(files.first))

        try await service.refreshAppStorageProjection(from: [document])
        XCTAssertEqual(try index.photo(id: id)?.hasEdits, true)
        XCTAssertEqual(try index.photo(id: id)?.lastEditAt, editedAt)
        let kept = try XCTUnwrap(index.photo(id: id))
        XCTAssertEqual(kept.rating, 4)
        XCTAssertEqual(kept.keywords.map(\.displayValue), ["Harbor"])
        do {
            try await service.setFlag(.reject, for: kept)
            XCTFail("a flag must not replace edits that cannot be read")
        } catch {}
        XCTAssertEqual(try index.photo(id: id)?.flag, PhotoFlag.none)
        // Reading for the mark never moves or changes the file.
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(files.first)), damaged)
    }

    /// Answers with one capture date, and can hold its first read.
    private final class DatedDecoder: RawDecoding, @unchecked Sendable {
        let identifier = DecoderIdentifier(kind: "dated", version: "test")
        static let captureDate = Date(timeIntervalSince1970: 1_700_000_000)
        private let lock = NSLock()
        private var reads = 0
        private var isFailing = false
        let firstReadStarted = DispatchSemaphore(value: 0)
        let firstReadMayEnd: DispatchSemaphore?

        init(holdsFirstRead: Bool = false) { firstReadMayEnd = holdsFirstRead ? DispatchSemaphore(value: 0) : nil }

        var readCount: Int { lock.withLock { reads } }
        func setFailing(_ failing: Bool) { lock.withLock { isFailing = failing } }
        func supportsFile(at url: URL) -> Bool { true }

        func readMetadata(at url: URL) throws -> RawMetadata {
            let (isFirst, fails) = lock.withLock { reads += 1; return (reads == 1, isFailing) }
            if isFirst, let firstReadMayEnd {
                firstReadStarted.signal()
                firstReadMayEnd.wait()
            }
            if fails { throw RawDecodingError.unsupportedFormat(path: url.path) }
            return RawMetadata(pixelWidth: 60, pixelHeight: 40, captureDate: Self.captureDate, cameraModel: "Test Camera")
        }

        func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
            throw RawDecodingError.unsupportedFormat(path: request.url.path)
        }
    }

    private func waitForFirstRead(of decoder: DatedDecoder) async -> DispatchTimeoutResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: decoder.firstReadStarted.wait(timeout: .now() + 5))
            }
        }
    }

    private func importAppCopy(named name: String, into store: PhotoDocumentStore) async throws -> PhotoDocument {
        let creation = try await store.importCopy(of: try makeSourceFile(named: name), bookmarkData: nil)
        await store.finalizeCreation(creation)
        return creation.document
    }

    func testAppCopyGetsItsPhotoDetailsFromTheFileOnce() async throws {
        let (store, _) = makeStore()
        let document = try await importAppCopy(named: "dated.ARW", into: store)
        let id = PhotoID(document.id)
        let decoder = DatedDecoder()
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("DatedIndex")),
            decoder: decoder, indexedEditStore: store
        )
        let index = await service.indexStore

        // A file whose details cannot be read is still listed, and tried again.
        decoder.setFailing(true)
        let added = try await service.refreshAppStorageProjection(from: [document])
        XCTAssertTrue(added)
        XCTAssertEqual(try index.photo(id: id)?.status, .ready)
        XCTAssertNil(try index.photo(id: id)?.metadata.captureDate)
        decoder.setFailing(false)

        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1
        try await store.saveAdjustments(adjustments, documentID: document.id)
        let dated = try await service.refreshAppStorageProjection(from: [document])
        XCTAssertTrue(dated)
        let photo = try XCTUnwrap(index.photo(id: id))
        XCTAssertEqual(photo.metadata.captureDate, DatedDecoder.captureDate)
        XCTAssertEqual(photo.metadata.cameraModel, "Test Camera")
        XCTAssertTrue(photo.hasEdits)
        XCTAssertEqual(decoder.readCount, 2)

        let unchanged = try await service.refreshAppStorageProjection(from: [document])
        XCTAssertFalse(unchanged)
        XCTAssertEqual(try index.photo(id: id)?.metadata, photo.metadata)
        XCTAssertEqual(decoder.readCount, 2)
    }

    func testAnOlderAppCopyRefreshNeverRemovesAPhotoOfANewerOne() async throws {
        let (store, _) = makeStore()
        let first = try await importAppCopy(named: "first.ARW", into: store)
        let second = try await importAppCopy(named: "second.ARW", into: store)
        let decoder = DatedDecoder(holdsFirstRead: true)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("OverlapIndex")),
            decoder: decoder, indexedEditStore: store
        )
        let older = Task { try await service.refreshAppStorageProjection(from: [first]) }
        let started = await waitForFirstRead(of: decoder)
        defer { decoder.firstReadMayEnd?.signal() }
        XCTAssertEqual(started, .success)
        try await service.refreshAppStorageProjection(from: [first, second])
        decoder.firstReadMayEnd?.signal()
        _ = try await older.value

        let photos = try await service.photos(inLibrary: .appStorage)
        XCTAssertEqual(Set(photos.map(\.id)), [PhotoID(first.id), PhotoID(second.id)])
        XCTAssertEqual(photos.map(\.metadata.captureDate), [DatedDecoder.captureDate, DatedDecoder.captureDate])
    }

    func testOverlappingAppCopyRefreshesReadAndProjectOneAfterAnother() async throws {
        let (store, _) = makeStore()
        let first = try await importAppCopy(named: "early.ARW", into: store)
        let second = try await importAppCopy(named: "late.ARW", into: store)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("DelayedIndex")), indexedEditStore: store
        )
        let started = expectation(description: "the older call is reading its list")
        let olderHasEnded = OSAllocatedUnfairLock(initialState: false)
        let (answers, answer) = AsyncStream.makeStream(of: Void.self)
        let older = Task {
            try await service.refreshAppStorageProjection {
                started.fulfill()
                for await _ in answers { break }
                olderHasEnded.withLock { $0 = true }
                return [first]
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let newer = Task {
            try await service.refreshAppStorageProjection {
                XCTAssertTrue(olderHasEnded.withLock { $0 }, "the newer call must wait for its turn")
                return [first, second]
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        answer.finish()
        let changes = try await [older.value, newer.value]
        XCTAssertEqual(changes, [true, true])
        let photos = try await service.photos(inLibrary: .appStorage)
        XCTAssertEqual(Set(photos.map(\.id)), [PhotoID(first.id), PhotoID(second.id)])
    }

    func testAFailedListOfAppCopiesDoesNotStopTheNextRefresh() async throws {
        let (store, _) = makeStore()
        let document = try await importAppCopy(named: "kept.ARW", into: store)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("FailedListIndex")), indexedEditStore: store
        )
        do {
            try await service.refreshAppStorageProjection { throw CocoaError(.fileReadUnknown) }
            XCTFail("the caller must learn that the list could not be read")
        } catch {}
        let isOutOfDate = try await service.refreshAppStorageProjection { [document] }
        XCTAssertTrue(isOutOfDate)
        let photos = try await service.photos(inLibrary: .appStorage)
        XCTAssertEqual(photos.map(\.id), [PhotoID(document.id)])
    }

    func testAChangeSavedWhileDetailsAreReadDoesNotMakeTheListOutOfDate() async throws {
        let (store, _) = makeStore()
        let document = try await importAppCopy(named: "slow.ARW", into: store)
        let decoder = DatedDecoder(holdsFirstRead: true)
        decoder.setFailing(true)
        let locations = ApplicationSupportLocations(baseURL: try makeSubdirectory("SlowIndex"))
        let seeded = try PhotoLibraryService(
            locations: locations, decoder: { let decoder = DatedDecoder(); decoder.setFailing(true); return decoder }(),
            indexedEditStore: store
        )
        try await seeded.refreshAppStorageProjection(from: [document])

        let service = try PhotoLibraryService(locations: locations, decoder: decoder, indexedEditStore: store)
        let refresh = Task { try await service.refreshAppStorageProjection(from: [document]) }
        let started = await waitForFirstRead(of: decoder)
        defer { decoder.firstReadMayEnd?.signal() }
        XCTAssertEqual(started, .success)
        let index = await service.indexStore
        try await service.setFlag(.pick, for: try XCTUnwrap(index.photo(id: PhotoID(document.id))))
        decoder.firstReadMayEnd?.signal()
        let isOutOfDate = try await refresh.value
        XCTAssertFalse(isOutOfDate, "the list shows the flag already")
        XCTAssertEqual(try index.photo(id: PhotoID(document.id))?.flag, .pick)
    }

    func testAppCopyFlagAndKeywordsAreSavedAndSurviveLibraryRebuild() async throws {
        let (store, _) = makeStore()
        let document = try await importAppCopy(named: "flagged.ARW", into: store)
        let id = PhotoID(document.id)
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1
        try await store.saveAdjustments(adjustments, documentID: document.id)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("FlagIndex")), indexedEditStore: store
        )
        try await service.refreshAppStorageProjection(from: [document])
        let index = await service.indexStore
        let photo = try XCTUnwrap(index.photo(id: id))

        try await service.setRating(4, for: photo)
        try await service.setFlag(.pick, for: photo)
        try await service.setKeywords(["Harbor"], for: photo)
        let saved = try XCTUnwrap(index.photo(id: id))
        XCTAssertEqual(saved.rating, 4)
        XCTAssertEqual(saved.flag, .pick)
        XCTAssertEqual(saved.keywords.map(\.displayValue), ["Harbor"])
        XCTAssertEqual(saved.lastEditAt, photo.lastEditAt)
        let read = try await service.curation(for: photo)
        XCTAssertEqual(read, PhotoCuration(rating: 4, flag: .pick, keywords: saved.keywords))
        let kept = try await store.loadAdjustments(documentID: document.id)
        XCTAssertEqual(kept.exposure, 1)

        let rebuilt = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("RebuiltFlagIndex")), indexedEditStore: store
        )
        try await rebuilt.refreshAppStorageProjection(from: [document])
        let rebuiltIndex = await rebuilt.indexStore
        let after = try XCTUnwrap(rebuiltIndex.photo(id: id))
        XCTAssertEqual(after.rating, 4)
        XCTAssertEqual(after.flag, .pick)
        XCTAssertEqual(after.keywords, saved.keywords)

        // The last answer wins when flags change quickly.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for flag in [PhotoFlag.reject, .none, .pick, .reject] {
                group.addTask { try await service.setFlag(flag, for: photo) }
            }
            try await group.waitForAll()
        }
        let onDisk = try store.appCopySidecar(documentID: document.id)?.curation.flag
        XCTAssertEqual(try index.photo(id: id)?.flag, onDisk)
    }

    func testUnindexedInPlaceEditorWritesBesideItsWorkingRAW() async throws {
        let (store, _) = makeStore()
        let source = try makeSourceFile(named: "in-place-label.DNG")
        let creation = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("UnindexedCulling")),
            indexedEditStore: store
        )

        let initial = try await service.colorLabel(forDocumentID: creation.document.id)
        XCTAssertNil(initial)
        let destination = try await service.setColorLabel(.green, forDocumentID: creation.document.id)
        XCTAssertEqual(destination, .sidecar)
        let color = try await service.colorLabel(forDocumentID: creation.document.id)
        XCTAssertEqual(color, .green)
        let sidecar = source.deletingPathExtension().appendingPathExtension("xmp")
        let packet = try String(contentsOf: sidecar, encoding: .utf8)
        XCTAssertTrue(packet.contains("xmp:Label"))
        XCTAssertTrue(packet.contains("Green"))
    }

    func testSlowInPlaceLabelReadDoesNotBlockTheLibraryActor() async throws {
        let (store, _) = makeStore()
        let source = try makeSourceFile(named: "slow.DNG")
        let creation = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let waitingOnProvider = expectation(description: "the coordinator is waiting for a sidecar")
        let releaseProvider = DispatchSemaphore(value: 0)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("SlowXMPIndex")),
            registryTransactionStore: nil, indexedEditStore: store,
            makeLabelFileCoordinator: {
                LabelFileCoordinator(onRead: { url in
                    guard url.pathExtension == "xmp" else { return }
                    waitingOnProvider.fulfill()
                    XCTAssertEqual(releaseProvider.wait(timeout: .now() + 3), .success)
                })
            }
        )

        async let label = service.colorLabel(forDocumentID: creation.document.id)
        await fulfillment(of: [waitingOnProvider], timeout: 3)
        _ = await service.knownLibraries()
        releaseProvider.signal()
        let loaded = try await label
        XCTAssertNil(loaded)
    }

    func testCoordinatedLabelWriteMergesTheCurrentRatingKeywordsAndDevelopSettings() async throws {
        let (store, _) = makeStore()
        let source = try makeSourceFile(named: "merge.DNG")
        let sidecar = source.deletingPathExtension().appendingPathExtension("XMP")
        let initialPacket = labelPacket(rating: 2, keyword: "before", exposure: "+0.25")
        let currentPacket = labelPacket(rating: 4, keyword: "after", exposure: "+1.25")
        try initialPacket.write(to: sidecar)
        let creation = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("MergeXMPIndex")),
            registryTransactionStore: nil, indexedEditStore: store,
            makeLabelFileCoordinator: {
                LabelFileCoordinator(writeURL: { url, options in
                    // Simulate a provider publishing a newer packet as it grants access.
                    // Only a merge claim materializes that version for reading.
                    guard options.contains(.forMerging) else { throw CocoaError(.fileReadNoPermission) }
                    try currentPacket.write(to: url)
                    return url
                })
            }
        )

        let destination = try await service.setColorLabel(.green, forDocumentID: creation.document.id)
        XCTAssertEqual(destination, .sidecar)
        let packet = try String(contentsOf: sidecar, encoding: .utf8)
        for value in [#"xmp:Rating="4""#, "<rdf:li>after</rdf:li>", #"crs:Exposure2012="+1.25""#, "Green"] {
            XCTAssertTrue(packet.contains(value), "Missing XMP field: \(value)")
        }
    }

    func testInPlaceLabelFallsBackIfKnownPacketCannotBeReadUnderTheWriteClaim() async throws {
        let (store, _) = makeStore()
        let source = try makeSourceFile(named: "unavailable-during-write.DNG")
        let sidecar = source.deletingPathExtension().appendingPathExtension("xmp")
        let original = labelPacket(rating: 4, keyword: "keep", exposure: "+1.25")
        try original.write(to: sidecar)
        let unavailable = sidecar.deletingLastPathComponent().appendingPathComponent("unavailable.xmp")
        let creation = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("EvictedXMPIndex")),
            registryTransactionStore: nil, indexedEditStore: store,
            makeLabelFileCoordinator: {
                LabelFileCoordinator(writeURL: { _, _ in unavailable })
            }
        )

        let destination = try await service.setColorLabel(.green, forDocumentID: creation.document.id)
        XCTAssertEqual(destination, .libraryIndex)
        XCTAssertFalse(FileManager.default.fileExists(atPath: unavailable.path))
        XCTAssertEqual(try Data(contentsOf: sidecar), original)
        let saved = try await service.colorLabel(forDocumentID: creation.document.id)
        XCTAssertEqual(saved, .green)
    }

    private func labelPacket(rating: Int, keyword: String, exposure: String) -> Data {
        Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"
                xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
                xmp:Label="Red" xmp:Rating="\(rating)" crs:Exposure2012="\(exposure)">
              <dc:subject><rdf:Bag><rdf:li>\(keyword)</rdf:li></rdf:Bag></dc:subject>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
    }

    private final class LabelFileCoordinator: NSFileCoordinator {
        private let onRead: (URL) -> Void
        private let writeURL: (URL, WritingOptions) throws -> URL

        init(
            onRead: @escaping (URL) -> Void = { _ in },
            writeURL: @escaping (URL, WritingOptions) throws -> URL = { url, _ in url }
        ) {
            self.onRead = onRead
            self.writeURL = writeURL
            super.init(filePresenter: nil)
        }

        override func coordinate(
            readingItemAt url: URL, options: ReadingOptions, error: NSErrorPointer, byAccessor reader: (URL) -> Void
        ) {
            onRead(url)
            reader(url)
        }

        override func coordinate(
            writingItemAt url: URL, options: WritingOptions, error outError: NSErrorPointer,
            byAccessor writer: (URL) -> Void
        ) {
            do { writer(try writeURL(url, options)) }
            catch { outError?.pointee = error as NSError }
        }
    }

    private final class LockedCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            value += 1
            return value
        }
    }

    func testUnreadableInPlaceLabelRemainsEditableWithoutOverwritingXMP() async throws {
        let (store, _) = makeStore()
        let source = try makeSourceFile(named: "unreadable.DNG")
        let sidecar = source.deletingPathExtension().appendingPathExtension("xmp")
        let unreadablePacket = Data("<incomplete-xmp".utf8)
        try unreadablePacket.write(to: sidecar)
        let creation = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let locations = ApplicationSupportLocations(baseURL: try makeSubdirectory("UnavailableXMPIndex"))
        let service = try PhotoLibraryService(locations: locations, indexedEditStore: store)

        let initial = try await service.colorLabel(forDocumentID: creation.document.id)
        XCTAssertNil(initial)
        let destination = try await service.setColorLabel(.green, forDocumentID: creation.document.id)
        XCTAssertEqual(destination, .libraryIndex)
        XCTAssertEqual(try Data(contentsOf: sidecar), unreadablePacket)

        // Opening through Files again creates a fresh document record.
        let reopened = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(reopened)
        let restarted = try PhotoLibraryService(locations: locations, indexedEditStore: store)
        let retained = try await restarted.colorLabel(forDocumentID: reopened.document.id)
        XCTAssertEqual(retained, .green)
        try await restarted.setColorLabel(nil, forDocumentID: reopened.document.id)
        let cleared = try await restarted.colorLabel(forDocumentID: reopened.document.id)
        XCTAssertNil(cleared)
        XCTAssertEqual(try Data(contentsOf: sidecar), unreadablePacket)
    }

    /// A local in-place override is user data, including an explicit clear.
    /// Rebuilding must refuse before closing the original index, and a fresh
    /// document ID for the same RAW must still resolve the retained value.
    func testResetRefusesAnyInPlaceOverrideIncludingAnExplicitClear() async throws {
        let labels: [PhotoColorLabel?] = [.green, nil]

        for (offset, label) in labels.enumerated() {
            let (store, _) = makeStore(subdirectory: "ResetOverrideStore-\(offset)")
            let source = try makeSourceFile(named: "reset-override-\(offset).DNG", pattern: UInt8(0x40 + offset))
            let sidecar = source.deletingPathExtension().appendingPathExtension("xmp")
            let originalPacket = labelPacket(rating: 4, keyword: "keep", exposure: "+1.25")
            try originalPacket.write(to: sidecar)
            let creation = try await store.openInPlace(source, bookmarkData: nil)
            await store.finalizeCreation(creation)
            let unavailable = source.deletingLastPathComponent().appendingPathComponent("unavailable.xmp")
            let service = try PhotoLibraryService(
                locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("ResetOverrideIndex-\(offset)")),
                registryTransactionStore: nil,
                indexedEditStore: store,
                makeLabelFileCoordinator: {
                    LabelFileCoordinator(writeURL: { _, _ in unavailable })
                }
            )

            let destination = try await service.setColorLabel(label, forDocumentID: creation.document.id)
            XCTAssertEqual(destination, .libraryIndex)
            XCTAssertEqual(try Data(contentsOf: sidecar), originalPacket, "the failed write must preserve the Red XMP bytes")
            let index = await service.indexStore
            let localOverride: PhotoColorLabel?? = try index.inPlaceColorLabel(for: creation.document)
            let presentOverride = try XCTUnwrap(localOverride, "a NULL clear must remain a present local override")
            XCTAssertEqual(presentOverride, label)

            var resetRefused = false
            do {
                try await service.resetRebuildableLocalData()
                XCTFail("reset must refuse while an in-place override exists")
            } catch let error as LibraryError {
                guard case .resetFailed = error else {
                    XCTFail("expected a safe resetFailed refusal, got \(error)")
                    continue
                }
                resetRefused = true
            }

            guard resetRefused else { continue }

            // The failed reset must leave the live connection usable.
            let retainedOverride: PhotoColorLabel?? = try index.inPlaceColorLabel(for: creation.document)
            XCTAssertEqual(retainedOverride, .some(label))

            // Files can mint a new document UUID for the same RAW. The
            // path/fingerprint keyed override must survive that identity change.
            let reopened = try await store.openInPlace(source, bookmarkData: nil)
            await store.finalizeCreation(reopened)
            let retainedLabel = try await service.colorLabel(forDocumentID: reopened.document.id)
            XCTAssertEqual(retainedLabel, label)
        }
    }

    /// An in-flight XMP write occupies the ordered operation chain. Reset must
    /// observe that work during actor reentrancy and leave the original index
    /// intact until the write completes.
    func testResetRefusesWhileInPlaceLabelIOIsInFlight() async throws {
        let (store, _) = makeStore(subdirectory: "ResetInFlightStore")
        let source = try makeSourceFile(named: "reset-in-flight.DNG")
        let sidecar = source.deletingPathExtension().appendingPathExtension("xmp")
        let originalPacket = labelPacket(rating: 4, keyword: "keep", exposure: "+1.25")
        try originalPacket.write(to: sidecar)
        let creation = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let writeStarted = expectation(description: "in-place label write started")
        let releaseWrite = DispatchSemaphore(value: 0)
        let unavailable = source.deletingLastPathComponent().appendingPathComponent("unavailable.xmp")
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("ResetInFlightIndex")),
            registryTransactionStore: nil,
            indexedEditStore: store,
            makeLabelFileCoordinator: {
                LabelFileCoordinator(writeURL: { _, _ in
                    writeStarted.fulfill()
                    XCTAssertEqual(releaseWrite.wait(timeout: .now() + 3), .success)
                    return unavailable
                })
            }
        )

        let writeTask = Task {
            try await service.setColorLabel(.blue, forDocumentID: creation.document.id)
        }
        await fulfillment(of: [writeStarted], timeout: 3)

        do {
            try await service.resetRebuildableLocalData()
            XCTFail("reset must refuse while in-place label I/O is in flight")
        } catch let error as LibraryError {
            guard case .resetFailed = error else {
                XCTFail("expected a safe resetFailed refusal, got \(error)")
                releaseWrite.signal()
                _ = try? await writeTask.value
                return
            }
        }

        releaseWrite.signal()
        let destination = try await writeTask.value
        XCTAssertEqual(destination, .libraryIndex)
        XCTAssertEqual(try Data(contentsOf: sidecar), originalPacket, "the failed write must preserve the Red XMP bytes")
        let index = await service.indexStore
        XCTAssertEqual(try index.inPlaceColorLabel(for: creation.document), .some(.some(.blue)))
    }

    /// Completing a successful sidecar write must release reset protection;
    /// the completed task must not leave a permanent in-flight marker behind.
    func testCompletedInPlaceLabelWriteAllowsCleanReset() async throws {
        let (store, _) = makeStore(subdirectory: "ResetCompletedStore")
        let source = try makeSourceFile(named: "reset-completed.DNG")
        let sidecar = source.deletingPathExtension().appendingPathExtension("xmp")
        let originalPacket = labelPacket(rating: 4, keyword: "keep", exposure: "+1.25")
        try originalPacket.write(to: sidecar)
        let creation = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let firstStarted = expectation(description: "first queued label write started")
        let secondStarted = expectation(description: "second queued label write started")
        let releaseFirst = DispatchSemaphore(value: 0)
        let releaseSecond = DispatchSemaphore(value: 0)
        let writeCounter = LockedCounter()
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("ResetCompletedIndex")),
            registryTransactionStore: nil,
            indexedEditStore: store,
            makeLabelFileCoordinator: {
                LabelFileCoordinator(writeURL: { url, _ in
                    switch writeCounter.next() {
                    case 1:
                        firstStarted.fulfill()
                        XCTAssertEqual(releaseFirst.wait(timeout: .now() + 3), .success)
                        return url
                    default:
                        secondStarted.fulfill()
                        XCTAssertEqual(releaseSecond.wait(timeout: .now() + 3), .success)
                        return url
                    }
                })
            }
        )

        let firstTask = Task {
            try await service.setColorLabel(.green, forDocumentID: creation.document.id)
        }
        await fulfillment(of: [firstStarted], timeout: 3)

        // Queue the second operation while the first is still in its XMP gate.
        let secondTask = Task {
            try await service.setColorLabel(.blue, forDocumentID: creation.document.id)
        }
        releaseFirst.signal()
        let firstDestination = try await firstTask.value
        XCTAssertEqual(firstDestination, .sidecar)
        await fulfillment(of: [secondStarted], timeout: 3)
        let indexAfterFirst = await service.indexStore
        let overrideAfterFirst: PhotoColorLabel?? = try indexAfterFirst.inPlaceColorLabel(for: creation.document)
        XCTAssertNil(overrideAfterFirst, "the first successful sidecar write must leave no local override")

        do {
            try await service.resetRebuildableLocalData()
            XCTFail("reset must still refuse while the second queued write is protected")
        } catch let error as LibraryError {
            guard case .resetFailed = error else {
                XCTFail("expected a safe resetFailed refusal, got \(error)")
                releaseSecond.signal()
                _ = try? await secondTask.value
                return
            }
        }

        releaseSecond.signal()
        let secondDestination = try await secondTask.value
        XCTAssertEqual(secondDestination, .sidecar)
        try await service.resetRebuildableLocalData()

        let retainedLabel = try await service.colorLabel(forDocumentID: creation.document.id)
        XCTAssertEqual(retainedLabel, .blue)
    }

    /// A failure while checking the override table must fail closed. Recreate
    /// the table afterward to prove the old connection was never closed and a
    /// subsequent clean reset remains valid.
    func testResetRefusesWhenInPlaceOverrideTableQueryFails() async throws {
        let locations = ApplicationSupportLocations(baseURL: try makeSubdirectory("ResetQueryFailureIndex"))
        let service = try PhotoLibraryService(locations: locations)

        let damagedDatabase = try SQLiteDatabase(url: locations.databaseURL)
        try damagedDatabase.execute("DROP TABLE in_place_color_label;")
        damagedDatabase.close()

        do {
            try await service.resetRebuildableLocalData()
            XCTFail("reset must refuse when its override-table query fails")
            return
        } catch let error as LibraryError {
            guard case .resetFailed = error else {
                XCTFail("expected a safe resetFailed refusal, got \(error)")
                return
            }
        }

        // A query on an unrelated table proves reset did not close the live
        // index connection on the failed preflight.
        let index = await service.indexStore
        XCTAssertNoThrow(try index.libraries())

        let repairedDatabase = try SQLiteDatabase(url: locations.databaseURL)
        try repairedDatabase.execute("""
            CREATE TABLE in_place_color_label (
                working_path TEXT NOT NULL,
                file_size INTEGER NOT NULL,
                edge_digest TEXT NOT NULL,
                label TEXT,
                PRIMARY KEY (working_path, file_size, edge_digest)
            );
            """)
        repairedDatabase.close()

        // No override remains, so the normal clean reset is still allowed.
        try await service.resetRebuildableLocalData()
        let repairedIndex = await service.indexStore
        XCTAssertNoThrow(try repairedIndex.libraries())
    }

    /// With no local override and no in-flight work, reset still replaces the
    /// index and returns a usable fresh connection.
    func testCleanResetSucceedsWithNoInPlaceOverrides() async throws {
        let (store, _) = makeStore(subdirectory: "CleanResetStore")
        let source = try makeSourceFile(named: "clean-reset.ARW")
        let creation = try await store.importCopy(of: source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("CleanResetIndex")),
            indexedEditStore: store
        )
        try await service.refreshAppStorageProjection(from: [creation.document])
        let before = try await service.photos(inLibrary: .appStorage)
        XCTAssertEqual(before.map(\.id), [PhotoID(creation.document.id)])

        try await service.resetRebuildableLocalData()

        let after = try await service.photos(inLibrary: .appStorage)
        XCTAssertTrue(after.isEmpty, "a clean reset must return an empty, usable fresh index")
        let freshIndex = await service.indexStore
        XCTAssertNoThrow(try freshIndex.libraries())
    }

    func testInPlaceLabelFallsBackWhenTheSourceDirectoryDeniesCreation() async throws {
        let root = try makeSubdirectory("ReadOnlySource")
        let source = root.appendingPathComponent("restricted.DNG")
        try Data(repeating: 0x5A, count: 4_096).write(to: source)
        let original = try Data(contentsOf: source)
        let (store, _) = makeStore()
        let creation = try await store.openInPlace(source, bookmarkData: nil)
        await store.finalizeCreation(creation)
        let service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: try makeSubdirectory("ReadOnlyIndex")),
            indexedEditStore: store
        )

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        let sidecar = source.deletingPathExtension().appendingPathExtension("xmp")
        let local = try await service.setColorLabel(.red, forDocumentID: creation.document.id)
        XCTAssertEqual(local, .libraryIndex)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
        let red = try await service.colorLabel(forDocumentID: creation.document.id)
        XCTAssertEqual(red, .red)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        let written = try await service.setColorLabel(.blue, forDocumentID: creation.document.id)
        XCTAssertEqual(written, .sidecar)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))
        let index = await service.indexStore
        if case .some = try index.inPlaceColorLabel(for: creation.document) {
            XCTFail("A successful sidecar write must retire the local override")
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    /// Only `.appCopy` documents are projected into the `.appStorage`
    /// scope -- an `.inPlace` document (already reachable through its own
    /// indexed source, if any) must never appear here.
    func testRefreshAppStorageProjectionOnlyProjectsAppCopyDocuments() async throws {
        let service = try makeService()
        let appCopyURL = try writeFile(Data("copy".utf8), at: temporaryDirectory.appendingPathComponent("Copies/copy.ARW"))
        let inPlaceURL = try writeFile(Data("external".utf8), at: temporaryDirectory.appendingPathComponent("External/external.ARW"))

        let appCopyDocument = makeDocument(storageMode: .appCopy, workingURL: appCopyURL)
        let inPlaceDocument = makeDocument(storageMode: .inPlace, workingURL: inPlaceURL)

        try await service.refreshAppStorageProjection(from: [appCopyDocument, inPlaceDocument])

        let projected = try await service.photos(inLibrary: .appStorage)
        XCTAssertEqual(projected.map(\.id), [PhotoID(appCopyDocument.id)])
        XCTAssertEqual(
            projected.first?.relativePath, "\(appCopyDocument.id.uuidString)/copy.ARW",
            "relativePath must be the synthetic <document id>/<filename> form, never a real path"
        )

        let indexStore = await service.indexStore
        let page = try indexStore.page(
            matching: LibraryQuery(scope: .appStorage, sort: .captureDateDescending),
            after: nil,
            limit: 100
        )
        XCTAssertEqual(page.photos.map(\.id), [PhotoID(appCopyDocument.id)], "the appStorage LibraryScope must find the projected copy")

        let folder = await service.library(id: .appStorage)
        XCTAssertEqual(folder?.sourceKind, .appStorage)
        XCTAssertEqual(folder?.photoCount, 1)
    }

    /// Codex pre-landing review, finding 1 (P1, blocking): the projected
    /// `relativePath` must never carry any fragment of the document's real,
    /// local absolute path -- not the temp/App-container root, not the
    /// user's home directory name, not `PhotoDocumentStore`'s own
    /// `Application Support`/`Documents/<id>` layout. It must be exactly
    /// the synthetic `<document id>/<filename>` form, regardless of how
    /// deep or identifying the real `workingURL` is.
    func testRefreshAppStorageProjectionRelativePathNeverContainsLocalPathFragments() async throws {
        let service = try makeService()
        // Deliberately mimics the shape of a real on-disk location, with
        // several identifying path components a naive implementation might
        // leak: a "home directory" name, "Library/Application Support",
        // and the document's own `Documents/<id>` container.
        let documentID = UUID()
        let workingURL = temporaryDirectory
            .appendingPathComponent("unizalin-home", isDirectory: true)
            .appendingPathComponent("Library/Application Support/LumaHarbor/PhotoDocuments", isDirectory: true)
            .appendingPathComponent("Documents/\(documentID.uuidString)", isDirectory: true)
            .appendingPathComponent("private-photo.ARW")
        try writeFile(Data("copy".utf8), at: workingURL)

        let document = PhotoDocument(
            id: documentID,
            storageMode: .appCopy,
            workingURL: workingURL,
            sourceURL: workingURL,
            sourceBookmarkData: nil,
            sourceFingerprint: FileFingerprint(fileSize: 4, edgeDigest: "abc"),
            workingFingerprint: FileFingerprint(fileSize: 4, edgeDigest: "abc")
        )

        try await service.refreshAppStorageProjection(from: [document])
        let projected = try await service.photos(inLibrary: .appStorage)
        let relativePath = try XCTUnwrap(projected.first?.relativePath)

        XCTAssertEqual(relativePath, "\(documentID.uuidString)/private-photo.ARW")
        XCTAssertFalse(relativePath.contains(temporaryDirectory.path), "must not contain the temp/App-container root")
        XCTAssertFalse(relativePath.contains("unizalin-home"), "must not contain a home-directory-shaped fragment")
        XCTAssertFalse(relativePath.contains("Application Support"), "must not contain the store's Application Support path")
        XCTAssertFalse(relativePath.contains("PhotoDocuments"), "must not contain PhotoDocumentStore's own directory layout")
        XCTAssertFalse(
            relativePath.contains(workingURL.deletingLastPathComponent().path),
            "must not contain the real working file's parent directory path"
        )

        let folder = await service.library(id: .appStorage)
        XCTAssertNotNil(folder)
        XCTAssertFalse((folder?.rootURL.path ?? "").contains(temporaryDirectory.path), "the synthetic root must not be a real local path either")
    }

    /// Same finding: a folder-tree query over `.appStorage` must expose
    /// only the virtual `<document id>` node, never a real disk directory
    /// name like `Users`/the caller's home-directory name.
    func testRefreshAppStorageProjectionChildDirectoriesExposeOnlyTheVirtualDocumentUUID() async throws {
        let service = try makeService()
        let documentID = UUID()
        let workingURL = temporaryDirectory
            .appendingPathComponent("Users/unizalin/Library/Application Support/LumaHarbor/PhotoDocuments/Documents/\(documentID.uuidString)")
            .appendingPathComponent("photo.ARW")
        try writeFile(Data("copy".utf8), at: workingURL)
        let document = PhotoDocument(
            id: documentID,
            storageMode: .appCopy,
            workingURL: workingURL,
            sourceURL: workingURL,
            sourceBookmarkData: nil,
            sourceFingerprint: FileFingerprint(fileSize: 4, edgeDigest: "abc"),
            workingFingerprint: FileFingerprint(fileSize: 4, edgeDigest: "abc")
        )

        try await service.refreshAppStorageProjection(from: [document])
        let indexStore = await service.indexStore
        let children = try indexStore.childDirectories(libraryID: .appStorage, parent: "")

        XCTAssertEqual(children.map(\.relativePath), [documentID.uuidString], "the only folder-tree node must be the virtual document-id one")
        XCTAssertFalse(children.contains { $0.relativePath.contains("Users") }, "must never surface a real Users/ folder")
        XCTAssertFalse(children.contains { $0.relativePath.contains("unizalin") }, "must never surface a real home-directory name")
        XCTAssertFalse(children.contains { $0.relativePath.contains("Application Support") }, "must never surface the store's real layout")
    }

    /// Idempotent and rebuildable: a document no longer present in a later
    /// call's `documents` (rolled back, removed, or no longer committed)
    /// must have its projected row pruned, not left stale.
    func testRefreshAppStorageProjectionPrunesDocumentsNoLongerCommitted() async throws {
        let service = try makeService()
        let firstURL = try writeFile(Data("first".utf8), at: temporaryDirectory.appendingPathComponent("Copies/first.ARW"))
        let secondURL = try writeFile(Data("second".utf8), at: temporaryDirectory.appendingPathComponent("Copies/second.ARW"))
        let first = makeDocument(storageMode: .appCopy, workingURL: firstURL)
        let second = makeDocument(storageMode: .appCopy, workingURL: secondURL)

        try await service.refreshAppStorageProjection(from: [first, second])
        let afterFirstCall = try await service.photos(inLibrary: .appStorage)
        XCTAssertEqual(Set(afterFirstCall.map(\.id)), [PhotoID(first.id), PhotoID(second.id)])

        try await service.refreshAppStorageProjection(from: [first])
        let afterSecondCall = try await service.photos(inLibrary: .appStorage)
        XCTAssertEqual(afterSecondCall.map(\.id), [PhotoID(first.id)])

        let folder = await service.library(id: .appStorage)
        XCTAssertEqual(folder?.photoCount, 1)
    }

    /// Calling with an empty (or all-pruned) set must not throw, and must
    /// leave the `.appStorage` scope empty rather than erroring on a join
    /// against a library row with no photos.
    func testRefreshAppStorageProjectionHandlesNoCommittedAppCopiesAtAll() async throws {
        let service = try makeService()
        try await service.refreshAppStorageProjection(from: [])
        let projected = try await service.photos(inLibrary: .appStorage)
        XCTAssertTrue(projected.isEmpty)
    }
}
