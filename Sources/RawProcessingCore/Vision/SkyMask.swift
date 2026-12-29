@preconcurrency import CoreImage
import CoreGraphics
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import ImageIO
import os

/// A coarse 8-bit sky mask: 0 is not sky, 255 is sky.
///
/// Rows run top to bottom in display orientation (EXIF orientation already
/// applied), so the mask lines up with the decoded image before geometry.
/// The pixels live only in the app cache (D-018 item 3), never in a sidecar.
public struct SkyCoarseMask: Hashable, Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    /// A mask must have at least one pixel at this level to be displayed.
    public static let presenceThreshold: UInt8 = 128
    /// Largest accepted mask, in pixels. Larger auxiliary images are rejected.
    public static let maximumPixelCount = 16_777_216

    public init(width: Int, height: Int, pixels: [UInt8]) {
        let (pixelCount, overflow) = width.multipliedReportingOverflow(by: height)
        precondition(width > 0 && height > 0 && !overflow && pixels.count == pixelCount, "invalid sky mask size")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public init?(validatingWidth width: Int, height: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, width <= Self.maximumPixelCount / height,
              pixels.count == width * height else { return nil }
        self.init(width: width, height: height, pixels: pixels)
    }

    /// `true` when any pixel reaches `presenceThreshold`.
    public var hasSky: Bool { pixels.contains { $0 >= Self.presenceThreshold } }

    public func value(x: Int, y: Int) -> UInt8 {
        guard x >= 0, x < width, y >= 0, y < height else { return 0 }
        return pixels[y * width + x]
    }

    /// Converts a mask stored in sensor order into display order, using the
    /// same EXIF orientation the decoder applies to the photo.
    public func oriented(exifOrientation: UInt32) -> SkyCoarseMask {
        guard (2...8).contains(exifOrientation) else { return self }
        let swapsAxes = exifOrientation >= 5
        let outWidth = swapsAxes ? height : width
        let outHeight = swapsAxes ? width : height
        var output = [UInt8](repeating: 0, count: pixels.count)
        for dy in 0..<outHeight {
            for dx in 0..<outWidth {
                let source: (x: Int, y: Int)
                switch exifOrientation {
                case 2: source = (width - 1 - dx, dy)
                case 3: source = (width - 1 - dx, height - 1 - dy)
                case 4: source = (dx, height - 1 - dy)
                case 5: source = (dy, dx)
                case 6: source = (dy, height - 1 - dx)
                case 7: source = (width - 1 - dy, height - 1 - dx)
                default: source = (width - 1 - dy, dx) // 8
                }
                output[dy * outWidth + dx] = pixels[source.y * width + source.x]
            }
        }
        return SkyCoarseMask(width: outWidth, height: outHeight, pixels: output)
    }

    /// A one-channel Core Image mask, top row at the top of the extent.
    func makeImage() -> CIImage {
        CIImage(
            bitmapData: Data(pixels), bytesPerRow: width,
            size: CGSize(width: width, height: height), format: .L8, colorSpace: nil
        )
    }
}

/// The oriented, uncropped decoded image is shared with the editor when available.
public struct SkyMaskSourceRequest: @unchecked Sendable {
    public let url: URL
    public let preview: CIImage?
    public let decodeVersion: String
    // Keep the cache's memory-budget lease alive while the editor borrows the surface.
    private let retainedBase: DecodedPreviewCache.Base?

    public init(url: URL, preview: CIImage? = nil, decodeVersion: String = "oriented-preview-v1") {
        self.url = url
        self.preview = preview
        self.decodeVersion = decodeVersion
        self.retainedBase = nil
    }

    init(url: URL, preview: CIImage?, recipe: ResolvedRawRenderRecipe, retainedBase: DecodedPreviewCache.Base? = nil) {
        self.url = url
        self.preview = preview
        self.retainedBase = retainedBase
        self.decodeVersion = Self.decodeVersion(for: recipe)
    }

