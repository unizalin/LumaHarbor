import Foundation
import simd

/// The light that the air adds, found without knowing where the camera looked.
extension CleanSkyPainter {
    /// The part of the picture that has to be sky without anything in front of it.
    static let enoughClearSky = 0.1

    /// Red, green and blue of that light, and the part of the picture that it
    /// was measured in. It is a curved plane through the places without ground,
    /// aurora and Milky Way.
    func skyLight(_ look: Look, _ ground: CleanSkyPlane?) -> (light: [CleanSkyGrid], clearShare: Double) {
        let cells = look.cells, columns = look.columns, rows = look.rows, half = Double(max(width, height)) / 2
        func terms(_ x: Double, _ y: Double) -> SIMD4<Double> {
            let u = (x - Double(width) / 2) / half, v = (y - Double(height) / 2) / half
            return SIMD4(1, u, v, u * u + v * v)
        }
        let centers = cells.indices.map { terms((Double($0 % columns) + 0.5) * Double(cell), (Double($0 / columns) + 0.5) * Double(cell)) }
        let brightness = max(1, stackMedian(cells.map(\.y))), open = openCells(look, ground), scale = neutral(open, look)
        var used = withoutAurora(open, look), empty: [Int] = []
        if let band = CleanSkyBand(used.map { centers[$0] }, used.map { Double(cells[$0].x / 4 + cells[$0].y / 2 + cells[$0].z / 4) }) {
            let left = used.filter { band.distance(centers[$0]) > 1.5 }
            if left.count > 20 { used = left }
            empty = withoutStrongAurora(open, look).filter { band.distance(centers[$0]) > 1.5 }
        }
        // From a small part of the picture nobody can tell how the light goes on.
        let share = Double(used.count) / Double(cells.count), hold = 0.01 + max(0, Self.enoughClearSky - share) / Self.enoughClearSky, near = 0.04 * Double(brightness)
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
        // Close to the horizon there is a band of light, and below it the air
        // swallows some, blue first. No curved plane follows that. What is
        // left beside the Milky Way is taken away as well. When nobody can tell
        // where the Milky Way is, the band stays: it could be a part of it.
        let sky = skyCells(look, ground), spacing = Float(cell), isEmpty = Set(empty)
        let grids = (0..<3).map { channel in
            func light(_ x: Float, _ y: Float) -> Float {
                Float(simd_dot(terms(Double(x), Double(y)), planes[channel])) + (channel == 1 ? green.value(x, y) : 0)
            }
            // A little may be noise or a faint cloud, and stays.
            let usual = 0.08 * brightness / scale[channel]
            func clear(_ value: Float) -> Float { value * cleanSkyStep(abs(value) / usual, 0.5, 1.5) }
            let left = sky.indices.map { i in
                sky[i].map { $0[channel] - light((Float(i % columns) + 0.5) * spacing, (Float(i / columns) + 0.5) * spacing) }
            }
            var more = Self.acrossRows(left.indices.map { isEmpty.contains($0) ? left[$0].map(clear) : nil }, columns, rows)
            // The air cannot add more light than there is.
            for i in more.indices {
                if let left = left[i] {
                    more[i] = min(more[i], left > 0 ? left : clear(left))
                } else if i >= columns {
                    // The ground takes part when the cells are made smooth.
                    more[i] = min(more[i], more[i - columns])
                }
            }
            let rest = CleanSkyGrid(columns: columns, rows: rows, start: spacing / 2, spacing: spacing, values: more).smoothed()
            // One more value on every side reaches over the edge of the picture.
            let values = (0..<(rows + 2) * (columns + 2)).map { i -> Float in
                let x = Float(i % (columns + 2)) * spacing, y = Float(i / (columns + 2)) * spacing
                return light(x, y) + rest.value(x, y)
            }
            return CleanSkyGrid(columns: columns + 2, rows: rows + 2, start: 0, spacing: spacing, values: values)
        }
        return (grids, share)
    }

    /// The light of the air is the same at the same height above the horizon.
    /// Cells without a value take it from the same row. Rows without any lie
    /// between the next ones, and above all others the light soon ends.
    static func acrossRows(_ known: [Float?], _ columns: Int, _ rows: Int) -> [Float] {
        let lines = (0..<rows).map { y -> [Float]? in
            let own = (0..<columns).compactMap { x in known[y * columns + x].map { (x: x, value: $0) } }
            guard own.count >= 3 else { return nil }
            return (0..<columns).map { x in
                if let value = known[y * columns + x] { return value }
                // Mostly from the closest ones.
                let nearest = own.map { abs($0.x - x) }.min()!
                var sum: Float = 0, weights: Float = 0
                for cell in own {
                    let weight = exp(-Float(abs(cell.x - x) - nearest) / 3)
                    sum += weight * cell.value
                    weights += weight
                }
                return sum / weights
            }
        }
        return (0..<rows).flatMap { y -> [Float] in
            if let line = lines[y] { return line }
            let above = lines[..<y].lastIndex { $0 != nil }, below = lines[y...].firstIndex { $0 != nil }
            switch (above, below) {
            case let (above?, below?):
                let share = Float(y - above) / Float(below - above)
                return zip(lines[above]!, lines[below]!).map { $0 + ($1 - $0) * share }
            case let (above?, nil): return lines[above]!
            case let (nil, below?): return lines[below]!.map { $0 * pow(0.5, Float(below - y)) }
            case (nil, nil): return [Float](repeating: 0, count: columns)
            }
        }
    }

