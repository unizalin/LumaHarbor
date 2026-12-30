import Foundation
import simd

/// A bright point in a photo that may be a star.
public struct SkyLight: Equatable, Sendable {
    /// In pixels from the top left.
    public var place: SIMD2<Double>
    /// How much light it has. Only the order matters.
    public var light: Double

    public init(place: SIMD2<Double>, light: Double) {
        self.place = place
        self.light = light
    }
}

/// What a photo of the night sky shows.
public struct RecognizedSky: Sendable {
    public struct Match: Equatable, Sendable {
        /// Its number in the table of stars.
        public let star: Int
        /// Where it is in the photo.
        public let place: SIMD2<Double>
        /// How far that is from where the view expects it, in pixels.
        public let miss: Double
    }

    public let view: SkyView
    /// The brightest star first.
    public let matches: [Match]
    /// How many stars of the table should be in the picture, down to the
    /// faintest one that was looked for.
    public let expectedCount: Int
    /// Ten to the power of this is the chance that the stars agree by accident.
    package let accident: Double

    /// The typical distance between a star and where it should be, in pixels.
    public var typicalMiss: Double {
        let all = matches.map(\.miss).sorted()
        return all.isEmpty ? 0 : all[all.count / 2]
    }
}

/// Finds out which part of the sky a photo shows. It only needs the stars and a
/// rough focal length: no time, no place and no network. Three bright stars are
/// compared with all triangles in the table, and all other stars then have to
/// agree. When they do not, it says that it does not know.
public struct SkyRecognizer: Sendable {
    package let catalog: StarCatalog

    public init(catalog: StarCatalog = .shared) { self.catalog = catalog }

    /// So sure that it never happens by accident, also after a million tries.
    static let certain = -16.0
    /// How far the real focal length may be from the written one.
    var steps = [1, 1.02, 0.98, 1.04, 0.96, 1.06, 0.94]
    /// Lets a test hold the work back.
    var willBegin: @Sendable () -> Void = {}

    /// - Parameters:
    ///   - lights: Everything that could be a star.
    ///   - focals: What the focal length may be, in pixels, the most likely one first.
    ///   - zenith: Leaves out stars that were not up, when time and place are known.
    public func recognize(_ lights: [SkyLight], width: Int, height: Int, focals: [Double], zenith: SIMD3<Double>? = nil) -> RecognizedSky? {
        willBegin()
        return withUnsafeCurrentTask { task in
            // The threads of the work do not belong to the task, so they ask it.
            // It stays there until this returns.
            recognize(lights, width: width, height: height, focals: focals, zenith: zenith) { task?.isCancelled ?? false }
        }
    }

    private func recognize(
        _ lights: [SkyLight], width: Int, height: Int, focals: [Double], zenith: SIMD3<Double>?, isCancelled: @escaping () -> Bool
    ) -> RecognizedSky? {
        let inside = lights.filter { $0.light.isFinite && $0.place.x >= 0 && $0.place.y >= 0 && $0.place.x < Double(width) && $0.place.y < Double(height) }
        let sorted = inside.sorted { ($0.light, $0.place.x, $0.place.y) > ($1.light, $1.place.x, $1.place.y) }
        guard sorted.count >= 8, width > 0, height > 0 else { return nil }
        // Other lenses show far too few stars, or draw in another way.
        let diagonal = simd_length(SIMD2(Double(width), Double(height)))
        for focal in focals where focal > 0.1 * diagonal && focal < 100 * diagonal {
            let search = Search(catalog: catalog, lights: sorted, width: width, height: height, focal: focal, zenith: zenith, isCancelled: isCancelled)
            func found(in candidates: some Sequence<Candidate>) -> RecognizedSky? {
                for candidate in candidates where !isCancelled() {
                    if let found = search.refined(candidate), found.accident < Self.certain { return found }
                }
                return nil
            }
            // Mostly the first try is right, with the written focal length and
            // the few brightest stars.
            var others: [Candidate] = []
            for step in steps {
                for part in search.triangles {
                    let candidates = search.candidates(step: step, triangles: part)
                    if isCancelled() { return nil }
                    if let found = found(in: candidates.prefix(4)) { return found }
                    others += candidates.dropFirst(4).prefix(24)
                }
            }
            if let found = found(in: others.sorted { ($0.score, $1.order) > ($1.score, $0.order) }.prefix(24)) { return found }
            if isCancelled() { return nil }
        }
        return nil
    }

