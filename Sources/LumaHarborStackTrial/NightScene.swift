import Foundation
import RawProcessingCore
import simd

/// A made-up night sky over a fixed ground, with every value known. The
/// camera stands still, the sky turns, and the lens bends the picture a little.
final class NightScene: @unchecked Sendable {
    struct Line {
        var frame: Int
        var from: SIMD2<Double>
        var to: SIMD2<Double>
        var light: Float
    }

    struct Star {
        var direction: SIMD3<Double>
        var color: SIMD4<Float>
    }

    let width: Int
    let height: Int
    let frames: Int
    /// Focal length in pixels: 22 mm on a full-frame sensor.
    let focal: Double
    /// Left over from the lens correction, at the end of the long side.
    let bend: Double
    /// Turn of the sky from one frame to the next.
    let step: Double
    /// Part of the step during which the shutter is open.
    let exposure = 0.92
    let axis = simd_normalize(SIMD3(-0.55, -0.62, 0.56))
    let stars: [Star]
    let lines: [Line]
    let hotPixels: [Int: SIMD4<Float>]
    let hasHotPixels: Bool
    /// Air makes the stars twinkle: how much their light differs from frame to
    /// frame, as a part of it.
    let flicker: Double
    /// The camera was moved after so many frames, by so many pixels.
    let pushedFrames: Int
    let push: SIMD2<Int>

    init(
        width: Int, height: Int, frames: Int, seconds: Double = 22, bend: Double = 0.002,
        starCount: Int = 5200, lines: [Line] = [], hotPixelCount: Int = 0,
        flicker: Double = 0.15, pushedFrames: Int = 0, push: SIMD2<Int> = .zero
    ) {
        self.flicker = flicker
        self.pushedFrames = pushedFrames
        self.push = push
        self.width = width
        self.height = height
        self.frames = frames
        self.bend = bend
        self.lines = lines
        focal = Double(width) * 0.62
        step = seconds * 15 / 3600 * .pi / 180
        hasHotPixels = hotPixelCount > 0
        var random = TrialRandom(state: 7)
        var stars: [Star] = []
        // Wide enough that new stars come in while others leave.
        for _ in 0..<starCount * 2 {
            let direction = simd_normalize(SIMD3(random.uniform(-1.4, 1.4), random.uniform(-1, 1), 1))
            let light = min(1.6, 0.010 * pow(random.uniform(0.0001, 1), -0.85))
            let warm = random.uniform(-0.2, 0.2)
            stars.append(Star(direction: direction, color: SIMD4(Float(light * (1 + warm)), Float(light), Float(light * (1 - warm)), 0)))
        }
        self.stars = stars
        var hot: [Int: SIMD4<Float>] = [:]
        for _ in 0..<hotPixelCount {
            let index = Int(random.uniform(0, Double(width * height)))
            let value = Float(random.uniform(0.03, 0.4))
            var color = SIMD4<Float>.zero
            color[Int(random.uniform(0, 3))] = value
            hot[index] = color
        }
        hotPixels = hot
    }

    // MARK: - Geometry

    private var center: SIMD2<Double> { SIMD2(Double(width - 1) / 2, Double(height - 1) / 2) }
    private var half: Double { Double(max(width, height)) / 2 }

    func project(_ direction: SIMD3<Double>) -> SIMD2<Double>? {
        guard direction.z > 0.05 else { return nil }
        let p = SIMD2(direction.x, direction.y) / direction.z * focal / half
        return p * (1 + bend * simd_length_squared(p)) * half + center
    }

    func direction(_ point: SIMD2<Double>) -> SIMD3<Double> {
        let bent = (point - center) / half
        var p = bent
        for _ in 0..<6 { p = bent / (1 + bend * simd_length_squared(p)) }
        p *= half / focal
        return simd_normalize(SIMD3(p.x, p.y, 1))
    }

    func turn(_ time: Double) -> simd_quatd { simd_quatd(angle: step * time, axis: axis) }

    /// How the camera of this frame saw the sky, seen from the one after the push.
    private func aim(_ frame: Int) -> simd_quatd {
        guard frame < pushedFrames else { return simd_quatd(angle: 0, axis: SIMD3(0, 0, 1)) }
        return simd_quatd(angle: Double(push.x) / focal, axis: SIMD3(0, 1, 0)) * simd_quatd(angle: -Double(push.y) / focal, axis: SIMD3(1, 0, 0))
    }

