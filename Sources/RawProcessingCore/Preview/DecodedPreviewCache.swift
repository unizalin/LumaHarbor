import Foundation
import os

/// Bounded cache of materialized interactive and high-quality RAW bases.
internal actor DecodedPreviewCache {
    internal struct Key: Hashable, Sendable {
        let standardizedPath: String
        let fileResourceIdentifier: String
        let fileSize: Int64
        let modificationTime: TimeInterval
        let generationIdentifier: String?
        let decoderIdentifier: DecoderIdentifier
        let quality: DecodeQuality
        let whiteBalance: RawWhiteBalance
        let lensCorrection: LensCorrectionAdjustments
        let rawRenderingCompatibility: RawRenderingCompatibility
        let cameraProfileRequest: RawCameraProfileRequest?
        let resolvedRecipe: ResolvedRawRenderRecipe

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
            return Self(
                standardizedPath: path,
                fileResourceIdentifier: fileIdentifier,
                fileSize: fileSize,
                modificationTime: modificationTime,
                generationIdentifier: values?.generationIdentifier.map { String(describing: $0) },
                decoderIdentifier: decoderIdentifier,
                quality: request.quality,
                whiteBalance: request.whiteBalance,
                lensCorrection: request.lensCorrection,
                rawRenderingCompatibility: request.rawRenderingCompatibility,
                cameraProfileRequest: request.cameraProfileRequest,
                resolvedRecipe: resolvedRecipe
            )
        }
    }

    fileprivate final class Allocation: Sendable {
        private let bytes: Int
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
        case inFlight(Task<Decoded, Error>)

        func value() async throws -> Decoded {
            try Task.checkCancellation()
            switch self {
            case .cached(let base):
                return .retained(base)
            case .inFlight(let task):
                // The cache owns the task. A caller only cancels its own render.
                let result = await task.result
                try Task.checkCancellation()
                return try result.get()
            }
        }
    }

    private struct Entry {
        let base: Base
        var lastUse: UInt64
    }

    private let maxEntries: Int
    nonisolated let maxBytes: Int
    private var clock: UInt64 = 0
    private var generation: UInt64 = 0
    private var entries: [Key: Entry] = [:]
    private var inFlight: [Key: Task<Decoded, Error>] = [:]
    private var materializing: Set<Key> = []
    private let budget = OSAllocatedUnfairLock(initialState: 0)

    init(maxEntries: Int = 3, maxBytes: Int = 48 * 1_024 * 1_024) {
        self.maxEntries = max(1, maxEntries)
        self.maxBytes = max(1, maxBytes)
    }

    nonisolated var allocatedBytes: Int { budget.withLock { $0 } }

    func lookup(_ key: Key) -> (base: Base?, generation: UInt64) {
        (cachedBase(for: key), generation)
    }

    func lookupOrStartDecode(
        for key: Key,
        priority: TaskPriority,
        load: @escaping @Sendable (UInt64) async throws -> Decoded
    ) throws -> DecodeLookup {
        try Task.checkCancellation()
        let signposter = RawDecodeSignposts.signposter
        if let base = cachedBase(for: key) {
            signposter.emitEvent("Decoded Preview Cache Hit")
            return .cached(base)
        }
        if let task = inFlight[key] {
            signposter.emitEvent("Decoded Preview Cache In-Flight Join")
            return .inFlight(task)
        }

        signposter.emitEvent("Decoded Preview Cache Miss")
        let generation = self.generation
        let task = Task(priority: priority) {
            defer {
                // Clearing the cache allows a replacement decode for the same key.
                if self.generation == generation { inFlight[key] = nil }
            }
            return try await load(generation)
        }
        inFlight[key] = task
        return .inFlight(task)
    }

    private func cachedBase(for key: Key) -> Base? {
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.lastUse = clock
        entries[key] = entry
        return entry.base
    }

    func materializedBase(
        for key: Key, bytes: Int, generation: UInt64,
        materialize: @Sendable () async -> DecodedRawImage?
    ) async -> Base? {
        guard self.generation == generation, !materializing.contains(key),
              bytes > 0, bytes <= maxBytes, materializing.count < maxEntries else { return nil }
        if let cached = cachedBase(for: key) { return cached }

        while entries.count + materializing.count >= maxEntries || allocatedBytes > maxBytes - bytes {
            guard let victim = entries.min(by: { $0.value.lastUse < $1.value.lastUse })?.key else { return nil }
            entries[victim] = nil
        }
        let allocation = Allocation(bytes: bytes, budget: budget)
        materializing.insert(key)
        let image = await materialize()
        materializing.remove(key)
        guard let image else { return nil }

        let base = Base(image: image, allocation: allocation)
        if self.generation == generation {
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
