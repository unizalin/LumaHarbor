import CoreGraphics
import Foundation
import ImageIO
import RawProcessingCore
import simd

/// Measures the core against the limits of D-076 with a made-up night sky.
struct Gates {
    let scene: NightScene
    /// The same sky without satellites.
    let plain: NightScene
    let output: URL?
    let skipped: Set<Int>
    let clock = ContinuousClock()
    var failures = 0

    init(width: Int, height: Int, frames: Int, bend: Double, output: URL?, skipped: Set<Int>) {
        let w = Double(width), h = Double(height)
        let lines = [
            NightScene.Line(frame: frames / 3, from: SIMD2(w * 0.05, h * 0.10), to: SIMD2(w * 0.96, h * 0.42), light: 0.12),
            NightScene.Line(frame: frames / 2, from: SIMD2(w * 0.9, h * 0.03), to: SIMD2(w * 0.35, h * 0.70), light: 0.03),
            NightScene.Line(frame: frames - 2, from: SIMD2(w * 0.05, h * 0.55), to: SIMD2(w * 0.95, h * 0.20), light: 0.4)
        ]
        scene = NightScene(width: width, height: height, frames: frames, bend: bend, lines: lines, hotPixelCount: width * height / 13_000)
        plain = NightScene(width: width, height: height, frames: frames, bend: bend, hotPixelCount: width * height / 13_000)
        self.output = output
        if let output { try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        self.skipped = skipped
    }

    mutating func check(_ name: String, _ value: Double, atMost limit: Double) {
        let passed = value <= limit
        if !passed { failures += 1 }
        print(passed ? "PASS" : "FAIL", name, String(format: "%.4f, limit %.4f", value, limit))
    }

    /// D-076 asks for a third with 16 photos. Fewer cannot get that far.
    private var noiseLimit: Double { max(1 / 3, 1.1 / Double(used.count).squareRoot()) }

    var used: [Int] { (0..<scene.frames).filter { !skipped.contains($0) } }

    mutating func run(_ parts: Set<String>) {
        let sky = skyPlane()
        let clearSky = Region(scene) { x, y in !scene.isGround(x, y) && Double(y) < scene.ridge(x) - Double(scene.height) * 0.19 }
        let ground = Region(scene) { x, y in Double(y) > scene.ridge(x) + Double(scene.height) * 0.02 }

        var stars: [Int: [StackStar]] = [:], lights: [Int: StackPlane] = [:]
        for i in used {
            let light = scene.render(i).halfSizeLight()
            if parts.contains("trees") { lights[i] = light }
            stars[i] = StarFinder.stars(in: light, scale: 2)
                .filter { !scene.isGround(Int($0.position.x), Int($0.position.y)) }
        }
        let moving = StarFinder.withoutFixedPoints(used.map { stars[$0]! }, tolerance: 1.5)
        for (i, list) in zip(used, moving) { stars[i] = list }
        let reference = used[used.count / 2]
        var matcher = StackMatcher(width: scene.width, height: scene.height)
        let rough = used.filter { $0 != reference }.compactMap { matcher.match(stars[$0]!, stars[reference]!, guesses: [matcher.identity]) }
        matcher = matcher.fittingLens(rough)
        print("lens", matcher.lens, "wanted", scene.bend, "stars", moving.map(\.count).min()!, "matched", rough.map(\.starCount).min() ?? 0)

        var toReference: [Int: StackTransform] = [reference: matcher.identity]
        for i in used where i != reference { toReference[i] = matcher.match(stars[i]!, stars[reference]!, guesses: [matcher.identity])?.transform }
        checkCorners(toReference, reference)

        if parts.contains("trees") { trees(lights, toReference, reference) }
        if parts.contains("milkyway") { milkyWay(toReference, reference, sky: sky, clearSky: clearSky, ground: ground) }
        if parts.contains("empty") { emptySky(stars, matcher, sky: sky, clearSky: clearSky) }
        if parts.contains("trails") { trails(stars, matcher, sky: sky, clearSky: clearSky, ground: ground) }
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
    }

    private mutating func checkCorners(_ transforms: [Int: StackTransform], _ reference: Int) {
        let w = Double(scene.width - 1), h = Double(scene.height - 1)
        var skyCorners = 0.0, allCorners = 0.0
        for i in used {
            guard let transform = transforms[i] else { check("frame \(i) not matched", 1, atMost: 0); continue }
            func error(_ p: SIMD2<Double>) -> Double { simd_distance(scene.truth(p, from: i, to: reference)!, transform(p)) }
            skyCorners = max(skyCorners, error(SIMD2(0, 0)), error(SIMD2(w, 0)), error(SIMD2(0, h * 0.78)), error(SIMD2(w, h * 0.78)))
            allCorners = max(allCorners, error(SIMD2(0, 0)), error(SIMD2(w, 0)), error(SIMD2(0, h)), error(SIMD2(w, h)))
        }
        check("alignment at the four corners of the sky, pixels", skyCorners, atMost: 0.5)
        check("alignment at the four corners of the picture, pixels", allCorners, atMost: 0.5)
    }

    // MARK: - Trees

    /// The sky model does not see the trees. The finder has to.
    private mutating func trees(_ lights: [Int: StackPlane], _ transforms: [Int: StackTransform], _ reference: Int) {
        let model = skyPlane(seesTrees: false), clock = ContinuousClock()
        var found: StackPlane!
        print("looking for trees", clock.measure {
            let finder = StackGroundFinder(width: scene.width / 2, height: scene.height / 2, sky: model)
            for i in used { if let transform = transforms[i] { finder.add(lights[i]!, transform: transform.inverse) } }
            found = finder.refined()
        })
        let calm = plain.render(reference, noise: false)
        func stack(_ sky: StackPlane) -> StackImage {
            let stack = StackAccumulator(width: scene.width, height: scene.height, cleans: true, sky: sky)
            for i in used {
                guard let transform = transforms[i] else { continue }
                let grid = StackWarpGrid(transform.inverse, width: scene.width, height: scene.height)
                stack.add(plain.render(i, noise: false), grid: i == reference ? nil : grid)
            }
            return stack.result()
        }
        // Trees darken the sky by this much. A ghost takes a part of it away.
        let tree = Region(scene) { x, y in scene.isTree(x, y) }
        let clearSky = Region(scene) { x, y in !scene.isGround(x, y) && Double(y) < scene.ridge(x) - Double(scene.height) * 0.19 }
        let depth = 0.0075, after = stack(found)
        check("trees washed out with the finder", (tree.mean(after) - tree.mean(calm)) / depth, atMost: 0.1)
        print("     and without it", String(format: "%.4f", (tree.mean(stack(model)) - tree.mean(calm)) / depth))
        let wide = StackImage(found)
        var wrong = 0, all = 0
        for y in stride(from: 0, to: scene.height, by: 8) {
            for x in stride(from: 0, to: scene.width, by: 8) where clearSky.has(x, y) {
                all += 1
                if wide.value(x / 2, y / 2).x < 0.5 { wrong += 1 }
            }
        }
        check("open sky taken for ground", Double(wrong) / Double(all), atMost: 0.002)
        if let output { writePicture(wide, output.appendingPathComponent("found.png"), whole: true) }
        save(after, "trees")
    }

    // MARK: - Milky Way

    private mutating func milkyWay(_ transforms: [Int: StackTransform], _ reference: Int, sky: StackPlane, clearSky: Region, ground: Region) {
        func stack(_ scene: NightScene, noise: Bool) -> StackImage {
            let stack = StackAccumulator(width: scene.width, height: scene.height, cleans: true, sky: sky)
            let light = StackSkyLight(reference: scene.render(reference, noise: noise), sky: sky)
            for i in used {
                guard let transform = transforms[i] else { continue }
                let grid = StackWarpGrid(transform.inverse, width: scene.width, height: scene.height), image = scene.render(i, noise: noise)
                stack.add(image, grid: i == reference ? nil : grid, light: i == reference ? nil : light.difference(to: image, grid: grid))
            }
            let result = stack.result()
            StackHotPixels.repair(result, exceptSky: sky)
            return result
        }
        var result: StackImage!
        print("stacking, with rendering", clock.measure { result = stack(scene, noise: true) })
        let calm = stack(plain, noise: false), unlined = stack(plain, noise: true)
        let single = scene.render(reference), singleCalm = plain.render(reference, noise: false)
        let skyNoise = clearSky.noise(plain.render(reference), singleCalm), groundNoise = ground.noise(single, singleCalm)
        check("sky noise against one frame", clearSky.noise(unlined, calm) / skyNoise, atMost: noiseLimit)
        check("ground noise against one frame", ground.noise(unlined, calm) / groundNoise, atMost: noiseLimit)
        check("ground moved, against the noise of one frame", ground.worst(calm, singleCalm, skipping: scene.hotPixels) / groundNoise, atMost: 0.1)
        check("satellites left, against the noise of one frame", linesLeft(result, unlined) / skyNoise, atMost: 1)
        check("satellites left on average", linesLeft(result, unlined, average: true) / skyNoise, atMost: 0.25)
        save(single, "single"); save(result, "milkyway")
    }

    // MARK: - Trails

    private func draw(
        _ scene: NightScene, _ stars: [Int: [StackStar]], _ matcher: StackMatcher, sky: StackPlane, drawsStars: Bool = true
    ) -> (result: StackImage, still: StackImage) {
        let used = self.used
        let mean = StackAccumulator(width: scene.width, height: scene.height, cleans: true)
        for i in used { mean.add(scene.render(i, stars: drawsStars), grid: nil) }
        let still = mean.result()
        let hotPixels = StackHotPixels.repair(still, exceptSky: nil)
        let trails = StarTrails(width: scene.width, height: scene.height, sky: sky)
        // From each frame to the next one.
        let steps = zip(used, used.dropFirst()).map { matcher.match(stars[$0]!, stars[$1]!, guesses: [matcher.identity])!.transform }
        var window: [Int: StackImage] = [:]
        func grid(_ i: Int, _ j: Int) -> StackWarpGrid {
            var transform = matcher.identity
            for k in min(i, j)..<max(i, j) { transform = transform.followed(by: steps[k]) }
            return StackWarpGrid(i < j ? transform : transform.inverse, width: scene.width, height: scene.height)
        }
        for i in used.indices {
            let near = i == 0 ? [1, 2] : i == used.count - 1 ? [i - 1, i - 2] : [i - 1, i + 1]
            for j in near + [i] where window[j] == nil {
                let image = scene.render(used[j], stars: drawsStars)
                StackHotPixels.subtract(hotPixels, from: image)
                window[j] = image
            }
            trails.add(window[i]!, neighbors: near.map { (window[$0]!, grid(i, $0)) }, next: i < steps.count ? steps[i].inverse : nil)
            window = window.filter { $0.key >= i - 1 }
        }
        let result = StackImage(width: scene.width, height: scene.height)
        for i in 0..<scene.width * scene.height { result.pixels[i] = still.pixels[i] }
        trails.draw(on: result)
        return (result, still)
    }

    /// Without any star there is nothing to draw. Noise and hot pixels that
    /// pass for stars become short lines all over the sky.
    private mutating func emptySky(_ stars: [Int: [StackStar]], _ matcher: StackMatcher, sky: StackPlane, clearSky: Region) {
        let middle = used[used.count / 2]
        let skyNoise = Float(clearSky.noise(plain.render(middle), plain.render(middle, noise: false)))
        let (result, still) = draw(plain, stars, matcher, sky: sky, drawsStars: false)
        let share = clearSky.share { i in
            let d = wide(result.pixels[i]) - wide(still.pixels[i])
            return (d.x + d.y + d.z) / 3 > 0.1 * skyNoise
        }
        check("empty sky with lines", share, atMost: 0.005)
        save(result, "empty")
    }

    private mutating func trails(_ stars: [Int: [StackStar]], _ matcher: StackMatcher, sky: StackPlane, clearSky: Region, ground: Region) {
        func draw(_ scene: NightScene) -> (result: StackImage, still: StackImage) { self.draw(scene, stars, matcher, sky: sky) }
        var drawn: (result: StackImage, still: StackImage)!
        print("trails, with rendering", clock.measure { drawn = draw(scene) })
        let unlined = draw(plain)
        let middle = used[used.count / 2]
        let skyNoise = clearSky.noise(plain.render(middle), plain.render(middle, noise: false))
        check("darkest part of a line against its middle", 1 - weakestLine(drawn.result, drawn.still), atMost: 0.5)
        let dark = Region(scene) { x, y in clearSky.has(x, y) && abs(drawn.result.value(x, y).y - drawn.still.value(x, y).y) < 0.01 }
        print("sky between the lines", String(format: "%.0f%%", 100 * Double(dark.count) / Double(clearSky.count)))
        check("background against the mean", abs(dark.mean(drawn.result) / dark.mean(drawn.still) - 1), atMost: 0.05)
        check("background noise against one frame", dark.roughness(drawn.result) / dark.roughness(scene.render(middle)), atMost: noiseLimit)
        check("satellites left, against the noise of one frame", linesLeft(drawn.result, unlined.result) / skyNoise, atMost: 1)
        check("satellites left on average", linesLeft(drawn.result, unlined.result, average: true) / skyNoise, atMost: 0.25)
        check("ground moved, against the mean", ground.worst(drawn.result, drawn.still, skipping: [:]), atMost: 0.0001)
        save(drawn.result, "trails"); save(drawn.still, "still")
    }

    /// The weakest place on the way of the bright stars, against their typical light.
    private func weakestLine(_ result: StackImage, _ still: StackImage) -> Double {
        var worst = 1.0, counted = 0
        for star in scene.stars where star.color.y > 0.2 && star.color.y < 1.2 {
            var lights: [Double] = []
            for step in 0...(scene.frames * 40) {
                let time = Double(step) / 40
                guard time >= Double(used.first!) + 0.2, time <= Double(used.last!) + scene.exposure - 0.2,
                      let p = scene.project(scene.turn(time).act(star.direction)),
                      p.x > 60, p.y > 60, p.x < Double(scene.width - 60), p.y < scene.ridge(Int(p.x)) - Double(scene.height) * 0.20,
                      let value = result.sample(Float(p.x), Float(p.y)), let under = still.sample(Float(p.x), Float(p.y)) else { continue }
                lights.append(Double(value.y - under.y))
            }
            guard lights.count > scene.frames * 25 else { continue }
            counted += 1
            worst = min(worst, lights.min()! / lights.sorted()[lights.count / 2])
        }
        print("lines looked at", counted)
        return counted > 0 ? worst : 0
    }

    // MARK: - Helpers

    /// What is left of the lines: the highest of small means along each one.
    /// Infinite when a line could not be measured, because that is no success.
    private func linesLeft(_ result: StackImage, _ unlined: StackImage, average: Bool = false) -> Double {
        var worst = 0.0, crossings = 0, measured = 0
        for line in scene.lines where used.contains(line.frame) {
            var sums: [Double] = []
            let length = Int(simd_distance(line.from, line.to))
            for start in stride(from: 0, to: length - 40, by: 40) {
                var left: [Float] = [], under: [Float] = []
                for k in start..<start + 40 {
                    let p = line.from + (line.to - line.from) * Double(k) / Double(length)
                    let x = Int(p.x), y = Int(p.y)
                    guard Double(y) < scene.ridge(x) - Double(scene.height) * 0.19 else { continue }
                    let a = result.value(x, y), b = unlined.value(x, y)
                    left.append((a.x + a.y + a.z - b.x - b.y - b.z) / 3)
                    under.append((b.x + b.y + b.z) / 3)
                }
                // Stars on the way change a little too. They are no satellite.
                let dark = under.sorted().dropFirst(under.count / 2).first ?? 0
                let between = zip(left, under).filter { $1 < dark + 0.01 }.map(\.0)
                // Two frames in a row are bright where their lines cross. The
                // limit is for light that only one frame shows.
                let middle = line.from + (line.to - line.from) * Double(start + 20) / Double(length)
                let crosses = scene.lines.contains { other in
                    guard abs(other.frame - line.frame) == 1 else { return false }
                    let d = other.to - other.from, t = simd_dot(middle - other.from, d) / simd_length_squared(d)
                    return t > 0 && t < 1 && simd_distance(middle, other.from + d * t) < 30
                }
                if crosses { crossings += 1; continue }
                if left.count == 40, between.count >= 20 { sums.append(abs(Double(between.reduce(0, +)) / Double(between.count))) }
            }
            guard !sums.isEmpty else {
                print("nothing to measure on the line of frame", line.frame)
                return .infinity
            }
            measured += sums.count
            worst = max(worst, average ? sums.reduce(0, +) / Double(sums.count) : sums.max()!)
        }
        if !average { print("pieces of lines measured", measured, "left out where two lines cross", crossings) }
        return measured > 0 ? worst : .infinity
    }

    /// Stands in for the sky mask of the app: soft over a few pixels.
    private func skyPlane(seesTrees: Bool = true) -> StackPlane {
        let w = scene.width / 4, h = scene.height / 4
        var pixels = [Float](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let isGround = seesTrees ? scene.isGround(x * 4 + 2, y * 4 + 2) : Double(y * 4 + 2) > scene.ridge(x * 4 + 2)
            pixels[y * w + x] = isGround ? 0 : 1
        } }
        return StackPlane(width: w, height: h, pixels: pixels)
    }

