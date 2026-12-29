import Accelerate
import Dispatch
import Foundation

/// One channel of the picture or of a part of it, for `CleanSky`.
final class CleanSkyPlane: @unchecked Sendable {
    let width: Int
    let height: Int
    let pixels: UnsafeMutablePointer<Float>
    private let buffer: StackBuffer<Float>
    var count: Int { width * height }

    init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
        buffer = StackBuffer(count: width * height)
        pixels = buffer.address
    }

    func copy() -> CleanSkyPlane {
        let result = CleanSkyPlane(width, height)
        result.pixels.update(from: pixels, count: count)
        return result
    }

    /// Works out every pixel, on all cores.
    @inline(__always)
    func fill(_ value: @Sendable (Int) -> Float) {
        let out = StackMutablePointer(pixels), width = width
        stackRows(height) { rows in for i in rows.lowerBound * width..<rows.upperBound * width { out.address[i] = value(i) } }
    }

    /// The value that this share of the pixels stays below.
    func percentile(_ share: Double, where counts: (Int) -> Bool = { _ in true }) -> Float {
        let step = min(width, height) < 400 ? 1 : 4
        var values: [Float] = []
        for y in stride(from: 0, to: height, by: step) {
            for i in stride(from: y * width, to: (y + 1) * width, by: step) where counts(i) { values.append(pixels[i]) }
        }
        guard !values.isEmpty else { return 0 }
        values.sort()
        return values[Int(Double(values.count - 1) * share)]
    }

    // MARK: - On all cores

    /// Like a Gaussian blur. The edge pixels repeat.
    func blurred(_ sigma: Float) -> CleanSkyPlane {
        guard sigma >= 3 else { return blurredExactly(CleanSkyKernel(sigma)) }
        // Three running means take the same time for every width.
        let radius = max(1, Int((((4 * sigma * sigma + 1).squareRoot() - 1) / 2).rounded()))
        return threeMeansAndTurn(radius).threeMeansAndTurn(radius)
    }

    private func blurredExactly(_ kernel: CleanSkyKernel) -> CleanSkyPlane {
        let across = CleanSkyPlane(width, height), result = CleanSkyPlane(width, height), w = width, h = height, k = kernel.weights
        stackRows(h) { rows in
            for y in rows {
                let from = self.pixels + y * w, to = across.pixels + y * w
                for x in 0..<w {
                    var sum = k[0] * from[x]
                    for j in 1..<k.count { sum += k[j] * (from[max(0, x - j)] + from[min(w - 1, x + j)]) }
                    to[x] = sum
                }
            }
        }
        stackRows(h) { rows in
            for y in rows {
                let to = result.pixels + y * w, middle = across.pixels + y * w
                for x in 0..<w { to[x] = k[0] * middle[x] }
                for j in 1..<k.count {
                    let above = across.pixels + max(0, y - j) * w, below = across.pixels + min(h - 1, y + j) * w, weight = k[j]
                    for x in 0..<w { to[x] += weight * (above[x] + below[x]) }
                }
            }
        }
        return result
    }

    private func threeMeansAndTurn(_ radius: Int) -> CleanSkyPlane {
        let result = CleanSkyPlane(height, width), w = width, h = height, scale = 1 / Double(2 * radius + 1)
        stackRows(h) { rows in
            withUnsafeTemporaryAllocation(of: Float.self, capacity: 2 * w) { memory in
                let first = memory.baseAddress!, second = first + w
                for y in rows {
                    first.update(from: self.pixels + y * w, count: w)
                    for pass in 0..<3 {
                        let from = pass == 1 ? second : first, to = pass == 1 ? first : second
                        var sum = Double(from[0]) * Double(radius + 1)
                        for x in 1...radius { sum += Double(from[min(x, w - 1)]) }
                        for x in 0..<w {
                            to[x] = Float(sum * scale)
                            sum += Double(from[min(w - 1, x + radius + 1)]) - Double(from[max(0, x - radius)])
                        }
                    }
                    for x in 0..<w { result.pixels[x * h + y] = second[x] }
                }
            }
        }
        return result
    }

    // MARK: - On one core

    /// - Parameter result: May be this plane itself.
    func blur(_ kernel: CleanSkyKernel, _ scratch: CleanSkyPlane, into result: CleanSkyPlane) {
        let w = width, h = height, k = kernel.weights, reach = k.count - 1
        withUnsafeTemporaryAllocation(of: Float.self, capacity: w + 2 * reach) { memory in
            let line = memory.baseAddress!, inside = line + reach
            for y in 0..<h {
                let from = pixels + y * w, to = scratch.pixels + y * w
                inside.update(from: from, count: w)
                for i in 0..<reach { (line[i], inside[w + i]) = (from[0], from[w - 1]) }
                Self.sum(to, w, k) { (UnsafePointer(inside - $0), UnsafePointer(inside + $0)) }
            }
        }
        for y in 0..<h {
            let rows = scratch.pixels
            Self.sum(result.pixels + y * w, w, k) { (UnsafePointer(rows + max(0, y - $0) * w), UnsafePointer(rows + min(h - 1, y + $0) * w)) }
        }
    }

    @inline(__always)
    private static func sum(
        _ to: UnsafeMutablePointer<Float>, _ count: Int, _ k: [Float], _ beside: (Int) -> (UnsafePointer<Float>, UnsafePointer<Float>)
    ) {
        let n = vDSP_Length(count)
        var weight = k[0]
        vDSP_vsmul(beside(0).0, 1, &weight, to, 1, n)
        for j in 1..<k.count {
            let (a, b) = beside(j)
            weight = k[j]
            vDSP_vsma(a, 1, &weight, to, 1, to, 1, n)
            vDSP_vsma(b, 1, &weight, to, 1, to, 1, n)
        }
    }

    /// The largest value in the square around every pixel.
    func spread(_ reach: Int, _ scratch: CleanSkyPlane, into result: CleanSkyPlane) {
        let w = width, h = height
        for y in 0..<h {
            let from = pixels + y * w, to = scratch.pixels + y * w
            to.update(from: from, count: w)
            for j in 1...reach where j < w {
                let n = vDSP_Length(w - j)
                vDSP_vmax(to + j, 1, from, 1, to + j, 1, n)
                vDSP_vmax(to, 1, from + j, 1, to, 1, n)
            }
        }
        for y in 0..<h {
            let to = result.pixels + y * w
            to.update(from: scratch.pixels + max(0, y - reach) * w, count: w)
            for other in max(0, y - reach)...min(h - 1, y + reach) {
                let from = scratch.pixels + other * w
                vDSP_vmax(to, 1, from, 1, to, 1, vDSP_Length(w))
            }
        }
    }
}