    // MARK: - One focal length

    private struct Candidate: Sendable {
        var view: SkyView
        var score: Double
        /// Makes the order the same on every run.
        var order: Int
    }

    private struct Search: @unchecked Sendable {
        struct Neighbour { var angle: Float, star: Int32 }

        let catalog: StarCatalog
        let lights: [SkyLight]
        let width: Int
        let height: Int
        let focal: Double
        /// Only the brightest stars, about twice as many as there are corners.
        let count: Int
        let nearby: [[Neighbour]]
        /// From one corner to the other, in pixels.
        let diagonal: Double
        private let isUp: [Bool]
        /// The brightest lights that are not close together.
        private let corners: [SkyLight]
        private let map: LightMap
        private let isCancelled: () -> Bool

        init(catalog: StarCatalog, lights: [SkyLight], width: Int, height: Int, focal: Double, zenith: SIMD3<Double>?, isCancelled: @escaping () -> Bool) {
            self.isCancelled = isCancelled
            self.catalog = catalog
            self.lights = lights
            self.width = width
            self.height = height
            self.focal = focal
            diagonal = simd_length(SIMD2(Double(width), Double(height)))
            let w = Double(width) / focal, h = Double(height) / focal
            // The part of the whole sky that the picture shows.
            let share = 4 * asin(w * h / ((4 + w * w) * (4 + h * h)).squareRoot()) / (4 * .pi)
            count = min(catalog.stars.count, max(150, Int(34 / share)))
            let reach = 2 * atan(diagonal / 2 / focal) * 1.08
            let stars = catalog.stars.prefix(count).map(\.direction), limit = cos(min(.pi, reach)), all = StackCollector<(Int, [Neighbour])>()
            DispatchQueue.concurrentPerform(iterations: count) { i in
                var own: [Neighbour] = []
                if isCancelled() { return all.append([(i, own)]) }
                for (k, other) in stars.enumerated() where k != i {
                    let c = simd_dot(stars[i], other)
                    if c > limit { own.append(Neighbour(angle: Float(acos(min(1, c))), star: Int32(k))) }
                }
                own.sort { ($0.angle, $0.star) < ($1.angle, $1.star) }
                all.append([(i, own)])
            }
            nearby = all.all.sorted { $0.0 < $1.0 }.map(\.1)
            var corners: [SkyLight] = []
            let apart = 0.03 * diagonal
            for light in lights where corners.count < 14 {
                if corners.allSatisfy({ simd_distance($0.place, light.place) > apart }) { corners.append(light) }
            }
            self.corners = corners
            map = LightMap(lights: lights.prefix(90).map(\.place), width: width, height: height, radius: 0.0065 * diagonal)
            isUp = catalog.stars.map { star in zenith.map { simd_dot($0, star.direction) > -0.02 } ?? true }
        }

        /// Three corners each: first those of the brightest seven, then all others.
        var triangles: [[(Int, Int, Int)]] {
            var parts: [[(Int, Int, Int)]] = [[], []]
            for i in corners.indices { for j in corners.indices where j > i { for k in corners.indices where k > j { parts[k < 7 ? 0 : 1].append((i, j, k)) } } }
            return parts.filter { !$0.isEmpty }
        }