    package static func decodeVersion(for recipe: ResolvedRawRenderRecipe) -> String {
        let decoder = recipe.decoder.decoderIdentifier
        let system = ProcessInfo.processInfo.operatingSystemVersion
        // The recipe appends the requested pixel size and quality. The
        // coarse mask is normalized to the photo, so ignore that suffix.
        let vector = recipe.decoderOptionVectorID.split(separator: "/", omittingEmptySubsequences: false)
        let lastOption = vector.last ?? ""
        let hasQualitySuffix = lastOption == "full" || ["interactive-", "high-", "thumbnail-"].contains { prefix in
            lastOption.hasPrefix(prefix) && Int(lastOption.dropFirst(prefix.count)) != nil
        }
        let options = vector.count >= 3 && hasQualitySuffix
            ? vector.dropLast().joined(separator: "/") : recipe.decoderOptionVectorID
        let profile = recipe.cameraProfile
        let profileVersion = profile.fallbackVersion.map(String.init) ?? ""
        return [
            "oriented-preview-v2", decoder.kind, decoder.version, options,
            recipe.workingColorSpaceID, "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            String(recipe.lensCorrection.decoderEnabled), profile.requestedName ?? "",
            profile.appliedName ?? "", profile.fallbackID ?? "", profileVersion
        ].map { "\($0.utf8.count):\($0)" }.joined()
    }
}

/// Sources run in priority order. An empty mask is still a successful result.
public protocol SkyMaskSource: Sendable {
    /// Stable name plus revision. It is part of the cache key, so a new
    /// revision never reuses masks from an older one.
    var identifier: String { get }
    var refinesEdges: Bool { get }
    /// `nil` when this source cannot produce a mask for the file, for
    /// example a RAW without an embedded matte. Throws on cancellation.
    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask?
}

public extension SkyMaskSource {
    var refinesEdges: Bool { false }
}

/// Reads the sky matte that Apple cameras embed in ProRAW DNG and HEIC files
/// (Image I/O auxiliary data `kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte`).
/// Files without one, such as Sony ARW, return `nil`.
public struct EmbeddedSkyMatteSource: SkyMaskSource {
    public let identifier = "embedded-sky-matte-v1"

    public init() {}

    public func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        try Task.checkCancellation()
        return Self.read(contentsOf: request.url)
    }

    public static func read(contentsOf url: URL) -> SkyCoarseMask? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard index >= 0, index < CGImageSourceGetCount(source),
              let info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(
                source, index, kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte
              ) as? [CFString: Any],
              let data = info[kCGImageAuxiliaryDataInfoData] as? Data,
              let description = info[kCGImageAuxiliaryDataInfoDataDescription] as? [String: Any],
              let width = (description["Width"] as? NSNumber)?.intValue,
              let height = (description["Height"] as? NSNumber)?.intValue,
              let bytesPerRow = (description["BytesPerRow"] as? NSNumber)?.intValue,
              let pixelFormat = (description["PixelFormat"] as? NSNumber)?.uint32Value,
              pixelFormat == kCVPixelFormatType_OneComponent8,
              isValidMatteSize(width: width, height: height, bytesPerRow: bytesPerRow, dataCount: data.count)
        else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height)
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            pixels.withUnsafeMutableBufferPointer { output in
                for row in 0..<height {
                    let from = base.advanced(by: row * bytesPerRow)
                    output.baseAddress!.advanced(by: row * width).update(from: from, count: width)
                }
            }
        }
        guard let mask = SkyCoarseMask(validatingWidth: width, height: height, pixels: pixels) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        return mask.oriented(exifOrientation: orientation)
    }

    static func isValidMatteSize(width: Int, height: Int, bytesPerRow: Int, dataCount: Int) -> Bool {
        guard width > 0, height > 0, bytesPerRow >= width,
              width <= SkyCoarseMask.maximumPixelCount / height else { return false }
        let (lastRowOffset, offsetOverflow) = bytesPerRow.multipliedReportingOverflow(by: height - 1)
        let (requiredBytes, sizeOverflow) = lastRowOffset.addingReportingOverflow(width)
        return !offsetOverflow && !sizeOverflow && dataCount >= requiredBytes
    }
}

/// What the editor tells the user about a sky mask (D-018 item 4).
public enum SkyMaskAvailability: Equatable, Sendable {
    /// A source produced a mask with sky in it.
    case detected
    /// A source ran but found no sky. The mask is empty.
    case noSkyDetected
    /// No source could build a mask for this file. The mask is empty.
    case sourceUnavailable
    /// A source was available but its detector failed. The editor may retry
    /// this layer explicitly; this state is never retried by a render edit.
    case detectionFailed
}

/// A prepared result. The render path only maps this immutable mask, without
/// starting a source, touching disk, or waiting on another task.
public struct SkyMaskResolution: @unchecked Sendable {
    public let mask: SkyCoarseMask?
    private let image: CIImage?
    let refinesEdges: Bool
    private let failed: Bool

