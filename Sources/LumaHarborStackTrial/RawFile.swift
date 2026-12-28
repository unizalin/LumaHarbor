import Foundation
import RawProcessingCore
import simd

/// Writes a made-up frame like a camera does: one colour per pixel, not
/// balanced. The system decoder treats the file as a real RAW photo.
enum RawFile {
    /// What a neutral grey gives in the camera's own red, green and blue.
    static let neutral = SIMD3(0.52, 1.0, 0.61)
    static let black = 512, white = 16383

    static func write(_ image: StackImage, to url: URL, date: String, exposure: Double = 20, iso: Int = 3200, focal: Double = 22) throws {
        let width = image.width, height = image.height
        var pixels = [UInt16](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBufferPointer { pixels in
            let pixels = SharedPointer(pixels.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for x in 0..<width {
                    // Red and green in even rows, green and blue in odd rows.
                    let channel = (x & 1) + (y & 1)
                    let value = Double(image.value(x, y)[channel]) * Self.neutral[channel]
                    pixels.address[y * width + x] = UInt16(min(Double(white), max(0, (value * Double(white - black) + Double(black)).rounded())))
                }
            }
        }
        // From XYZ to linear sRGB, then to the camera.
        let matrix = simd_double3x3(diagonal: neutral) * simd_double3x3(rows: [
            SIMD3(3.2404542, -1.5371385, -0.4985314), SIMD3(-0.9692660, 1.8760108, 0.0415560), SIMD3(0.0556434, -0.2040259, 1.0572252)
        ])
        var table = Table()
        table.long(254, [0]); table.long(256, [width]); table.long(257, [height]); table.short(258, [16]); table.short(259, [1])
        table.short(262, [32803]); table.text(271, "Synthetic"); table.text(272, "Night"); table.short(274, [1]); table.short(277, [1])
        table.long(278, [height]); table.long(279, [width * height * 2]); table.short(284, [1]); table.text(306, date)
        table.short(33421, [2, 2]); table.bytes(33422, [0, 1, 1, 2])
        table.bytes(50706, [1, 4, 0, 0]); table.bytes(50707, [1, 1, 0, 0]); table.text(50708, "Synthetic Night")
        table.short(50714, [black]); table.long(50717, [white])
        table.signed(50721, (0..<3).flatMap { row in (0..<3).map { matrix[$0][row] } })
        table.unsigned(50728, [neutral.x, neutral.y, neutral.z]); table.signed(50730, [0.35]); table.short(50778, [21])
        var exif = Table()
        exif.unsigned(33434, [exposure]); exif.unsigned(33437, [1.8]); exif.short(34855, [iso]); exif.text(36867, date); exif.unsigned(37386, [focal])
        let exifStart = 8 + table.size(adding: 2)
        table.long(34665, [exifStart]); table.long(273, [exifStart + exif.size(adding: 0)])
        var data = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0]) + table.data(at: 8) + exif.data(at: exifStart)
        pixels.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }

    private struct Table {
        private var entries: [(tag: Int, type: UInt16, count: Int, value: Data)] = []
        mutating func bytes(_ tag: Int, _ v: [UInt8]) { entries.append((tag, 1, v.count, Data(v))) }
        mutating func text(_ tag: Int, _ v: String) { let b = Array(v.utf8) + [0]; entries.append((tag, 2, b.count, Data(b))) }
        mutating func short(_ tag: Int, _ v: [Int]) { entries.append((tag, 3, v.count, v.map { UInt16($0) }.withUnsafeBytes { Data($0) })) }
        mutating func long(_ tag: Int, _ v: [Int]) { entries.append((tag, 4, v.count, v.map { UInt32($0) }.withUnsafeBytes { Data($0) })) }
        mutating func unsigned(_ tag: Int, _ v: [Double]) {
            entries.append((tag, 5, v.count, Self.pairs(v.map { UInt32(($0 * 1e6).rounded()) })))
        }
        mutating func signed(_ tag: Int, _ v: [Double]) {
            entries.append((tag, 10, v.count, Self.pairs(v.map { UInt32(bitPattern: Int32(($0 * 1e6).rounded())) })))
        }
        private static func pairs(_ values: [UInt32]) -> Data {
            var all: [UInt32] = []
            for value in values { all += [value, 1_000_000] }
            return all.withUnsafeBytes { Data($0) }
        }
        func size(adding extra: Int) -> Int { 6 + 12 * (entries.count + extra) + entries.reduce(0) { $0 + ($1.value.count > 4 ? ($1.value.count + 1) / 2 * 2 : 0) } }
        func data(at start: Int) -> Data {
            var head = [UInt16(entries.count)].withUnsafeBytes { Data($0) }, tail = Data()
            for entry in entries.sorted(by: { $0.tag < $1.tag }) {
                head += [UInt16(entry.tag), entry.type].withUnsafeBytes { Data($0) } + [UInt32(entry.count)].withUnsafeBytes { Data($0) }
                if entry.value.count <= 4 { head += entry.value + Data(count: 4 - entry.value.count); continue }
                head += [UInt32(start + 6 + 12 * entries.count + tail.count)].withUnsafeBytes { Data($0) }
                tail += entry.value + Data(count: entry.value.count % 2)
            }
            return head + Data(count: 4) + tail
        }
    }
}
