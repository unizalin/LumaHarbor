import Foundation

/// The mean of many frames that never holds more than one of them. For every
/// pixel it keeps the sum and the two brightest values, so that a satellite, a
/// plane or a moved hot pixel can be left out at the end.
package final class StackAccumulator: @unchecked Sendable {
    let width: Int
    let height: Int
    private let cleans: Bool
    private let sky: StackPlane?
    private let openSky: StackPlane?
    /// Red, green and blue, and the square of the brightness.
    private let sums: StackBuffer<SIMD4<Float>>
    /// Two per pixel, the brighter one first, with the brightness as fourth value.
    private let brightest: StackBuffer<SIMD4<Float16>>
    private let counts: StackBuffer<UInt16>
    private var added = 0
    private var pixelCount: Int { width * height }

    /// - Parameters:
    ///   - cleans: Leave out what only one or two frames show.
    ///   - sky: 1 follows the stars, 0 stays with the ground. `nil` is all sky.
    package init(width: Int, height: Int, cleans: Bool, sky: StackPlane? = nil) {
        self.width = width
        self.height = height
        self.cleans = cleans
        self.sky = sky
        openSky = sky?.openSky(margin: 2)
        let count = width * height
        sums = StackBuffer(count: count)
        brightest = StackBuffer(count: cleans ? 2 * count : 0)
        counts = StackBuffer(count: count)
    }

    /// - Parameter grid: Where each pixel of the result lies in this frame, for
    ///   the sky. `nil` takes the frame as it is. The reference has to come this
    ///   way: next to the ground it may be the only one that shows the sky.
    /// - Parameter light: What the sky of this frame lacks against the reference.
    package func add(_ frame: StackImage, grid: StackWarpGrid?, light: StackSkyLight.Difference? = nil) {
        precondition(frame.width == width && frame.height == height)
        added += 1
        let seed = UInt64(added) &* 0x9E37_79B9_7F4A_7C15
        // A little of the light of the sky still differs from frame to frame, so
        // a frame that ends inside the picture would leave a line there. Towards
        // its edge it gives fewer and fewer pixels.
        let fade = Float(max(16, width / 70)), right = Float(width - 1), bottom = Float(height - 1)
        stackRows(height) { rows in
            for y in rows {
                let start = y * self.width
                guard let grid else {
                    for x in 0..<self.width { self.add(wide(frame.pixels[start + x]), at: start + x) }
                    continue
                }
                let share = StackPlaneRow(self.sky, y: y, height: self.height, width: self.width)
                let light = light?.row(y)
                grid.forEach(row: y, width: self.width) { x, point in
                    let share = share[x]
                    var value = SIMD4<Float>.zero
                    if share < 1 { value = wide(frame.pixels[start + x]) * (1 - share) }
                    if share > 0 {
                        // The frame does not reach this part of the sky, or
                        // the ground covers it there.
                        if let open = self.openSky,
                           open.value(at: SIMD2<Double>(point), width: self.width, height: self.height) == 0 { return }
                        let inside = min(point.x, right - point.x, point.y, bottom - point.y)
                        if inside < fade, inside < fade * Self.chance(seed &+ UInt64(start + x)) { return }
                        guard let moved = frame.sample(point.x, point.y) else { return }
                        value += (light.map { moved + $0[x] } ?? moved) * share
                    }
                    self.add(value, at: start + x)
                }
            }
        }
    }

    /// An even spread of numbers from 0 to 1, the same on every run.
    @inline(__always)
    private static func chance(_ seed: UInt64) -> Float {
        var z = (seed ^ (seed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Float((z ^ (z >> 31)) & 0xFFFF) / 65536
    }

    @inline(__always)
    private func add(_ value: SIMD4<Float>, at index: Int) {
        var value = value
        let light = (value.x + value.y + value.z) / 3, count = counts.address[index]
        value.w = light
        if cleans {
            let first = brightest.address + 2 * index, second = first + 1
            if count == 0 || light > Float(first.pointee.w) {
                second.pointee = first.pointee
                first.pointee = narrow(value)
            } else if count == 1 || light > Float(second.pointee.w) {
                second.pointee = narrow(value)
            }
        }
        value.w = light * light
        sums.address[index] += value
        counts.address[index] = count + 1
    }

    package func result() -> StackImage {
        let result = StackImage(width: width, height: height)
        let noise = cleans ? noiseByBrightness() : nil
        stackRows(height) { rows in
            for index in rows.lowerBound * self.width..<rows.upperBound * self.width {
                result.pixels[index] = narrow(self.mean(at: index, noise: noise))
            }
        }
        return result
    }

    @inline(__always)
    private func mean(at index: Int, noise: StackNoise?) -> SIMD4<Float> {
        var sum = sums.address[index]
        let count = Float(counts.address[index])
        guard count > 0 else { return .zero }
        let squares = sum.w
        sum.w = 0
        guard let noise, count >= 3 else { return sum / count }
        var first = wide(brightest.address[2 * index]), second = wide(brightest.address[2 * index + 1])
        let a = first.w, b = second.w
        first.w = 0
        second.w = 0
        let others = sum - first - second
        let calm = (others.x + others.y + others.z) / 3 / (count - 2)
        // How much the other frames differ here, for stars that flicker.
        let own = count >= 5 ? max(0, (squares - a * a - b * b) / (count - 2) - calm * calm).squareRoot() * 1.4 : 0
        let limit = 3.5 * max(noise[calm], own)
        if b > calm + limit { return others / (count - 2) }
        let most = (calm * (count - 2) + b) / (count - 1)
        if a > most + limit { return (others + second) / (count - 1) }
        return sum / count
    }

    /// How much the frames typically differ at every brightness.
    private func noiseByBrightness() -> StackNoise {
        var samples = [[Float]](repeating: [], count: StackNoise.steps)
        let counts = self.counts.address, sums = self.sums.address
        var most: UInt16 = 0
        for index in 0..<pixelCount { most = max(most, counts[index]) }
        guard most >= 3 else { return StackNoise(values: [Float](repeating: .greatestFiniteMagnitude, count: StackNoise.steps)) }
        let free = Float(most - 1)
        for index in stride(from: 0, to: pixelCount, by: max(1, pixelCount / 400_000)) where counts[index] == most {
            let sum = sums[index], mean = (sum.x + sum.y + sum.z) / 3 / Float(most)
            samples[StackNoise.step(mean)].append(max(0, sum.w / Float(most) - mean * mean) * Float(most) / free)
        }
        // The middle of these values lies a little below their mean.
        let shift = pow(1 - 2 / (9 * free), 3)
        return StackNoise(values: samples.map { $0.count < 60 ? .nan : (stackMedian($0) / shift).squareRoot() })
    }
}

/// The noise of one frame at every brightness, in half steps of an exposure value.
struct StackNoise: Sendable {
    static let steps = 32
    let values: [Float]

    /// - Parameter values: `nan` where too little was seen; the nearest value takes its place.
    init(values: [Float]) {
        let known = values.indices.filter { !values[$0].isNaN }
        self.values = values.indices.map { index in
            known.min { abs($0 - index) < abs($1 - index) }.map { values[$0] } ?? 0
        }
    }

    static func step(_ light: Float) -> Int {
        guard light > 0.0001 else { return 0 }
        return min(steps - 1, max(0, Int((log2(light) + 13.5) * 2)))
    }

    @inline(__always)
    subscript(_ light: Float) -> Float { values[Self.step(light)] }
}

/// One row of a smaller plane, stretched over the whole picture.
struct StackPlaneRow {
    private let row: [Float]

    init(_ plane: StackPlane?, y: Int, height: Int, width: Int) {
        guard let plane else {
            row = [Float](repeating: 1, count: width)
            return
        }
        if plane.width == width, plane.height == height {
            row = Array(plane.pixels[y * width..<(y + 1) * width])
            return
        }
        let fy = min(Float(plane.height - 1), max(0, (Float(y) + 0.5) * Float(plane.height) / Float(height) - 0.5))
        let y0 = min(plane.height - 1, Int(fy)), y1 = min(plane.height - 1, y0 + 1), ty = fy - Float(y0)
        let step = Float(plane.width) / Float(width)
        row = (0..<width).map { x in
            let fx = min(Float(plane.width - 1), max(0, (Float(x) + 0.5) * step - 0.5))
            let x0 = min(plane.width - 1, Int(fx)), x1 = min(plane.width - 1, x0 + 1), tx = fx - Float(x0)
            let top = plane.pixels[y0 * plane.width + x0] * (1 - tx) + plane.pixels[y0 * plane.width + x1] * tx
            let bottom = plane.pixels[y1 * plane.width + x0] * (1 - tx) + plane.pixels[y1 * plane.width + x1] * tx
            return top * (1 - ty) + bottom * ty
        }
    }

    @inline(__always)
    subscript(_ x: Int) -> Float { row[x] }
}
