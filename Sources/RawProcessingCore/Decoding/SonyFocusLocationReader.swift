import CoreGraphics
import Foundation

// Clean-room note (D-019): this reader uses only public TIFF structure and the
// publicly listed Sony MakerNote tag numbers and formats -- `0x2027`
// (`int16u[4]`) and `0x2037` (`undef`, at least 4 bytes). Field meanings were
// confirmed against local sample files. It does not decrypt any enciphered
// Sony sub-table and does not derive from any other tool's source code.

/// The camera's chosen autofocus position, read from a Sony ARW MakerNote.
///
/// All values are in sensor orientation: landscape, top-left origin, before
/// the EXIF orientation is applied. This is the AF position the camera
/// selected, not proof that the image is sharp there.
public struct SonyFocusLocation: Equatable, Sendable {
    public struct FrameSize: Equatable, Sendable {
        public let width: Int
        public let height: Int

        public init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }
    }

    /// Full image width and height as recorded with the focus position.
    public let imageWidth: Int
    public let imageHeight: Int
    public let x: Int
    public let y: Int
    /// Size of the focus frame centered on (`x`, `y`). `nil` when the body
    /// does not record one (for example ILCE-6400) or records all zeros.
    public let frameSize: FrameSize?

    public init(imageWidth: Int, imageHeight: Int, x: Int, y: Int, frameSize: FrameSize?) {
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.x = x
        self.y = y
        self.frameSize = frameSize
    }

    /// Focus position normalized to `[0, 1]²` in sensor orientation.
    public var normalizedCenter: CGPoint {
        CGPoint(x: Double(x) / Double(imageWidth), y: Double(y) / Double(imageHeight))
    }

    /// Half the frame width and height, normalized to the image size.
    public var normalizedFrameHalfExtent: CGSize? {
        guard let frameSize else { return nil }
        return CGSize(
            width: Double(frameSize.width) / (2 * Double(imageWidth)),
            height: Double(frameSize.height) / (2 * Double(imageHeight))
        )
    }

    /// Maps a normalized sensor-orientation point to the normalized point in
    /// the upright image for TIFF orientation 1...8. Returns `nil` for any
    /// other orientation value.
    public static func orientedNormalizedPoint(_ point: CGPoint, orientation: Int) -> CGPoint? {
        let u = point.x
        let v = point.y
        switch orientation {
        case 1: return CGPoint(x: u, y: v)
        case 2: return CGPoint(x: 1 - u, y: v)
        case 3: return CGPoint(x: 1 - u, y: 1 - v)
        case 4: return CGPoint(x: u, y: 1 - v)
        case 5: return CGPoint(x: v, y: u)
        case 6: return CGPoint(x: 1 - v, y: u)
        case 7: return CGPoint(x: 1 - v, y: 1 - u)
        case 8: return CGPoint(x: v, y: 1 - u)
        default: return nil
        }
    }
}

/// Read-only random access to a file's bytes.
protocol TIFFByteSource {
    var size: UInt64 { get }
    /// Returns exactly `length` bytes at `offset`, or `nil` when the range is
    /// outside the source or the read fails.
    func bytes(at offset: UInt64, length: Int) -> Data?
}

struct DataByteSource: TIFFByteSource {
    let data: Data

    var size: UInt64 { UInt64(data.count) }

    func bytes(at offset: UInt64, length: Int) -> Data? {
        guard length >= 0, offset <= size, UInt64(length) <= size - offset else { return nil }
        let start = data.startIndex + Int(offset)
        return Data(data[start..<(start + length)])
    }
}

/// Seeks and reads small blocks; never loads the whole file.
final class FileHandleByteSource: TIFFByteSource {
    private let handle: FileHandle
    let size: UInt64

    init?(url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let size = try? handle.seekToEnd()
        else { return nil }
        self.handle = handle
        self.size = size
    }

    deinit {
        try? handle.close()
    }

    func bytes(at offset: UInt64, length: Int) -> Data? {
        guard length >= 0, offset <= size, UInt64(length) <= size - offset else { return nil }
        if length == 0 { return Data() }
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.read(upToCount: length),
              data.count == length
        else { return nil }
        return data
    }
}

/// Reads `SonyFocusLocation` from a Sony ARW (TIFF) file.
///
/// Every failure in the path to `FocusLocation` -- wrong header, BigTIFF,
/// wrong type or count, out-of-range offset, revisited IFD, invalid value --
/// yields `nil`. A malformed `FocusFrameSize` only drops the frame: the
/// location was already validated on its own, and an all-zero frame is
/// treated the same way. The reader never throws, never traps on input, and
/// never guesses.
public enum SonyFocusLocationReader {
    static let maximumEntryCount = 1_024

    private enum Tag {
        static let make: UInt16 = 0x010F
        static let exifIFD: UInt16 = 0x8769
        static let makerNote: UInt16 = 0x927C
        static let focusLocation: UInt16 = 0x2027
        static let focusFrameSize: UInt16 = 0x2037
    }

    private enum FieldType {
        static let ascii: UInt16 = 2
        static let short: UInt16 = 3
        static let long: UInt16 = 4
        static let undefined: UInt16 = 7
        static let ifd: UInt16 = 13
    }

