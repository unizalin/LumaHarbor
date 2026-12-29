import Foundation
import simd

/// The light that the air adds, found without knowing where the camera looked.
extension CleanSkyPainter {
    /// Red, green and blue of that light. It is a curved plane through the
    /// places without ground, aurora and Milky Way.
    func skyLight(_ look: Look, _ ground: CleanSkyPlane?) -> [CleanSkyGrid] {
        let cells = look.cells, columns = look.columns, rows = look.rows, half = Double(max(width, height)) / 2
        func terms(_ x: Double, _ y: Double) -> SIMD4<Double> {
            let u = (x - Double(width) / 2) / half, v = (y - Double(height) / 2) / half
            return SIMD4(1, u, v, u * u + v * v)
        }
        let centers = cells.indices.map { terms((Double($0 % columns) + 0.5) * Double(cell), (Double($0 / columns) + 0.5) * Double(cell)) }
        let brightness = max(1, stackMedian(cells.map(\.y))), open = openCells(look, ground), scale = neutral(open, look)
        var used = withoutAurora(open, look)
        if let band = CleanSkyBand(used.map { centers[$0] }, used.map { Double(cells[$0].x / 4 + cells[$0].y / 2 + cells[$0].z / 4) }) {
            let left = used.filter { band.distance(centers[$0]) > 1.5 }
            if left.count > 20 { used = left }
        }
        // From a small part of the picture nobody can tell how the light goes on.
        let share = Double(used.count) / Double(cells.count), hold = 0.01 + max(0, 0.1 - share) / 0.1, near = 0.04 * Double(brightness)
        let nearest = (0..<3).map { near / Double(scale[$0]) }
        let planes = (0..<3).map { channel -> SIMD4<Double> in
            var plane = SIMD4<Double>.zero, weights = [Double](repeating: 1, count: used.count)
            for _ in 0..<20 {
                var matrix = simd_double4x4(diagonal: SIMD4(1e-6, hold, hold, hold) * Double(max(1, used.count))), sum = SIMD4<Double>.zero
                for (k, i) in used.enumerated() {
                    let t = centers[i], weighted = weights[k] * t
                    matrix += simd_double4x4(weighted * t.x, weighted * t.y, weighted * t.z, weighted * t.w)
                    sum += Double(cells[i][channel]) * weighted
                }
                plane = matrix.inverse * sum
                for (k, i) in used.enumerated() {
                    let distance = (Double(cells[i][channel]) - simd_dot(centers[i], plane)) / nearest[channel]
                    weights[k] = 1 / (1 + distance * distance)
                }
            }
            return plane
        }
        // The green light of the air is not as even as the rest.
        var green = CleanSkyGrid(columns: columns, rows: rows, start: Float(cell) / 2, spacing: Float(cell), values: cells.indices.map { i in
            let left = SIMD3((0..<3).map { cells[i][$0] - Float(simd_dot(centers[i], planes[$0])) })
            return min(0.05 * brightness, max(0, left.y - (left.x + left.z) / 2))
        })
        for _ in 0..<3 { green = green.smoothed() }
        let spacing = Float(cell)
        return (0..<3).map { channel in
            // One more value on every side reaches over the edge of the picture.
            let values = (0..<(rows + 2) * (columns + 2)).map { i -> Float in
                let x = Float(i % (columns + 2)) * spacing, y = Float(i / (columns + 2)) * spacing
                return Float(simd_dot(terms(Double(x), Double(y)), planes[channel])) + (channel == 1 ? green.value(x, y) : 0)
            }
            return CleanSkyGrid(columns: columns + 2, rows: rows + 2, start: 0, spacing: spacing, values: values)
        }
    }

    /// What makes the sky of this photo grey. Cameras and white balances differ,
    /// and only what differs from the rest of the sky says something.
    private func neutral(_ open: [Int], _ look: Look) -> SIMD3<Float> {
        guard !open.isEmpty else { return SIMD3(repeating: 1) }
        let middle = (0..<3).map { channel in max(1, stackMedian(open.map { look.cells[$0][channel] })) }
        return (SIMD3(repeating: middle[1]) / SIMD3(middle[0], middle[1], middle[2])).clamped(lowerBound: SIMD3(repeating: 0.25), upperBound: SIMD3(repeating: 4))
    }

    /// Much more green than in the least green quarter of the sky is an aurora.
    private func withoutAurora(_ open: [Int], _ look: Look) -> [Int] {
        let columns = look.columns, rows = look.rows, scale = neutral(open, look), brightness = max(1, stackMedian(look.cells.map(\.y)))
        let green = look.cells.map { $0.y - ($0.x * scale.x + $0.z * scale.z) / 2 }, sorted = open.map { green[$0] }.sorted()
        guard !sorted.isEmpty else { return [] }
        let calm = sorted[sorted.count / 4], limit = calm + 0.08 * brightness, isOpen = Set(open)
        var aurora = look.cells.indices.map { green[$0] > limit && isOpen.contains($0) }
        // Its faint edge shines a little farther.
        for _ in 0..<2 {
            let before = aurora
            for i in before.indices where !before[i] {
                let x = i % columns, y = i / columns
                aurora[i] = (max(0, y - 1)...min(rows - 1, y + 1)).contains { v in
                    (max(0, x - 1)...min(columns - 1, x + 1)).contains { before[v * columns + $0] }
                }
            }
        }
        let left = open.filter { !aurora[$0] }
        return left.count > look.cells.count / 20 ? left : open.filter { green[$0] <= limit }
    }

