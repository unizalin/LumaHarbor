import Foundation
import os

/// Bounded cache of materialized interactive and high-quality RAW bases.
internal actor DecodedPreviewCache {
    internal struct Key: Hashable, Sendable {
        private enum RecipeIdentity: Hashable, Sendable {
            case systemNative(lensCorrectionEnabled: Bool)
            case exact(LensCorrectionAdjustments, RawRenderingCompatibility, RawCameraProfileRequest?, ResolvedRawRenderRecipe)
        }

        let standardizedPath: String
        let fileResourceIdentifier: String
        let fileSize: Int64
        let modificationTime: TimeInterval
        let generationIdentifier: String?
        let decoderIdentifier: DecoderIdentifier
        let quality: DecodeQuality
        let whiteBalance: RawWhiteBalance
        private let recipeIdentity: RecipeIdentity

        var sharesNativeSystemBase: Bool {
            if case .systemNative = recipeIdentity { return true }
            return false
        }

        static func make(
            request: RawDecodeRequest,
            decoderIdentifier: DecoderIdentifier,
            resolvedRecipe: ResolvedRawRenderRecipe
        ) -> Self? {
            guard request.quality.maximumPixelDimension != nil else { return nil }
            let path = request.url.standardizedFileURL.path
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let values = try? url.resourceValues(forKeys: [
                .fileResourceIdentifierKey,
                .fileSizeKey,
                .contentModificationDateKey,
                .generationIdentifierKey
            ])
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let attributeSize = (attributes?[.size] as? NSNumber)?.int64Value
            let attributeModificationTime = (attributes?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate
            let fileIdentifier = values?.fileResourceIdentifier.map { String(describing: $0) }
                ?? (attributes?[.systemFileNumber]).map { String(describing: $0) }
            guard let fileIdentifier,
                  let fileSize = attributeSize ?? values?.fileSize.map(Int64.init),
                  let modificationTime = attributeModificationTime ?? values?.contentModificationDate?.timeIntervalSinceReferenceDate
            else { return nil }
            // Native CIRAWFilter ignores Adobe intent, profile diagnostics,
            // and the lens amounts applied later by AdjustmentPipeline.
            let recipeIdentity: RecipeIdentity
            if decoderIdentifier == CoreImageRawDecoder.systemIdentifier, resolvedRecipe.effectivePolicy == .native {
                recipeIdentity = .systemNative(lensCorrectionEnabled: request.lensCorrection.decoderShouldEnableLensCorrection)
            } else {
                recipeIdentity = .exact(
                    request.lensCorrection, request.rawRenderingCompatibility, request.cameraProfileRequest, resolvedRecipe
                )
            }
            return Self(
                standardizedPath: path,
                fileResourceIdentifier: fileIdentifier,
                fileSize: fileSize,
                modificationTime: modificationTime,
                generationIdentifier: values?.generationIdentifier.map { String(describing: $0) },
                decoderIdentifier: decoderIdentifier,
                quality: request.quality,
                whiteBalance: request.whiteBalance,
                recipeIdentity: recipeIdentity
            )
        }
    }

    fileprivate final class Allocation: Sendable {
        let bytes: Int
        private let budget: OSAllocatedUnfairLock<Int>

        init(bytes: Int, budget: OSAllocatedUnfairLock<Int>) {
            self.bytes = bytes
            self.budget = budget
            budget.withLock { $0 += bytes }
        }

        deinit {
            budget.withLock { $0 -= bytes }
        }
    }

    struct Base: Sendable {
        let image: DecodedRawImage
        // An evicted base still uses the budget while a renderer owns it.
        fileprivate let allocation: Allocation
    }

    enum Decoded: Sendable {
        case retained(Base)
        case uncached(DecodedRawImage)

        var image: DecodedRawImage {
            switch self {
            case .retained(let base): base.image
            case .uncached(let image): image
            }
        }
    }

    enum DecodeLookup: Sendable {
        case cached(Base)
        case inFlight(AsyncStream<Result<Decoded, Error>>)

        /// Consumes this lookup's single waiter.
        func value() async throws -> Decoded {
            switch self {
            case .cached(let base):
                try Task.checkCancellation()
                return .retained(base)
            case .inFlight(let results):
                // Even a caller that is already cancelled must enter next() so
                // the stream terminates and releases its waiter.
                var iterator = results.makeAsyncIterator()
                let result = await iterator.next()
                try Task.checkCancellation()
                guard let result else { throw CancellationError() }
                return try result.get()
            }
        }
    }

    struct DecodeContext: Sendable {
        fileprivate let generation: UInt64
        fileprivate let flight: InFlight?
    }

    fileprivate final class InFlight: Sendable {
        typealias Results = AsyncStream<Result<Decoded, Error>>

        struct Waiter {
            let id = UUID()
            let results: Results
            let continuation: Results.Continuation

            init() {
                (results, continuation) = Results.makeStream(bufferingPolicy: .bufferingNewest(1))
            }
        }

        private struct State {
            var task: Task<Void, Never>?
            var waiters: [UUID: Results.Continuation] = [:]
            var openPath: String?
        }

        // Stream cancellation can run off the cache actor. Close the flight
        // synchronously when its last waiter leaves so no later request joins it.
        private let state = OSAllocatedUnfairLock(initialState: State())

        var isActive: Bool { state.withLock { $0.task != nil } }
        /// The open photo, while this flight only prepares another one.
        var openPath: String? { state.withLock { $0.openPath } }

        init(openPath: String?) {
            state.withLock { $0.openPath = openPath }
        }

        func start(_ task: Task<Void, Never>, firstWaiter: Waiter) {
            state.withLock {
                $0.task = task
                $0.waiters[firstWaiter.id] = firstWaiter.continuation
            }
        }

        func join(_ waiter: Waiter, openPath: String?) -> Bool {
            state.withLock {
                guard $0.task != nil else { return false }
                $0.waiters[waiter.id] = waiter.continuation
                // The prepared photo was opened, so its base gets the usual place.
                if openPath == nil { $0.openPath = nil }
                return true
            }
        }

        func cancelWaiter(_ id: UUID) -> Bool {
            let task = state.withLock { state -> Task<Void, Never>? in
                guard state.waiters.removeValue(forKey: id) != nil, state.waiters.isEmpty else { return nil }
                defer { state.task = nil }
                return state.task
            }
            task?.cancel()
            return task != nil
        }

        func finish(_ result: Result<Decoded, Error>) {
            let waiters = state.withLock { state in
                defer { state = State() }
                return state.waiters
            }
            for waiter in waiters.values {
                waiter.yield(result)
                waiter.finish()
            }
        }
    }

    private struct Entry {
        let base: Base
        var lastUse: UInt64
    }

    private struct Materialization {
        let id = UUID()
        let flight: InFlight?
    }

    private let maxEntries: Int
    nonisolated let maxBytes: Int
    private var clock: UInt64 = 0
    private var generation: UInt64 = 0
    private var entries: [Key: Entry] = [:]
    private var inFlight: [Key: InFlight] = [:]
    private var materializing: [Key: Materialization] = [:]
    private let budget = OSAllocatedUnfairLock(initialState: 0)

    init(maxEntries: Int = 3, maxBytes: Int = 48 * 1_024 * 1_024) {
        self.maxEntries = max(1, maxEntries)
        self.maxBytes = max(1, maxBytes)
    }

    nonisolated var allocatedBytes: Int { budget.withLock { $0 } }

    /// Inspects the retained cache for tests. Renderers use `lookupOrStartDecode` to join in-flight work.
    func lookup(_ key: Key) -> (base: Base?, context: DecodeContext) {
        (cachedBase(for: key), DecodeContext(generation: generation, flight: nil))
    }

    /// - Parameter openPath: Set when the decode only prepares a photo. Its base
    ///   is kept if there is room next to both bases of the photo at this path.
    func lookupOrStartDecode(
        for key: Key,
        priority: TaskPriority,
        preparingNextTo openPath: String? = nil,
        load: @escaping @Sendable (DecodeContext) async throws -> Decoded
    ) throws -> DecodeLookup {
        if let existing = try existingDecode(for: key, preparingNextTo: openPath) { return existing }
        let signposter = RawDecodeSignposts.signposter
        let waiter = InFlight.Waiter()
        signposter.emitEvent("Decoded Preview Cache Miss")
        let flight = InFlight(openPath: openPath)
        let context = DecodeContext(generation: generation, flight: flight)
        let task = Task(priority: priority) {
            let result: Result<Decoded, Error>
            do {
                try Task.checkCancellation()
                result = .success(try await load(context))
            } catch {
                result = .failure(error)
            }
            removeFlight(flight, for: key)
            flight.finish(result)
        }
        flight.start(task, firstWaiter: waiter)
        inFlight[key] = flight
        return lookup(for: waiter, key: key, flight: flight)
    }

    func existingDecode(for key: Key, preparingNextTo openPath: String? = nil) throws -> DecodeLookup? {
        try Task.checkCancellation()
        let signposter = RawDecodeSignposts.signposter
        if let base = cachedBase(for: key) {
            signposter.emitEvent("Decoded Preview Cache Hit")
            return .cached(base)
        }
        if let flight = inFlight[key] {
            let waiter = InFlight.Waiter()
            if flight.join(waiter, openPath: openPath) {
                signposter.emitEvent("Decoded Preview Cache In-Flight Join")
                return lookup(for: waiter, key: key, flight: flight)
            }
        }
        return nil
    }

    private func lookup(for waiter: InFlight.Waiter, key: Key, flight: InFlight) -> DecodeLookup {
        let id = waiter.id
        waiter.continuation.onTermination = { [weak self, weak flight] termination in
            guard case .cancelled = termination, let flight, flight.cancelWaiter(id) else { return }
            Task { await self?.removeFlight(flight, for: key) }
        }
        return .inFlight(waiter.results)
    }

    private func removeFlight(_ flight: InFlight, for key: Key) {
        if inFlight[key] === flight { inFlight[key] = nil }
        if materializing[key]?.flight === flight { materializing[key] = nil }
    }

    private func cachedBase(for key: Key) -> Base? {
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.lastUse = clock
        entries[key] = entry
        return entry.base
    }

    /// Whether a prepared photo fits next to the draft and the sharp base of
    /// the open one, without removing either. The sharp one may still be missing.
    /// - Parameter bytes: `nil` for a photo of the same size.
    func hasRoomToPrepare(_ bytes: Int? = nil, nextTo openPath: String) -> Bool {
        let open = entries.filter { $0.key.standardizedPath == openPath }
        guard let size = open.values.map(\.base.allocation.bytes).max() else { return false }
        let running = materializing.filter { $0.value.flight?.isActive != false }.keys
        let sharpIsMissing = open.count + running.count { $0.standardizedPath == openPath } < 2
        guard open.count + running.count + (sharpIsMissing ? 1 : 0) < maxEntries else { return false }
        let removable = entries.values.reduce(0) { $0 + $1.base.allocation.bytes }
            - open.values.reduce(0) { $0 + $1.base.allocation.bytes }
        return allocatedBytes - removable + (sharpIsMissing ? size : 0) + (bytes ?? size) <= maxBytes
    }

    func materializedBase(
        for key: Key, bytes: Int, context: DecodeContext,
        materialize: @Sendable () async -> DecodedRawImage?
    ) async -> Base? {
        // A replacement can arrive before the cancelled flight's actor cleanup.
        materializing = materializing.filter { $0.value.flight?.isActive != false }
        guard generation == context.generation, context.flight?.isActive != false, !Task.isCancelled,
              materializing[key] == nil,
              bytes > 0, bytes <= maxBytes, materializing.count < maxEntries else { return nil }
        if let cached = cachedBase(for: key) { return cached }

        let openPath = context.flight?.openPath
        if let openPath, !hasRoomToPrepare(bytes, nextTo: openPath) { return nil }
        // A photo loses its latest base last, also when another one was prepared
        // after it: a drag starts with the draft that the sharp picture replaces.
        let latest = entries.filter { $0.key.standardizedPath == key.standardizedPath }
            .max { $0.value.lastUse < $1.value.lastUse }?.key
        while entries.count + materializing.count >= maxEntries || allocatedBytes > maxBytes - bytes {
            let others = entries.filter { openPath == nil ? $0.key != latest : $0.key.standardizedPath != openPath }
            let victims = others.isEmpty && openPath == nil ? entries : others
            guard let victim = victims.min(by: { $0.value.lastUse < $1.value.lastUse })?.key else { return nil }
            entries[victim] = nil
        }
        let allocation = Allocation(bytes: bytes, budget: budget)
        let reservation = Materialization(flight: context.flight)
        materializing[key] = reservation
        defer {
            if materializing[key]?.id == reservation.id { materializing[key] = nil }
        }
        // Keep the byte reservation until even non-cooperative work returns.
        guard let image = await materialize(), context.flight?.isActive != false, !Task.isCancelled else { return nil }

        let base = Base(image: image, allocation: allocation)
        if generation == context.generation {
            clock &+= 1
            entries[key] = Entry(base: base, lastUse: clock)
        }
        return base
    }

    func removeAll() {
        generation &+= 1
        entries.removeAll(keepingCapacity: true)
        inFlight.removeAll(keepingCapacity: true)
    }
}
