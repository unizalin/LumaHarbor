import CoreGraphics
import CoreImage
import Foundation
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// A decode that the test opens and closes by hand.
final class ThumbnailGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isReleased = false
    private var startedCount = 0

    var started: Int {
        lock.lock()
        defer { lock.unlock() }
        return startedCount
    }

    func release() {
        lock.lock()
        isReleased = true
        lock.unlock()
    }

    private var released: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isReleased
    }

    /// `ignoringCancellation` models the decoder that never polls: it finishes
    /// and hands back good bytes long after the caller gave up.
    func enterAndWait(timeout: TimeInterval = 5, ignoringCancellation: Bool = false) {
        lock.lock()
        startedCount += 1
        lock.unlock()

        let deadline = Date().addingTimeInterval(timeout)
        while !released, ignoringCancellation || !Task.isCancelled, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
    }
}

/// Pixels that only arrive once the gate opens. This holds a render after the
/// decode, past the provider's last cancellation check, so it still ends with
/// good bytes when it is dropped meanwhile.
private final class GatedPixels: NSObject {
    let gate: ThumbnailGate
    init(gate: ThumbnailGate) { self.gate = gate }

    override func provideImageData(
        _ data: UnsafeMutableRawPointer, bytesPerRow: Int, origin x: Int, _ y: Int,
        size width: Int, _ height: Int, userInfo: Any?
    ) {
        gate.enterAndWait(ignoringCancellation: true)
        memset(data, 0x80, bytesPerRow * height)
    }
}

/// Counts what the provider actually asked for, so "the cache hit never touched
/// the decoder" is an assertion rather than an assumption.
final class SpyRawDecoder: RawDecoding, @unchecked Sendable {
    let identifier = DecoderIdentifier(kind: "spy", version: "test")

    private let lock = NSLock()
    private var decodeCount = 0
    private var metadataCount = 0

    var gate: ThumbnailGate?
    /// Holds one file only, so a test can end renders one by one.
    var gates: [String: ThumbnailGate] = [:]
    /// Holds the render of the first, second, ... decode instead of the decode.
    var renderGates: [ThumbnailGate] = []
    private var running = 0
    private var maximumRunning = 0
    private var startedFiles: [String] = []

    /// The most decodes that were ever running at the same time.
    var peakConcurrency: Int { lock.withLock { maximumRunning } }
    var filesInStartOrder: [String] { lock.withLock { startedFiles } }

    var gateIgnoresCancellation = false
    var failure: RawDecodingError?
    var whenRead: (() -> Void)?
    var pixelSize = CGSize(width: 32, height: 24)

    var decodes: Int {
        lock.lock()
        defer { lock.unlock() }
        return decodeCount
    }

    var metadataReads: Int {
        lock.lock()
        defer { lock.unlock() }
        return metadataCount
    }

    var supports = true
    func supportsFile(at url: URL) -> Bool { supports && failure == nil }

    func readMetadata(at url: URL) throws -> RawMetadata {
        lock.lock()
        metadataCount += 1
        lock.unlock()
        whenRead?()
        if let failure { throw failure }
        return RawMetadata(pixelWidth: Int(pixelSize.width), pixelHeight: Int(pixelSize.height))
    }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        lock.lock()
        decodeCount += 1
        running += 1
        maximumRunning = max(maximumRunning, running)
        startedFiles.append(request.url.lastPathComponent)
        let renderGate = decodeCount <= renderGates.count ? renderGates[decodeCount - 1] : nil
        lock.unlock()
        defer { lock.withLock { running -= 1 } }

        gates[request.url.lastPathComponent]?.enterAndWait(ignoringCancellation: gateIgnoresCancellation)
        gate?.enterAndWait(ignoringCancellation: gateIgnoresCancellation)
        try Task.checkCancellation()
        if let failure { throw failure }

        let image = renderGate.map {
            CIImage(
                imageProvider: GatedPixels(gate: $0), size: Int(pixelSize.width), Int(pixelSize.height),
                format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB), options: nil
            )
        } ?? CIImage(color: CIColor(red: 0.3, green: 0.6, blue: 0.9))
            .cropped(to: CGRect(origin: .zero, size: pixelSize))
        return DecodedRawImage(
            image: image,
            nativePixelSize: pixelSize,
            decodedPixelSize: pixelSize,
            baselineTemperature: 5_500,
            baselineTint: 0,
            metadata: RawMetadata(
                pixelWidth: Int(pixelSize.width),
                pixelHeight: Int(pixelSize.height)
            )
        )
    }
}

