import Foundation

/// Hot pixels stay in the same place, so a mean of frames that did not move
/// shows them as sharp single points. The lens never draws a light that small.
package enum StackHotPixels {
    /// Replaces them by what surrounds them.
    /// - Parameter sky: Where stars were aligned, a small point may be a star
    ///   and stays. `nil` repairs the whole picture.
    /// - Returns: The light that was taken away, by the index of the pixel.
    @discardableResult
    package static func repair(_ image: StackImage, exceptSky sky: StackPlane?) -> [Int: SIMD4<Float>] {
        let width = image.width, height = image.height
        guard width > 16, height > 16 else { return [:] }
        let found = StackCollector<(Int, SIMD4<Float16>)>()
        stackRows(height - 8) { rows in
            var part: [(Int, SIMD4<Float16>)] = []
            for y in rows.lowerBound + 4..<rows.upperBound + 4 {
                let share = StackPlaneRow(sky, y: y, height: height, width: width)
                let row = image.pixels + y * width
                for x in 4..<width - 4 {
                    guard sky == nil || share[x] < 0.5, isHot(row + x, width) else { continue }
                    part.append((y * width + x, around(row + x, width)))
                }
            }
            found.append(part)
        }
        var taken: [Int: SIMD4<Float>] = [:]
        for (index, value) in found.all.sorted(by: { $0.0 < $1.0 }) {
            // The RAW decoder filled the pixels next to it from the hot one.
            for (dx, dy) in spread {
                let i = index + dy * width + dx
                taken[i, default: .zero] += wide(image.pixels[i]) - wide(value)
                image.pixels[i] = value
            }
        }
        return taken
    }

    /// Takes the same light out of a single frame, which has too much noise to
    /// find hot pixels. A star that passes one at that moment stays.
    package static func subtract(_ light: [Int: SIMD4<Float>], from image: StackImage) {
        for (index, value) in light { image.pixels[index] = narrow(wide(image.pixels[index]) - value) }
    }

    /// The RAW decoder spreads a hot pixel over its direct neighbours, which get
    /// two thirds of its light at most, and leaves the pixels a knight's move
    /// away alone. A lamp reaches those, and a small stone is even all over.
    @inline(__always)
    private static func isHot(_ center: UnsafeMutablePointer<SIMD4<Float16>>, _ width: Int) -> Bool {
        let value = wide(center.pointee)
        // Cheap first look: brighter than the pixels three steps to the sides.
        let near = simdMax(wide(center[-3]), wide(center[3])), rise = value - near
        guard rise.x > near.x * 0.3 + 0.0015 || rise.y > near.y * 0.3 + 0.0015 || rise.z > near.z * 0.3 + 0.0015 else { return false }
        var most = SIMD4<Float>(repeating: -100), least = SIMD4<Float>(repeating: 100), outer = SIMD4<Float>.zero, inner = outer
        for (dx, dy) in ring {
            let other = wide(center[dy * width + dx])
            most = simdMax(most, other)
            least = simdMin(least, other)
            outer += other
        }
        for (dx, dy) in knights { inner += wide(center[dy * width + dx]) }
        outer /= Float(ring.count)
        inner /= Float(knights.count)
        // Twelve values of plain noise lie about 3.3 deviations apart.
        let noise = (most - least) / 3.3, height = value - outer
        // The pixels next to a hot one are bright as well, but less.
        let left = wide(center[-1]), right = wide(center[1]), above = wide(center[-width]), below = wide(center[width])
        let beside = simdMax(simdMax(left, right), simdMax(above, below)), direct = (left + right + above + below) / 4
        for channel in 0..<3 where value[channel] >= beside[channel] && height[channel] > max(0.0015 + outer[channel] * 0.3, 8 * noise[channel]) {
            if inner[channel] - outer[channel] < 0.03 * height[channel] + 0.35 * noise[channel],
               direct[channel] - outer[channel] < 0.8 * height[channel] { return true }
        }
        return false
    }

    private static func around(_ center: UnsafeMutablePointer<SIMD4<Float16>>, _ width: Int) -> SIMD4<Float16> {
        var sum = SIMD4<Float>.zero
        for (dx, dy) in ring { sum += wide(center[dy * width + dx]) }
        return narrow(sum / Float(ring.count))
    }

    private static let ring: [(Int, Int)] = [
        (-3, 0), (3, 0), (0, -3), (0, 3), (-2, -2), (2, -2), (-2, 2), (2, 2), (-3, 1), (3, -1), (1, 3), (-1, -3)
    ]
    private static let spread: [(Int, Int)] = [
        (0, 0), (-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1), (-2, 0), (2, 0), (0, -2), (0, 2)
    ]
    private static let knights: [(Int, Int)] = [(-2, -1), (-2, 1), (2, -1), (2, 1), (-1, -2), (1, -2), (-1, 2), (1, 2)]

    @inline(__always)
    private static func simdMax(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> { a.replacing(with: b, where: b .> a) }
    @inline(__always)
    private static func simdMin(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> { a.replacing(with: b, where: b .< a) }
}