    fileprivate init(_ mask: SkyCoarseMask?, refinesEdges: Bool = false, failed: Bool = false) {
        self.mask = mask
        self.refinesEdges = refinesEdges
        self.failed = failed
        self.image = mask.flatMap { $0.hasSky ? $0.makeImage() : nil }
    }

    fileprivate static var detectionFailed: SkyMaskResolution {
        SkyMaskResolution(nil, failed: true)
    }

    public var availability: SkyMaskAvailability {
        guard mask != nil else { return .sourceUnavailable }
        return image == nil ? .noSkyDetected : .detected
    }

    /// True when a source threw while building this empty result. Keep the
    /// historical `.sourceUnavailable` availability for export callers while
    /// allowing the editor UI to distinguish a real failure from no sky data.
    public var detectorFailed: Bool { failed }

    fileprivate var byteCost: Int { mask.map { $0.pixels.count * (image == nil ? 1 : 2) } ?? 256 }

    public func renderMask(
        sourceExtent: CGRect, geometry: GeometryAdjustments, lens: LensCorrectionAdjustments = .neutral,
        guide: CIImage? = nil
    ) -> CIImage? {
        guard sourceExtent.width > 0, sourceExtent.height > 0, let mask, let image else { return nil }
        let transform = CGAffineTransform(translationX: sourceExtent.minX, y: sourceExtent.minY)
            .scaledBy(x: sourceExtent.width / CGFloat(mask.width), y: sourceExtent.height / CGFloat(mask.height))
        let stretched = image.samplingLinear().clampedToExtent().transformed(by: transform).cropped(to: sourceExtent)
        let refined: CIImage
        if refinesEdges, let guide {
            refined = SkyMaskRefiner.refine(mask, coarse: stretched, guide: guide) ?? stretched
        } else {
            refined = stretched
        }
        let corrected = AdjustmentPipeline.applyLensDistortion(lens, to: refined)
        return GeometryRenderer.apply(geometry, to: corrected)
    }
}

/// Finds, caches, and serves coarse sky masks.
///
/// D-018 item 3: the mask is stored only in the app cache directory, keyed by
/// the photo content, source revisions, and decode version. A missing or damaged
/// cache file is rebuilt from the sources. Results are also kept in a small
/// memory cache, because every preview render with a sky mask asks for one.
public final class SkyMaskStore: @unchecked Sendable {
    package var isModelWarmed: Bool {
        sources.compactMap { $0 as? ModelSkyMaskSource }
            .compactMap { $0.model as? DETRSkyModel }
            .first?.isWarmed == true
    }

    /// The installed model, when it can also find people and vehicles.
    var sceneLabelModel: (any SceneLabelModel)? {
        sources.lazy.compactMap { ($0 as? ModelSkyMaskSource)?.model as? any SceneLabelModel }.first
    }

    public static let shared = installed(cacheDirectory: defaultCacheDirectory())

    /// - Parameter cacheDirectory: `nil` keeps the masks in memory only.
    package static func installed(cacheDirectory: URL?) -> SkyMaskStore {
        var sources: [any SkyMaskSource] = [EmbeddedSkyMatteSource()]
        if let model = DETRSkyModel.installed() {
            sources.append(ModelSkyMaskSource(model: model))
        }
        return SkyMaskStore(cacheDirectory: cacheDirectory, sources: sources)
    }

    package func releaseModelCaches() async {
#if os(macOS)
        if let model = sources.compactMap({ $0 as? ModelSkyMaskSource }).first?.model as? DETRSkyModel {
            await model.releaseRetainedModel()
        }
#endif
        _ = try? await runOffActor(priority: .utility) { ModelSkyMaskSource.clearPreprocessingCaches() }
    }

    /// `<user caches>/LumaHarbor/SkyMasks`. The system may purge it; masks
    /// are then rebuilt on the next use.
    public static func defaultCacheDirectory(fileManager: FileManager = .default) -> URL? {
        fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LumaHarbor", isDirectory: true)
            .appendingPathComponent("SkyMasks", isDirectory: true)
    }

    private static let fileMagic = Data("LHSKY002".utf8)
    private static let headerByteCount = fileMagic.count + 9
    private static let diskLock = NSLock()

    private let cacheDirectory: URL?
    private let sources: [any SkyMaskSource]
    private let memoryByteBudget: Int
    private let diskByteBudget: Int
    private let memoryLock = NSLock()
    private var memory: [String: SkyMaskResolution] = [:]
    private var memoryBytes = 0
    private var order: [String] = []
    private struct PendingKey: Hashable {
        let cacheKey: String
        let hasPreview: Bool
    }

