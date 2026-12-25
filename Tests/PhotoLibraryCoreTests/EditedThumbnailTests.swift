import CoreGraphics
import Foundation
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Paints one colour for each exposure, and counts.
private final class SpyRenderer: PreviewRendering, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [PreviewRequest] = []
    var gate: ThumbnailGate?
    var failure: Error?

    var renders: [PreviewRequest] { lock.withLock { requests } }

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        let gate = lock.withLock { () -> ThumbnailGate? in
            requests.append(request)
            return self.gate
        }
        try await runOffActor(priority: .utility) { gate?.enterAndWait() }
        if let failure { throw failure }
        let context = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(red: request.adjustments.exposure / 4, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return PreviewImage(cgImage: context.makeImage()!, pixelSize: CGSize(width: 4, height: 4))
    }
}

/// The saved edits, which a test can change.
private actor SavedEdits {
    private(set) var reads = 0
    var exposure = 1.0
    var crop: NormalizedCropRect?

    /// Holds the next read back, after it has read.
    var pause: CheckedContinuation<Void, Never>?
    private var holdsNextRead = false

    func holdNextRead() { holdsNextRead = true }
    func letReadGo() { pause?.resume(); pause = nil }

    func save(exposure: Double) { self.exposure = exposure }
    func save(crop: NormalizedCropRect) { self.crop = crop }

    func load() async -> PhotoAdjustments {
        reads += 1
        var adjustments = PhotoAdjustments()
        adjustments.exposure = exposure
        adjustments.geometry.crop = crop
        if holdsNextRead {
            holdsNextRead = false
            await withCheckedContinuation { pause = $0 }
        }
        return adjustments
    }
}

