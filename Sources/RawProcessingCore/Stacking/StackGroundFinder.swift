import Foundation

/// Finds branches, masts and railings that the sky model takes for sky. What
/// stays the same while the stars move belongs to the ground.
package final class StackGroundFinder: @unchecked Sendable {
    /// Sum, sum of squares and highest value of one pixel over all frames.
    private struct Samples {
        var sum: Float = 0
        var squares: Float = 0
        var most: Float = 0
        var count: Float = 0

        @inline(__always)
        mutating func add(_ value: Float) {
            sum += value
            squares += value * value
            most = count == 0 ? value : max(most, value)
            count += 1
        }

        var mean: Float { sum / max(1, count) }

        /// How much the values differ, without the highest one: that may be a satellite.
        @inline(__always)
        var variance: Float {
            let rest = count - 1
            guard rest >= 2 else { return 0 }
            let mean = (sum - most) / rest
            return max(0, (squares - most * most) / rest - mean * mean) * rest / (rest - 1)
        }
    }

    private let width: Int
    private let height: Int
    /// What the sky model found.
    private let sky: StackPlane
    private let openSky: StackPlane
    private let stillSamples: StackBuffer<Samples>
    private let movedSamples: StackBuffer<Samples>
    private var still: UnsafeMutablePointer<Samples> { stillSamples.address }
    private var moved: UnsafeMutablePointer<Samples> { movedSamples.address }

    package init(width: Int, height: Int, sky: StackPlane) {
        self.width = width
        self.height = height
        self.sky = sky
        openSky = sky.openSky(margin: 3)
        stillSamples = StackBuffer(count: width * height)
        movedSamples = StackBuffer(count: width * height)
    }

    /// - Parameters:
    ///   - frame: At half the size.
    ///   - transform: Where the sky at each pixel of the reference lies in this frame, in full size.
    package func add(_ frame: StackPlane, transform: StackTransform) {
        precondition(frame.width == width && frame.height == height)
        let grid = StackWarpGrid(transform.halfSize, width: width, height: height)
        let width = self.width, height = self.height
        frame.pixels.withUnsafeBufferPointer { pixels in
            let pixels = StackPointer(pixels.baseAddress!)
            stackRows(height) { rows in
                for y in rows {
                    let start = y * width
                    grid.forEach(row: y, width: width) { x, point in
                        // Both are read between the pixels the same way, so
                        // that only the content makes a difference.
                        let shift = point - SIMD2(Float(x), Float(y))
                        let tx = shift.x - shift.x.rounded(.down), ty = shift.y - shift.y.rounded(.down)
                        let x1 = Int(point.x.rounded(.down)), y1 = Int(point.y.rounded(.down))
                        guard x1 >= 0, y1 >= 0, x1 + 1 < width, y1 + 1 < height, x + 1 < width, y + 1 < height else { return }
                        self.still[start + x].add(Self.between(pixels.address + start + x, width, tx, ty))
                        // Behind the ground there is nothing to see of this sky.
                        guard self.openSky.value(at: SIMD2<Double>(point), width: width, height: height) > 0 else { return }
                        self.moved[start + x].add(Self.between(pixels.address + y1 * width + x1, width, tx, ty))
                    }
                }
            }
        }
    }

    @inline(__always)
    private static func between(_ p: UnsafePointer<Float>, _ width: Int, _ tx: Float, _ ty: Float) -> Float {
        let top = p[0] + (p[1] - p[0]) * tx, bottom = p[width] + (p[width + 1] - p[width]) * tx
        return top + (bottom - top) * ty
    }

    /// Takes the found ground out of the sky.
    /// - Parameter lamps: Here the light changes from photo to photo, which
    ///   tells nothing about the ground, so the sky stays as the model saw it.
    package func refined(except lamps: [StackSkyLight.Lamps] = []) -> StackPlane {
        var difference = [Float](repeating: 0, count: width * height), total = difference
        let around = StackPlane(width: width, height: height, pixels: difference.indices.map { moved[$0].mean }).boxBlurred(radius: 24)
        for i in difference.indices where moved[i].count >= 4 {
            let a = moved[i].variance, b = still[i].variance
            // Bright stars twinkle by a part of their light. They are brighter than
            // the sky around them, but only when the frames follow them.
            let star = max(0, moved[i].mean - max(still[i].mean, around.pixels[i]))
            difference[i] = a - b - star * star
            total[i] = a + b
        }
        let near = StackPlane(width: width, height: height, pixels: difference).boxBlurred(radius: 2)
        // The noise of the surroundings, not of the edge itself.
        let calm = StackPlane(width: width, height: height, pixels: total).boxBlurred(radius: 24)
        var ratio = near.pixels
        for i in ratio.indices { ratio[i] = calm.pixels[i] > 0 ? ratio[i] / calm.pixels[i] : 0 }
        // Half of the picture and more is plain sky or plain ground.
        let samples = stride(from: 0, to: ratio.count, by: max(1, ratio.count / 100_000)).map { abs(ratio[$0]) }
        let limit = max(0.08, stackMedian(samples) * 1.4826 * 4)
        let found = StackPlane(width: width, height: height, pixels: ratio.map { $0 > limit ? 1 : 0 })
        // A single spot is chance, an edge is not.
        let dense = found.boxBlurred(radius: 3)
        let solid = StackPlane(width: width, height: height, pixels: dense.pixels.map { $0 > 0.4 ? 1 : 0 })
        let soft = solid.boxBlurred(radius: 2)
        var result = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = StackPlaneRow(sky, y: y, height: height, width: width)
            for x in 0..<width {
                let ground = lamps.contains { $0.contains(x, y) } ? 0 : min(1, soft.pixels[y * width + x] * 2)
                result[y * width + x] = row[x] * (1 - ground)
            }
        }
        return StackPlane(width: width, height: height, pixels: result)
    }
}