    private var inFlight: [PendingKey: PendingEntry] = [:]
    private let digestQueue = DispatchQueue(label: "LumaHarbor.SkyMaskStore.digest", qos: .utility)
    private let observeDigestRead: @Sendable (URL) -> Void
    // The digest queue owns the memo and serializes cold reads.
    private var contentDigests: [FileStamp: SHA256.Digest] = [:]
    private var digestOrder: [FileStamp] = []
    private var didTrimDisk = false // Access under diskLock.

    /// Defaults to 64 MiB of mask pixels in memory and 256 MiB of cache files on disk.
    /// Legacy capacity arguments scale those defaults (8 MiB and 1 MiB per unit,
    /// respectively) up to the default budgets. Explicit byte budgets take precedence.
    public convenience init(
        cacheDirectory: URL?,
        sources: [any SkyMaskSource],
        memoryCapacity: Int = 8,
        diskCapacity: Int = 256,
        memoryByteBudget: Int? = nil,
        diskByteBudget: Int? = nil
    ) {
        self.init(
            cacheDirectory: cacheDirectory, sources: sources,
            memoryByteBudget: memoryByteBudget ?? max(1, min(memoryCapacity, 8)) * 8 * 1_048_576,
            diskByteBudget: diskByteBudget ?? max(1, min(diskCapacity, 256)) * 1_048_576
        )
    }

    init(
        cacheDirectory: URL?,
        sources: [any SkyMaskSource],
        memoryByteBudget: Int,
        diskByteBudget: Int = 256 * 1_048_576,
        observeDigestRead: @escaping @Sendable (URL) -> Void = { _ in }
    ) {
        self.observeDigestRead = observeDigestRead
        self.cacheDirectory = cacheDirectory
        self.sources = sources
        self.memoryByteBudget = max(0, memoryByteBudget)
        self.diskByteBudget = max(0, diskByteBudget)
    }

    // Each waiter can cancel independently. Only the last cancellation stops
    // the worker, so an export can still finish if the editor closes the photo.
    private final class PendingEntry: @unchecked Sendable {
        var waiters: [UUID: CheckedContinuation<SkyMaskResolution, Error>] = [:]
        var worker: Task<Void, Never>?
    }

    public func resolve(_ request: SkyMaskSourceRequest) async throws -> SkyMaskResolution {
        let result: SkyMaskResolution = try await runOffActor(priority: .utility) {
            try Task.checkCancellation()
            let identity = await self.cacheIdentity(for: request)
            try Task.checkCancellation()
            guard let identity else { return try await self.compute(request) }
            return try await self.join(request, identity: identity)
        }
        try Task.checkCancellation()
        return result
    }