    /// Where the sky at a point of one frame lies in another frame.
    func truth(_ point: SIMD2<Double>, from first: Int, to second: Int) -> SIMD2<Double>? {
        project(turn(Double(second - first)).act(direction(point)))
    }

    // MARK: - Ground

    func ridge(_ x: Int) -> Double {
        let t = Double(x) / Double(width)
        return Double(height) * (0.80 + 0.028 * sin(t * 9 + 1) + 0.016 * sin(t * 23) + 0.006 * sin(t * 71))
    }

    /// 1 on the ground, with bare trees in front of the sky on the left side.
    func isGround(_ x: Int, _ y: Int) -> Bool {
        let top = ridge(x)
        if Double(y) > top { return true }
        return isTree(x, y)
    }

    func isTree(_ x: Int, _ y: Int) -> Bool {
        let top = ridge(x)
        guard x < width * 3 / 10, Double(y) <= top else { return false }
        let tall = Double(height) * 0.16, up = (top - Double(y)) / tall
        guard up < 1 else { return false }
        let spacing = Double(width) / 34, offset = (Double(x) / spacing).truncatingRemainder(dividingBy: 1) - 0.5
        if abs(offset) < 0.07 * (1 - up) + 0.006 { return true }
        let branch = (up * 9 + abs(offset) * 3).truncatingRemainder(dividingBy: 1)
        return branch < 0.12 && abs(offset) < 0.42 * (1 - up)
    }

    private func groundColor(_ x: Int, _ y: Int) -> SIMD4<Float> {
        if isTree(x, y) { return SIMD4(0.0032, 0.0030, 0.0027, 0) }
        // A hut with lit windows shows at once when the ground moves.
        let size = Double(width) / 60, cx = Double(width) * 0.62, cy = Double(height) * 0.90
        let hx = (Double(x) - cx) / size, hy = (Double(y) - cy) / size
        if abs(hx) < 1.5, abs(hy) < 1 {
            if abs(hy) < 0.4, abs(abs(hx) - 0.7) < 0.35 { return SIMD4(0.30, 0.17, 0.055, 0) }
            return SIMD4(0.006, 0.0055, 0.005, 0)
        }
        var random = TrialRandom(state: UInt64(y / 3 * width + x / 3))
        let grain = Float(random.uniform(-1, 1))
        let wave = Float(sin(Double(x) / 37) * sin(Double(y) / 23))
        let tone = 0.0125 + 0.003 * grain + 0.002 * wave
        return SIMD4(tone * 1.04, tone * 0.98, tone * 0.86, 0)
    }

    // MARK: - Pictures

    private func glow(_ direction: SIMD3<Double>, _ height: Double) -> SIMD4<Float> {
        let d = simd_dot(direction, simd_normalize(SIMD3(0.75, 0.62, 0.05)))
        let band = exp(-pow((d - 0.03) / 0.09, 2))
        let cloud = 0.6 + 0.25 * sin(direction.x * 31 + 2) * sin(direction.y * 27) + 0.15 * sin(direction.x * 77 - direction.y * 58)
        let light = Float(0.018 * band * cloud)
        let low = Float(height * height * height)
        return SIMD4(0.0075 + 0.010 * low + light * 1.02, 0.0085 + 0.0075 * low + light * 0.88, 0.0125 + 0.004 * low + light * 0.8, 0)
    }

    package static func noise(_ light: Float) -> Float { (max(light, 0) * 0.0042 + 0.0078 * 0.0078).squareRoot() }

