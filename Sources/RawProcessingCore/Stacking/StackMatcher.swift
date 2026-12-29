import Foundation
import simd

/// Finds the transform that brings the stars of one frame onto another one.
package struct StackMatcher {
    package struct Match: Sendable {
        /// From the first frame to the second one.
        package var transform: StackTransform
        var pairs: [Pair]
        package var starCount: Int { pairs.count }
        /// How long the matched stars of the first frame are, 1 is round.
        var elongation: Float { stackMedian(pairs.map(\.elongation)) }
        /// Typical distance of the matched stars, in pixels.
        package var error: Double
    }

    struct Pair: Sendable {
        var from: SIMD2<Double>
        var to: SIMD2<Double>
        var weight: Double
        var elongation: Float
    }

    let width: Int
    let height: Int
    package var lens = StackLens()
    /// Fewer matched stars than this are no proof.
    static let minimumStars = 12

    package init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    package var identity: StackTransform { .identity(width: width, height: height, lens: lens) }

    /// - Parameter guesses: Likely transforms, for example the one of the
    ///   frame before. Without a good one the stars are recognised by the
    ///   triangles they form.
    package func match(_ first: [StackStar], _ second: [StackStar], guesses: [StackTransform]) -> Match? {
        guard first.count >= Self.minimumStars, second.count >= Self.minimumStars else { return nil }
        let target = second.sorted { $0.position.x < $1.position.x }, positions = target.map(\.position)
        // Half a percent of the picture: about the way of a star in one frame.
        let reach = max(6, Double(max(width, height)) * 0.004)
        var best: (transform: StackTransform, pairs: [Pair])?
        func consider(_ guess: StackTransform) {
            var guess = guess
            guess.lens = lens
            guard let found = refine(guess, first, target, positions, reach: reach),
                  found.pairs.count > best?.pairs.count ?? 0 else { return }
            best = found
        }
        for guess in guesses { consider(guess) }
        let fewest = min(first.count, second.count)
        if best?.pairs.count ?? 0 < max(Self.minimumStars, fewest * 3 / 10),
           let guess = StackTriangles.similarity(first, second, frame: identity) { consider(guess) }
        // More stars than chance explains must agree.
        guard let best, best.pairs.count >= Self.minimumStars, best.pairs.count * 100 >= fewest * 12 else { return nil }
        let error = middle(best.pairs.map { simd_distance(best.transform($0.from), $0.to) })
        return Match(transform: best.transform, pairs: best.pairs, error: error)
    }

    /// Finds what the lens bends from several matches together. Frames far
    /// apart show it best.
    package func fittingLens(_ matches: [Match]) -> StackMatcher {
        let sets = matches.sorted { motion($0) > motion($1) }.prefix(12).map(\.pairs)
        guard sets.reduce(0, { $0 + $1.count }) >= 200 else { return self }
        func cost(_ lens: StackLens) -> Double {
            var trial = self
            trial.lens = lens
            // Little is left after the lens correction, unless the stars show it.
            var sum = pow(lens.second / 0.02, 2) + pow(lens.fourth / 0.01, 2)
            for pairs in sets {
                guard let transform = trial.fitProjection(pairs) else { return .infinity }
                for pair in pairs {
                    // One wrong pair must not decide.
                    let d = simd_distance_squared(transform(pair.from), pair.to) * pair.weight
                    sum += d / (1 + d / 9)
                }
            }
            return sum
        }
        func search(from start: StackLens, _ directions: [StackLens]) -> (lens: StackLens, cost: Double) {
            var best = (lens: start, cost: cost(start)), step = 0.02
            while step > 0.00002 {
                var improved = false
                for direction in directions {
                    let trial = StackLens(
                        second: best.lens.second + direction.second * step, fourth: best.lens.fourth + direction.fourth * step
                    )
                    guard abs(trial.second) < 0.3, abs(trial.fourth) < 0.15 else { continue }
                    let value = cost(trial)
                    if value < best.cost { best = (trial, value); improved = true }
                }
                if !improved { step /= 2 }
            }
            return best
        }
        let one = search(from: lens, [StackLens(second: 1), StackLens(second: -1)])
        let two = search(from: one.lens, [
            StackLens(second: 1), StackLens(second: -1), StackLens(fourth: 0.5), StackLens(fourth: -0.5),
            StackLens(second: 1, fourth: -0.5), StackLens(second: -1, fourth: 0.5)
        ])
        var result = self
        // The second term swings the corners, so it needs a clear reason.
        result.lens = one.cost - two.cost > 12 ? two.lens : one.lens
        return result
    }

    /// The share of the bright stars of one frame that another frame, which
    /// shows the same part of the sky, does not have. Faint ones come and go, and the long points of a
    /// satellite are no stars.
    func strangers(_ first: [StackStar], in second: [StackStar], _ transform: StackTransform, longest: Float) -> Double {
        let sorted = second.map(\.position).sorted { $0.x < $1.x }, edge = Double(max(width, height)) * 0.01
        var seen = 0, missing = 0
        let first = first.filter { $0.elongation <= longest }
        for star in first.sorted(by: { $0.brightness > $1.brightness }).prefix(min(200, first.count / 4)) {
            let place = transform(star.position)
            guard place.x > edge, place.y > edge, place.x < Double(width) - edge, place.y < Double(height) - edge else { continue }
            seen += 1
            if Self.nearest(to: place, in: sorted, within: 4) == nil { missing += 1 }
        }
        return seen < Self.minimumStars ? 0 : Double(missing) / Double(seen)
    }

    // MARK: - Steps

    private func motion(_ match: Match) -> Double {
        let middle = SIMD2(Double(width) / 2, Double(height) / 2)
        return simd_distance(match.transform(middle), middle)
    }

    private func refine(
        _ guess: StackTransform, _ first: [StackStar], _ second: [StackStar], _ positions: [SIMD2<Double>], reach: Double
    ) -> (transform: StackTransform, pairs: [Pair])? {
        var transform = guess
        for radius in [reach, reach / 2, 5, 2.5] {
            let candidates = pairs(transform, first, second, positions, within: radius)
            guard candidates.count >= 8, let agreed = largestAgreement(candidates, within: max(1.2, radius / 4)),
                  agreed.count >= 8, let fitted = fitProjection(agreed) else { return nil }
            transform = fitted
        }
        var result: [Pair] = []
        for _ in 0..<3 {
            result = withoutOutliers(pairs(transform, first, second, positions, within: 2.5), transform)
            guard result.count >= 8, let fitted = fitProjection(result) else { return nil }
            transform = fitted
        }
        return (transform, result)
    }

    /// The star of the other frame closest to where each star should be.
    private func pairs(
        _ transform: StackTransform, _ first: [StackStar], _ second: [StackStar], _ positions: [SIMD2<Double>], within radius: Double
    ) -> [Pair] {
        first.compactMap { star in
            Self.nearest(to: transform(star.position), in: positions, within: radius).map { index in
                let u = star.uncertainty, v = second[index].uncertainty
                return Pair(from: star.position, to: positions[index], weight: 1 / (u * u + v * v), elongation: star.elongation)
            }
        }
    }

    /// - Parameter sorted: Points sorted by x.
    static func nearest(to point: SIMD2<Double>, in sorted: [SIMD2<Double>], within limit: Double) -> Int? {
        var low = 0, high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if sorted[mid].x < point.x - limit { low = mid + 1 } else { high = mid }
        }
        var best: Int?, distance = limit
        while low < sorted.count, sorted[low].x <= point.x + limit {
            let d = simd_distance(sorted[low], point)
            if d <= distance { distance = d; best = low }
            low += 1
        }
        return best
    }

    /// Tries transforms from four random pairs and keeps the pairs that agree
    /// with the best one. The numbers are the same on every run.
    private func largestAgreement(_ pairs: [Pair], within limit: Double) -> [Pair]? {
        var random = SplitMix(state: UInt64(pairs.count))
        var best: [Pair] = []
        var tries = 0, needed = 400
        while tries < needed {
            tries += 1
            var chosen: Set<Int> = []
            while chosen.count < 4 { chosen.insert(Int(random.next() % UInt64(pairs.count))) }
            guard let transform = fitProjection(chosen.sorted().map { pairs[$0] }) else { continue }
            let agreed = pairs.filter { simd_distance(transform($0.from), $0.to) <= limit }
            if agreed.count > best.count {
                best = agreed
                // Enough tries for one of them to hold only right pairs.
                let share = pow(Double(agreed.count) / Double(pairs.count), 4)
                needed = min(400, max(40, Int(log(0.001) / log(max(1e-9, 1 - min(share, 0.999999))))))
            }
        }
        return best.isEmpty ? nil : best
    }

    /// Leaves out pairs that are much further apart than their uncertainty.
    private func withoutOutliers(_ pairs: [Pair], _ transform: StackTransform) -> [Pair] {
        let distances = pairs.map { simd_distance(transform($0.from), $0.to) * $0.weight.squareRoot() }
        let limit = max(3, 3 * middle(distances))
        return zip(pairs, distances).filter { $1 <= limit }.map(\.0)
    }

    private func middle(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.sorted()[values.count / 2]
    }

    private func fitProjection(_ pairs: [Pair]) -> StackTransform? {
        guard pairs.count >= 4 else { return nil }
        var result = identity
        var equations = LeastSquares(size: 8)
        for pair in pairs {
            let p = result.straight(pair.from), q = result.straight(pair.to), w = pair.weight
            equations.add([p.x, p.y, 1, 0, 0, 0, -q.x * p.x, -q.x * p.y], q.x, weight: w)
            equations.add([0, 0, 0, p.x, p.y, 1, -q.y * p.x, -q.y * p.y], q.y, weight: w)
        }
        guard let h = equations.solve() else { return nil }
        result.projection = simd_double3x3(rows: [SIMD3(h[0], h[1], h[2]), SIMD3(h[3], h[4], h[5]), SIMD3(h[6], h[7], 1)])
        return result
    }
}