/// Addendum §3.2–§3.4 and §4.2.
final class ThumbnailProviderTests: TemporaryDirectoryTestCase {
    private var cacheDirectory: URL!
    private var sourceURL: URL!
    private let photoID = PhotoID()

    override func setUpWithError() throws {
        try super.setUpWithError()
        cacheDirectory = try makeSubdirectory("thumbnails")
        sourceURL = try writeFile(
            Data(repeating: 0x44, count: 128),
            at: temporaryDirectory.appendingPathComponent("DSC0001.ARW")
        )
    }

    private func makeCache(budget: Int64 = 1_000_000) throws -> DiskCache {
        try DiskCache(directoryURL: cacheDirectory, byteBudget: budget)
    }

    private func makeProvider(
        cache: DiskCache,
        decoder: SpyRawDecoder = SpyRawDecoder()
    ) -> ThumbnailProvider {
        ThumbnailProvider(cache: cache, decoder: decoder, pixelDimension: 128)
    }

    // MARK: - Cache identity

    func testCacheKeyCarriesAFormatVersionAndNoAdjustmentComponent() async throws {
        let provider = makeProvider(cache: try makeCache())
        let key = provider.cacheKey(for: photoID)

        // Addendum §3.2: versioned, and derived only from stable values — never
        // from `hashValue`, which changes between launches.
        XCTAssertTrue(key.rawValue.contains("v\(CacheKey.thumbnailFormatVersion)"), key.rawValue)
        XCTAssertTrue(key.rawValue.contains(photoID.description))
        XCTAssertTrue(key.rawValue.contains("128"))
    }

    func testCacheKeyIsStableAcrossProviderInstances() async throws {
        let first = makeProvider(cache: try makeCache()).cacheKey(for: photoID)
        let second = makeProvider(cache: try makeCache()).cacheKey(for: photoID)
        XCTAssertEqual(first, second, "A cache key must survive a relaunch")
    }

    // MARK: - Cache hits and offline

    func testCacheHitNeverTouchesTheDecoderOrTheSource() async throws {
        let cache = try makeCache()
        let decoder = SpyRawDecoder()
        let provider = makeProvider(cache: cache, decoder: decoder)

        try await cache.store(Data("cached".utf8), for: provider.cacheKey(for: photoID))

        // A path that doesn't exist: if the provider looked at the drive at all,
        // this would fail.
        let missingSource = temporaryDirectory.appendingPathComponent("gone.ARW")
        let data = try await provider.thumbnailData(for: photoID, sourceURL: missingSource)

        XCTAssertEqual(data, Data("cached".utf8))
        XCTAssertEqual(decoder.decodes, 0)
        XCTAssertEqual(decoder.metadataReads, 0)
    }

    func testCachedThumbnailIsStillServedWhileOffline() async throws {
        // Spec §6.1: an unplugged library keeps its grid.
        let cache = try makeCache()
        let decoder = SpyRawDecoder()
        let provider = makeProvider(cache: cache, decoder: decoder)
        try await cache.store(Data("cached".utf8), for: provider.cacheKey(for: photoID))

        let data = try await provider.thumbnailData(
            for: photoID, sourceURL: sourceURL, isOnline: false
        )
        XCTAssertEqual(data, Data("cached".utf8))
        XCTAssertEqual(decoder.decodes, 0)
    }

    func testUncachedOfflineRequestFailsWithSomethingActionable() async throws {
        let provider = makeProvider(cache: try makeCache())

        do {
            _ = try await provider.thumbnailData(
                for: photoID, sourceURL: sourceURL, isOnline: false
            )
            XCTFail("An uncached offline request should have thrown")
        } catch let error as ThumbnailError {
            guard case .unavailableOffline(let id) = error else {
                return XCTFail("Expected .unavailableOffline, got \(error)")
            }
            XCTAssertEqual(id, photoID)
            XCTAssertNotNil(error.errorDescription)
            XCTAssertNotNil(error.recoverySuggestion)
        }
    }

    // MARK: - Render and store

    func testCacheMissRendersOnceAndStores() async throws {
        let cache = try makeCache()
        let decoder = SpyRawDecoder()
        let provider = makeProvider(cache: cache, decoder: decoder)

        let first = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(decoder.decodes, 1)

        let stored = await cache.contains(provider.cacheKey(for: photoID))
        XCTAssertTrue(stored)

        // Second time round it must come from the cache.
        let second = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        XCTAssertEqual(second, first)
        XCTAssertEqual(decoder.decodes, 1, "The second request decoded again")
    }