/// The weights of a Gaussian blur, the middle one first.
struct CleanSkyKernel: Sendable {
    let weights: [Float]

    init(_ sigma: Float) {
        let reach = max(1, Int((3 * sigma).rounded(.up)))
        let values = (0...reach).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        let sum = values[0] + 2 * values.dropFirst().reduce(0, +)
        weights = values.map { $0 / sum }
    }
}

/// Values far apart from each other, stretched over the picture.
struct CleanSkyGrid: Sendable {
    let columns: Int
    let rows: Int
    /// The place of the first value, and the way to the next one.
    let start: Float
    let spacing: Float
    var values: [Float]

    init(columns: Int, rows: Int, start: Float, spacing: Float, values: [Float]) {
        precondition(columns > 1 && rows > 1 && values.count == columns * rows)
        (self.columns, self.rows, self.start, self.spacing, self.values) = (columns, rows, start, spacing, values)
    }

    func value(_ x: Float, _ y: Float) -> Float {
        var result: Float = 0
        row(y, from: x, step: 1, count: 1, into: &result)
        return result
    }

    /// - Parameter last: Where the picture ends. The value there goes on.
    @inline(__always)
    func row(_ y: Float, from x: Float, step: Float, last: Float = .infinity, count: Int, into result: UnsafeMutablePointer<Float>) {
        values.withUnsafeBufferPointer { values in
            let v = min(Float(rows - 1), max(0, (y - start) / spacing)), i = min(rows - 2, Int(v)), t = v - Float(i)
            let top = values.baseAddress! + i * columns, bottom = top + columns
            for k in 0..<count {
                let u = min(Float(columns - 1), max(0, (min(last, x + Float(k) * step) - start) / spacing)), j = min(columns - 2, Int(u)), s = u - Float(j)
                result[k] = (top[j] * (1 - s) + top[j + 1] * s) * (1 - t) + (bottom[j] * (1 - s) + bottom[j + 1] * s) * t
            }
        }
    }

    func scaled(_ amount: Float) -> CleanSkyGrid {
        CleanSkyGrid(columns: columns, rows: rows, start: start, spacing: spacing, values: values.map { $0 * amount })
    }

    /// Every value becomes the mean of itself and its neighbours.
    func smoothed() -> CleanSkyGrid {
        var result = self
        for y in 0..<rows {
            for x in 0..<columns {
                var sum: Float = 0, count: Float = 0
                for j in max(0, y - 1)...min(rows - 1, y + 1) {
                    for i in max(0, x - 1)...min(columns - 1, x + 1) {
                        sum += values[j * columns + i]
                        count += 1
                    }
                }
                result.values[y * columns + x] = sum / count
            }
        }
        return result
    }
}

/// 0 below `low`, 1 above `high`, without a corner in between.
@inline(__always)
func cleanSkyStep(_ value: Float, _ low: Float, _ high: Float) -> Float {
    let t = min(1, max(0, (value - low) / (high - low)))
    return t * t * (3 - 2 * t)
}
