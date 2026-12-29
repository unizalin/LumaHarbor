import Foundation

/// Joins the stars of all frames to lines. It keeps three frames in a row: what
/// only the middle one shows is a satellite or a plane, and their mean is calm
/// enough to tell a faint star from noise.
package final class StarTrails: @unchecked Sendable {
    private static let block = 16
    private let width: Int
    private let height: Int
    private let sky: StackPlane?
    private let openSky: StackPlane?
    /// The brightest starlight that passed every pixel, without the background.
    private let trails: StackImage
    private let stars: StackImage
    /// How far every pixel of `stars` stands above the background, as a
    /// multiple of the noise.
    private let heights: StackBuffer<Float>
    private var blockColumns: Int { (width + Self.block - 1) / Self.block }
    private var blockRows: Int { (height + Self.block - 1) / Self.block }
    /// The brightest star in and around every block of `stars`.
    private var peaks: [Float]
    /// Every frame is needed three times, and its background is the same then.
    private var backgrounds: [Background] = []

    /// - Parameter sky: Lines are only drawn here. `nil` is everywhere.
    package init(width: Int, height: Int, sky: StackPlane?) {
        self.width = width
        self.height = height
        self.sky = sky
        openSky = sky?.openSky(margin: 2)
        trails = StackImage(width: width, height: height)
        stars = StackImage(width: width, height: height)
        heights = StackBuffer(count: width * height)
        peaks = []
    }

    /// - Parameters:
    ///   - neighbors: One or two other frames, and where the sky at each pixel
    ///     of `frame` lies in them.
    ///   - lamps: Where a lamp shines in this frame only. It would become a
    ///     bright line, because nothing here can tell it from the stars. `nil`
    ///     when no photo has one.
    ///   - toFrame: Where the sky at each pixel of the next frame lies in this
    ///     one. The stars are drawn all the way to it. `nil` for the last frame.
    package func add(
        _ frame: StackImage, neighbors: [(image: StackImage, grid: StackWarpGrid)], lamps: StackSkyLight.Lamps? = nil, next toFrame: StackTransform?
    ) {
        findLights(in: frame, neighbors: neighbors, ownLight: lamps != nil)
        keepStars(lamps)
        findPeaks()
        merge(nil)
        guard let toFrame else { return }
        // Small enough steps for the points to join to a line.
        let corners = [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1), (width / 2, height / 2)].map { corner in
            let p = SIMD2(Double(corner.0), Double(corner.1)), d = toFrame(p) - p
            return (d.x * d.x + d.y * d.y).squareRoot()
        }
        let steps = min(64, Int(((corners.max() ?? 0) / 1.3).rounded(.up)))
        guard steps > 1 else { return }
        for step in 1..<steps {
            merge(StackWarpGrid(toFrame, width: width, height: height, share: Double(step) / Double(steps)))
        }
    }

    /// The still background with the lines on top.
    package func draw(on background: StackImage) {
        stackRows(height) { rows in
            for y in rows {
                let share = StackPlaneRow(self.sky, y: y, height: self.height, width: self.width)
                for x in 0..<self.width where share[x] > 0 {
                    var line = self.trails.value(x, y)
                    line.w = 0
                    background.pixels[y * self.width + x] = narrow(background.value(x, y) + line * share[x])
                }
            }
        }
    }

    // MARK: - Steps

    /// The colour and the noise around every block of a frame.
    private struct Background: @unchecked Sendable {
        /// Weak, so that no frame stays longer than it is needed.
        weak var frame: StackImage?
        let columns: Int
        let rows: Int
        let colors: [SIMD4<Float>]
        let spreads: [Float]

        /// The middle of a block, stretched smoothly over the picture.
        @inline(__always)
        func color(_ x: Float, _ y: Float) -> SIMD4<Float> {
            let fy = min(Float(rows - 1), max(0, (y + 0.5) / Float(StarTrails.block) - 0.5))
            let y0 = Int(fy), y1 = min(rows - 1, y0 + 1), ty = fy - Float(y0)
            let fx = min(Float(columns - 1), max(0, (x + 0.5) / Float(StarTrails.block) - 0.5))
            let x0 = Int(fx), x1 = min(columns - 1, x0 + 1), tx = fx - Float(x0)
            let top = colors[y0 * columns + x0] * (1 - tx) + colors[y0 * columns + x1] * tx
            let bottom = colors[y1 * columns + x0] * (1 - tx) + colors[y1 * columns + x1] * tx
            return top * (1 - ty) + bottom * ty
        }
    }

    private func background(of frame: StackImage) -> Background {
        let columns = blockColumns, rowsOfBlocks = blockRows
        var background = [SIMD4<Float>](repeating: .zero, count: columns * rowsOfBlocks)
        var noise = [Float](repeating: 0, count: columns * rowsOfBlocks)
        background.withUnsafeMutableBufferPointer { background in
            noise.withUnsafeMutableBufferPointer { noise in
                let background = StackMutablePointer(background.baseAddress!), noise = StackMutablePointer(noise.baseAddress!)
                stackRows(rowsOfBlocks, chunk: 2) { rows in
                    for row in rows {
                        for column in 0..<columns {
                            let (color, spread) = self.calm(frame, column, row)
                            background.address[row * columns + column] = color
                            noise.address[row * columns + column] = spread
                        }
                    }
                }
            }
        }
        return Background(frame: frame, columns: columns, rows: rowsOfBlocks, colors: background, spreads: noise)
    }

    /// Everything above the background, noise as well.
    /// - Parameter ownLight: The light around a lamp is only in one frame, so
    ///   every frame is compared with its own background.
    private func findLights(in frame: StackImage, neighbors: [(image: StackImage, grid: StackWarpGrid)], ownLight: Bool) {
        let width = self.width, columns = blockColumns
        let known = backgrounds, needed = [frame] + (ownLight ? neighbors.map(\.image) : [])
        backgrounds = needed.map { image in known.first { $0.frame === image } ?? self.background(of: image) }
        let background = backgrounds[0], others = Array(backgrounds.dropFirst())
        // The mean of three frames has this part of the noise of one.
        let calmer = 1 / Float(neighbors.count + 1).squareRoot()
        stackRows(height) { rows in
            var values = [SIMD4<Float>](repeating: .zero, count: width * neighbors.count)
            var covered = [Bool](repeating: false, count: width * neighbors.count)
            for y in rows {
                for (index, neighbor) in neighbors.enumerated() {
                    neighbor.grid.forEach(row: y, width: width) { x, point in
                        // Behind the ground the star is no longer there, which
                        // does not make it a satellite.
                        let isOpen = self.openSky.map { $0.value(at: SIMD2<Double>(point), width: width, height: self.height) > 0 } ?? true
                        let value = isOpen ? neighbor.image.sample(point.x, point.y) : nil
                        covered[index * width + x] = value != nil
                        values[index * width + x] = value ?? .zero
                        if ownLight, value != nil {
                            values[index * width + x] += background.color(Float(x), Float(y)) - others[index].color(point.x, point.y)
                        }
                    }
                }
                for x in 0..<width {
                    let under = background.color(Float(x), Float(y))
                    let spread = background.spreads[y / Self.block * columns + x / Self.block]

                    var color = frame.value(x, y)
                    let light = Self.light(color)
                    if neighbors.count == 2, covered[x], covered[width + x] {
                        color = Self.calmMean(color, light, values[x], values[width + x], noise: spread)
                    } else if let index = neighbors.indices.first(where: { covered[$0 * width + x] }) {
                        let other = values[index * width + x], otherLight = Self.light(other)
                        let limit = 3 * spread + 0.4 * max(0, min(light, otherLight) - Self.light(under))
                        color = abs(light - otherLight) > limit ? (light < otherLight ? color : other) : (color + other) / 2
                    }
                    var star = color - under
                    let height = Self.light(star)
                    star.w = height
                    self.stars.pixels[y * width + x] = narrow(star)
                    self.heights.address[y * width + x] = height / (spread * calmer + 1e-7)
                }
            }
        }
    }

    /// Takes the noise out of `stars`. A star covers some pixels next to each
    /// other and a peak of the noise only one, so the mean of nine tells more
    /// than each alone. Otherwise every peak would become a short line.
    private func keepStars(_ lamps: StackSkyLight.Lamps?) {
        let width = self.width, height = self.height, heights = StackMutablePointer(self.heights.address)
        @Sendable @inline(__always) func around(_ i: Int) -> Float {
            let heights = heights.address
            let above = heights[i - width - 1] + heights[i - width] + heights[i - width + 1]
            let below = heights[i + width - 1] + heights[i + width] + heights[i + width + 1]
            return (above + heights[i - 1] + heights[i] + heights[i + 1] + below) / 9
        }
        // How much of the noise is left in such a mean depends on the camera.
        // The ground has patterns, which are no noise.
        let samples = stride(from: 0, to: width * height, by: max(1, width * height / 60_000 | 1)).compactMap { i -> Float? in
            let x = i % width, y = i / width
            guard x > 0, x < width - 1, y > 0, y < height - 1 else { return nil }
            if let sky = self.sky, sky.value(at: SIMD2(Double(x), Double(y)), width: width, height: height) < 0.5 { return nil }
            return abs(around(i))
        }
        let scale = 1 / max(1.4826 * stackMedian(samples), 0.05)
        stackRows(height) { rows in
            for y in rows {
                let row = self.stars.pixels + y * width
                // Lamps on the ground do not move with the stars.
                let share = StackPlaneRow(self.sky, y: y, height: height, width: width)
                for x in 0..<width {
                    guard y > 0, y < height - 1, x > 0, x < width - 1, share[x] > 0, lamps?.contains(x, y) != true else { row[x] = .zero; continue }
                    // Noise fades out instead of ending at a hard edge.
                    let t = min(1, max(0, (around(y * width + x) * scale - 4) / 3))
                    row[x] = t > 0 ? narrow(wide(row[x]) * (t * t * (3 - 2 * t))) : .zero
                }
            }
        }
    }

    @inline(__always)
    private static func light(_ color: SIMD4<Float>) -> Float { (color.x + color.y + color.z) / 3 }

    /// The mean of three, without the brightest one when it stands out.
    @inline(__always)
    private static func calmMean(
        _ a: SIMD4<Float>, _ aLight: Float, _ b: SIMD4<Float>, _ c: SIMD4<Float>, noise: Float
    ) -> SIMD4<Float> {
        let bLight = light(b), cLight = light(c)
        let most = max(aLight, bLight, cLight), least = min(aLight, bLight, cLight)
        let middle = aLight + bLight + cLight - most - least
        let sum = a + b + c
        guard most > middle + 3 * noise + 0.25 * max(0, middle - least) else { return sum / 3 }
        let brightest = most == aLight ? a : most == bLight ? b : c
        return (sum - brightest) / 2
    }

    /// The typical colour of a block and the noise of its brightness.
    private func calm(_ frame: StackImage, _ column: Int, _ row: Int) -> (SIMD4<Float>, Float) {
        var red: [Float] = [], green: [Float] = [], blue: [Float] = [], lights: [Float] = []
        for y in stride(from: row * Self.block, to: min(height, (row + 1) * Self.block), by: 2) {
            for x in stride(from: column * Self.block + (y / 2 & 1), to: min(width, (column + 1) * Self.block), by: 2) {
                let value = frame.value(x, y)
                red.append(value.x)
                green.append(value.y)
                blue.append(value.z)
                lights.append(Self.light(value))
            }
        }
        let middle = stackMedian(lights)
        let color = SIMD4(stackMedian(red), stackMedian(green), stackMedian(blue), 0)
        return (color, 1.4826 * stackMedian(lights.map { abs($0 - middle) }))
    }

    private func findPeaks() {
        let columns = blockColumns, rows = blockRows
        var own = [Float](repeating: 0, count: columns * rows)
        own.withUnsafeMutableBufferPointer { own in
            let own = StackMutablePointer(own.baseAddress!)
            stackRows(rows, chunk: 2) { part in
                for row in part {
                    for y in row * Self.block..<min(self.height, (row + 1) * Self.block) {
                        for x in 0..<self.width {
                            let i = row * columns + x / Self.block
                            own.address[i] = max(own.address[i], Float(self.stars.pixels[y * self.width + x].w))
                        }
                    }
                }
            }
        }
        peaks = own.indices.map { i in
            var most: Float = 0
            for y in max(0, i / columns - 1)...min(rows - 1, i / columns + 1) {
                for x in max(0, i % columns - 1)...min(columns - 1, i % columns + 1) { most = max(most, own[y * columns + x]) }
            }
            return most
        }
    }

    /// Keeps the brighter of the lines so far and the moved stars.
    private func merge(_ grid: StackWarpGrid?) {
        let width = self.width, columns = blockColumns, rowsOfBlocks = blockRows, peaks = self.peaks
        stackRows(height) { rows in
            for y in rows {
                let row = self.trails.pixels + y * width
                guard let grid else {
                    let stars = self.stars.pixels + y * width
                    for x in 0..<width where stars[x].w > row[x].w { row[x] = stars[x] }
                    continue
                }
                // Most of the sky is dark, so look at the block first.
                var isDark = false
                grid.forEach(row: y, width: width) { x, point in
                    if x % Self.block == 0 {
                        let column = Int(point.x) / Self.block, line = Int(point.y) / Self.block
                        isDark = column < 0 || line < 0 || column >= columns || line >= rowsOfBlocks || peaks[line * columns + column] <= 0
                    }
                    guard !isDark, let star = self.stars.sample(point.x, point.y), star.w > Float(row[x].w) else { return }
                    row[x] = narrow(star)
                }
            }
        }
    }
}