    func testConcurrentRequestsForTheSamePhotoDecodeOnce() async throws {
        // Addendum §3.3: a fast scroll produces this constantly.
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.gate = gate
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)

        async let a = provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        async let b = provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        async let c = provider.thumbnailData(for: photoID, sourceURL: sourceURL)

        // Hold until all three have genuinely joined the same producer. Waiting
        // on the decode alone would let this pass without coalescing at all:
        // if the render finished before the later callers arrived, they'd
        // simply hit the cache and `decodes` would still be 1.
        let waiterPhotoID = photoID
        await waitUntilTrue("all three waiters to share one producer") {
            await provider.waiterCount(for: waiterPhotoID) == 3
        }
        let producers = await provider.inFlightCount
        XCTAssertEqual(producers, 1)

        gate.release()

        let results = try await [a, b, c]
        XCTAssertEqual(Set(results.map(\.count)).count, 1, "Waiters got different bytes")
        XCTAssertEqual(decoder.decodes, 1, "Three waiters caused \(decoder.decodes) decodes")
    }

    func testDecodeFailureIsMappedToAnActionableThumbnailError() async throws {
        let decoder = SpyRawDecoder()
        decoder.failure = .corruptedFile(path: "/tmp/x.ARW")
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)

        do {
            _ = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
            XCTFail("A corrupt file should have thrown")
        } catch let error as ThumbnailError {
            guard case .decoding = error else {
                return XCTFail("Expected .decoding, got \(error)")
            }
            XCTAssertNotNil(error.recoverySuggestion)
        }
    }

    // MARK: - Cancellation

    /// Dropped renders answer their callers at once, so awaiting a caller says
    /// nothing about the render. This waits for its real end, store included.
    private func waitUntilRendersEnd(_ provider: ThumbnailProvider) async {
        await waitUntilTrue("every render to end") { await provider.unfinishedRenders == 0 }
    }

    private func assertNothingWasStored(
        _ provider: ThumbnailProvider, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let cached = await provider.cachedThumbnailData(for: photoID)
        XCTAssertNil(cached, "A dropped render wrote itself into the cache", file: file, line: line)
        let diagnostics = await provider.diagnostics
        XCTAssertEqual(diagnostics.stores, 0, file: file, line: line)
        // Proves that the render ended with good bytes and was refused, so the
        // checks above are not true just because it failed earlier.
        XCTAssertEqual(diagnostics.staleResultsDiscarded, 1, file: file, line: line)
    }

    /// The cancel can land before the request is registered. Its handler then
    /// finds nothing to remove, so registering must notice it.
    func testACallerCancelledBeforeItIsRegisteredTakesNoPlace() async throws {
        let decoder = SpyRawDecoder()
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)
        let id = photoID, source = sourceURL!
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await provider.thumbnailData(for: id, sourceURL: source)
        }
        task.cancel()
        await assertCancelled(task)
        await waitUntilRendersEnd(provider)
        let diagnostics = await provider.diagnostics, inFlight = await provider.inFlightCount
        XCTAssertEqual(diagnostics.decodes, 0, "A cancelled caller started a render")
        XCTAssertEqual(inFlight, 0)
    }

    func testCancellingOneWaiterLeavesTheOtherUnaffected() async throws {
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.gate = gate
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)

        let doomed = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }
        let survivor = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }

        // Both waiters must actually be attached before the cancel. Waiting on
        // `inFlightCount` would only prove a producer exists: if the survivor
        // hadn't joined yet, cancelling would drop the sole waiter, tear that
        // producer down and start a second one — and the test would pass or
        // fail on scheduling luck.
        let waiterPhotoID = photoID
        await waitUntilTrue("both waiters to attach") {
            await provider.waiterCount(for: waiterPhotoID) == 2
        }

        doomed.cancel()
        gate.release()

        // The cancelled scroll cell gets a cancellation, never bytes.
        do {
            _ = try await doomed.value
            XCTFail("A cancelled waiter must not receive a thumbnail")
        } catch {
            XCTAssertTrue(error is CancellationError, "Got \(error)")
        }

        let data = try await survivor.value
        XCTAssertFalse(data.isEmpty)
        XCTAssertEqual(decoder.decodes, 1)
    }

    func testLastWaiterCancellingStopsTheProducerAndWritesNothing() async throws {
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.renderGates = [gate]
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)

        let task = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }
        await waitUntilTrue("the render to start") { gate.started > 0 }

        task.cancel()
        await assertCancelled(task)
        let inFlight = await provider.inFlightCount
        XCTAssertEqual(inFlight, 0)

        gate.release()
        await waitUntilRendersEnd(provider)
        await assertNothingWasStored(provider)
    }

    func testLastWaiterCancellingStopsADecodeThatWatchesForIt() async throws {
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.gate = gate
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)

        let task = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }
        await waitUntilTrue("the decode to start") { gate.started > 0 }
        task.cancel()
        await assertCancelled(task)

        // The gate stays shut: only the cancel can end this decode so soon.
        await waitUntilTrue("the decode to stop", timeout: 2) { await provider.unfinishedRenders == 0 }
        let cached = await provider.cachedThumbnailData(for: photoID)
        XCTAssertNil(cached)
    }

    func testNonCooperativeProducerCannotRefillTheCacheAfterInvalidate() async throws {
        // Addendum §3.3: `invalidate` has to hold even against a render that
        // ignores cancellation and returns good bytes afterwards.
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.renderGates = [gate]
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)

        let task = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }
        await waitUntilTrue("the render to start") { gate.started > 0 }

        await provider.invalidate(photoID: photoID)
        await assertCancelled(task)
        let inFlight = await provider.inFlightCount
        XCTAssertEqual(inFlight, 0, "The invalidated producer was left registered")

        gate.release()
        await waitUntilRendersEnd(provider)
        await assertNothingWasStored(provider)
    }

    func testInvalidateForcesAFreshDecode() async throws {
        let cache = try makeCache()
        let decoder = SpyRawDecoder()
        let provider = makeProvider(cache: cache, decoder: decoder)

        _ = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        XCTAssertEqual(decoder.decodes, 1)

        await provider.invalidate(photoID: photoID)
        let cachedAfterInvalidate = await provider.cachedThumbnailData(for: photoID)
        XCTAssertNil(cachedAfterInvalidate)

        _ = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        XCTAssertEqual(decoder.decodes, 2)
    }

    func testAStaleProducerDoesNotEvictTheProducerThatReplacedIt() async throws {
        // Addendum §3.3: in-flight cleanup compares key *and* generation.
        let staleGate = ThumbnailGate(), freshGate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.renderGates = [staleGate]
        // Held in its decode: one Core Image context renders one image at a time.
        decoder.gates = ["fresh": freshGate]
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)

        let stale = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }
        await waitUntilTrue("the first render to start") { staleGate.started > 0 }
        await provider.invalidate(photoID: photoID)
        await assertCancelled(stale)

        // A new request starts a new generation while the old one is still out.
        let freshSource = url("fresh")
        let fresh = Task { try await provider.thumbnailData(for: photoID, sourceURL: freshSource) }
        await waitUntilTrue("the replacement render to start") { freshGate.started > 0 }

        staleGate.release()
        await waitUntilTrue("the stale render to end") { await provider.unfinishedRenders == 1 }
        await assertNothingWasStored(provider)
        let waiters = await provider.waiterCount(for: photoID)
        XCTAssertEqual(waiters, 1, "The stale render answered or removed its replacement")

        freshGate.release()
        let data = try await fresh.value
        XCTAssertFalse(data.isEmpty)
        let cached = await provider.cachedThumbnailData(for: photoID)
        XCTAssertEqual(cached, data, "The replacement result was lost")
    }

    func testCancelAllStopsEverythingInFlight() async throws {
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.renderGates = [gate]
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)

        let task = Task { try await provider.thumbnailData(for: photoID, sourceURL: sourceURL) }
        await waitUntilTrue("the render to start") { gate.started > 0 }

        await provider.cancelAll()
        let inFlight = await provider.inFlightCount
        XCTAssertEqual(inFlight, 0)
        await assertCancelled(task)

        gate.release()
        await waitUntilRendersEnd(provider)
        await assertNothingWasStored(provider)
    }

    // MARK: - Render limit

    private func url(_ name: String) -> URL { temporaryDirectory.appendingPathComponent(name) }

    /// Starts requests one after the other, so their order in the queue is known.
    private func request(
        _ names: [String], from provider: ThumbnailProvider
    ) async -> [(id: PhotoID, task: Task<Data, Error>)] {
        var requests: [(id: PhotoID, task: Task<Data, Error>)] = []
        for name in names {
            let id = PhotoID(), source = url(name)
            let task = Task { try await provider.thumbnailData(for: id, sourceURL: source) }
            await waitUntilTrue("\(name) to join") { await provider.waiterCount(for: id) == 1 }
            requests.append((id, task))
        }
        return requests
    }

    private func assertCancelled(_ task: Task<Data, Error>, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await task.value
            XCTFail("Expected a cancellation", file: file, line: line)
        } catch {
            XCTAssertTrue(error is CancellationError, "Got \(error)", file: file, line: line)
        }
    }

    func testNoMoreThanTwoRendersRunAtOnceAndTheRestFollowInOrder() async throws {
        let decoder = SpyRawDecoder()
        let names = (0..<8).map { "\($0).ARW" }
        decoder.gates = Dictionary(uniqueKeysWithValues: names.map { ($0, ThumbnailGate()) })
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)
        let requests = await request(names, from: provider)

        await waitUntilTrue("two decodes to start") { decoder.decodes == 2 }
        let queued = await provider.queuedCount
        XCTAssertEqual(queued, 6)

        // Every finished render lets exactly the oldest waiting one in.
        for (index, request) in requests.enumerated() {
            decoder.gates[names[index]]?.release()
            let data = try await request.task.value
            XCTAssertFalse(data.isEmpty)
            let expected = min(index + 3, names.count)
            await waitUntilTrue("decode \(expected) to start") { decoder.decodes == expected }
        }
        XCTAssertEqual(decoder.peakConcurrency, 2)
        XCTAssertEqual(Array(decoder.filesInStartOrder.dropFirst(2)), Array(names.dropFirst(2)))
        let inFlight = await provider.inFlightCount
        XCTAssertEqual(inFlight, 0)
    }

    func testACancelledWaitingRequestLeavesTheQueueAtOnceAndNeverDecodes() async throws {
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.gate = gate
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)
        let requests = await request(["a", "b", "gone", "next"], from: provider)
        await waitUntilTrue("two decodes to start") { decoder.decodes == 2 }

        requests[2].task.cancel()
        // Both places are still taken, so this only returns when the request doesn't need one.
        await assertCancelled(requests[2].task)
        XCTAssertEqual(decoder.decodes, 2)
        let queued = await provider.queuedCount
        XCTAssertEqual(queued, 1)

        gate.release()
        for index in [0, 1, 3] { _ = try await requests[index].task.value }
        XCTAssertFalse(decoder.filesInStartOrder.contains("gone"))
        let diagnostics = await provider.diagnostics
        XCTAssertEqual(diagnostics.decodes, 3)
    }

    func testRequestsForTheSamePhotoShareOneWaitingRender() async throws {
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.gate = gate
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)
        let blockers = await request(["a", "b"], from: provider)
        await waitUntilTrue("two decodes to start") { decoder.decodes == 2 }

        let id = photoID, source = url("shared")
        let waiters = (0..<3).map { _ in Task { try await provider.thumbnailData(for: id, sourceURL: source) } }
        await waitUntilTrue("three waiters") { await provider.waiterCount(for: id) == 3 }
        let queued = await provider.queuedCount
        XCTAssertEqual(queued, 1, "One photo must take one place in the queue")

        // The one that leaves must not have to wait for the render it shared.
        waiters[0].cancel()
        await assertCancelled(waiters[0])
        XCTAssertEqual(decoder.decodes, 2)

        gate.release()
        let first = try await waiters[1].value, second = try await waiters[2].value
        XCTAssertEqual(first, second)
        for blocker in blockers { _ = try await blocker.task.value }
        XCTAssertEqual(decoder.decodes, 3)
    }

    func testCacheHitsAndOfflineErrorsDoNotWaitForAPlace() async throws {
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.gate = gate
        let cache = try makeCache()
        let provider = makeProvider(cache: cache, decoder: decoder)
        try await cache.store(Data("cached".utf8), for: provider.cacheKey(for: photoID))
        let blockers = await request(["a", "b", "c"], from: provider)
        await waitUntilTrue("two decodes to start") { decoder.decodes == 2 }

        let hit = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL, isOnline: false)
        XCTAssertEqual(hit, Data("cached".utf8))
        do {
            _ = try await provider.thumbnailData(for: PhotoID(), sourceURL: sourceURL, isOnline: false)
            XCTFail("An uncached offline request should have thrown")
        } catch {
            XCTAssertTrue(error is ThumbnailError, "Got \(error)")
        }
        let queued = await provider.queuedCount
        XCTAssertEqual(queued, 1, "The places must still be taken")

        gate.release()
        for blocker in blockers { _ = try await blocker.task.value }
    }

    func testAFailedRenderGivesItsPlaceBackAndCanBeRetried() async throws {
        let decoder = SpyRawDecoder()
        decoder.failure = .corruptedFile(path: "x")
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)
        let requests = (0..<4).map { index in
            let id = PhotoID(), source = url("\(index)")
            return Task { try await provider.thumbnailData(for: id, sourceURL: source) }
        }
        await waitUntilTrue("every request to be tried") { decoder.decodes == 4 }
        // Only does something when a place was lost, so that the test fails instead of hanging.
        await waitUntilTrue("the errors") { await provider.inFlightCount == 0 }
        await provider.cancelAll()
        for request in requests {
            do {
                _ = try await request.value
                XCTFail("A corrupt file should have thrown")
            } catch {
                XCTAssertTrue(error is ThumbnailError, "Got \(error)")
            }
        }
        // The places are only free when a retry gets one.
        guard decoder.decodes == 4 else { return }
        decoder.failure = nil
        let data = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        XCTAssertFalse(data.isEmpty)
    }

    /// A decode can't be interrupted. Its memory is still in use after the
    /// cancel, so the next render has to wait for the real end.
    func testACancelledRenderKeepsItsPlaceUntilItReallyEnds() async throws {
        let decoder = SpyRawDecoder()
        decoder.gates = ["a": ThumbnailGate(), "b": ThumbnailGate()]
        decoder.gateIgnoresCancellation = true
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)
        let requests = await request(["a", "b", "c"], from: provider)
        await waitUntilTrue("two decodes to start") { decoder.decodes == 2 }

        requests[0].task.cancel()
        await assertCancelled(requests[0].task)
        let queued = await provider.queuedCount
        XCTAssertEqual(queued, 1)
        XCTAssertEqual(decoder.decodes, 2)

        decoder.gates["a"]?.release()
        _ = try await requests[2].task.value
        XCTAssertEqual(decoder.peakConcurrency, 2)
        decoder.gates["b"]?.release()
        _ = try await requests[1].task.value
        await waitUntilRendersEnd(provider)
        let wasStored = await provider.cachedThumbnailData(for: requests[0].id)
        XCTAssertNil(wasStored)
    }

    func testCancelAllAndInvalidateAnswerWaitingRequests() async throws {
        let gate = ThumbnailGate()
        let decoder = SpyRawDecoder()
        decoder.gate = gate
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)
        let requests = await request(["a", "b", "c", "d"], from: provider)
        await waitUntilTrue("two decodes to start") { decoder.decodes == 2 }

        await provider.invalidate(photoID: requests[2].id)
        await assertCancelled(requests[2].task)
        await provider.cancelAll()
        for index in [0, 1, 3] { await assertCancelled(requests[index].task) }
        let queued = await provider.queuedCount
        XCTAssertEqual(queued, 0)

        // The places are free again.
        gate.release()
        let data = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        XCTAssertFalse(data.isEmpty)
        XCTAssertEqual(decoder.decodes, 3)
    }

    /// Cancels at every possible moment: nobody may be left waiting, and no
    /// place may be lost.
    func testManyRequestsAndCancellationsLeaveAllPlacesFree() async throws {
        let decoder = SpyRawDecoder()
        let provider = makeProvider(cache: try makeCache(), decoder: decoder)
        let ids = (0..<60).map { _ in PhotoID() }, source = sourceURL!
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<300 {
                group.addTask {
                    let id = ids[index % ids.count]
                    let task = Task { try await provider.thumbnailData(for: id, sourceURL: source) }
                    if index % 3 != 0 {
                        for _ in 0..<(index % 17) { await Task.yield() }
                        task.cancel()
                    }
                    if index % 50 == 7 { await provider.invalidate(photoID: id) }
                    _ = try? await task.value
                }
            }
        }
        // Cancelled renders may still run, and the decoder is changed below.
        await waitUntilRendersEnd(provider)
        let inFlight = await provider.inFlightCount, queued = await provider.queuedCount
        XCTAssertEqual(inFlight, 0)
        XCTAssertEqual(queued, 0)
        XCTAssertLessThanOrEqual(decoder.peakConcurrency, 2)

        let gate = ThumbnailGate(), before = decoder.decodes
        decoder.gate = gate
        let requests = await request(["x", "y", "z"], from: provider)
        await waitUntilTrue("both places to be used") { decoder.decodes >= before + 2 }
        let waiting = await provider.queuedCount
        XCTAssertEqual(waiting, 1, "Exactly two places must be free")
        gate.release()
        for request in requests { _ = try await request.task.value }
    }

    // MARK: - Pinning

    func testPinBeforeStoreProtectsTheEntryThatArrivesLater() async throws {
        // Addendum §3.4: the grid pins a cell as it scrolls into view, which can
        // easily happen before the render finishes.
        let cache = try makeCache(budget: 1)
        let provider = makeProvider(cache: cache, decoder: SpyRawDecoder())

        await provider.pin(photoID: photoID)
        _ = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)

        let survived = await cache.contains(provider.cacheKey(for: photoID))
        XCTAssertTrue(survived, "A pinned entry was evicted the moment it was stored")
    }

    func testUnpinMakesTheEntryEvictableAgain() async throws {
        let cache = try makeCache(budget: 1)
        let provider = makeProvider(cache: cache, decoder: SpyRawDecoder())

        await provider.pin(photoID: photoID)
        _ = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        await provider.unpin(photoID: photoID)
        try await cache.evictIfNeeded()

        let stillThere = await cache.contains(provider.cacheKey(for: photoID))
        XCTAssertFalse(stillThere)
    }

    func testRemoveAllClearsPinStateSoTheKeyIsNotPinnedForever() async throws {
        let cache = try makeCache(budget: 1)
        let provider = makeProvider(cache: cache, decoder: SpyRawDecoder())
        let key = provider.cacheKey(for: photoID)

        await provider.pin(photoID: photoID)
        try await cache.removeAll()

        let isPinned = await cache.isPinned(key)
        XCTAssertFalse(isPinned, "A wiped cache kept a pin nothing will ever release")
    }

    /// Codex pre-landing review, Task 7 round, finding 1, second pass (P1,
    /// blocking): the first pass fixed "unpin the moment `load()` returns"
    /// by running pin and the load as `async let` siblings -- but that gave
    /// up the *other* half of the contract: nothing guaranteed `pin()` had
    /// actually landed on the cache before the concurrent operation could
    /// decode and store a thumbnail, triggering `DiskCache.store`'s own
    /// immediate `evictIfNeeded()` call. A low-enough cache budget could
    /// therefore evict a visible cell's own thumbnail the instant it
    /// arrived, exactly the race
    /// `testPinBeforeStoreProtectsTheEntryThatArrivesLater` above already
    /// guards for a caller that pins by hand -- but `withVisiblePin` must
    /// guarantee it structurally, not leave it to how a caller happens to
    /// compose `pin`/load/`unpin` themselves.
    ///
    /// Proves this deterministically, not by timing luck: `withVisiblePin`
    /// runs `pin` and `operation` as sequential statements, not concurrent
    /// tasks, so `operation` can never even start until `pin`'s `await` has
    /// already returned -- i.e. until the pin has already committed on the
    /// actor. With a 1-byte budget, any store that lands unpinned is
    /// evicted immediately; this asserts the store survives.
    func testWithVisiblePinAwaitsPinToLandBeforeTheOperationCanStoreAnEvictableEntry() async throws {
        let cache = try makeCache(budget: 1)
        let provider = makeProvider(cache: cache, decoder: SpyRawDecoder())
        let operationFinished = AsyncFlag()

        // `withVisiblePin` never returns on its own -- it only unpins (and
        // returns) once its task is cancelled -- so it must run inside a
        // cancellable `Task`, exactly as a real cell's `.task(id:)` would
        // drive it, not be awaited bare on the test's own task.
        let task = Task {
            await provider.withVisiblePin(photoID: photoID) {
                _ = try? await provider.thumbnailData(for: self.photoID, sourceURL: self.sourceURL)
                await operationFinished.set()
            }
        }

        await waitUntilTrue("the operation to finish storing") { await operationFinished.isSet }

        let survived = await cache.contains(provider.cacheKey(for: photoID))
        XCTAssertTrue(
            survived,
            "the operation must never be able to store an entry before withVisiblePin's own pin has already landed"
        )

        task.cancel()
        await task.value
    }

    /// Codex pre-landing review, Task 7 round, finding 1, first pass (P1,
    /// blocking): an earlier version unpinned the moment a cell's `load()`
    /// returned, not once the cell actually left the screen -- protecting a
    /// thumbnail only while it was loading, not for its whole visible
    /// lifetime. `withVisiblePin(photoID:operation:)` must keep an entry
    /// pinned past `operation`'s own completion, for as long as its own
    /// task stays alive, and only unpin once that task is cancelled --
    /// inline, in the same structured task, so a caller never needs a
    /// separate unstructured `Task { unpin }` racing the pin.
    func testWithVisiblePinStaysPinnedAfterTheOperationCompletesAndOnlyUnpinsOnCancellation() async throws {
        let cache = try makeCache(budget: 1)
        let provider = makeProvider(cache: cache, decoder: SpyRawDecoder())
        let key = provider.cacheKey(for: photoID)
        try await cache.store(Data(repeating: 0, count: 1), for: key)
        let operationRan = AsyncFlag()

        let task = Task {
            await provider.withVisiblePin(photoID: photoID) {
                await operationRan.set()
            }
        }

        // Give the task a chance to pin, run the (instant) operation, and
        // reach its cancellation wait.
        await waitUntilTrue("the operation to run") { await operationRan.isSet }

        // The operation this task's caller would normally run (e.g. a
        // thumbnail load) has long since finished by now -- the entry must
        // still be pinned, proving the pin lasts past the operation's own
        // duration, not just for it.
        try await Task.sleep(for: .milliseconds(50))
        let pinnedWellAfterOperationFinished = await provider.isPinned(photoID: photoID)
        XCTAssertTrue(
            pinnedWellAfterOperationFinished,
            "must stay pinned for the whole task lifetime, not just while the operation is in flight"
        )
        try await cache.evictIfNeeded()
        let survivedEvictionWhilePinned = await cache.contains(key)
        XCTAssertTrue(survivedEvictionWhilePinned)

        task.cancel()
        // Awaiting `task.value` only resolves once `withVisiblePin`'s own
        // body has fully returned -- proving unpin happens inline, before
        // this task is considered finished, not from a detached Task that
        // could still be racing after this await returns.
        await task.value

        let unpinnedAfterCancellation = await provider.isPinned(photoID: photoID)
        XCTAssertFalse(unpinnedAfterCancellation, "must unpin once cancelled, inline in the same structured task")
    }

    // MARK: - Cache budget

    /// Review round 1, Important #3: `ThumbnailProvider.setByteBudget(_:)`
    /// is a passthrough added for the iPad's cache-budget settings screen
    /// (Task 7 Step 5) with no prior test coverage. This proves it genuinely
    /// forwards to the underlying `DiskCache` -- lowering the budget through
    /// the provider must evict over-budget entries immediately, the same
    /// contract `DiskCacheTests.testLoweringTheBudgetPrunesImmediately`
    /// asserts directly against `DiskCache` -- rather than being a no-op
    /// that only updates some provider-local value nothing reads.
    func testSetByteBudgetForwardsToTheUnderlyingCacheAndPrunesImmediately() async throws {
        let cache = try makeCache(budget: 10_000)
        let provider = makeProvider(cache: cache, decoder: SpyRawDecoder())
        for index in 0..<5 {
            try await cache.store(Data(repeating: 0, count: 100), for: CacheKey("budget-e\(index)"))
        }
        let before = await cache.totalByteCount
        XCTAssertEqual(before, 500)

        try await provider.setByteBudget(250)

        let after = await cache.totalByteCount
        XCTAssertLessThanOrEqual(
            after, 250,
            "provider.setByteBudget did not forward to the cache -- entries were not pruned"
        )
        let budget = await cache.byteBudget
        XCTAssertEqual(budget, 250)
    }

    // MARK: - Diagnostics

    func testCacheWriteFailureIsRecordedRatherThanReportedAsCached() async throws {
        try XCTSkipUnless(canSimulateReadOnlyDirectory, "Test must not run as root")

        let cache = try makeCache()
        let provider = makeProvider(cache: cache, decoder: SpyRawDecoder())
        try setPosixPermissions(0o555, at: cacheDirectory)
        defer { try? setPosixPermissions(0o755, at: cacheDirectory) }

        // The bytes still come back — a cache miss is not a display failure.
        let data = try await provider.thumbnailData(for: photoID, sourceURL: sourceURL)
        XCTAssertFalse(data.isEmpty)

        let diagnostics = await provider.diagnostics
        XCTAssertNotNil(
            diagnostics.lastCacheWriteFailure,
            "A failed cache write was silently reported as stored"
        )
        XCTAssertEqual(diagnostics.stores, 0)
    }
}

extension XCTestCase {
    /// Polls an async condition. Named separately from the RawProcessingCore
    /// helper because test targets don't share code.
    func waitUntilTrue(
        _ description: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @Sendable () async -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for \(description)", file: file, line: line)
    }
}