        /// The best one first.
        func candidates(step: Double, triangles: [(Int, Int, Int)]) -> [Candidate] {
            let found = StackCollector<Candidate>()
            let view = SkyView(width: width, height: height, turn: matrix_identity_double3x3, focal: focal * step)
            DispatchQueue.concurrentPerform(iterations: triangles.count) { task in
                if isCancelled() { return }
                let (i, j, k) = triangles[task]
                var own: [Candidate] = []
                match([corners[i].place, corners[j].place, corners[k].place], view) { star, turn in
                    var candidate = view
                    candidate.turn = turn
                    let score = score(candidate, around: star)
                    if score > 3 { own.append(Candidate(view: candidate, score: score, order: task << 32 + own.count)) }
                }
                if !own.isEmpty { found.append(own) }
            }
            return found.all.sorted { ($0.score, $1.order) > ($1.score, $0.order) }
        }

        /// Calls `body` with every way to lay three stars of the table over the corners.
        private func match(_ corners: [SIMD2<Double>], _ view: SkyView, _ body: (_ star: Int, _ turn: simd_double3x3) -> Void) {
            let rays = corners.map { view.direction(at: $0) }
            // The lens can bend by several percent near the corners of the picture.
            let loose = rays.map { ray -> Double in
                let r = (1 - ray.z * ray.z).squareRoot() / ray.z
                return 0.0025 + 0.022 * r * r * r / (1 + r * r)
            }
            func side(_ a: Int, _ b: Int) -> (angle: Double, tolerance: Double) {
                let angle = acos(min(1, simd_dot(rays[a], rays[b])))
                return (angle, loose[a] + loose[b] + 0.011 * angle)
            }
            let first = side(0, 1), second = side(0, 2), third = side(1, 2)
            guard min(first.angle, second.angle, third.angle) > 0.04 * focalAngle else { return }
            let hand = simd_dot(rays[0], simd_cross(rays[1], rays[2]))
            let low = cos(min(.pi, third.angle + third.tolerance)), high = cos(max(0, third.angle - third.tolerance))
            let camera = Self.frame(rays), stars = catalog.stars
            for a in 0..<count {
                if isCancelled() { return }
                let all = nearby[a]
                let forFirst = Self.range(all, first), forSecond = Self.range(all, second)
                guard !forFirst.isEmpty, !forSecond.isEmpty else { continue }
                for p in forFirst {
                    let b = stars[Int(all[p].star)].direction
                    for q in forSecond where all[q].star != all[p].star {
                        let c = stars[Int(all[q].star)].direction, near = simd_dot(b, c)
                        guard near >= low, near <= high else { continue }
                        let corner = stars[a].direction
                        // Not its mirror image.
                        guard simd_dot(corner, simd_cross(b, c)) * hand > 0 else { continue }
                        body(a, camera * Self.frame([corner, b, c]).transpose)
                    }
                }
            }
        }

        private var focalAngle: Double { atan(diagonal / 2 / focal) }

        private static func range(_ sorted: [Neighbour], _ side: (angle: Double, tolerance: Double)) -> Range<Int> {
            func firstIndex(_ angle: Float) -> Int {
                var low = 0, high = sorted.count
                while low < high {
                    let mid = (low + high) / 2
                    if sorted[mid].angle < angle { low = mid + 1 } else { high = mid }
                }
                return low
            }
            let start = firstIndex(Float(side.angle - side.tolerance))
            return start..<max(start, firstIndex(Float(side.angle + side.tolerance)))
        }

        /// Three directions as axes at right angles, the same for both sides.
        private static func frame(_ d: [SIMD3<Double>]) -> simd_double3x3 {
            let x = simd_normalize(d[0] + d[1] + d[2])
            let across = d[1] - d[0], y = simd_normalize(across - x * simd_dot(x, across))
            return simd_double3x3(x, y, simd_cross(x, y))
        }

