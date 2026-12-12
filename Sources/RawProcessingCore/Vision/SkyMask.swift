@preconcurrency import CoreImage
import CoreGraphics
import CoreVideo
import CryptoKit
import Foundation
import ImageIO

/// A coarse 8-bit sky mask: 0 is not sky, 255 is sky.
///
/// Rows run top to bottom in display orientation (EXIF orientation already
/// applied), so the mask lines up with the decoded image before geometry.
/// The pixels live only in the app cache (D-018 item 3), never in a sidecar.
public struct SkyCoarseMask: Hashable, Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    /// A value at or above this counts as sky for the "detected" check.
    public static let presenceThreshold: UInt8 = 128
    /// Largest accepted mask, in pixels. Larger auxiliary images are rejected.
    public static let maximumPixelCount = 64 * 1024 * 1024

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width > 0 && height > 0 && pixels.count == width * height, "invalid sky mask size")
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

    public func value(x: Int, y: Int) -> UInt8 { pixels[y * width + x] }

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

/// What a `SkyMaskSource` needs to build a coarse mask. W3-2 can add fields
/// here (for example the decoded preview a model runs on) without breaking
/// existing sources.
public struct SkyMaskSourceRequest: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }
}

/// Produces a coarse sky mask for a photo. Sources run in order and the first
/// mask wins. W2-1 ships only `EmbeddedSkyMatteSource`; W3-2 adds a model.
public protocol SkyMaskSource: Sendable {
    /// Stable name plus revision. It is part of the cache key, so a new
    /// revision never reuses masks from an older one.
    var identifier: String { get }
    /// `nil` when this source cannot produce a mask for the file, for
    /// example a RAW without an embedded matte. Never throws.
    func coarseSkyMask(for request: SkyMaskSourceRequest) -> SkyCoarseMask?
}

/// Reads the sky matte that Apple cameras embed in ProRAW DNG and HEIC files
/// (Image I/O auxiliary data `kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte`).
/// Files without one, such as Sony ARW, return `nil`.
public struct EmbeddedSkyMatteSource: SkyMaskSource {
    public let identifier = "embedded-sky-matte-v1"

    public init() {}

    public func coarseSkyMask(for request: SkyMaskSourceRequest) -> SkyCoarseMask? {
        Self.read(contentsOf: request.url)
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
    /// No source could build a mask for this file (no embedded matte, no
    /// model yet). The mask is empty.
    case sourceUnavailable
}

/// Finds, caches, and serves coarse sky masks.
///
/// D-018 item 3: the mask is stored only in the app cache directory, keyed by
/// a hash of the file identity and the source revision. A missing or damaged
/// cache file is rebuilt from the sources. Results are also kept in a small
/// memory cache, because every preview render with a sky mask asks for one.
public final class SkyMaskStore: @unchecked Sendable {
    public static let shared = SkyMaskStore(
        cacheDirectory: SkyMaskStore.defaultCacheDirectory(),
        sources: [EmbeddedSkyMatteSource()]
    )

    /// `<user caches>/LumaHarbor/SkyMasks`. The system may purge it; masks
    /// are then rebuilt on the next use.
    public static func defaultCacheDirectory(fileManager: FileManager = .default) -> URL? {
        fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LumaHarbor", isDirectory: true)
            .appendingPathComponent("SkyMasks", isDirectory: true)
    }

    private static let fileMagic = Data("LHSKY001".utf8)
    private static let diskLock = NSLock()

    private let cacheDirectory: URL?
    private let sources: [any SkyMaskSource]
    private let memoryCapacity: Int
    private let diskCapacity: Int
    private let memoryCondition: NSCondition
    private var memory: [String: MemoryEntry] = [:]
    private var order: [String] = []
    private var inFlight: [String: PendingEntry] = [:]

    public convenience init(
        cacheDirectory: URL?,
        sources: [any SkyMaskSource],
        memoryCapacity: Int = 8,
        diskCapacity: Int = 256
    ) {
        self.init(
            cacheDirectory: cacheDirectory, sources: sources,
            memoryCapacity: memoryCapacity, diskCapacity: diskCapacity, memoryCondition: NSCondition()
        )
    }

    init(
        cacheDirectory: URL?,
        sources: [any SkyMaskSource],
        memoryCapacity: Int,
        diskCapacity: Int = 256,
        memoryCondition: NSCondition
    ) {
        self.cacheDirectory = cacheDirectory
        self.sources = sources
        self.memoryCapacity = max(1, memoryCapacity)
        self.diskCapacity = max(1, diskCapacity)
        self.memoryCondition = memoryCondition
    }

    /// A memory-cache entry. `image` is built once, so repeated preview
    /// renders do not copy the pixels again.
    private struct MemoryEntry {
        let mask: SkyCoarseMask?
        let image: CIImage?

        init(_ mask: SkyCoarseMask?) {
            self.mask = mask
            self.image = mask.flatMap { $0.hasSky ? $0.makeImage() : nil }
        }
    }

    private final class PendingEntry {
        // Access under memoryCondition. Waiters keep the result even if the LRU evicts it.
        var result: MemoryEntry?
    }

    /// The coarse mask for `url`, or `nil` when no source can build one.
    public func coarseMask(for url: URL) -> SkyCoarseMask? {
        entry(for: url).mask
    }

