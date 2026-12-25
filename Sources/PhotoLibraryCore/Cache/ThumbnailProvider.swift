import CoreImage
import Localization
import Foundation
import RawProcessingCore
import os

public enum ThumbnailError: Error, Equatable, Sendable {
    /// Not cached and the drive holding the original isn't connected.
    case unavailableOffline(PhotoID)
    case decoding(RawDecodingError)
    case renderFailed
}

extension ThumbnailError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unavailableOffline:
            return L10n.t("This photo hasn't been cached yet and its drive isn't connected.")
        case .decoding(let error):
            return error.errorDescription
        case .renderFailed:
            return L10n.t("The thumbnail couldn't be rendered.")
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .unavailableOffline:
            return L10n.t("Reconnect the drive to generate a thumbnail.")
        case .decoding(let error):
            return error.recoverySuggestion
        case .renderFailed:
            return L10n.t("Try again.")
        }
    }
}

/// Observable counters.
///
/// Addendum §3.4 requires a failed cache write to stay visible rather than
/// being silently reported as cached. There is no UI warning channel in this
/// stage, so it surfaces here — and the same counters let tests assert "decoded
/// exactly once" without reaching into private state.
public struct ThumbnailDiagnostics: Sendable, Equatable {
    public var cacheHits = 0
    public var decodes = 0
    public var stores = 0
    /// Results that came back after an invalidate or a cancel, and were dropped
    /// rather than written back.
    public var staleResultsDiscarded = 0
    /// Set when the bytes were produced but couldn't be persisted — the
    /// thumbnail still displays, it just won't survive a relaunch.
    public var lastCacheWriteFailure: String?

    public init() {}
}