    private func save(_ image: StackImage, _ name: String) {
        guard let output else { return }
        writePicture(image, output.appendingPathComponent("\(name).png"), whole: true)
        writePicture(image, output.appendingPathComponent("\(name)-detail.png"), whole: false)
    }
}

/// Some pixels of the picture.
struct Region {
    private let inside: [Bool]
    private let width: Int
    let count: Int

    init(_ scene: NightScene, _ test: (Int, Int) -> Bool) {
        var inside = [Bool](repeating: false, count: scene.width * scene.height)
        for y in 40..<scene.height - 40 { for x in 60..<scene.width - 60 { inside[y * scene.width + x] = test(x, y) } }
        self.inside = inside
        width = scene.width
        count = inside.reduce(0) { $0 + ($1 ? 1 : 0) }
    }

    func has(_ x: Int, _ y: Int) -> Bool { inside[y * width + x] }

    /// Typical difference of two pictures. The middle value, so that a few stars do not count.
    func noise(_ a: StackImage, _ b: StackImage) -> Double {
        var differences: [Float] = []
        for i in stride(from: 0, to: inside.count, by: 7) where inside[i] {
            let d = wide(a.pixels[i]) - wide(b.pixels[i])
            differences.append(contentsOf: [abs(d.x), abs(d.y), abs(d.z)])
        }
        return 1.4826 * Double(differences.sorted()[differences.count / 2])
    }