    private func join(_ request: SkyMaskSourceRequest, identity: CacheIdentity) async throws -> SkyMaskResolution {
        let key = identity.key
        let id = UUID()
        let pendingKey = PendingKey(cacheKey: key, hasPreview: request.preview != nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                memoryLock.withLock {
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else if let hit = lookup(key) {
                        continuation.resume(returning: hit)
                    } else if let pending = inFlight[pendingKey] {
                        pending.waiters[id] = continuation
                    } else {
                        let pending = PendingEntry()
                        pending.waiters[id] = continuation
                        inFlight[pendingKey] = pending
                        pending.worker = Task.detached(priority: .utility) {
                            let result: Result<SkyMaskResolution, Error>
                            do {
                                if let cached = self.readDisk(key) {
                                    result = .success(cached)
                                } else {
                                    let computed = try await self.compute(request)
                                    try Task.checkCancellation()
                                    if FileStamp(request.url.resolvingSymlinksInPath().standardizedFileURL) == identity.stamp {
                                        self.writeDisk(computed, key: key)
                                        result = .success(computed)
                                    } else {
                                        result = .failure(CancellationError())
                                    }
                                }
                            } catch {
                                result = .failure(error)
                            }
                            self.finish(pending, for: pendingKey, result: result)
                        }
                    }
                }
            }
        } onCancel: {
            self.memoryLock.withLock {
                guard let pending = self.inFlight[pendingKey], let waiter = pending.waiters.removeValue(forKey: id) else { return }
                if pending.waiters.isEmpty {
                    self.inFlight.removeValue(forKey: pendingKey)
                    pending.worker?.cancel()
                }
                waiter.resume(throwing: CancellationError())
            }
        }
    }

    private func finish(_ pending: PendingEntry, for pendingKey: PendingKey, result: Result<SkyMaskResolution, Error>) {
        memoryLock.withLock {
            guard inFlight[pendingKey] === pending else { return }
            inFlight.removeValue(forKey: pendingKey)
            let published = result.map { remember($0, for: pendingKey.cacheKey) }
            for waiter in pending.waiters.values { waiter.resume(with: published) }
            pending.waiters.removeAll()
        }
    }

    /// The cache file that holds the mask for `url`, whether or not it exists.
    func cacheFileURL(for url: URL, decodeVersion: String = "oriented-preview-v1") -> URL? {
        guard let cacheDirectory, let key = synchronousCacheKey(for: url, decodeVersion: decodeVersion) else { return nil }
        return cacheDirectory.appendingPathComponent(key).appendingPathExtension("skymask")
    }

    /// Inserts a mask while a source request is still in flight.
    func seedMemoryForTesting(_ mask: SkyCoarseMask, for url: URL) {
        guard let key = synchronousCacheKey(for: url, decodeVersion: "oriented-preview-v1") else { return }
        memoryLock.withLock {
            _ = remember(SkyMaskResolution(mask), for: key)
        }
    }

    // MARK: - Private

    private var sourceIdentifier: String { sources.map(\.identifier).joined(separator: "+") }

    private func compute(_ request: SkyMaskSourceRequest) async throws -> SkyMaskResolution {
        var sourceFailed = false
        for source in sources {
            try Task.checkCancellation()
            let mask: SkyCoarseMask?
            do {
                mask = try await source.coarseSkyMask(for: request)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                sourceFailed = true
                continue
            }
            try Task.checkCancellation()
            if let mask { return SkyMaskResolution(mask, refinesEdges: source.refinesEdges) }
        }
        // A missing model/source is also retryable, but keep the public
        // availability as `.sourceUnavailable` for export compatibility.
        return sourceFailed ? .detectionFailed : SkyMaskResolution(nil, failed: true)
    }

    /// Metadata only memoizes the content digest. Copies of identical bytes
    /// share the disk key, and replacement files cannot inherit a path key.
    private struct FileStamp: Hashable, Sendable {
        let device: Int32
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let changedSeconds: Int
        let changedNanoseconds: Int

        init?(_ url: URL) {
            var info = stat()
            guard url.withUnsafeFileSystemRepresentation({ path in
                guard let path else { return false }
                return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
            }) else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    private struct CacheIdentity: Sendable {
        let key: String
        let stamp: FileStamp
    }

    private func cacheIdentity(for request: SkyMaskSourceRequest) async -> CacheIdentity? {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                digestQueue.async {
                    continuation.resume(returning: self.makeCacheIdentity(
                        for: request.url, decodeVersion: request.decodeVersion,
                        isCancelled: { cancelled.withLock { $0 } }
                    ))
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private func synchronousCacheKey(for url: URL, decodeVersion: String) -> String? {
        digestQueue.sync { makeCacheIdentity(for: url, decodeVersion: decodeVersion, isCancelled: { false })?.key }
    }

    private func makeCacheIdentity(
        for url: URL, decodeVersion: String, isCancelled: () -> Bool
    ) -> CacheIdentity? {
        guard !isCancelled() else { return nil }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard let stamp = FileStamp(resolved) else { return nil }
        let digest: SHA256.Digest
        if let cached = contentDigests[stamp] {
            digest = cached
        } else {
            observeDigestRead(resolved)
            guard let computed = try? Self.hashContents(resolved, isCancelled: isCancelled),
                  FileStamp(resolved) == stamp else { return nil }
            digest = computed
        }
        contentDigests[stamp] = digest
        digestOrder.removeAll { $0 == stamp }
        digestOrder.append(stamp)
        if digestOrder.count > 64 {
            contentDigests.removeValue(forKey: digestOrder.removeFirst())
        }

        var key = SHA256()
        key.update(data: Data(digest))
        key.update(data: Data("v5|\(sourceIdentifier)|\(decodeVersion)".utf8))
        let keyString = key.finalize().map { String(format: "%02x", $0) }.joined()
        return CacheIdentity(key: keyString, stamp: stamp)
    }

    private static func hashContents(_ url: URL, isCancelled: () -> Bool) throws -> SHA256.Digest {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while !isCancelled(), let bytes = try handle.read(upToCount: 1_048_576), !bytes.isEmpty {
            hash.update(data: bytes)
        }
        guard !isCancelled() else { throw CancellationError() }
        return hash.finalize()
    }

    private func lookup(_ key: String) -> SkyMaskResolution? {
        guard let value = memory[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return value
    }

    private func remember(_ value: SkyMaskResolution, for key: String) -> SkyMaskResolution {
        guard value.mask != nil else { return lookup(key) ?? value }
        let byteCost = value.byteCost
        guard byteCost <= memoryByteBudget else { return value }
        memoryBytes -= memory.removeValue(forKey: key)?.byteCost ?? 0
        order.removeAll { $0 == key }
        while memoryBytes > memoryByteBudget - byteCost, let oldest = order.first {
            memoryBytes -= memory.removeValue(forKey: oldest)?.byteCost ?? 0
            order.removeFirst()
        }
        memory[key] = value
        memoryBytes += byteCost
        order.append(key)
        return value
    }

    private func readDisk(_ key: String) -> SkyMaskResolution? {
        guard let cacheDirectory else { return nil }
        let file = cacheDirectory.appendingPathComponent(key).appendingPathExtension("skymask")
        let fileManager = FileManager.default
        return Self.diskLock.withLock {
            if !didTrimDisk {
                evictDiskIfNeeded(in: cacheDirectory)
                didTrimDisk = true
            }
            guard let attributes = try? fileManager.attributesOfItem(atPath: file.path),
                  attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
            if let mask = try? readDiskMask(from: file) { return mask }
            try? fileManager.removeItem(at: file)
            return nil
        }
    }

    private func readDiskMask(from file: URL) throws -> SkyMaskResolution? {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let header = try handle.read(upToCount: Self.headerByteCount),
              header.count == Self.headerByteCount,
              header.prefix(Self.fileMagic.count) == Self.fileMagic,
              let refinement = header.last, refinement <= 1 else { return nil }
        let (width, height) = header.withUnsafeBytes { bytes in
            let offset = Self.fileMagic.count
            let width = bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            let height = bytes.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self)
            return (Int(UInt32(littleEndian: width)), Int(UInt32(littleEndian: height)))
        }
        guard width > 0, height > 0, width <= SkyCoarseMask.maximumPixelCount / height else { return nil }
        let pixelCount = width * height
        guard try handle.seekToEnd() == UInt64(Self.headerByteCount + pixelCount) else { return nil }
        try handle.seek(toOffset: UInt64(Self.headerByteCount))
        guard let pixels = try handle.read(upToCount: pixelCount), pixels.count == pixelCount else { return nil }
        let mask = SkyCoarseMask(width: width, height: height, pixels: Array(pixels))
        return SkyMaskResolution(mask, refinesEdges: refinement == 1)
    }

    private func writeDisk(_ result: SkyMaskResolution, key: String) {
        guard let cacheDirectory, let mask = result.mask,
              mask.pixels.count <= SkyCoarseMask.maximumPixelCount,
              mask.pixels.count + Self.headerByteCount <= diskByteBudget else { return }
        var data = Self.fileMagic
        for value in [UInt32(mask.width), UInt32(mask.height)] {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(result.refinesEdges ? 1 : 0)
        data.append(contentsOf: mask.pixels)

        let fileManager = FileManager.default
        Self.diskLock.withLock {
            guard !Task.isCancelled else { return }
            do {
                try fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
                try data.write(to: cacheDirectory.appendingPathComponent(key).appendingPathExtension("skymask"), options: .atomic)
                evictDiskIfNeeded(in: cacheDirectory)
            } catch {
                // The cache is disposable: a failed write means the mask is
                // rebuilt next time.
            }
        }
    }

    private func evictDiskIfNeeded(in directory: URL) {
        let fileManager = FileManager.default
        let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(resourceKeys), options: [.skipsHiddenFiles]
        ) else { return }
        let masks = files.compactMap { url -> (url: URL, size: Int, modified: Date)? in
            guard url.pathExtension == "skymask", let values = try? url.resourceValues(forKeys: resourceKeys),
                  values.isRegularFile == true, let size = values.fileSize else { return nil }
            return (url, size, values.contentModificationDate ?? .distantPast)
        }
        var totalBytes = masks.reduce(0) { $0 + $1.size }
        guard totalBytes > diskByteBudget else { return }
        for mask in masks.sorted(by: { $0.modified < $1.modified }) {
            if (try? fileManager.removeItem(at: mask.url)) != nil { totalBytes -= mask.size }
            if totalBytes <= diskByteBudget { break }
        }
    }
}