/// Cached grid thumbnails.
///
/// Spec §6.1 requires an offline library to keep showing its cached thumbnails,
/// so the cache is checked before the drive is ever touched — that check is also
/// what meets the 300 ms budget in spec §11.
///
/// There are two kinds: the **neutral** render of the source RAW, and the photo
/// with its edits (D-067). Each has its own cache entry. An edited one also
/// stores which edits it shows, so an old picture is noticed and made again.
public actor ThumbnailProvider {
    public static let defaultPixelDimension = 512

    /// More than two renders at once barely add throughput, but they use far more
    /// memory and make both the visible cells and the editor wait longer.
    public static let defaultMaximumConcurrentRenders = 2

    private let cache: DiskCache
    private let decoder: any RawDecoding
    private let renderService: ImageRenderService
    private let pixelDimension: Int
    private let jpegQuality: Double
    private let maximumConcurrentRenders: Int
    private let edits: EditedThumbnailSource?
    /// The edits whose thumbnail is known to be up to date, and what it shows.
    private var checkedEdits: [PhotoID: (version: PhotoEditVersion, content: Data)] = [:]
    /// The edits of a photo as the latest read found them. Reads can end in
    /// another order than they began.
    private var newestEdits: [PhotoID: (read: UInt64, file: FileFingerprint?, content: Data)] = [:]
    private var readCounter: UInt64 = 0

    /// One render, shared by every caller that wants the same key.
    private struct Producer {
        let generation: UInt64
        let render: @Sendable () async throws -> Data
        let store: @Sendable (Data) async throws -> Void
        let priority: TaskPriority
        /// `nil` exactly while the key waits in `queue`.
        var task: Task<Void, Never>?
        var waiters: [UInt64: CheckedContinuation<Data, Error>]
    }

    private var producers: [CacheKey: Producer] = [:]
    /// Keys that wait for a place, oldest first.
    private var queue: [CacheKey] = []
    /// Renders that only replace a picture. They run one at a time and only
    /// while no tile is empty, so scrolling is as fast as without them.
    private var replacements: Set<CacheKey> = []
    private var isReplacing = false
    /// Renders that are really running, including cancelled ones that have not
    /// ended yet: a decode can't be interrupted, so it still uses the memory.
    private var activeRenders = 0
    /// Render tasks that have not returned yet, so also those that only store
    /// their result. Test observability only: a dropped render has no waiter
    /// left that a test could await.
    private(set) var unfinishedRenders = 0
    private var generationCounter: UInt64 = 0
    private var waiterCounter: UInt64 = 0

    public private(set) var diagnostics = ThumbnailDiagnostics()

    public init(
        cache: DiskCache,
        decoder: any RawDecoding = CoreImageRawDecoder(),
        renderService: ImageRenderService = ImageRenderService(),
        pixelDimension: Int = ThumbnailProvider.defaultPixelDimension,
        jpegQuality: Double = 0.8,
        maximumConcurrentRenders: Int = ThumbnailProvider.defaultMaximumConcurrentRenders,
        edits: EditedThumbnailSource? = nil
    ) {
        self.cache = cache
        self.decoder = decoder
        self.renderService = renderService
        self.pixelDimension = pixelDimension
        self.jpegQuality = jpegQuality
        self.maximumConcurrentRenders = max(1, maximumConcurrentRenders)
        self.edits = edits
    }

    public nonisolated func cacheKey(for photoID: PhotoID) -> CacheKey {
        CacheKey.thumbnail(photoID: photoID, pixelDimension: pixelDimension)
    }

    private nonisolated func editedKey(for photoID: PhotoID) -> CacheKey {
        CacheKey.editedThumbnail(photoID: photoID, pixelDimension: pixelDimension)
    }

    // MARK: - For a tile

    /// Hands over the picture of a tile. A picture that is at hand comes first,
    /// so scrolling never waits for a render, and a better one may follow.
    ///
    /// - Parameters:
    ///   - showsEdits: Shows the photo as it was edited, if it was.
    ///   - sourceURL: Called only when the file is needed. It throws when the
    ///     file cannot be reached.
    public func load(
        _ photo: PhotoAsset,
        showsEdits: Bool,
        version: PhotoEditVersion,
        sourceURL: @Sendable () async throws -> URL,
        show: @MainActor @Sendable (Data) -> Void
    ) async throws {
        let wantsEdits = showsEdits && photo.hasEdits && edits != nil
        var shown: EditedThumbnail?
        if wantsEdits, let cached = await cachedEditedThumbnail(for: photo.id) {
            shown = cached
            await show(cached.jpeg)
            // The content too: the newer picture may not have been stored.
            if let checked = checkedEdits[photo.id], checked.version == version, checked.content == cached.content {
                return
            }
        }
        var hasPicture = shown != nil
        if !hasPicture, let neutral = await cachedThumbnailData(for: photo.id) {
            hasPicture = true
            await show(neutral)
            if !wantsEdits { return }
        }

        do {
            let url = try await sourceURL()
            if wantsEdits {
                do {
                    let edited = try await editedThumbnail(
                        for: photo, sourceURL: url, shown: shown, hasPicture: hasPicture
                    )
                    checkedEdits[photo.id] = (version, edited.content)
                    if edited.content != shown?.content { await show(edited.jpeg) }
                    return
                } catch {
                    try Task.checkCancellation()
                    if error is CancellationError { throw error }
                    if hasPicture, shown == nil { return }
                    // The original is better than nothing, and than older edits.
                }
            }
            await show(try await thumbnailData(for: photo.id, sourceURL: url))
        } catch {
            try Task.checkCancellation()
            // The picture stays when the drive is away, the file is damaged
            // now, or the render was stopped.
            if !hasPicture { throw error }
        }
    }

    /// The best picture of a photo, for a place that shows it only once.
    public func bestThumbnailData(
        for photo: PhotoAsset, showsEdits: Bool, version: PhotoEditVersion,
        sourceURL: @Sendable () async throws -> URL
    ) async -> Data? {
        let best = OSAllocatedUnfairLock<Data?>(initialState: nil)
        try? await load(photo, showsEdits: showsEdits, version: version, sourceURL: sourceURL) { data in
            best.withLock { $0 = data }
        }
        return best.withLock { $0 }
    }

    private func cachedEditedThumbnail(for photoID: PhotoID) async -> EditedThumbnail? {
        let thumbnail = await cache.data(for: editedKey(for: photoID)).flatMap(EditedThumbnail.init(stored:))
        if thumbnail != nil { diagnostics.cacheHits += 1 }
        return thumbnail
    }

    /// The photo with the edits that are saved now. Returns `shown` when it
    /// already shows them.
    private func editedThumbnail(
        for photo: PhotoAsset, sourceURL: URL, shown: EditedThumbnail?, hasPicture: Bool
    ) async throws -> EditedThumbnail {
        guard let edits else { throw ThumbnailError.renderFailed }
        readCounter += 1
        let read = readCounter
        let adjustments = try await edits.loadAdjustments(photo)
        try Task.checkCancellation()
        let content = try EditedThumbnail.content(of: adjustments, in: photo)
        let isReplaced = { (newest: (read: UInt64, file: FileFingerprint?, content: Data)) in
            // Not for another file: each caller would replace the other's forever.
            newest.content != content && newest.file == photo.fingerprint
        }
        if let newest = newestEdits[photo.id], newest.read > read, isReplaced(newest) {
            // Saved again meanwhile.
            return try await editedThumbnail(for: photo, sourceURL: sourceURL, shown: shown, hasPicture: hasPicture)
        }
        if read >= newestEdits[photo.id]?.read ?? 0 {
            newestEdits[photo.id] = (read, photo.fingerprint, content)
        }
        if let shown, shown.content == content { return shown }
        if let stored = await cachedEditedThumbnail(for: photo.id), stored.content == content { return stored }

        let renderService = renderService, jpegQuality = jpegQuality
        // The crop is cut out of this size, and what is left should be sharp.
        let crop = adjustments.geometry.crop.map { max($0.width, $0.height, 0.25) } ?? 1
        let pixelDimension = Int(Double(pixelDimension) / min(1, crop))
        // Two versions of a photo are two renders, but only one of them stays.
        let key = CacheKey("\(editedKey(for: photo.id))-\(content.map { String(format: "%02x", $0) }.joined())")
        let jpeg = try await jpegData(for: key, isReplacement: hasPicture) {
            let image = try await edits.renderer.renderEdited(
                subject: PreviewSubject(photo.id.rawValue), url: sourceURL, adjustments: adjustments,
                targetPixelDimension: pixelDimension
            )
            return try await runOffActor(priority: .utility) {
                try Task.checkCancellation()
                return try renderService.jpegData(from: CIImage(cgImage: image.cgImage), quality: jpegQuality)
            }
        } store: { [weak self] jpeg in
            try await self?.storeEdited(EditedThumbnail(content: content, jpeg: jpeg), for: photo.id)
        }
        if let newest = newestEdits[photo.id], isReplaced(newest) {
            return try await editedThumbnail(for: photo, sourceURL: sourceURL, shown: shown, hasPicture: hasPicture)
        }
        return EditedThumbnail(content: content, jpeg: jpeg)
    }

    private func storeEdited(_ thumbnail: EditedThumbnail, for photoID: PhotoID) async throws {
        // A slow render of older edits must not replace the newer picture.
        guard newestEdits[photoID]?.content == thumbnail.content else { return }
        try await cache.store(thumbnail.stored, for: editedKey(for: photoID))
        // Newer edits came while this one waited for the cache, which may have
        // stored their picture first.
        if newestEdits[photoID]?.content != thumbnail.content { await cache.remove(editedKey(for: photoID)) }
    }

    // MARK: - Neutral thumbnails

    /// Cached JPEG bytes if present, without touching the source drive.
    public func cachedThumbnailData(for photoID: PhotoID) async -> Data? {
        let data = await cache.data(for: cacheKey(for: photoID))
        if data != nil { diagnostics.cacheHits += 1 }
        return data
    }

    /// Cached bytes, or a freshly rendered neutral thumbnail from the original.
    public func thumbnailData(
        for photoID: PhotoID,
        sourceURL: URL,
        isOnline: Bool = true
    ) async throws -> Data {
        let key = cacheKey(for: photoID)

        // Spec §6.1: the cache answers before anything looks at the drive, so an
        // unplugged library still fills its grid — and the decoder is never
        // consulted on a hit.
        if let cached = await cache.data(for: key) {
            diagnostics.cacheHits += 1
            return cached
        }
        guard isOnline else {
            throw ThumbnailError.unavailableOffline(photoID)
        }
        let decoder = decoder, renderService = renderService
        let pixelDimension = pixelDimension, jpegQuality = jpegQuality, cache = cache
        return try await jpegData(for: key) {
            // Spec §11: decoding never runs on the main thread. `runOffActor`
            // rather than a bare `Task.detached` so cancellation actually
            // reaches the decode.
            try await runOffActor(priority: .utility) {
                try Task.checkCancellation()
                let decoded = try decoder.decode(RawDecodeRequest(
                    url: sourceURL,
                    quality: .thumbnail(maximumPixelDimension: pixelDimension)
                ))
                try Task.checkCancellation()
                return try renderService.jpegData(from: decoded.image, quality: jpegQuality)
            }
        } store: { data in
            try await cache.store(data, for: key)
        }
    }

    /// The result of the one render for `key`, shared by everyone who waits.
    private func jpegData(
        for key: CacheKey,
        isReplacement: Bool = false,
        render: @escaping @Sendable () async throws -> Data,
        store: @escaping @Sendable (Data) async throws -> Void
    ) async throws -> Data {
        waiterCounter += 1
        let waiterID = waiterCounter

        let outcome: Result<Data, Error>
        do {
            let data = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    join(
                        key: key, isReplacement: isReplacement, render: render, store: store,
                        waiterID: waiterID, continuation: continuation
                    )
                }
            } onCancel: {
                // Leaving is what decides whether the render carries on for the
                // other waiters or stops because nobody wants it any more.
                Task { await self.leave(key: key, waiterID: waiterID) }
            }
            outcome = .success(data)
        } catch {
            outcome = .failure(error)
        }

        // A cancelled caller gets a cancellation, never bytes — even when the
        // shared producer finished successfully for somebody else.
        try Task.checkCancellation()

        switch outcome {
        case .success(let data):
            return data
        case .failure(let error):
            throw Self.mapError(error)
        }
    }

    /// Drops the cached bytes and makes sure nothing in flight can put them back.
    public func invalidate(photoID: PhotoID) async {
        let key = cacheKey(for: photoID)
        // A render that started before the invalidation has stale pixels by
        // definition. Dropping it from `producers` is what stops
        // `storeIfCurrent` accepting the result later, even if the decoder
        // ignores the cancel and returns normally.
        drop(key)
        let editedKey = editedKey(for: photoID)
        for other in Array(producers.keys) where other.rawValue.hasPrefix(editedKey.rawValue) { drop(other) }
        checkedEdits[photoID] = nil
        newestEdits[photoID] = nil
        await cache.remove(key)
        await cache.remove(editedKey)
    }

    /// Stops every waiting and running render. For teardown, or when the library goes away.
    public func cancelAll() {
        for key in Array(producers.keys) { drop(key) }
    }

    /// Renders that are running or waiting for a place.
    public var inFlightCount: Int { producers.count }

    /// Test observability only, like `waiterCount(for:)`.
    var queuedCount: Int { queue.count }

    /// How many callers are currently waiting on the shared render for
    /// `photoID`.
    ///
    /// Test observability only, and `internal` so it stays out of the public
    /// surface. `inFlightCount` counts *producers*, which can't distinguish
    /// "one render, one waiter" from "one render, three waiters" — and the
    /// coalescing and per-waiter cancellation rules in addendum §3.3 are
    /// entirely about that difference. Without it a test has to guess when the
    /// second waiter attached, which is exactly the kind of sleep-based
    /// guessing the addendum rules out.
    func waiterCount(for photoID: PhotoID) -> Int {
        producers[cacheKey(for: photoID)]?.waiters.count ?? 0
    }

    /// Keeps a thumbnail alive while its cell is visible (spec §8.3).
    /// Safe to call before the entry exists — the pin applies to whatever is
    /// stored under the key later.
    public func pin(photoID: PhotoID) async {
        await cache.pin(cacheKey(for: photoID))
        await cache.pin(editedKey(for: photoID))
    }

    public func unpin(photoID: PhotoID) async {
        await cache.unpin(cacheKey(for: photoID))
        await cache.unpin(editedKey(for: photoID))
    }

    /// Whether `photoID`'s cache entry is currently protected from
    /// eviction. Test/diagnostic observability for `pin`/`unpin`/
    /// `withVisiblePin`'s effect on the underlying `DiskCache`.
    public func isPinned(photoID: PhotoID) async -> Bool {
        await cache.isPinned(cacheKey(for: photoID))
    }

    /// Runs `operation` (typically a thumbnail load) under `photoID`'s
    /// pin, and keeps it pinned for the caller's entire task lifetime
    /// afterward -- not just while `operation` itself is in flight -- so a
    /// cell stays protected for as long as it's actually on screen, past
    /// whatever load first put its thumbnail there.
    ///
    /// Owns the *whole* pin/operation/wait/unpin contract as one atomic
    /// unit rather than leaving a caller to compose `pin()`, its own load,
    /// and `unpin()` correctly by hand -- two prior review rounds on this
    /// exact call site got that composition wrong in two different ways:
    /// unpinning the moment a *sibling* `async let` operation finished
    /// (protecting only the load's duration, not the display's), and
    /// running pin and the operation as `async let` siblings with no
    /// ordering guarantee between them at all (`operation` could start,
    /// decode, and store -- triggering `DiskCache`'s own immediate
    /// `evictIfNeeded()` -- before `pin` had actually landed on the cache,
    /// defeating `DiskCache.store`'s "pin before store" contract that
    /// `ThumbnailProviderTests.testPinBeforeStoreProtectsTheEntryThatArrivesLater`
    /// already guards). Pinning and running `operation` are sequential
    /// statements here, not concurrent siblings, so `operation` can never
    /// start until `pin`'s effect on the actor is already committed.
    ///
    /// After `operation` returns, suspends until this task is cancelled --
    /// `Task.sleep` is cooperative: cancellation interrupts it immediately
    /// by throwing `CancellationError`, however long the nominal duration,
    /// so only being cancelled ever ends the wait, never the duration
    /// itself -- and only then unpins, awaited directly here in this same
    /// structured task. A caller never needs its own `async let` or a
    /// separate unstructured `Task { unpin() }` that could race any of
    /// this.
    public func withVisiblePin(photoID: PhotoID, operation: @Sendable () async -> Void) async {
        await pin(photoID: photoID)
        // A task that was replaced meanwhile must not touch its cell anymore.
        guard !Task.isCancelled else { return await unpin(photoID: photoID) }
        await operation()
        // A cell is never visible for anywhere close to this long -- this
        // is just "effectively forever, until cancelled." Deliberately not
        // `.seconds(Int64.max)`: converting a duration that large down to
        // nanoseconds for the underlying clock overflows `Int64`, crashing
        // rather than sleeping. A century comfortably avoids that while
        // still being unreachable in practice.
        try? await Task.sleep(for: .seconds(60 * 60 * 24 * 365 * 100))
        await unpin(photoID: photoID)
    }

    public func resetDiagnostics() {
        diagnostics = ThumbnailDiagnostics()
    }

    /// Forwards to the underlying `DiskCache`'s own `setByteBudget(_:)`,
    /// which applies the new budget and evicts over-budget entries
    /// immediately. `cache` is otherwise `private` -- this is the smallest
    /// passthrough that lets a caller (the iPad app's cache-budget settings
    /// screen, Task 7) change the budget without this type exposing its
    /// whole `DiskCache` publicly.
    public func setByteBudget(_ budget: Int64) async throws {
        try await cache.setByteBudget(budget)
    }

    // MARK: - Producer lifecycle

    private func join(
        key: CacheKey,
        isReplacement: Bool,
        render: @escaping @Sendable () async throws -> Data,
        store: @escaping @Sendable (Data) async throws -> Void,
        waiterID: UInt64,
        continuation: CheckedContinuation<Data, Error>
    ) {
        // `leave` may already have run for a caller cancelled before this point,
        // and it won't run again.
        guard !Task.isCancelled else {
            continuation.resume(throwing: CancellationError())
            return
        }
        if producers[key] != nil {
            // Spec addendum §3.3: many waiters, at most one decode.
            producers[key]?.waiters[waiterID] = continuation
            // An empty tile wants it now, so it no longer waits for its turn.
            if !isReplacement, replacements.remove(key) != nil { startRenders() }
            return
        }
        generationCounter += 1
        producers[key] = Producer(
            generation: generationCounter,
            render: render,
            store: store,
            priority: Task.currentPriority,
            waiters: [waiterID: continuation]
        )
        queue.append(key)
        if isReplacement { replacements.insert(key) }
        startRenders()
    }

    /// Answers a cancelled waiter at once, and drops the render when it was the
    /// last one. Does nothing when the waiter already has its result.
    private func leave(key: CacheKey, waiterID: UInt64) {
        guard let waiter = producers[key]?.waiters.removeValue(forKey: waiterID) else { return }
        if producers[key]?.waiters.isEmpty == true { drop(key) }
        waiter.resume(throwing: CancellationError())
    }

    /// Forgets the render for `key`. A waiting one leaves the queue; a running
    /// one is cancelled, and keeps its place until it has really ended.
    private func drop(_ key: CacheKey) {
        guard let producer = producers.removeValue(forKey: key) else { return }
        replacements.remove(key)
        if let task = producer.task {
            task.cancel()
        } else {
            queue.removeAll { $0 == key }
        }
        for waiter in producer.waiters.values { waiter.resume(throwing: CancellationError()) }
    }

    private func startRenders() {
        while activeRenders < maximumConcurrentRenders,
              let place = queue.firstIndex(where: { !replacements.contains($0) }) ?? (isReplacing ? nil : queue.indices.first) {
            let key = queue.remove(at: place)
            guard let producer = producers[key] else { continue }
            let isReplacement = replacements.remove(key) != nil
            if isReplacement { isReplacing = true }
            activeRenders += 1
            unfinishedRenders += 1
            diagnostics.decodes += 1
            producers[key]?.task = Task(priority: producer.priority) {
                await self.run(producer, for: key, isReplacement: isReplacement)
            }
        }
    }

    private func run(_ producer: Producer, for key: CacheKey, isReplacement: Bool) async {
        defer { unfinishedRenders -= 1 }
        let result: Result<Data, Error>
        do {
            result = .success(try await producer.render())
        } catch {
            result = .failure(error)
        }
        activeRenders -= 1
        if isReplacement { isReplacing = false }
        startRenders()

        if case .success(let data) = result {
            await storeIfCurrent(data, of: producer, for: key)
        }
        // Checked again: the key may have been dropped, or replaced, meanwhile.
        guard producers[key]?.generation == producer.generation,
              let producer = producers.removeValue(forKey: key) else { return }
        for waiter in producer.waiters.values { waiter.resume(with: result) }
    }

    /// Writes the bytes back only if this render is still the one the provider
    /// is waiting on. An `invalidate` or a last-waiter cancel removes the
    /// producer entry, and that absence is what rejects a late result — no
    /// cooperation required from the decoder.
    private func storeIfCurrent(_ data: Data, of producer: Producer, for key: CacheKey) async {
        guard producers[key]?.generation == producer.generation else {
            diagnostics.staleResultsDiscarded += 1
            return
        }
        do {
            try await producer.store(data)
            diagnostics.stores += 1
            diagnostics.lastCacheWriteFailure = nil
        } catch {
            // The thumbnail is already rendered and will still be shown; it just
            // won't survive a relaunch. Recorded rather than swallowed so
            // "disk full" doesn't look like a silent success.
            diagnostics.lastCacheWriteFailure =
                (error as? LocalizedError)?.errorDescription
                    ?? (error as NSError).localizedDescription
        }
    }

    /// Keeps internal render/encode failures from leaking to the UI as
    /// something it has no next step for (addendum §3.3).
    private static func mapError(_ error: Error) -> Error {
        switch error {
        case let error as ThumbnailError:
            return error
        case let error as RawDecodingError:
            return ThumbnailError.decoding(error)
        case is ImageRenderError:
            return ThumbnailError.renderFailed
        case is CancellationError:
            return error
        default:
            return error
        }
    }
}