        /// How much better the stars agree than by accident. All stars in the
        /// picture are near the one in its corner.
        private func score(_ view: SkyView, around star: Int) -> Double {
            var expected = 0, hits = 0
            func look(_ i: Int) {
                let p = view.turn * catalog.stars[i].direction
                guard p.z > 0.12 else { return }
                let x = Double(width) / 2 + view.focal * p.x / p.z, y = Double(height) / 2 + view.focal * p.y / p.z
                guard x >= 0, y >= 0, x < Double(width), y < Double(height), isUp[i] else { return }
                expected += 1
                if map.has(x, y) { hits += 1 }
            }
            look(star)
            for other in nearby[star] { look(Int(other.star)) }
            guard hits >= 5 else { return 0 }
            let chance = max(0.5, Double(expected) * map.share), k = Double(hits)
            return k > chance ? k * log(k / chance) - (k - chance) : 0
        }

        // MARK: - The exact view

        func refined(_ candidate: Candidate) -> RecognizedSky? {
            var view = candidate.view
            let radii = [0.0075, 0.006, 0.005, 0.004, 0.003, 0.0022, 0.0016, 0.0013, 0.0011, 0.001, 0.001, 0.001].map { $0 * diagonal }
            for (round, radius) in radii.enumerated() {
                let stars = min(catalog.stars.count, count * (round < 3 ? 1 : round < 6 ? 2 : 4))
                let pairs = pairs(view, stars: stars, lights: round < 3 ? 120 : round < 6 ? 300 : 700, radius: radius).pairs
                guard pairs.count >= 6, fit(&view, pairs, radius: radius, bends: round >= 2 && pairs.count >= 12) else { return nil }
            }
            // The lens does not stretch the picture by more than this.
            guard abs(view.focal / candidate.view.focal - 1) < 0.08, abs(view.lens.second) < 0.12, abs(view.lens.fourth) < 0.08 else { return nil }
            var best: RecognizedSky?
            for share in [1, 2, 4] {
                let stars = min(catalog.stars.count, count * share), radius = 0.0012 * diagonal
                let rough = pairs(view, stars: stars, lights: 0, radius: radius).expected
                let result = pairs(view, stars: stars, lights: 3 * rough + 60, radius: radius)
                let used = min(lights.count, 3 * rough + 60), chance = Double(used) * .pi * radius * radius / (Double(width) * Double(height))
                // The view itself could be made to fit three or four of them.
                let accident = Self.accident(hits: result.pairs.count - 4, of: result.expected, chance: chance)
                if accident < best?.accident ?? 0 {
                    best = RecognizedSky(
                        view: view, matches: result.pairs.map { .init(star: $0.star, place: $0.place, miss: $0.miss) },
                        expectedCount: result.expected, accident: accident
                    )
                }
            }
            return best
        }

        private struct Pair { var star: Int, place: SIMD2<Double>, miss: Double }

        /// The stars of the table and the light next to where each of them should be.
        private func pairs(_ view: SkyView, stars: Int, lights wanted: Int, radius: Double) -> (pairs: [Pair], expected: Int) {
            let lights = self.lights.prefix(wanted)
            var byLight: [Int: Pair] = [:], expected = 0
            for i in 0..<stars where isUp[i] {
                guard let place = view.place(of: catalog.stars[i].direction), view.contains(place) else { continue }
                expected += 1
                var nearest = radius, found: Int?
                for (k, light) in lights.enumerated() where abs(light.place.x - place.x) < nearest {
                    let distance = simd_distance(light.place, place)
                    if distance < nearest { (nearest, found) = (distance, k) }
                }
                guard let found else { continue }
                // Of two stars at one light the closer one stays.
                if let other = byLight[found], other.miss <= nearest { continue }
                byLight[found] = Pair(star: i, place: lights[found].place, miss: nearest)
            }
            return (byLight.values.sorted { $0.star < $1.star }, expected)
        }

