import CoreGraphics
import Foundation
import ImageIO
import simd

/// Writes a finished linear picture as a DNG that the RAW decoder opens like a
/// photo from the camera: 16 bits, three colours per pixel, not compressed.
package struct LinearDNG {
    /// What the new file keeps of the photo it was made from.
    package struct Origin: Sendable {
        package var metadata: RawMetadata
        /// The light that the camera took for white, as CIE x and y.
        package var white: SIMD2<Double>
        /// Exposure values that the decoder adds to photos of this camera.
        package var baselineExposure: Double
        /// What the decoder takes off the shadows of this camera, in thousandths.
        package var shadowBias: Double

        package init(metadata: RawMetadata, white: SIMD2<Double>, baselineExposure: Double, shadowBias: Double = 5) {
            self.metadata = metadata
            // Damaged files have values that no camera writes.
            let isWhite = white.x > 0.2 && white.x < 0.7 && white.y > 0.2 && white.y < 0.6
            self.white = isWhite ? white : SIMD2(0.3127, 0.3290)
            self.baselineExposure = abs(baselineExposure) < 10 ? baselineExposure : 0
            self.shadowBias = abs(shadowBias) < 100 ? shadowBias : 5
        }
    }

    /// Linear colours with the primaries of ITU-R BT.2020.
    package static let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!
    /// Noise goes a little below black, and that part must not be cut off.
    private static let black: Float = 2048
    /// Bright stars go beyond the white of the picture, by up to one exposure
    /// value. The decoder cuts off everything above the white level, so that
    /// level is the brightest value and the baseline exposure makes up for it.
    package static let headroom: Float = 2

    package static func byteCount(width: Int, height: Int) -> Int { width * height * 6 + 4096 }

    /// - Parameter frameCount: Kept in the file, to tell a stack from a photo.
    package static func write(
        _ image: StackImage, origin: Origin, frameCount: Int, to url: URL, isCancelled: () -> Bool = { false }
    ) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.write(contentsOf: header(width: image.width, height: image.height, origin: origin, frameCount: frameCount))
        let rowsAtOnce = 256, width = image.width
        for start in stride(from: 0, to: image.height, by: rowsAtOnce) {
            if isCancelled() { throw CancellationError() }
            let rows = min(rowsAtOnce, image.height - start)
            var strip = [UInt16](repeating: 0, count: rows * width * 3)
            strip.withUnsafeMutableBufferPointer { strip in
                let strip = StackMutablePointer(strip.baseAddress!)
                let scale = (65535 - black) / headroom
                stackRows(rows) { part in
                    for i in part.lowerBound * width..<part.upperBound * width {
                        var value = wide(image.pixels[start * width + i]) * scale + black
                        value.clamp(lowerBound: .zero, upperBound: SIMD4(repeating: 65535))
                        value.round(.toNearestOrEven)
                        strip.address[3 * i] = UInt16(value.x)
                        strip.address[3 * i + 1] = UInt16(value.y)
                        strip.address[3 * i + 2] = UInt16(value.z)
                    }
                }
            }
            try strip.withUnsafeBytes { try file.write(contentsOf: $0) }
        }
        try file.synchronize()
    }

    // MARK: - Header

    private static func header(width: Int, height: Int, origin: Origin, frameCount: Int) -> Data {
        let metadata = origin.metadata
        let make = metadata.cameraMake ?? "LumaHarbor", model = metadata.cameraModel ?? "Night sky stack"
        var main = TIFFDirectory(), exif = TIFFDirectory()
        main.add(254, long: [0])
        main.add(256, long: [width])
        main.add(257, long: [height])
        main.add(258, short: [16, 16, 16])
        main.add(259, short: [1])
        main.add(262, short: [34892])
        main.add(270, text: "\(description) \(frameCount) \(String(format: "%.2f", origin.shadowBias))")
        main.add(271, text: make)
        main.add(272, text: model)
        main.add(274, short: [1])
        main.add(277, short: [3])
        main.add(278, long: [height])
        main.add(279, long: [width * height * 6])
        main.add(284, short: [1])
        main.add(305, text: "LumaHarbor")
        if let date = metadata.captureDate.map(RawMetadata.exifText) {
            main.add(306, text: date)
            exif.add(36867, text: date)
            exif.add(36868, text: date)
        }
        if let value = metadata.shutterSpeed, value > 0 { exif.add(33434, fraction: [value]) }
        if let value = metadata.aperture, value > 0 { exif.add(33437, fraction: [value]) }
        if let value = metadata.isoSpeed, (1..<65536).contains(value) { exif.add(34855, short: [value]) }
        if let value = metadata.focalLengthMillimeters, value > 0 { exif.add(37386, fraction: [value]) }
        if let value = metadata.lensModel { exif.add(42036, text: value) }
        main.add(50706, bytes: [1, 4, 0, 0])
        main.add(50707, bytes: [1, 1, 0, 0])
        main.add(50708, text: "\(make) \(model)")
        main.add(50714, short: [Int(black), Int(black), Int(black)])
        main.add(50717, long: [65535, 65535, 65535])
        let matrix = colorMatrix(white: origin.white)
        main.add(50721, signedFraction: (0..<3).flatMap { row in (0..<3).map { matrix[$0][row] } })
        // The colours are balanced already, so white is the same in all three.
        main.add(50728, fraction: [1, 1, 1])
        main.add(50730, signedFraction: [origin.baselineExposure + Double(log2(headroom))])
        // Decoders take a little light off the shadows before they apply the
        // baseline exposure, so the file with its smaller values asks for less.
        // Core Image does not read this; `CoreImageRawDecoder` makes up for it.
        main.add(50739, fraction: [1 / Double(headroom)])
        main.add(50778, short: [23])

        let exifStart = 8 + main.byteCount(extraEntries: 2)
        main.add(34665, long: [exifStart])
        let pixels = exifStart + exif.byteCount(extraEntries: 0)
        main.add(273, long: [pixels])
        var data = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0])
        data.append(main.data(at: 8))
        data.append(exif.data(at: exifStart))
        return data
    }

    /// Starts the description of a stacked file. The number of photos and the
    /// shadow bias of the camera follow.
    private static let description = "LumaHarbor stack"

    /// How many photos a stacked file was made from, `nil` for other files.
    package static func frameCount(in properties: [CFString: Any]?) -> Int? { marks(in: properties)?.first.flatMap { Int($0) } }

    /// What the decoder would take off the shadows of the photos.
    static func shadowBias(in properties: [CFString: Any]?) -> Float? {
        guard let marks = marks(in: properties), marks.count > 1, let bias = Float(marks[1]), abs(bias) < 100 else { return nil }
        return bias
    }

    private static func marks(in properties: [CFString: Any]?) -> [Substring]? {
        let tiff = properties?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        guard let text = tiff?[kCGImagePropertyTIFFImageDescription] as? String, text.hasPrefix(description + " ") else { return nil }
        return text.dropFirst(description.count + 1).split(separator: " ")
    }

    /// From XYZ to the colours of the file, made so that the white of the
    /// camera has the same amount of all three. The decoder reads the colour
    /// temperature from it.
    private static func colorMatrix(white: SIMD2<Double>) -> simd_double3x3 {
        func xyz(_ p: SIMD2<Double>) -> SIMD3<Double> { SIMD3(p.x / p.y, 1, (1 - p.x - p.y) / p.y) }
        let toXYZ = simd_double3x3(rows: [
            SIMD3(0.636958048301291, 0.144616903586208, 0.168880975164172),
            SIMD3(0.262700212011267, 0.677998071518871, 0.059301716469862),
            SIMD3(0, 0.028072693049087, 1.060985057710791)
        ])
        let bradford = simd_double3x3(rows: [
            SIMD3(0.8951, 0.2664, -0.1614), SIMD3(-0.7502, 1.7135, 0.0367), SIMD3(0.0389, -0.0685, 1.0296)
        ])
        let from = bradford * xyz(white), to = bradford * xyz(SIMD2(0.3127, 0.3290))
        let adapt = bradford.inverse * simd_double3x3(diagonal: to / from) * bradford
        return toXYZ.inverse * adapt
    }
}

