import Foundation

/// A star in the coordinates of the full-size picture.
package struct StackStar: Equatable, Sendable {
    package var position: SIMD2<Double>
    package var brightness: Float
    /// Longest against shortest axis, 1 is round.
    package var elongation: Float
    /// How far off the position typically is, in pixels.
    package var uncertainty: Double
}

/// Finds small bright points in a brightness plane.
package enum StarFinder {
    /// The picture is split into cells and every cell gives at most this many
    /// stars, so that a bright Milky Way or a town does not take them all.
    static let starsPerCell = 30
    static let cells = (columns: 9, rows: 6)

    /// - Parameter scale: Pixels of the full-size picture for one of the plane.
    package static func stars(in plane: StackPlane, scale: Double) -> [StackStar] {
        let width = plane.width, height = plane.height
        guard width > 32, height > 32 else { return [] }
        let near = plane.boxBlurred(radius: 1), far = plane.boxBlurred(radius: 7)
        var contrast = near.pixels
        contrast.withUnsafeMutableBufferPointer { contrast in
            far.pixels.withUnsafeBufferPointer { far in
                let out = StackMutablePointer(contrast.baseAddress!), background = StackPointer(far.baseAddress!)
                stackRows(height) { rows in
                    for i in rows.lowerBound * width..<rows.upperBound * width { out.address[i] -= background.address[i] }
                }
            }
        }
        let limits = noiseLimits(contrast, width: width, height: height)

        let margin = 8
        let found = StackCollector<StackStar>()
        contrast.withUnsafeBufferPointer { contrast in
            plane.pixels.withUnsafeBufferPointer { source in
                let contrast = StackPointer(contrast.baseAddress!), source = StackPointer(source.baseAddress!)
                stackRows(height - 2 * margin) { rows in
                    var part: [StackStar] = []
                    for y in rows.lowerBound + margin..<rows.upperBound + margin {
                        let row = contrast.address + y * width
                        let cellRow = y * cells.rows / height
                        for x in margin..<width - margin {
                            let value = row[x], noise = limits[cellRow * cells.columns + x * cells.columns / width]
                            guard value > noise * 5, isPeak(row + x, value, width) else { continue }
                            if let star = measure(source.address, width: width, x: x, y: y, scale: scale, noise: noise) { part.append(star) }
                        }
                    }
                    found.append(part)
                }
            }
        }
        return balanced(found.all, width: Double(width) * scale, height: Double(height) * scale)
    }

    @inline(__always)
    private static func isPeak(_ center: UnsafePointer<Float>, _ value: Float, _ width: Int) -> Bool {
        for dy in -2...2 {
            for dx in -2...2 where dx != 0 || dy != 0 {
                let other = center[dy * width + dx]
                // Of two equal neighbours only the first one counts.
                if other > value || (other == value && (dy < 0 || (dy == 0 && dx < 0))) { return false }
            }
        }
        return true
    }

    /// The typical noise of every cell, so that a noisy ground does not hide
    /// the stars of a calm sky.
    private static func noiseLimits(_ contrast: [Float], width: Int, height: Int) -> [Float] {
        var limits: [Float] = []
        for row in 0..<cells.rows {
            for column in 0..<cells.columns {
                var samples: [Float] = []
                for y in stride(from: row * height / cells.rows, to: (row + 1) * height / cells.rows, by: 5) {
                    for x in stride(from: column * width / cells.columns, to: (column + 1) * width / cells.columns, by: 5) {
                        samples.append(contrast[y * width + x])
                    }
                }
                let middle = stackMedian(samples)
                limits.append(max(1e-6, 1.4826 * stackMedian(samples.map { abs($0 - middle) })))
            }
        }
        return limits
    }

    /// The centre and shape under a soft window that follows the star.
    private static func measure(
        _ source: UnsafePointer<Float>, width: Int, x: Int, y: Int, scale: Double, noise: Float
    ) -> StackStar? {
        var ring: [Float] = []
        for d in -5...5 {
            ring.append(source[(y - 5) * width + x + d])
            ring.append(source[(y + 5) * width + x + d])
            ring.append(source[(y + d) * width + x - 5])
            ring.append(source[(y + d) * width + x + 5])
        }
        let background = stackMedian(ring)
        var cx: Float = 0, cy: Float = 0
        var total: Float = 0, xx: Float = 0, yy: Float = 0, xy: Float = 0
        for _ in 0..<4 {
            var sx: Float = 0, sy: Float = 0
            total = 0; xx = 0; yy = 0; xy = 0
            for dy in -4...4 {
                for dx in -4...4 {
                    let ox = Float(dx) - cx, oy = Float(dy) - cy
                    let weight = exp(-(ox * ox + oy * oy) / (2 * 1.6 * 1.6))
                    let light = (source[(y + dy) * width + x + dx] - background) * weight
                    total += light
                    sx += light * ox; sy += light * oy
                    xx += light * ox * ox; yy += light * oy * oy; xy += light * ox * oy
                }
            }
            guard total > 0 else { return nil }
            // The window pulls the centre back by about half.
            cx += 2 * sx / total * 0.75; cy += 2 * sy / total * 0.75
            guard abs(cx) < 2, abs(cy) < 2 else { return nil }
        }
        xx /= total; yy /= total; xy /= total
        let middle = (xx + yy) / 2, spread = sqrt(max(0, (xx - yy) * (xx - yy) / 4 + xy * xy))
        guard middle > 0.05 else { return nil }
        let elongation = sqrt((middle + spread) / max(middle - spread, 0.05))
        // Whole numbers are pixel centres, in the plane and in the full picture.
        let position = SIMD2(
            (Double(x) + Double(cx) + 0.5) * scale - 0.5, (Double(y) + Double(cy) + 0.5) * scale - 0.5
        )
        // The noise under the window, against the light of the star. Half a
        // tenth of a pixel stays for what the pixels cannot show.
        let blur = 14 * Double(noise / total)
        return StackStar(
            position: position, brightness: total, elongation: elongation, uncertainty: scale * (blur * blur + 0.0006).squareRoot()
        )
    }

    private static func balanced(_ stars: [StackStar], width: Double, height: Double) -> [StackStar] {
        var byCell: [Int: [StackStar]] = [:]
        for star in stars {
            let column = min(cells.columns - 1, max(0, Int(star.position.x / width * Double(cells.columns))))
            let row = min(cells.rows - 1, max(0, Int(star.position.y / height * Double(cells.rows))))
            byCell[row * cells.columns + column, default: []].append(star)
        }
        return byCell.values
            .flatMap { $0.sorted(by: Self.isBrighter).prefix(starsPerCell) }
            .sorted(by: Self.isBrighter)
    }

    /// Same order on every run, also for equally bright stars.
    private static func isBrighter(_ a: StackStar, _ b: StackStar) -> Bool {
        (a.brightness, a.position.x, a.position.y) > (b.brightness, b.position.x, b.position.y)
    }

    /// Leaves out points that stay in the same place in most frames while the
    /// stars move: hot pixels and lights on the ground. When most points stay,
    /// the camera followed the sky and all of them are stars.
    package static func withoutFixedPoints(_ frames: [[StackStar]], tolerance: Double) -> [[StackStar]] {
        guard frames.count >= 3 else { return frames }
        let sorted = frames.map { $0.map(\.position).sorted { $0.x < $1.x } }
        return frames.indices.map { index in
            let others = frames.indices.filter { $0 != index }
            let fixed = frames[index].map { star in
                others.filter { hasPoint(sorted[$0], near: star.position, within: tolerance) }.count * 10 >= others.count * 6
            }
            guard fixed.filter({ $0 }).count * 2 < fixed.count else { return frames[index] }
            return zip(frames[index], fixed).filter { !$1 }.map(\.0)
        }
    }

    private static func hasPoint(_ sorted: [SIMD2<Double>], near point: SIMD2<Double>, within limit: Double) -> Bool {
        StackMatcher.nearest(to: point, in: sorted, within: limit) != nil
    }
}

/// Collects what several rows find.
final class StackCollector<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []
    func append(_ new: [T]) { lock.withLock { items.append(contentsOf: new) } }
    func takeOne() -> T? { lock.withLock { items.popLast() } }
    var all: [T] { lock.withLock { items } }
}