    private func entry(for url: URL) -> MemoryEntry {
        guard let key = cacheKey(for: url) else {
            return MemoryEntry(compute(url))
        }
        memoryCondition.lock()
        if let hit = lookup(key) {
            memoryCondition.unlock()
            return hit
        }
        if let pending = inFlight[key] {
            defer { memoryCondition.unlock() }
            while true {
                if let result = pending.result { return result }
                memoryCondition.wait()
            }
        }
        let pending = PendingEntry()
        inFlight[key] = pending
        memoryCondition.unlock()

        let resolved: MemoryEntry
        if let cached = readDisk(key) {
            resolved = MemoryEntry(cached)
        } else {
            let computed = compute(url)
            if let computed { writeDisk(computed, key: key) }
            resolved = MemoryEntry(computed)
        }

        memoryCondition.lock()
        defer { memoryCondition.unlock() }
        let entry = remember(resolved, for: key)
        pending.result = entry
        inFlight.removeValue(forKey: key)
        memoryCondition.broadcast()
        return entry
    }

    public func availability(for url: URL) -> SkyMaskAvailability {
        guard let mask = coarseMask(for: url) else { return .sourceUnavailable }
        return mask.hasSky ? .detected : .noSkyDetected
    }

    /// The sky mask in the rendered (post-geometry) space, or `nil` for an
    /// empty mask. `sourceExtent` is the decoded image before geometry; the
    /// coarse mask is stretched over it, then sent through the same
    /// `GeometryRenderer` pass as the photo, so preview and export match.
    public func renderMask(for url: URL, sourceExtent: CGRect, geometry: GeometryAdjustments) -> CIImage? {
        guard sourceExtent.width > 0, sourceExtent.height > 0 else { return nil }
        let entry = entry(for: url)
        guard let mask = entry.mask, let maskImage = entry.image else { return nil }
        let image = maskImage.samplingLinear().clampedToExtent()
        let transform = CGAffineTransform(translationX: sourceExtent.minX, y: sourceExtent.minY)
            .scaledBy(x: sourceExtent.width / CGFloat(mask.width), y: sourceExtent.height / CGFloat(mask.height))
        let stretched = image.transformed(by: transform).cropped(to: sourceExtent)
        return GeometryRenderer.apply(geometry, to: stretched)
    }

    /// The cache file that holds the mask for `url`, whether or not it exists.
    func cacheFileURL(for url: URL) -> URL? {
        guard let cacheDirectory, let key = cacheKey(for: url) else { return nil }
        return cacheDirectory.appendingPathComponent(key).appendingPathExtension("skymask")
    }

    /// Inserts a mask while a source request is still in flight.
    func seedMemoryForTesting(_ mask: SkyCoarseMask, for url: URL) {
        guard let key = cacheKey(for: url) else { return }
        memoryCondition.withLock {
            _ = remember(MemoryEntry(mask), for: key)
        }
    }

    // MARK: - Private

    private var sourceIdentifier: String { sources.map(\.identifier).joined(separator: "+") }

    private func compute(_ url: URL) -> SkyCoarseMask? {
        let request = SkyMaskSourceRequest(url: url)
        for source in sources {
            if let mask = source.coarseSkyMask(for: request) { return mask }
        }
        return nil
    }

    /// The resolved path, volume UUID, inode, size, and modification date
    /// identify the file version. The hash keeps file names out of the cache folder.
    private func cacheKey(for url: URL) -> String? {
        let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
        let path = resolvedURL.path
        // Foundation can leave a broken symlink unresolved and report metadata for the link itself.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType != .typeSymbolicLink,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let values = try? resolvedURL.resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey, .volumeUUIDStringKey]
              ),
              let size = values.fileSize,
              let modified = values.contentModificationDate else { return nil }
        let volumeUUID = values.volumeUUIDString ?? ""
        let identity = "3|\(sourceIdentifier)|\(volumeUUID)|\(path)|\(inode.uint64Value)|\(size)|\(modified.timeIntervalSinceReferenceDate)"
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func lookup(_ key: String) -> MemoryEntry? {
        guard let value = memory[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return value
    }

    private func remember(_ value: MemoryEntry, for key: String) -> MemoryEntry {
        if value.mask == nil, let existing = lookup(key), existing.mask != nil {
            return existing
        }
        if memory.index(forKey: key) == nil, memory.count >= memoryCapacity, let oldest = order.first {
            memory.removeValue(forKey: oldest)
            order.removeFirst()
        }
        memory[key] = value
        order.removeAll { $0 == key }
        order.append(key)
        return value
    }

    private func readDisk(_ key: String) -> SkyCoarseMask? {
        guard let file = cacheDirectory?.appendingPathComponent(key).appendingPathExtension("skymask"),
              let data = try? Data(contentsOf: file),
              data.count > Self.fileMagic.count + 8,
              data.prefix(Self.fileMagic.count) == Self.fileMagic else { return nil }
        let header = data.dropFirst(Self.fileMagic.count)
        let width = Int(header.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) })
        let height = Int(header.dropFirst(4).prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) })
        let pixels = [UInt8](header.dropFirst(8))
        return SkyCoarseMask(validatingWidth: width, height: height, pixels: pixels)
    }

    private func writeDisk(_ mask: SkyCoarseMask, key: String) {
        guard let cacheDirectory else { return }
        var data = Self.fileMagic
        for value in [UInt32(mask.width), UInt32(mask.height)] {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: mask.pixels)

        let fileManager = FileManager.default
        Self.diskLock.withLock {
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
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        ) else { return }
        let masks = files.filter { $0.pathExtension == "skymask" }
        guard masks.count > diskCapacity else { return }
        let datedMasks = masks.map { url in
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (url: url, modified: modified)
        }
        let sorted = datedMasks.sorted { $0.modified < $1.modified }
        for mask in sorted.prefix(masks.count - diskCapacity) {
            try? fileManager.removeItem(at: mask.url)
        }
    }
}