    private static let sonyMakerNoteHeader = Data("SONY DSC ".utf8) + Data([0, 0, 0])
    private static let minimumMakerNoteIFDLength: UInt32 = 14

    public static func read(contentsOf url: URL) -> SonyFocusLocation? {
        guard let source = FileHandleByteSource(url: url) else { return nil }
        return read(from: source)
    }

    public static func read(data: Data) -> SonyFocusLocation? {
        read(from: DataByteSource(data: data))
    }

    static func read(from source: some TIFFByteSource) -> SonyFocusLocation? {
        guard let header = source.bytes(at: 0, length: 8) else { return nil }
        let littleEndian: Bool
        switch (header[header.startIndex], header[header.startIndex + 1]) {
        case (0x49, 0x49): littleEndian = true
        case (0x4D, 0x4D): littleEndian = false
        default: return nil
        }
        let reader = Reader(source: source, littleEndian: littleEndian)
        // 42 is classic TIFF. BigTIFF (43) and anything else are rejected.
        guard reader.uint16(header, at: 2) == 42,
              let ifd0Offset = reader.uint32(header, at: 4).map(UInt64.init)
        else { return nil }

        var visited: Set<UInt64> = []
        guard let ifd0 = reader.entries(at: ifd0Offset, visited: &visited),
              let make = ifd0[Tag.make],
              make.type == FieldType.ascii,
              let makeBytes = reader.value(of: make, elementSize: 1),
              isSonyMake(makeBytes),
              let exifPointer = ifd0[Tag.exifIFD],
              exifPointer.type == FieldType.long || exifPointer.type == FieldType.ifd,
              exifPointer.count == 1,
              let exifOffset = reader.uint32(exifPointer.valueField, at: 0),
              let exif = reader.entries(at: UInt64(exifOffset), visited: &visited),
              let makerNote = exif[Tag.makerNote],
              makerNote.type == FieldType.undefined,
              // An IFD with one entry needs at least 2 + 12 bytes. This also
              // rules out values of 4 bytes or fewer, which TIFF stores inline.
              makerNote.count >= minimumMakerNoteIFDLength
        else { return nil }

        // The MakerNote blob must lie inside the file, and its IFD table must
        // lie inside the blob. Value offsets inside the MakerNote are
        // relative to the TIFF header, not to the blob.
        guard let rawMakerNoteOffset = reader.uint32(makerNote.valueField, at: 0) else { return nil }
        var makerNoteOffset = UInt64(rawMakerNoteOffset)
        guard makerNoteOffset <= source.size,
              UInt64(makerNote.count) <= source.size - makerNoteOffset
        else { return nil }
        let makerNoteEnd = makerNoteOffset + UInt64(makerNote.count)
        if makerNote.count >= UInt32(sonyMakerNoteHeader.count) + minimumMakerNoteIFDLength,
           source.bytes(at: makerNoteOffset, length: sonyMakerNoteHeader.count) == sonyMakerNoteHeader {
            makerNoteOffset += UInt64(sonyMakerNoteHeader.count)
        }
        guard let sony = reader.entries(at: makerNoteOffset, limit: makerNoteEnd, visited: &visited),
              let focusEntry = sony[Tag.focusLocation],
              focusEntry.type == FieldType.short,
              focusEntry.count == 4,
              let focusBytes = reader.value(of: focusEntry, elementSize: 2),
              let width = reader.uint16(focusBytes, at: 0).map(Int.init),
              let height = reader.uint16(focusBytes, at: 2).map(Int.init),
              let x = reader.uint16(focusBytes, at: 4).map(Int.init),
              let y = reader.uint16(focusBytes, at: 6).map(Int.init),
              width > 0, height > 0, (0...width).contains(x), (0...height).contains(y)
        else { return nil }

        let frameSize = sony[Tag.focusFrameSize].flatMap { frameSize(of: $0, reader: reader) }
        return SonyFocusLocation(imageWidth: width, imageHeight: height, x: x, y: y, frameSize: frameSize)
    }

    /// Accepts only the exact Make that Sony bodies write, `SONY`. Trailing
    /// NUL terminators are dropped first, then trailing space padding, so a
    /// string such as `SONY\0 ` (text after the terminator) is rejected. A
    /// prefix match would also accept other makers' strings that start with
    /// `SONY`.
    static func isSonyMake(_ bytes: Data) -> Bool {
        var trimmed = bytes[...]
        while trimmed.last == 0 { trimmed = trimmed.dropLast() }
        while trimmed.last == 0x20 { trimmed = trimmed.dropLast() }
        return trimmed.elementsEqual("SONY".utf8)
    }

