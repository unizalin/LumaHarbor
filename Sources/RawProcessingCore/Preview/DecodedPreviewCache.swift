import Foundation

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

    private struct Entry {
        let image: DecodedRawImage
        let cost: Int
        var lastUse: UInt64
    }

    private let maxEntries: Int
    nonisolated let maxBytes: Int
    private var clock: UInt64 = 0
    private var generation: UInt64 = 0
    private var entries: [Key: Entry] = [:]
    private var totalCost = 0

    init(maxEntries: Int = 3, maxBytes: Int = 48 * 1_024 * 1_024) {
        self.maxEntries = max(1, maxEntries)
        self.maxBytes = max(1, maxBytes)
    }

    func lookup(_ key: Key) -> (image: DecodedRawImage?, generation: UInt64) {
        guard var entry = entries[key] else { return (nil, generation) }
        clock &+= 1
        entry.lastUse = clock
        entries[key] = entry
        return (entry.image, generation)
    }

    func insert(_ image: DecodedRawImage, for key: Key, bytes: Int, generation: UInt64) {
        guard self.generation == generation, bytes > 0, bytes <= maxBytes else { return }

        if let old = entries.removeValue(forKey: key) {
            totalCost -= old.cost
        }
        evictForInsertion(bytes: bytes)
        clock &+= 1
        entries[key] = Entry(image: image, cost: bytes, lastUse: clock)
        totalCost += bytes
    }

    func removeAll() {
        generation &+= 1
        entries.removeAll(keepingCapacity: true)
        totalCost = 0
    }

    private func evictForInsertion(bytes: Int) {
        while entries.count >= maxEntries || totalCost > maxBytes - bytes {
            guard let victim = entries.min(by: { $0.value.lastUse < $1.value.lastUse }) else { break }
            totalCost -= victim.value.cost
            entries.removeValue(forKey: victim.key)
        }
    }
}