        /// Moves the view so that the stars meet their lights.
        private func fit(_ view: inout SkyView, _ pairs: [Pair], radius: Double, bends: Bool) -> Bool {
            let size = bends ? 6 : 4, unit = diagonal / 2
            func moved(_ view: SkyView, _ change: [Double]) -> SkyView {
                var result = view
                let axis = SIMD3(change[0], change[1], change[2]), angle = simd_length(axis)
                if angle > 0 { result.turn = simd_double3x3(simd_quatd(angle: angle, axis: axis / angle)) * view.turn }
                result.focal = view.focal * exp(change[3])
                if bends { result.lens.second += change[4]; result.lens.fourth += change[5] }
                return result
            }
            for _ in 0..<4 {
                var equations = LeastSquares(size: size)
                var steps: [SkyView] = []
                for i in 0..<size {
                    var change = [Double](repeating: 0, count: 6)
                    change[i] = 1e-6
                    steps.append(moved(view, change))
                }
                for pair in pairs {
                    let star = catalog.stars[pair.star].direction
                    guard let place = view.place(of: star) else { continue }
                    let miss = (pair.place - place) / unit, near = simd_length(pair.place - place) / (radius / 2.5), weight = 1 / (1 + near * near)
                    var x = [Double](repeating: 0, count: size), y = x
                    for i in 0..<size {
                        guard let other = steps[i].place(of: star) else { continue }
                        let slope = (other - place) / unit / 1e-6
                        x[i] = slope.x
                        y[i] = slope.y
                    }
                    equations.add(x, miss.x, weight: weight)
                    equations.add(y, miss.y, weight: weight)
                }
                if bends {
                    // Without stars in the corners the bend stays small.
                    for (i, value, spread) in [(4, view.lens.second, 0.05), (5, view.lens.fourth, 0.02)] {
                        var row = [Double](repeating: 0, count: size)
                        row[i] = 1
                        equations.add(row, -value, weight: pow(radius / 2.5 / unit / spread, 2))
                    }
                }
                guard let change = equations.solve(), simd_length(SIMD3(change[0], change[1], change[2])) < 0.3, abs(change[3]) < 0.2 else { return false }
                view = moved(view, change + [0, 0])
            }
            return true
        }

        /// The chance, as a power of ten, that at least this many of all expected
        /// stars have a light beside them that does not belong to them.
        static func accident(hits: Int, of expected: Int, chance: Double) -> Double {
            guard hits > 0, chance > 0, chance < 1, expected >= hits else { return 0 }
            var sum = 0.0, largest = -Double.infinity, terms: [Double] = []
            for k in hits...expected {
                let term = lgamma(Double(expected + 1)) - lgamma(Double(k + 1)) - lgamma(Double(expected - k + 1))
                    + Double(k) * log(chance) + Double(expected - k) * log1p(-chance)
                terms.append(term)
                largest = max(largest, term)
            }
            for term in terms { sum += exp(term - largest) }
            return min(0, (largest + log(sum)) / log(10))
        }
    }

    /// A coarse picture of all places that are close to a light.
    private struct LightMap: Sendable {
        private static let side = 480
        private let cell: Double
        private let columns: Int
        private let rows: Int
        private var marks: [Bool]
        /// The part of the picture that is close to a light.
        let share: Double

        init(lights: [SIMD2<Double>], width: Int, height: Int, radius: Double) {
            cell = Double(max(width, height)) / Double(Self.side)
            columns = Int(Double(width) / cell) + 1
            rows = Int(Double(height) / cell) + 1
            var marks = [Bool](repeating: false, count: columns * rows)
            let reach = Int(radius / cell) + 1
            for light in lights {
                let x = Int(light.x / cell), y = Int(light.y / cell)
                for v in max(0, y - reach)...min(rows - 1, max(0, y + reach)) {
                    for u in max(0, x - reach)...min(columns - 1, max(0, x + reach)) {
                        let d = SIMD2(Double(u) + 0.5, Double(v) + 0.5) * cell - light
                        if simd_length_squared(d) < radius * radius { marks[v * columns + u] = true }
                    }
                }
            }
            self.marks = marks
            share = Double(marks.filter { $0 }.count) / Double(marks.count)
        }

        @inline(__always)
        func has(_ x: Double, _ y: Double) -> Bool { marks[Int(y / cell) * columns + Int(x / cell)] }
    }
}