    /// Decodes `FocusFrameSize`, or returns `nil` for a missing, malformed,
    /// or zero-sized frame. The caller keeps the location either way.
    private static func frameSize(
        of entry: Entry,
        reader: Reader<some TIFFByteSource>
    ) -> SonyFocusLocation.FrameSize? {
        guard entry.type == FieldType.undefined,
              entry.count >= 4,
              let bytes = reader.value(of: entry, elementSize: 1),
              bytes.count >= 4
        else { return nil }
        // `undef` bytes are not byte-swapped by TIFF. Sample files store the
        // width and height as little-endian `UInt16`.
        let start = bytes.startIndex
        let width = Int(bytes[start]) | Int(bytes[start + 1]) << 8
        let height = Int(bytes[start + 2]) | Int(bytes[start + 3]) << 8
        guard width > 0, height > 0 else { return nil }
        return .init(width: width, height: height)
    }

    private struct Entry {
        let type: UInt16
        let count: UInt32
        /// The raw 4-byte value-or-offset field.
        let valueField: Data
    }

    private struct Reader<Source: TIFFByteSource> {
        let source: Source
        let littleEndian: Bool

        /// Returns `nil` instead of trapping when the range is outside `data`.
        func uint16(_ data: Data, at offset: Int) -> UInt16? {
            guard offset >= 0, offset <= data.count - 2 else { return nil }
            let a = UInt16(data[data.startIndex + offset])
            let b = UInt16(data[data.startIndex + offset + 1])
            return littleEndian ? a | b << 8 : a << 8 | b
        }

        /// Returns `nil` instead of trapping when the range is outside `data`.
        func uint32(_ data: Data, at offset: Int) -> UInt32? {
            guard offset >= 0, offset <= data.count - 4,
                  let high = uint16(data, at: littleEndian ? offset + 2 : offset),
                  let low = uint16(data, at: littleEndian ? offset : offset + 2)
            else { return nil }
            return UInt32(high) << 16 | UInt32(low)
        }

        /// Reads one IFD. Returns `nil` for a revisited offset, an entry count
        /// above the cap, or any range outside the file or past `limit`.
        /// Later duplicates of a tag are ignored.
        func entries(at offset: UInt64, limit: UInt64? = nil, visited: inout Set<UInt64>) -> [UInt16: Entry]? {
            guard visited.insert(offset).inserted,
                  let countBytes = source.bytes(at: offset, length: 2),
                  let rawCount = uint16(countBytes, at: 0)
            else { return nil }
            let count = Int(rawCount)
            guard count <= SonyFocusLocationReader.maximumEntryCount else { return nil }
            if let limit, offset > limit || 2 + UInt64(count * 12) > limit - offset { return nil }
            guard let table = source.bytes(at: offset + 2, length: count * 12) else { return nil }
            var result: [UInt16: Entry] = [:]
            for index in 0..<count {
                let base = index * 12
                guard let tag = uint16(table, at: base),
                      let type = uint16(table, at: base + 2),
                      let valueCount = uint32(table, at: base + 4),
                      base + 12 <= table.count
                else { return nil }
                guard result[tag] == nil else { continue }
                let start = table.startIndex + base + 8
                result[tag] = Entry(type: type, count: valueCount, valueField: Data(table[start..<(start + 4)]))
            }
            return result
        }

        /// Returns the entry's value bytes: inline when they fit in 4 bytes,
        /// otherwise read from the offset after a bounds check.
        func value(of entry: Entry, elementSize: Int) -> Data? {
            let (length, overflow) = UInt64(entry.count).multipliedReportingOverflow(by: UInt64(elementSize))
            guard !overflow, length <= 4_096 else { return nil }
            if length <= 4 {
                return entry.valueField.prefix(Int(length))
            }
            guard let offset = uint32(entry.valueField, at: 0) else { return nil }
            return source.bytes(at: UInt64(offset), length: Int(length))
        }
    }
}

/// In-memory cache of focus locations, keyed by standardized file path.
///
/// Misses are cached too, so a non-Sony or unreadable file is opened at most
/// once while it stays in the cache. Nothing is persisted.
public final class SonyFocusLocationCache: @unchecked Sendable {
    public static let shared = SonyFocusLocationCache(capacity: 256)

    private let capacity: Int
    private let reader: @Sendable (URL) -> SonyFocusLocation?
    private let lock = NSLock()
    private var values: [String: SonyFocusLocation?] = [:]
    private var order: [String] = []

    public init(
        capacity: Int,
        reader: @escaping @Sendable (URL) -> SonyFocusLocation? = { SonyFocusLocationReader.read(contentsOf: $0) }
    ) {
        self.capacity = max(1, capacity)
        self.reader = reader
    }

    public func focusLocation(for url: URL) -> SonyFocusLocation? {
        let key = url.standardizedFileURL.path
        if let cached = lock.withLock({ lookup(key) }) {
            return cached
        }
        let value = reader(url)
        lock.withLock { store(value, for: key) }
        return value
    }

    /// Returns `.some(value)` on a hit (which may be `.some(nil)` for a
    /// cached miss) and marks the key as most recently used.
    private func lookup(_ key: String) -> SonyFocusLocation?? {
        guard let value = values[key] else { return nil }
        touch(key)
        return .some(value)
    }

    private func store(_ value: SonyFocusLocation?, for key: String) {
        if values.index(forKey: key) == nil, values.count >= capacity, let oldest = order.first {
            values.removeValue(forKey: oldest)
            order.removeFirst()
        }
        values[key] = .some(value)
        touch(key)
    }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}
