import CoreGraphics
import CoreImage
import Foundation

/// A small grid of gamma-encoded sRGB pixels. Rows run from top to bottom.
struct FirstEditPixels {
    let width: Int
    let height: Int
    let values: [Float]

    func luma(at index: Int) -> Float {
        0.2126 * values[index * 4] + 0.7152 * values[index * 4 + 1] + 0.0722 * values[index * 4 + 2]
    }

    var luma: [Float] { (0..<width * height).map(luma(at:)) }

    static let context = CIContext(options: [
        .workingColorSpace: ImageRenderService.workingColorSpace,
        .cacheIntermediates: false,
        .name: "First edit analysis"
    ])

    /// Every picture of one photo is sampled to the same grid, so numbers can be compared.
    static func sample(_ image: CIImage, width: Int, height: Int) -> FirstEditPixels {
        let extent = image.extent
        let scaleX = CGFloat(width) / extent.width, scaleY = CGFloat(height) / extent.height
        let moved = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)).samplingLinear()
        let scaled = CIFilter(name: "CILanczosScaleTransform", parameters: [
            kCIInputImageKey: moved, kCIInputScaleKey: scaleY, kCIInputAspectRatioKey: scaleX / scaleY
        ])?.outputImage ?? moved
        var values = [Float](repeating: 0, count: width * height * 4)
        values.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            context.render(
                scaled, toBitmap: base, rowBytes: width * 16,
                bounds: CGRect(x: 0, y: 0, width: width, height: height),
                format: .RGBAf, colorSpace: ImageRenderService.outputColorSpace
            )
        }
        return FirstEditPixels(width: width, height: height, values: values)
    }
}

/// Where the sky is, on the measuring grid.
struct FirstEditSkyGrid {
    let width: Int
    let height: Int
    let isSky: [Bool]
    /// Share of the frame.
    let share: Double
    /// The row above which 98% of the sky lies, as a share of the height.
    let bottom: Double

    init(width: Int, height: Int, isSky: [Bool]) {
        self.width = width
        self.height = height
        self.isSky = isSky
        let rows = (0..<height).map { y in (0..<width).reduce(0) { $0 + (isSky[y * width + $1] ? 1 : 0) } }
        let total = rows.reduce(0, +)
        var seen = 0, bottom = 0
        for (y, count) in rows.enumerated() {
            seen += count
            if Double(seen) >= 0.98 * Double(total) { bottom = y + 1; break }
        }
        share = Double(total) / Double(max(1, width * height))
        self.bottom = total == 0 ? 0 : Double(bottom) / Double(height)
    }

    /// Removes `steps` cells from every edge that is not a frame edge.
    static func eroded(_ mask: [Bool], width: Int, height: Int, steps: Int) -> [Bool] {
        var output = mask
        for _ in 0..<steps {
            let previous = output
            for y in 0..<height {
                for x in 0..<width where previous[y * width + x] {
                    let index = y * width + x
                    if (x > 0 && !previous[index - 1]) || (x < width - 1 && !previous[index + 1])
                        || (y > 0 && !previous[index - width]) || (y < height - 1 && !previous[index + width]) {
                        output[index] = false
                    }
                }
            }
        }
        return output
    }

    /// Distance in cells from the sky edge, 1...16. Cells further in are 99.
    func distances(steps: Int = 16) -> [Int] {
        var distance = [Int](repeating: 99, count: width * height), previous = isSky
        for step in 1...steps {
            let next = Self.eroded(previous, width: width, height: height, steps: 1)
            for index in previous.indices where previous[index] && !next[index] { distance[index] = step }
            previous = next
        }
        return distance
    }
}

/// What the sky looks like. `cloud` is the brightness variation left after
/// removing the smooth fall-off that every sky has; noise is measured apart.
struct FirstEditSkyMeasure {
    var median = 0.0
    var low = 0.0
    var cloud = 0.0
    var noise = 0.0
    var chroma = 0.0
    var shape: [Double] = []

    /// Near 1 when the variation is spread over the sky, near 0 when a small
    /// part, such as a dark lens corner, causes nearly all of it.
    var evenness: Double {
        guard cloud > 0, !shape.isEmpty else { return 0 }
        let core = shape.map { $0 * $0 }.sorted().prefix(shape.count * 9 / 10)
        return (core.reduce(0, +) / Double(max(1, core.count))).squareRoot() / cloud
    }

    static func median(_ pixels: FirstEditPixels, in cells: [Int]) -> Double {
        guard cells.count > 200 else { return 0 }
        return Double(cells.map(pixels.luma(at:)).sorted()[cells.count / 2])
    }

    init() {}