/// One table of a TIFF file, little endian.
private struct TIFFDirectory {
    private var entries: [(tag: Int, type: Int, count: Int, value: Data)] = []

    mutating func add(_ tag: Int, bytes: [UInt8]) { entries.append((tag, 1, bytes.count, Data(bytes))) }

    mutating func add(_ tag: Int, text: String) {
        // Only plain letters are allowed here.
        let bytes = text.unicodeScalars.map { $0.isASCII ? UInt8($0.value) : UInt8(ascii: "?") } + [0]
        entries.append((tag, 2, bytes.count, Data(bytes)))
    }

    mutating func add(_ tag: Int, short: [Int]) {
        entries.append((tag, 3, short.count, short.reduce(into: Data()) { $0.append(little: UInt16($1)) }))
    }

    mutating func add(_ tag: Int, long: [Int]) {
        entries.append((tag, 4, long.count, long.reduce(into: Data()) { $0.append(little: UInt32($1)) }))
    }

    mutating func add(_ tag: Int, fraction: [Double]) {
        entries.append((tag, 5, fraction.count, fraction.reduce(into: Data()) { data, value in
            // Short exposures need the small steps, long ones the large numbers.
            let below = value < 1 ? 1_000_000_000 : 10_000.0
            data.append(little: UInt32(max(0, min(4_000_000_000, (min(value, 400_000) * below).rounded()))))
            data.append(little: UInt32(below))
        }))
    }

    mutating func add(_ tag: Int, signedFraction: [Double]) {
        entries.append((tag, 10, signedFraction.count, signedFraction.reduce(into: Data()) { data, value in
            data.append(little: UInt32(bitPattern: Int32(min(2000, max(-2000, value)) * 1_000_000)))
            data.append(little: UInt32(1_000_000))
        }))
    }

    func byteCount(extraEntries: Int) -> Int {
        2 + 12 * (entries.count + extraEntries) + 4 + entries.reduce(0) { $0 + ($1.value.count > 4 ? ($1.value.count + 1) / 2 * 2 : 0) }
    }

    func data(at start: Int) -> Data {
        var table = Data(), values = Data()
        table.append(little: UInt16(entries.count))
        let valuesStart = start + 2 + 12 * entries.count + 4
        for entry in entries.sorted(by: { $0.tag < $1.tag }) {
            table.append(little: UInt16(entry.tag))
            table.append(little: UInt16(entry.type))
            table.append(little: UInt32(entry.count))
            if entry.value.count <= 4 {
                table.append(entry.value + Data(count: 4 - entry.value.count))
            } else {
                table.append(little: UInt32(valuesStart + values.count))
                values.append(entry.value)
                if values.count % 2 == 1 { values.append(0) }
            }
        }
        table.append(little: UInt32(0))
        return table + values
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(little value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