/// Recognises stars by the shape of the triangles they form, wherever they are.
enum StackTriangles {
    private struct Triangle {
        var corners: (Int, Int, Int)
        var shape: SIMD2<Double>
    }

    static func similarity(_ first: [StackStar], _ second: [StackStar], frame: StackTransform) -> StackTransform? {
        let a = first.prefix(36).map(\.position), b = second.prefix(36).map(\.position)
        let known = triangles(b).sorted { $0.shape.x < $1.shape.x }
        var votes = [Int](repeating: 0, count: a.count * b.count)
        for triangle in triangles(a) {
            var low = 0, high = known.count
            while low < high {
                let mid = (low + high) / 2
                if known[mid].shape.x < triangle.shape.x - 0.004 { low = mid + 1 } else { high = mid }
            }
            while low < known.count, known[low].shape.x <= triangle.shape.x + 0.004 {
                if abs(known[low].shape.y - triangle.shape.y) <= 0.004 {
                    votes[triangle.corners.0 * b.count + known[low].corners.0] += 1
                    votes[triangle.corners.1 * b.count + known[low].corners.1] += 1
                    votes[triangle.corners.2 * b.count + known[low].corners.2] += 1
                }
                low += 1
            }
        }
        let pairs = votes.enumerated().filter { $1 > 3 }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }.prefix(60)
            .map { (a[$0.0 / b.count], b[$0.0 % b.count]) }
        // Two pairs give a move, a turn and a size. The most agreed one wins.
        var best: (count: Int, transform: StackTransform)?
        for i in pairs.indices {
            for j in pairs.indices where j > i {
                let from = pairs[j].0 - pairs[i].0, to = pairs[j].1 - pairs[i].1
                let length = simd_length_squared(from)
                guard length > 100 * 100 else { continue }
                let turn = SIMD2(simd_dot(from, to), from.x * to.y - from.y * to.x) / length
                guard abs(simd_length(turn) - 1) < 0.05 else { continue }
                func apply(_ p: SIMD2<Double>) -> SIMD2<Double> {
                    let d = p - pairs[i].0
                    return pairs[i].1 + SIMD2(turn.x * d.x - turn.y * d.y, turn.y * d.x + turn.x * d.y)
                }
                let count = pairs.filter { simd_distance(apply($0.0), $0.1) < frame.scale * 0.01 }.count
                guard count > best?.count ?? 5 else { continue }
                var transform = frame
                let moved = (apply(frame.center) - frame.center) / frame.scale
                transform.projection = simd_double3x3(rows: [
                    SIMD3(turn.x, -turn.y, moved.x), SIMD3(turn.y, turn.x, moved.y), SIMD3(0, 0, 1)
                ])
                best = (count, transform)
            }
        }
        return best?.transform
    }

    private static func triangles(_ points: [SIMD2<Double>]) -> [Triangle] {
        var result: [Triangle] = []
        for i in points.indices {
            for j in points.indices where j > i {
                for k in points.indices where k > j {
                    // The corner opposite the longest side comes first.
                    let sides = [
                        (simd_distance(points[j], points[k]), i), (simd_distance(points[i], points[k]), j),
                        (simd_distance(points[i], points[j]), k)
                    ].sorted { $0.0 > $1.0 }
                    guard sides[2].0 > 60, sides[0].0 - sides[1].0 > sides[0].0 * 0.01,
                          sides[1].0 - sides[2].0 > sides[0].0 * 0.01 else { continue }
                    result.append(Triangle(
                        corners: (sides[0].1, sides[1].1, sides[2].1),
                        shape: SIMD2(sides[1].0, sides[2].0) / sides[0].0
                    ))
                }
            }
        }
        return result
    }
}