    init(_ pixels: FirstEditPixels, cells: [Int]) {
        guard cells.count > 200 else { return }
        let width = pixels.width, height = pixels.height, count = Double(cells.count)
        let luma = pixels.luma.map(Double.init)
        let sorted = cells.map { luma[$0] }.sorted()
        median = sorted[sorted.count / 2]
        low = sorted[sorted.count / 20]
        chroma = cells.reduce(0.0) { sum, cell in
            let red = pixels.values[cell * 4], green = pixels.values[cell * 4 + 1], blue = pixels.values[cell * 4 + 2]
            return sum + Double(max(red, green, blue) - min(red, green, blue))
        } / count

        let blurred = Self.boxBlur(luma, cells: cells, width: width, height: height, radius: 4)
        func terms(_ cell: Int) -> (Double, Double, Double, Double, Double, Double) {
            let x = Double(cell % width) / Double(width) - 0.5, y = Double(cell / width) / Double(height) - 0.5
            return (1, x, y, y * y, x * x, x * y)
        }
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: 7), count: 6)
        for cell in cells {
            let t = terms(cell), list = [t.0, t.1, t.2, t.3, t.4, t.5]
            for row in 0..<6 {
                for column in 0..<6 { matrix[row][column] += list[row] * list[column] }
                matrix[row][6] += list[row] * blurred[cell]
            }
        }
        let k = Self.solve(matrix)
        shape.reserveCapacity(cells.count)
        var cloudSum = 0.0, noiseSum = 0.0
        for cell in cells {
            let t = terms(cell)
            let smooth = t.0 * k[0] + t.1 * k[1] + t.2 * k[2] + t.3 * k[3] + t.4 * k[4] + t.5 * k[5]
            let rest = blurred[cell] - smooth, grain = luma[cell] - blurred[cell]
            shape.append(rest)
            cloudSum += rest * rest
            noiseSum += grain * grain
        }
        cloud = (cloudSum / count).squareRoot()
        noise = (noiseSum / count).squareRoot()
    }

    /// `gain` is how much the clouds that were already there grew.
    /// `invented` is the brightness change that does not follow those clouds.
    func growth(to other: FirstEditSkyMeasure) -> (gain: Double, invented: Double) {
        guard shape.count == other.shape.count, !shape.isEmpty else { return (0, 0) }
        var cross = 0.0, own = 0.0
        for index in shape.indices {
            cross += shape[index] * other.shape[index]
            own += shape[index] * shape[index]
        }
        let gain = cross / max(1e-12, own)
        var rest = 0.0
        for index in shape.indices {
            let difference = other.shape[index] - gain * shape[index]
            rest += difference * difference
        }
        return (gain, (rest / Double(shape.count)).squareRoot())
    }

    /// Averages sky cells only, through summed-area tables.
    private static func boxBlur(_ luma: [Double], cells: [Int], width: Int, height: Int, radius: Int) -> [Double] {
        let stride = width + 1
        var inside = [Bool](repeating: false, count: width * height)
        for cell in cells { inside[cell] = true }
        var sums = [Double](repeating: 0, count: stride * (height + 1)), counts = sums
        for y in 0..<height {
            for x in 0..<width {
                let cell = y * width + x, at = (y + 1) * stride + x + 1
                sums[at] = sums[at - 1] + sums[at - stride] - sums[at - stride - 1] + (inside[cell] ? luma[cell] : 0)
                counts[at] = counts[at - 1] + counts[at - stride] - counts[at - stride - 1] + (inside[cell] ? 1 : 0)
            }
        }
        var output = [Double](repeating: 0, count: width * height)
        for cell in cells {
            let x = cell % width, y = cell / width
            let left = max(0, x - radius), right = min(width, x + radius + 1)
            let top = max(0, y - radius) * stride, bottom = min(height, y + radius + 1) * stride
            func total(_ table: [Double]) -> Double {
                table[bottom + right] - table[top + right] - table[bottom + left] + table[top + left]
            }
            output[cell] = total(sums) / max(1, total(counts))
        }
        return output
    }

    /// Gauss-Jordan elimination of a 6x7 augmented matrix.
    private static func solve(_ input: [[Double]]) -> [Double] {
        var m = input
        let n = m.count
        for i in 0..<n {
            var pivot = i
            for row in i..<n where abs(m[row][i]) >= abs(m[pivot][i]) { pivot = row }
            m.swapAt(i, pivot)
            if abs(m[i][i]) < 1e-12 { continue }
            for row in 0..<n where row != i {
                let factor = m[row][i] / m[i][i]
                for column in i...n { m[row][column] -= factor * m[i][column] }
            }
        }
        return (0..<n).map { abs(m[$0][$0]) < 1e-12 ? 0 : m[$0][n] / m[$0][$0] }
    }
}