    /// The cell itself and those that touch it.
    private func around(_ i: Int, _ columns: Int, _ rows: Int) -> [Int] {
        (max(0, i / columns - 1)...min(rows - 1, i / columns + 1)).flatMap { v in
            (max(0, i % columns - 1)...min(columns - 1, i % columns + 1)).map { v * columns + $0 }
        }
    }

    /// The colour of the sky in every cell, also when a part of it is ground.
    private func skyCells(_ look: Look, _ ground: CleanSkyPlane?) -> [SIMD3<Float>?] {
        guard let ground else { return look.cells }
        let side = cell / 4, step = max(1, side / 16)
        return look.cells.indices.map { i in
            var places: [Int] = [], count = 0
            for y in stride(from: i / look.columns * side, to: (i / look.columns + 1) * side, by: step) {
                for x in stride(from: i % look.columns * side, to: (i % look.columns + 1) * side, by: step) where x < smallWidth && y < smallHeight {
                    count += 1
                    if ground.pixels[y * smallWidth + x] == 0 { places.append(y * smallWidth + x) }
                }
            }
            if count > 0, places.count == count { return look.cells[i] }
            guard places.count * 4 > count else { return nil }
            return SIMD3(stackMedian(places.map { look.small[0].pixels[$0] }), stackMedian(places.map { look.small[1].pixels[$0] }), stackMedian(places.map { look.small[2].pixels[$0] }))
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
        guard let (green, limit) = greenLight(open, look, brightness(look)) else { return [] }
        let left = without(Set(open.filter { green[$0] > limit }), open, look)
        return left.count > look.cells.count / 20 ? left : open.filter { green[$0] <= limit }
    }

    /// Close to the horizon the air swallows the blue light, and the rest looks
    /// green too, but only an aurora has much less red.
    private func withoutStrongAurora(_ open: [Int], _ look: Look) -> [Int] {
        let brightness = brightness(look)
        guard let (green, limit) = greenLight(open, look, brightness) else { return [] }
        let isGreen = Set(open.filter { green[$0] > limit })
        var next = strongAurora(open, look, green, limit, brightness), aurora = Set(next)
        while let i = next.popLast() {
            for j in around(i, look.columns, look.rows) where isGreen.contains(j) && aurora.insert(j).inserted { next.append(j) }
        }
        return without(aurora, open, look)
    }

    /// The cells that nothing but an aurora can be.
    private func strongAurora(_ open: [Int], _ look: Look, _ green: [Float], _ limit: Float, _ brightness: Float) -> [Int] {
        let toRed = neutral(open, look).x
        let lessRed = look.cells.map { $0.y - $0.x * toRed }, usual = open.map { lessRed[$0] }.sorted()[open.count / 4]
        return open.filter { green[$0] > limit && lessRed[$0] > usual + 0.15 * brightness }
    }

    /// Whether there is an aurora in at least a fiftieth of the sky. One that
    /// covers more than three quarters of it cannot be told from the sky.
    func hasAurora(_ look: Look, _ ground: CleanSkyPlane?) -> Bool {
        let open = openCells(look, ground)
        guard !open.isEmpty else { return false }
        // Only the sky counts. Dark ground would make every small change look strong.
        let brightness = max(1, stackMedian(open.map { look.cells[$0].y }))
        guard let (green, limit) = greenLight(open, look, brightness) else { return false }
        // One or two strange places are no aurora, also in a small piece of sky.
        return strongAurora(open, look, green, limit, brightness).count >= max(4, (open.count + 49) / 50)
    }

    private func brightness(_ look: Look) -> Float { max(1, stackMedian(look.cells.map(\.y))) }

    /// How green every cell is, and from where on it is much.
    private func greenLight(_ open: [Int], _ look: Look, _ brightness: Float) -> (green: [Float], limit: Float)? {
        let scale = neutral(open, look)
        let green = look.cells.map { $0.y - ($0.x * scale.x + $0.z * scale.z) / 2 }, sorted = open.map { green[$0] }.sorted()
        return sorted.isEmpty ? nil : (green, sorted[sorted.count / 4] + 0.08 * brightness)
    }

    private func without(_ aurora: Set<Int>, _ open: [Int], _ look: Look) -> [Int] {
        var aurora = aurora
        // Its faint edge shines a little farther.
        for _ in 0..<2 {
            let before = aurora
            for i in before { aurora.formUnion(around(i, look.columns, look.rows)) }
        }
        return open.filter { !aurora.contains($0) }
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