/// Normal equations of a small least-squares problem.
struct LeastSquares {
    private let size: Int
    private var matrix: [Double]
    private var right: [Double]

    init(size: Int) {
        self.size = size
        matrix = [Double](repeating: 0, count: size * size)
        right = [Double](repeating: 0, count: size)
    }

    mutating func add(_ row: [Double], _ value: Double, weight: Double) {
        for i in 0..<size where row[i] != 0 {
            let factor = row[i] * weight
            for j in 0..<size { matrix[i * size + j] += factor * row[j] }
            right[i] += factor * value
        }
    }

    func solve() -> [Double]? {
        var m = matrix, r = right
        for column in 0..<size {
            guard let pivot = (column..<size).max(by: { abs(m[$0 * size + column]) < abs(m[$1 * size + column]) }),
                  abs(m[pivot * size + column]) > 1e-14 else { return nil }
            if pivot != column {
                for k in 0..<size { m.swapAt(pivot * size + k, column * size + k) }
                r.swapAt(pivot, column)
            }
            for row in column + 1..<size {
                let factor = m[row * size + column] / m[column * size + column]
                guard factor != 0 else { continue }
                for k in column..<size { m[row * size + k] -= factor * m[column * size + k] }
                r[row] -= factor * r[column]
            }
        }
        for row in stride(from: size - 1, through: 0, by: -1) {
            for k in row + 1..<size { r[row] -= m[row * size + k] * r[k] }
            r[row] /= m[row * size + row]
        }
        return r.allSatisfy(\.isFinite) ? r : nil
    }
}

/// A small random source with the same numbers on every run.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