    func share(_ test: (Int) -> Bool) -> Double {
        var found = 0
        for i in inside.indices where inside[i] && test(i) { found += 1 }
        return Double(found) / Double(max(1, count))
    }

    func mean(_ image: StackImage) -> Double {
        var sum = 0.0
        for i in inside.indices where inside[i] { sum += Double(image.pixels[i].x + image.pixels[i].y + image.pixels[i].z) }
        return sum / Double(3 * count)
    }

    /// Noise without a clean picture to compare with: against the next pixels.
    func roughness(_ image: StackImage) -> Double {
        var differences: [Float] = []
        for i in stride(from: 0, to: inside.count, by: 5) where inside[i] {
            differences.append(abs(Float(image.pixels[i].y) - (Float(image.pixels[i - 2].y) + Float(image.pixels[i + 2].y)) / 2))
        }
        return Double(differences.sorted()[differences.count / 2])
    }

    func worst(_ a: StackImage, _ b: StackImage, skipping hot: [Int: SIMD4<Float>]) -> Double {
        var near = Set<Int>()
        for i in hot.keys { for dy in -2...2 { for dx in -2...2 { near.insert(i + dy * width + dx) } } }
        var worst: Float = 0
        for i in inside.indices where inside[i] && !near.contains(i) {
            let d = wide(a.pixels[i]) - wide(b.pixels[i])
            worst = max(worst, abs(d.x), abs(d.y), abs(d.z))
        }
        if worst > 0 {
            let changed = inside.indices.filter { inside[$0] && !near.contains($0) && a.pixels[$0] != b.pixels[$0] }
            print("changed ground pixels", changed.count, "first at", changed[0] % width, changed[0] / width)
        }
        return Double(worst)
    }
}

/// Brightened like a finished photo. `whole` shrinks it, otherwise a detail in full size.
func writePicture(_ image: StackImage, _ url: URL, whole: Bool, center: SIMD2<Double> = SIMD2(0.40, 0.62)) {
    let step = whole ? max(1, image.width / 1500) : 1
    let w = whole ? image.width / step : min(1200, image.width), h = whole ? image.height / step : min(800, image.height)
    let x0 = whole ? 0 : Int(Double(image.width - w) * center.x), y0 = whole ? 0 : Int(Double(image.height - h) * center.y)
    var bytes = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h {
        for x in 0..<w {
            var value = SIMD4<Float>.zero
            for dy in 0..<step { for dx in 0..<step { value += image.value(x0 + x * step + dx, y0 + y * step + dy) } }
            value /= Float(step * step)
            for channel in 0..<3 {
                let v = max(0, value[channel] - 0.003) * 7
                bytes[(y * w + x) * 4 + channel] = UInt8(255 * pow(v / (1 + v), 1 / 1.9))
            }
        }
    }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let picture = bytes.withUnsafeMutableBytes { data in
        CGContext(data: data.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }
    let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(file, picture, nil)
    CGImageDestinationFinalize(file)
}