/// D-067: thumbnails show the photo as it was edited.
final class EditedThumbnailTests: TemporaryDirectoryTestCase {
    private let renderer = SpyRenderer()
    private let decoder = SpyRawDecoder()
    private let edits = SavedEdits()
    private var cache: DiskCache!
    private var provider: ThumbnailProvider!
    private var sourceURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        cache = try DiskCache(directoryURL: makeSubdirectory("thumbnails"), byteBudget: 1_000_000)
        provider = makeProvider()
        sourceURL = try writeFile(Data(repeating: 1, count: 8), at: temporaryDirectory.appendingPathComponent("A.ARW"))
    }

    private func makeProvider(renders: Int = 2) -> ThumbnailProvider {
        ThumbnailProvider(
            cache: cache, decoder: decoder, pixelDimension: 128, maximumConcurrentRenders: renders,
            edits: EditedThumbnailSource(renderer: renderer, loadAdjustments: { [edits] _ in await edits.load() })
        )
    }

    private func photo(hasEdits: Bool = true) -> PhotoAsset {
        PhotoAsset(
            id: PhotoID(), libraryID: LibraryID(), relativePath: "A.ARW",
            fingerprint: FileFingerprint(fileSize: 8, edgeDigest: "a"),
            status: .ready, hasEdits: hasEdits
        )
    }

    private struct Offline: Error {}

    /// The pictures a tile gets, in order.
    @MainActor
    private func load(
        _ photo: PhotoAsset, showsEdits: Bool = true, saves: Int = 0, isOnline: Bool = true, from other: ThumbnailProvider? = nil
    ) async throws -> [Data] {
        var pictures: [Data] = []
        let url = sourceURL!
        try await (other ?? provider).load(
            photo, showsEdits: showsEdits, version: PhotoEditVersion(of: photo, saves: saves),
            sourceURL: { if isOnline { return url } else { throw Offline() } },
            show: { pictures.append($0) }
        )
        return pictures
    }

    func testAnEditedPhotoIsRenderedOnceAndKept() async throws {
        let photo = photo()
        let first = try await load(photo)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(decoder.decodes, 0, "The original is not needed")
        let again = try await load(photo)
        XCTAssertEqual(again, first)
        var reads = await edits.reads
        XCTAssertEqual(reads, 1, "While scrolling, the edits are not read again")

        // The next start reads the edits once, and renders nothing.
        let next = makeProvider()
        let later = try await load(photo, from: next)
        XCTAssertEqual(later, first)
        reads = await edits.reads
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(renderer.renders.count, 1)
        XCTAssertEqual(renderer.renders.first?.quality, .high, "Like the editor")
        XCTAssertEqual(renderer.renders.first?.adjustments.exposure, 1)
    }

    func testTheOldPictureStaysUntilTheNewOneIsReady() async throws {
        let photo = photo()
        let first = try await load(photo)
        await edits.save(exposure: 3)
        let second = try await load(photo, saves: 1)
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(second.first, first.first)
        XCTAssertNotEqual(second.last, first.last)
        let third = try await load(photo, saves: 1)
        XCTAssertEqual(third, [second[1]])
    }

    func testACroppedPhotoIsRenderedLargerSoThatItStaysSharp() async throws {
        let photo = photo()
        _ = try await load(photo)
        await edits.save(crop: NormalizedCropRect(x: 0, y: 0, width: 0.25, height: 0.5))
        _ = try await load(photo, saves: 1)
        await edits.save(crop: NormalizedCropRect(x: 0, y: 0, width: 0.1, height: 0.1))
        _ = try await load(photo, saves: 2)
        XCTAssertEqual(renderer.renders.map(\.targetPixelDimension), [128, 256, 512])
    }

    func testAnotherFileUnderTheSameNameIsRenderedAgain() async throws {
        var photo = photo()
        _ = try await load(photo)
        photo.fingerprint = FileFingerprint(fileSize: 9, edgeDigest: "b")
        _ = try await load(photo)
        XCTAssertEqual(renderer.renders.count, 2)
        photo.fingerprint = FileFingerprint(fileSize: 10, edgeDigest: "c")
        _ = try await load(photo, from: makeProvider())
        XCTAssertEqual(renderer.renders.count, 3)
    }

    func testTheOriginalIsShownWhenTheUserWantsItOrThereAreNoEdits() async throws {
        let edited = photo(), plain = photo(hasEdits: false)
        let withEdits = try await load(edited)
        let original = try await load(edited, showsEdits: false)
        XCTAssertNotEqual(original, withEdits)
        _ = try await load(plain)
        XCTAssertEqual(renderer.renders.count, 1)
        XCTAssertEqual(decoder.decodes, 2)
        // Both are kept, so going back is immediate.
        let back = try await load(edited)
        XCTAssertEqual(back, withEdits)
        XCTAssertEqual(renderer.renders.count, 1)
        // The burst comparison keeps the original.
        let neutral = await provider.cachedThumbnailData(for: edited.id)
        XCTAssertEqual(neutral, original.first)
    }

    func testWithoutTheDriveTheStoredPictureStays() async throws {
        let photo = photo()
        do {
            _ = try await load(photo, isOnline: false)
            XCTFail("There is nothing to show")
        } catch { XCTAssertTrue(error is Offline) }

        let original = try await load(photo, showsEdits: false)
        let offline = try await load(photo, isOnline: false)
        XCTAssertEqual(offline, original, "Better than an empty tile")
        let edited = try await load(photo)
        let away = try await load(photo, saves: 1, isOnline: false)
        XCTAssertEqual(away, [edited.last])
    }

    func testAPhotoWhoseEditsCannotBeRenderedShowsTheOriginal() async throws {
        renderer.failure = Offline()
        let photo = photo()
        let pictures = try await load(photo)
        XCTAssertEqual(pictures.count, 1)
        let neutral = await provider.cachedThumbnailData(for: photo.id)
        XCTAssertEqual(pictures.first, neutral)
        // It is tried again, and then it is right.
        renderer.failure = nil
        let later = try await load(photo)
        XCTAssertEqual(later.count, 2)
        // Older edits are not what the user saved.
        await edits.save(exposure: 3)
        renderer.failure = Offline()
        let failed = try await load(photo, saves: 1)
        XCTAssertEqual(failed, [later[1], neutral])
    }

    /// Tiles that show nothing come first, so scrolling is as fast as before.
    func testAnEmptyTileComesBeforeABetterPicture() async throws {
        let provider = makeProvider(renders: 2)
        let edited = [photo(), photo(), photo()], url = sourceURL!
        for photo in edited { _ = try await provider.thumbnailData(for: photo.id, sourceURL: url) }
        XCTAssertEqual(decoder.decodes, 3)
        let gate = ThumbnailGate()
        renderer.gate = gate
        let replacements = edited.map { photo in Task { try await self.load(photo, from: provider) } }
        try await wait { await provider.inFlightCount == 3 }
        try await wait { gate.started == 1 }
        // Only one of them takes a place, so the other one is free.
        let plain = photo(hasEdits: false)
        let pictures = try await load(plain, from: provider)
        XCTAssertEqual(pictures.count, 1)
        XCTAssertEqual(gate.started, 1)
        gate.release()
        for task in replacements {
            let count = try await task.value.count
            XCTAssertEqual(count, 2)
        }
        XCTAssertEqual(renderer.renders.count, 3)
    }

    /// Edits that were read before a save, but arrive after it.
    func testAnOldReadDoesNotReplaceTheNewerPicture() async throws {
        for isCancelled in [false, true] {
            let photo = photo()
            await edits.save(exposure: 1)
            _ = try await load(photo)
            await edits.save(exposure: 2)
            await edits.holdNextRead()
            let old = Task { try await self.load(photo, saves: 1) }
            try await wait { await edits.pause != nil }
            await edits.save(exposure: 3)
            let gate = ThumbnailGate()
            renderer.gate = gate
            let new = Task { try await self.load(photo, saves: 2) }
            try await wait { gate.started == 1 }
            if isCancelled { old.cancel() }
            await edits.letReadGo()
            if isCancelled { _ = await old.result }
            gate.release()
            renderer.gate = nil
            let newest = try await new.value.last
            if !isCancelled {
                let last = try await old.value.last
                XCTAssertEqual(last, newest)
            }
            XCTAssertFalse(renderer.renders.contains { $0.adjustments.exposure == 2 }, "Nobody wants it anymore")
            let later = try await load(photo, saves: 2)
            XCTAssertEqual(later, [newest])
        }
    }

    func testAPictureThatCouldNotBeStoredIsMadeAgain() async throws {
        let photo = photo()
        _ = try await load(photo)
        await edits.save(exposure: 3)
        let folder = temporaryDirectory.appendingPathComponent("thumbnails").path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        let unstored = try await load(photo, saves: 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        XCTAssertEqual(unstored.count, 2)
        let failure = await provider.diagnostics.lastCacheWriteFailure
        XCTAssertNotNil(failure)
        let again = try await load(photo, saves: 1)
        XCTAssertEqual(again, unstored)
        let stored = try await load(photo, saves: 1)
        XCTAssertEqual(stored, [unstored[1]])
    }

    func testAnEmptyTileStartsAWaitingReplacementAtOnce() async throws {
        let provider = makeProvider(renders: 2), url = sourceURL!
        let edited = [photo(), photo()]
        for photo in edited { _ = try await provider.thumbnailData(for: photo.id, sourceURL: url) }
        let gate = ThumbnailGate()
        renderer.gate = gate
        var loads: [Task<[Data], Error>] = []
        for (index, photo) in edited.enumerated() {
            loads.append(Task { try await self.load(photo, from: provider) })
            try await wait { await provider.inFlightCount == index + 1 }
        }
        try await wait { gate.started == 1 }
        // The original left the cache, so this tile has nothing to show.
        await cache.remove(provider.cacheKey(for: edited[1].id))
        loads.append(Task { try await self.load(edited[1], from: provider) })
        try await wait { gate.started == 2 }
        gate.release()
        for load in loads { _ = try await load.value }
        XCTAssertEqual(renderer.renders.count, 2)
    }

    func testATileThatBeginsAgainKeepsItsPicture() async throws {
        let photo = photo()
        await provider.pin(photoID: photo.id)
        await provider.pin(photoID: photo.id)
        await provider.unpin(photoID: photo.id)
        var isPinned = await provider.isPinned(photoID: photo.id)
        XCTAssertTrue(isPinned)
        await provider.unpin(photoID: photo.id)
        isPinned = await provider.isPinned(photoID: photo.id)
        XCTAssertFalse(isPinned)
    }

    /// The list can still hold the photo from before the file was replaced.
    func testTwoFilesUnderTheSameNameDoNotReplaceEachOtherForever() async throws {
        let older = photo()
        var newer = older
        newer.fingerprint = FileFingerprint(fileSize: 9, edgeDigest: "b")
        let gate = ThumbnailGate()
        renderer.gate = gate
        let first = Task { try await self.load(older) }
        try await wait { gate.started == 1 }
        let second = Task { [newer] in try await self.load(newer) }
        try await wait { gate.started == 2 }
        gate.release()
        _ = try await first.value
        _ = try await second.value
        XCTAssertEqual(renderer.renders.count, 2)
        _ = try await load(newer, from: makeProvider())
        XCTAssertEqual(renderer.renders.count, 2, "The newer file's picture is stored")
    }

    func testStoppingAllRendersDoesNotStartOthers() async throws {
        let photo = photo(), provider = provider!
        let gate = ThumbnailGate()
        renderer.gate = gate
        let load = Task { try await self.load(photo) }
        try await wait { gate.started == 1 }
        await provider.cancelAll()
        do {
            _ = try await load.value
            XCTFail("The render was stopped")
        } catch { XCTAssertTrue(error is CancellationError) }
        gate.release()
        XCTAssertEqual(decoder.decodes, 0)

        // A tile that has a picture keeps it.
        renderer.gate = nil
        let old = try await self.load(photo)
        await edits.save(exposure: 2)
        let second = ThumbnailGate()
        renderer.gate = second
        let again = Task { try await self.load(photo, saves: 1) }
        try await wait { second.started == 1 }
        await provider.cancelAll()
        let kept = try await again.value
        XCTAssertEqual(kept, old)
        second.release()
        XCTAssertEqual(decoder.decodes, 0)
    }

    func testRemovingAPhotoRemovesBothPictures() async throws {
        let photo = photo()
        _ = try await load(photo, showsEdits: false)
        _ = try await load(photo)
        await provider.invalidate(photoID: photo.id)
        _ = try await load(photo)
        XCTAssertEqual(renderer.renders.count, 2)
        let neutral = await provider.cachedThumbnailData(for: photo.id)
        XCTAssertNil(neutral)
    }

    private func wait(until condition: () async -> Bool) async throws {
        for _ in 0..<500 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out")
    }
}