    func render(_ frame: Int, noise: Bool = true, stars drawsStars: Bool = true) -> StackImage {
        let image = StackImage(width: width, height: height)
        let aim = aim(frame), shift = frame < pushedFrames ? push : .zero
        let now = aim * turn(Double(frame) + exposure / 2)
        let cell = 8, columns = width / cell + 2, rows = height / cell + 2
        let back = now.inverse
        var light = [SIMD4<Float>](repeating: .zero, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let point = SIMD2(Double(column * cell), Double(row * cell))
                light[row * columns + column] = glow(back.act(direction(point)), min(1, point.y / Double(height)))
            }
        }
        let sky = light
        let sums = UnsafeMutableBufferPointer<SIMD4<Float>>.allocate(capacity: width * height)
        defer { sums.deallocate() }
        let target = SharedPointer(sums.baseAddress!)
        DispatchQueue.concurrentPerform(iterations: height) { y in
            let ty = Float(y % cell) / Float(cell), row = y / cell * columns
            for x in 0..<self.width {
                let tx = Float(x % cell) / Float(cell), i = row + x / cell
                let top = sky[i] + (sky[i + 1] - sky[i]) * tx
                let bottom = sky[i + columns] + (sky[i + columns + 1] - sky[i + columns]) * tx
                target.address[y * self.width + x] = top + (bottom - top) * ty
            }
        }
        if drawsStars {
            let moments = [0.0, 0.25, 0.5, 0.75, 1].map { aim * turn(Double(frame) + exposure * $0) }
            var random = TrialRandom(state: UInt64(frame + 1) &* 77_003)
            for star in stars {
                let light = max(0.2, 1 + Float(flicker) * random.gaussians().x)
                for moment in moments {
                    guard let point = project(moment.act(star.direction)) else { continue }
                    splat(point, star.color * light / 5, into: sums.baseAddress!)
                }
            }
        }
        DispatchQueue.concurrentPerform(iterations: height) { y in
            var random = TrialRandom(state: UInt64(frame + 1) &* 1_000_003 &+ UInt64(y))
            for x in 0..<self.width {
                let i = y * self.width + x
                var value = target.address[i]
                if self.isGround(x - shift.x, y - shift.y) {
                    value = self.groundColor(x - shift.x, y - shift.y)
                } else {
                    for line in self.lines where line.frame == frame { value += self.lineLight(line, x, y) }
                }
                if noise {
                    let draw = random.gaussians()
                    value.x += draw.x * Self.noise(value.x)
                    value.y += draw.y * Self.noise(value.y)
                    value.z += draw.z * Self.noise(value.z)
                }
                if self.hasHotPixels, let hot = self.hotPixels[i] { value += hot }
                image.pixels[i] = narrow(value)
            }
        }
        return image
    }

    private func lineLight(_ line: Line, _ x: Int, _ y: Int) -> SIMD4<Float> {
        let p = SIMD2(Double(x), Double(y)) - line.from, d = line.to - line.from
        let t = min(1, max(0, simd_dot(p, d) / simd_length_squared(d)))
        let distance = simd_length(p - d * t)
        guard distance < 5 else { return .zero }
        let light = line.light * Float(exp(-distance * distance / 2.4))
        return SIMD4(light, light, light, 0)
    }

    private func splat(_ point: SIMD2<Double>, _ color: SIMD4<Float>, into sums: UnsafeMutablePointer<SIMD4<Float>>) {
        guard point.x > 5, point.y > 5, point.x < Double(width - 6), point.y < Double(height - 6) else { return }
        let x0 = Int(point.x), y0 = Int(point.y)
        for y in y0 - 4...y0 + 5 {
            for x in x0 - 4...x0 + 5 {
                let d = SIMD2(Double(x), Double(y)) - point
                sums[y * width + x] += color * Float(exp(-simd_length_squared(d) / 2.0))
            }
        }
    }
}

struct SharedPointer<T>: @unchecked Sendable {
    let address: UnsafeMutablePointer<T>
    init(_ address: UnsafeMutablePointer<T>) { self.address = address }
}

/// The same numbers on every run.
struct TrialRandom {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func uniform(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * Double(next() >> 11) / Double(1 << 53)
    }

    private static let table: [Float] = {
        var random = TrialRandom(state: 99)
        return (0..<65536).map { _ in
            Float(sqrt(-2 * log(random.uniform(1e-12, 1))) * cos(2 * .pi * random.uniform(0, 1)))
        }
    }()

    mutating func gaussians() -> SIMD4<Float> {
        let bits = next()
        return Self.table.withUnsafeBufferPointer { table in
            SIMD4(table[Int(bits & 65535)], table[Int(bits >> 16 & 65535)], table[Int(bits >> 32 & 65535)], table[Int(bits >> 48)])
        }
    }
}
