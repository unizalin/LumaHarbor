import Foundation
import ImageIO

/// What the camera wrote down about the time, the place and the lens. Most
/// cameras know neither the time zone nor the place.
public struct SkyNotes: Equatable, Sendable {
    /// In millimetres.
    public var focalLength: Double?
    /// What a camera with a sensor of 36 mm would need for the same view.
    public var fullFrameFocalLength: Double?
    public var time: CameraTime?
    /// How far the clock of the camera was ahead of GMT, in seconds.
    public var offset: Int?
    /// In degrees, north and east are positive.
    public var place: SIMD2<Double>?

    public init() {}

    public init(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            self.init()
            return
        }
        self.init(properties)
        if offset == nil { offset = Self.writtenOffset(url) }
    }

    /// The system leaves out the time zone of raw photos, so this looks for it
    /// in the file. Only for formats that are built like TIFF, as most are.
    static func writtenOffset(_ url: URL) -> Int? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func read(_ start: Int, _ count: Int) -> [UInt8]? {
            guard (try? file.seek(toOffset: UInt64(start))) != nil, let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return [UInt8](data)
        }
        guard let head = read(0, 8), head[0] == head[1], head[0] == UInt8(ascii: "I") || head[0] == UInt8(ascii: "M") else { return nil }
        let isLittle = head[0] == UInt8(ascii: "I")
        func number(_ bytes: ArraySlice<UInt8>) -> Int { (isLittle ? bytes.reversed() : Array(bytes)).reduce(0) { $0 << 8 | Int($1) } }
        /// How many values an entry of a table has, and the last four bytes of it.
        func entry(_ tag: Int, at start: Int) -> (count: Int, value: Int)? {
            guard let size = read(start, 2), let table = read(start + 2, 12 * number(size[...])) else { return nil }
            return stride(from: 0, to: table.count, by: 12).first { number(table[$0..<$0 + 2]) == tag }
                .map { (number(table[$0 + 4..<$0 + 8]), number(table[$0 + 8..<$0 + 12])) }
        }
        guard let exif = entry(34665, at: number(head[4..<8])), let zone = entry(36881, at: exif.value), (5...16).contains(zone.count),
              let text = read(zone.value, zone.count) else { return nil }
        return seconds(String(decoding: text.prefix { $0 != 0 }, as: UTF8.self))
    }

    init(_ properties: [CFString: Any]) {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any], tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        func number(_ values: [CFString: Any]?, _ key: CFString, in range: ClosedRange<Double>) -> Double? {
            (values?[key] as? NSNumber).map(\.doubleValue).flatMap { range.contains($0) ? $0 : nil }
        }
        focalLength = number(exif, kCGImagePropertyExifFocalLength, in: 1...5000)
        fullFrameFocalLength = number(exif, kCGImagePropertyExifFocalLenIn35mmFilm, in: 1...5000)
        // Not as a date, because the clocks here may have left out this hour.
        time = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(CameraTime.init)
            ?? (tiff?[kCGImagePropertyTIFFDateTime] as? String).flatMap(CameraTime.init)
            ?? RawMetadata.from(imageProperties: properties).captureDate.map { CameraTime($0) }
        offset = (exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(Self.seconds)
        if let latitude = (gps?[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue, let longitude = (gps?[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue,
           (0...90).contains(latitude), (0...180).contains(longitude), latitude != 0 || longitude != 0 {
            place = SIMD2(
                (gps?[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S" ? -latitude : latitude,
                (gps?[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W" ? -longitude : longitude
            )
        }
    }

    /// "+08:00" as cameras write it.
    static func seconds(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let parts = text.dropFirst().split(separator: ":").map { Int($0) }
        guard parts.count == 2, let hours = parts[0], let minutes = parts[1], (0...14).contains(hours), (0..<60).contains(minutes) else { return nil }
        return (sign == "-" ? -1 : 1) * (hours * 3600 + minutes * 60)
    }

    static func text(_ seconds: Int) -> String {
        String(format: "%@%02d:%02d", seconds < 0 ? "-" : "+", abs(seconds) / 3600, abs(seconds) / 60 % 60)
    }
}