    /// The cells without ground.
    private func openCells(_ look: Look, _ ground: CleanSkyPlane?) -> [Int] {
        guard let ground else { return Array(look.cells.indices) }
        let side = cell / 4
        return look.cells.indices.filter { i in
            let x = i % look.columns * side, y = i / look.columns * side
            return stride(from: y, to: y + side, by: 4).allSatisfy { v in
                stride(from: x, to: x + side, by: 4).allSatisfy { ground.pixels[min(smallHeight - 1, v) * smallWidth + min(smallWidth - 1, $0)] == 0 }
            }
        }
    }

    /// How bright this photo is, without its white balance.
    struct Brightness {
        /// The clouds of the Milky Way.
        let clouds: Float
        /// What the air adds. It is about the same in every dark place, so it
        /// tells how long the exposure was even when there is no Milky Way.
        let air: Float

        /// 1 for a series that was exposed well. All limits follow it, and the
        /// finished file is divided by it, so that a darker or brighter series
        /// of the same sky looks the same in the end.
        var unit: Float { min(8, max(0.25, clouds / 110, min(1, air / 110))) }

        /// What makes the clouds as bright as in a finished photo.
        /// - Parameter left: The part of the light of the air that stays.
        func exposure(_ left: Float) -> Double { Double(min(4.4, max(0, log2(3700 / ((clouds + left * air) / unit + 90))))) }
    }

    func brightness(_ look: Look, _ skyLight: [CleanSkyGrid], _ ground: CleanSkyPlane?) -> Brightness {
        let open = openCells(look, ground), scale = neutral(open, look), weights = scale * SIMD3(0.25, 0.5, 0.25)
        var lights: [Float] = [], airs: [Float] = []
        // An aurora is no cloud.
        for i in withoutAurora(open, look) {
            let x = (Float(i % look.columns) + 0.5) * Float(cell), y = (Float(i / look.columns) + 0.5) * Float(cell)
            let air = SIMD3(skyLight[0].value(x, y), skyLight[1].value(x, y), skyLight[2].value(x, y))
            lights.append(simd_dot(weights, look.cells[i] - air))
            airs.append(simd_dot(weights, air))
        }
        guard !lights.isEmpty else { return Brightness(clouds: 0, air: 110) }
        lights.sort()
        return Brightness(clouds: max(0, lights[lights.count * 9 / 10]), air: max(0, stackMedian(airs)))
    }
}

/// Where the Milky Way runs through the picture. It is a circle around the
/// whole sky, and such a circle is a straight line on every photo.
struct CleanSkyBand {
    private let turn: SIMD2<Double>
    private let place: Double
    private let width: Double

    /// - Parameters:
    ///   - terms: 1, x, y and x² + y² of every place, from the middle.
    ///   - lights: How bright it is there.
    /// - Returns: `nil` when no line explains the light much better than a plane.
    init?(_ terms: [SIMD4<Double>], _ lights: [Double]) {
        guard terms.count > 40 else { return nil }
        // Takes out of the light all that a curved plane can explain.
        let count = Double(terms.count)
        var axes: [SIMD4<Double>] = [], columns = (0..<4).map { k in terms.map { $0[k] } }, rest = lights
        func without(_ values: [Double], _ axis: [Double]) -> [Double] {
            let amount = zip(values, axis).reduce(0) { $0 + $1.0 * $1.1 }
            return zip(values, axis).map { $0 - amount * $1 }
        }
        for k in 0..<4 {
            for j in 0..<k { columns[k] = without(columns[k], columns[j]) }
            let length = columns[k].reduce(0) { $0 + $1 * $1 }.squareRoot()
            columns[k] = columns[k].map { length > 1e-3 * count.squareRoot() ? $0 / length : 0 }
            rest = without(rest, columns[k])
        }
        axes = terms.indices.map { i in SIMD4(columns[0][i], columns[1][i], columns[2][i], columns[3][i]) }
        let light = rest, places = axes, whole = light.reduce(0) { $0 + $1 * $1 }
        let widths = [0.1, 0.15, 0.2, 0.3, 0.4], angles = 36
        // Every line, and how much of the light it explains.
        let found = StackCollector<(gain: Double, part: Int, place: Double)>()
        stackRows(widths.count * angles, chunk: 6) { parts in
            for part in parts {
                let width = widths[part / angles], angle = Double(part % angles) / Double(angles) * .pi, turn = SIMD2(cos(angle), sin(angle))
                var best = (gain: 0.0, part: part, place: 0.0)
                for step in -12...12 {
                    let place = Double(step) / 10
                    var square = 0.0, product = 0.0, flat = SIMD4<Double>.zero
                    for i in terms.indices {
                        let distance = (terms[i].y * turn.x + terms[i].z * turn.y - place) / width
                        guard abs(distance) < 3 else { continue }
                        let value = exp(-distance * distance)
                        square += value * value
                        product += value * light[i]
                        flat += value * places[i]
                    }
                    let own = square - simd_length_squared(flat)
                    guard product > 0, own > 0.02 * count.squareRoot() else { continue }
                    let gain = product * product / (own + 1e-3 * count)
                    if gain > best.gain { best = (gain, part, place) }
                }
                found.append([best])
            }
        }
        guard let best = found.all.max(by: { ($0.gain, $0.part) < ($1.gain, $1.part) }), best.gain > 0.25 * whole else { return nil }
        let angle = Double(best.part % angles) / Double(angles) * .pi
        turn = SIMD2(cos(angle), sin(angle))
        place = best.place
        width = widths[best.part / angles]
    }

    /// 0 in the middle of the Milky Way, 1 where it is about a third as bright.
    func distance(_ terms: SIMD4<Double>) -> Double { abs(terms.y * turn.x + terms.z * turn.y - place) / width }
}
