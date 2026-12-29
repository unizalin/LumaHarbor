import CoreImage
import XCTest
import simd
@testable import LumaHarborStackTrial
@testable import RawProcessingCore

/// The parts of star stacking on small made-up pictures. The limits of D-076
/// at full size are measured by `LumaHarborStackTrial gates`.
final class StarStackingTests: XCTestCase {
    private func scene(
        frames: Int = 6, bend: Double = 0.002, lines: [NightScene.Line] = [], hotPixels: Int = 0
    ) -> NightScene {
        NightScene(width: 720, height: 480, frames: frames, bend: bend, starCount: 1500, lines: lines, hotPixelCount: hotPixels)
    }

    private func stars(_ scene: NightScene, _ frame: Int) -> [StackStar] {
        StarFinder.stars(in: scene.render(frame).halfSizeLight(), scale: 2)
            .filter { !scene.isGround(Int($0.position.x), Int($0.position.y)) }
    }

    private func matched(_ scene: NightScene, _ first: Int, _ second: Int) throws -> StackTransform {
        let matcher = StackMatcher(width: scene.width, height: scene.height)
        return try XCTUnwrap(matcher.match(stars(scene, first), stars(scene, second), guesses: [matcher.identity])).transform
    }

    // MARK: - Finding and matching

    func testBlurKeepsAnEvenPlaneUpToItsEdges() {
        let plane = StackPlane(width: 40, height: 23, pixels: [Float](repeating: 0.3, count: 920))
        for radius in [1, 7] {
            for value in plane.boxBlurred(radius: radius).pixels { XCTAssertEqual(value, 0.3, accuracy: 1e-5) }
        }
    }

    func testFindsRealStarsAndNoneInAnEmptySky() {
        let scene = scene()
        let empty = StarFinder.stars(in: scene.render(2, stars: false).halfSizeLight(), scale: 2)
            .filter { $0.position.y < Double(scene.height) * 0.55 }
        // The clouds of this small Milky Way have a few sharp corners.
        XCTAssertLessThan(empty.count, 6)

        let real = scene.stars.compactMap { scene.project(scene.turn(2.46).act($0.direction)) }
        let found = stars(scene, 2)
        XCTAssertGreaterThan(found.count, 80)
        let close = found.filter { star in real.contains { simd_distance($0, star.position) < 1.5 } }
        XCTAssertGreaterThan(Double(close.count), Double(found.count) * 0.85)
    }

    func testAlignsTheCornersWithinHalfAPixelThroughABentLens() throws {
        let scene = scene(bend: 0.03)
        let first = stars(scene, 0), last = stars(scene, 5)
        var matcher = StackMatcher(width: scene.width, height: scene.height)
        let rough = try XCTUnwrap(matcher.match(first, last, guesses: [matcher.identity]))
        matcher = matcher.fittingLens([rough])
        let transform = try XCTUnwrap(matcher.match(first, last, guesses: [rough.transform])).transform
        for corner in [SIMD2(0.0, 0), SIMD2(719, 0), SIMD2(0, 370), SIMD2(719, 370)] {
            let wanted = try XCTUnwrap(scene.truth(corner, from: 0, to: 5))
            XCTAssertLessThan(simd_distance(transform(corner), wanted), 0.5)
            XCTAssertLessThan(simd_distance(transform.inverse(transform(corner)), corner), 1e-6)
        }
    }

    func testRecognisesTheSkyAfterALongBreak() throws {
        // Two and a half hours later, far beyond the first guess.
        let scene = NightScene(width: 720, height: 480, frames: 2, seconds: 1800, starCount: 1500)
        let transform = try matched(scene, 0, 1)
        let middle = SIMD2(360.0, 200)
        let wanted = try XCTUnwrap(scene.truth(middle, from: 0, to: 1))
        XCTAssertGreaterThan(simd_distance(wanted, middle), 20)
        XCTAssertLessThan(simd_distance(transform(middle), wanted), 0.5)
    }

    func testDifferentSkiesDoNotMatch() {
        var random = SplitMix(state: 5)
        func sky() -> [StackStar] {
            (0..<200).map { _ in
                StackStar(
                    position: SIMD2(Double.random(in: 0...719, using: &random), Double.random(in: 0...479, using: &random)),
                    brightness: Float.random(in: 0.1...1, using: &random), elongation: 1, uncertainty: 0.2
                )
            }
        }
        let matcher = StackMatcher(width: 720, height: 480)
        XCTAssertNil(matcher.match(sky(), sky(), guesses: [matcher.identity]))
    }

    func testLeavesOutLightsOnTheGroundUnlessTheCameraFollowsTheSky() {
        func star(_ x: Double, _ y: Double) -> StackStar { StackStar(position: SIMD2(x, y), brightness: 1, elongation: 1, uncertainty: 0.1) }
        let frames = (0..<5).map { frame in
            [star(50, 400), star(90, 410)] + (0..<20).map { star(Double($0) * 30 + Double(frame) * 8, 100) }
        }
        for left in StarFinder.withoutFixedPoints(frames, tolerance: 1.5) {
            XCTAssertEqual(left.count, 20)
            XCTAssertFalse(left.contains { $0.position.y > 300 })
        }
        let tracked = (0..<5).map { _ in (0..<20).map { star(Double($0) * 30, 100) } }
        XCTAssertEqual(StarFinder.withoutFixedPoints(tracked, tolerance: 1.5), tracked)
    }

    // MARK: - Stacking

    private func picture(_ value: SIMD4<Float>) -> StackImage {
        let image = StackImage(width: 8, height: 4)
        for i in 0..<image.count { image.pixels[i] = narrow(value) }
        return image
    }

    func testLeavesOutWhatOneOrTwoFramesShow() {
        for bright in 0...2 {
            let stack = StackAccumulator(width: 8, height: 4, cleans: true)
            for index in 0..<9 {
                let calm = 0.0100 + Float(index % 3) * 0.0002
                stack.add(picture(index < bright ? SIMD4(0.5, 0.4, 0.3, 0) : SIMD4(calm, calm, calm, 0)), grid: nil)
            }
            XCTAssertEqual(stack.result().value(3, 2).x, 0.0102, accuracy: 0.0002, "\(bright) bright frames")
        }
        let raw = StackAccumulator(width: 8, height: 4, cleans: false)
        for value in [0.1, 0.1, 0.4] as [Float] { raw.add(picture(SIMD4(value, value, value, 0)), grid: nil) }
        XCTAssertEqual(raw.result().value(0, 0).y, 0.2, accuracy: 0.0005)
    }

    func testKeepsAStarThatEveryFrameShowsALittleDifferently() {
        let stack = StackAccumulator(width: 8, height: 4, cleans: true)
        let lights: [Float] = [0.50, 0.62, 0.55, 0.48, 0.58, 0.60, 0.52, 0.56]
        for light in lights { stack.add(picture(SIMD4(light, light, light, 0)), grid: nil) }
        XCTAssertEqual(stack.result().value(1, 1).x, lights.reduce(0, +) / 8, accuracy: 0.002)
    }

    private func flatSky(_ width: Int, _ light: Float) -> StackImage {
        let image = StackImage(width: width, height: width)
        for i in 0..<image.count { image.pixels[i] = SIMD4(repeating: Float16(light)) }
        return image
    }

    /// Three photos once kept only the darkest value next to a star. A tree of
    /// the reference has to stay as dark as it is.
    func testFewPhotosKeepStarsAndTreesAndLoseSatellites() {
        let width = 120, star = 60 * 120 + 60, beside = star + 2, tree = 30 * 120 + 60, line = 90 * 120 + 60
        let crossing = 90 * 120 + 20
        let grid = StackWarpGrid(StackMatcher(width: width, height: width).identity, width: width, height: width)
        for count in [3, 4] {
            for reference in 0..<count {
                let stack = StackAccumulator(width: width, height: width, cleans: true)
                for i in 0..<count {
                    let image = flatSky(width, 0.0100 + 0.0002 * Float(i % 3)), isReference = i == reference
                    image.pixels[star] = SIMD4(repeating: [0.50, 0.40, 0.42, 0.46][i])
                    image.pixels[beside] = SIMD4(repeating: [0.06, -0.02, 0.05, 0.05][i])
                    image.pixels[tree] = SIMD4(repeating: isReference ? 0.002 : 0.0102)
                    if i == (reference + 1) % count { image.pixels[line] = SIMD4(repeating: 0.2) }
                    // Two satellites, one after the other over the same place.
                    image.pixels[crossing] = SIMD4(repeating: i == reference || i == (reference + 1) % count ? 0.2 : 0.0105)
                    stack.add(image, grid: isReference ? nil : grid)
                }
                let result = stack.result(), name = "\(count) photos, reference \(reference)"
                XCTAssertGreaterThan(result.pixels[star].x, 0.42, name)
                XCTAssertGreaterThan(result.pixels[beside].x, 0.005, name)
                XCTAssertLessThan(result.pixels[tree].x, count == 3 ? 0.003 : 0.0065, name)
                XCTAssertEqual(Float(result.pixels[line].x), 0.0102, accuracy: 0.0005, name)
                XCTAssertEqual(Float(result.pixels[crossing].x), 0.0105, accuracy: 0.0005, name)
            }
        }
    }

    /// Towards the edge a moved photo gives fewer and fewer pixels, so of three
    /// photos often only one or two are left there. A plane once stayed.
    func testFewPhotosLoseAPlaneAtTheEdgeAndKeepTheStars() {
        let width = 120, grid = StackWarpGrid(StackMatcher(width: width, height: width).identity, width: width, height: width)
        for count in [3, 5] {
            for reference in [0, 1, count - 1] {
                for plane in 0..<count {
                    let stack = StackAccumulator(width: width, height: width, cleans: true)
                    for i in [reference] + (0..<count).filter({ $0 != reference }) {
                        let image = flatSky(width, 0.0100 + 0.0002 * Float(i % 3))
                        for y in 1..<8 {
                            image.pixels[y * width + 20 + y] = SIMD4(repeating: i == plane ? 0.2 : 0.0102)
                            // Stars, and the dark points of a RAW file next to them.
                            image.pixels[y * width + 60] = SIMD4(repeating: y == 4 ? [0.50, 0.40, 0.42, 0.46, 0.48][i] : 0.0102)
                            image.pixels[y * width + 62] = SIMD4(repeating: y == 4 ? [0.06, -0.02, 0.05, 0.05, 0.06][i] : 0.0102)
                        }
                        // One photo shows nothing beside these stars.
                        for x in stride(from: 70, to: 110, by: 8) {
                            image.pixels[2 * width + x] = SIMD4(repeating: 0.4)
                            image.pixels[2 * width + x + 2] = SIMD4(repeating: i == 1 ? 0.0102 : 0.05)
                        }
                        stack.add(image, grid: i == reference ? nil : grid)
                    }
                    let result = stack.result(), name = "\(count) photos, reference \(reference), plane \(plane)"
                    for y in 1..<8 { XCTAssertEqual(Float(result.pixels[y * width + 20 + y].x), 0.0102, accuracy: 0.0005, name) }
                    XCTAssertGreaterThan(result.pixels[4 * width + 60].x, 0.39, name)
                    if reference != 1 {
                        XCTAssertGreaterThan(result.pixels[4 * width + 62].x, -0.001, name)
                        for x in stride(from: 70, to: 110, by: 8) { XCTAssertGreaterThan(result.pixels[2 * width + x + 2].x, 0.02, name) }
                    }
                }
            }
        }
    }

    /// The curve between the pixels of a sharp star swings below the sky.
    func testAMovedPhotoHasNoDarkRingsAroundItsStars() {
        let image = flatSky(24, 0.01)
        image.pixels[12 * 24 + 12] = SIMD4(repeating: 1)
        for step in 0..<400 {
            let x = 9 + Float(step % 20) * 0.3, y = 9 + Float(step / 20) * 0.3
            XCTAssertGreaterThanOrEqual(image.sample(x, y)!.x, 0.0099)
        }
        XCTAssertEqual(image.sample(12, 12)!.x, 1, accuracy: 0.001)
    }

    func testTheGroundIsTheMeanOfFramesThatDidNotMove() throws {
        let scene = scene(frames: 4)
        let way = try matched(scene, 0, 2)
        let ground = StackPlane(width: 2, height: 2, pixels: [0, 0, 0, 0])
        let moved = StackAccumulator(width: 720, height: 480, cleans: true, sky: ground), still = StackAccumulator(width: 720, height: 480, cleans: true)
        for frame in 0..<4 {
            let image = scene.render(frame)
            moved.add(image, grid: StackWarpGrid(way, width: 720, height: 480))
            still.add(image, grid: nil)
        }
        let a = moved.result(), b = still.result()
        for i in stride(from: 0, to: a.count, by: 13) { XCTAssertEqual(a.pixels[i], b.pixels[i]) }
    }

    func testRepairsHotPixelsButKeepsSmallLamps() {
        let image = StackImage(width: 40, height: 40)
        for i in 0..<image.count { image.pixels[i] = SIMD4(0.01, 0.01, 0.01, 0) }
        image.pixels[12 * 40 + 12].x = 0.3
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            image.pixels[(12 + dy) * 40 + 12 + dx].x = 0.2
            image.pixels[(12 + 2 * dy) * 40 + 12 + 2 * dx].x = 0.035
        }
        for y in 20...32 {
            for x in 20...32 {
                let d = Float((x - 26) * (x - 26) + (y - 26) * (y - 26))
                image.pixels[y * 40 + x] += SIMD4(repeating: Float16(0.3 * exp(-d / 3)))
            }
        }
        // A small bright stone.
        for y in 7...9 { for x in 29...31 { image.pixels[y * 40 + x] = SIMD4(0.02, 0.02, 0.02, 0) } }
        let lamp = image.pixels[26 * 40 + 26]
        StackHotPixels.repair(image, exceptSky: nil)
        for y in 10...14 { for x in 10...14 { XCTAssertEqual(image.value(x, y).x, 0.01, accuracy: 0.0005, "\(x), \(y)") } }
        XCTAssertEqual(image.pixels[26 * 40 + 26], lamp)
        for y in 7...9 { for x in 29...31 { XCTAssertEqual(image.value(x, y).x, 0.02, accuracy: 0.0001) } }
        // Where the stars were aligned, small points are stars.
        image.pixels[12 * 40 + 12].x = 0.3
        StackHotPixels.repair(image, exceptSky: StackPlane(width: 1, height: 1, pixels: [1]))
        XCTAssertEqual(image.value(12, 12).x, 0.3, accuracy: 0.001)
    }

    func testTrailsJoinStarsAndDrawNothingForNoiseSatellitesAndHotPixels() throws {
        let line = NightScene.Line(frame: 2, from: SIMD2(15, 20), to: SIMD2(465, 130), light: 0.3)
        let scene = NightScene(width: 480, height: 320, frames: 5, seconds: 90, starCount: 1100, lines: [line], hotPixelCount: 40)
        let w = scene.width, h = scene.height
        let sky = StackPlane(width: w, height: h, pixels: (0..<w * h).map { scene.isGround($0 % w, $0 / w) ? 0 : 1 })
        let ways = try (0..<4).map { try matched(scene, $0, $0 + 1) }
        func way(_ i: Int, _ j: Int) -> StackTransform {
            let there = (min(i, j)..<max(i, j)).reduce(StackTransform.identity(width: w, height: h)) { $0.followed(by: ways[$1]) }
            return i < j ? there : there.inverse
        }
        func lines(stars: Bool) -> StackImage {
            var images = (0..<5).map { scene.render($0, stars: stars) }
            let mean = StackAccumulator(width: w, height: h, cleans: true)
            for image in images { mean.add(image, grid: nil) }
            let hot = StackHotPixels.repair(mean.result(), exceptSky: nil)
            XCTAssertGreaterThan(hot.count, 10)
            for image in images { StackHotPixels.subtract(hot, from: image) }
            let trails = StarTrails(width: w, height: h, sky: sky)
            for i in 0..<5 {
                let near = i == 0 ? [1, 2] : i == 4 ? [3, 2] : [i - 1, i + 1]
                trails.add(
                    images[i], neighbors: near.map { (images[$0], StackWarpGrid(way(i, $0), width: w, height: h)) },
                    next: i < 4 ? way(i + 1, i) : nil
                )
            }
            images = []
            let result = StackImage(width: w, height: h)
            trails.draw(on: result)
            return result
        }
        let empty = lines(stars: false)
        XCTAssertLessThan((0..<w * h).filter { empty.pixels[$0].y > 0.002 }.count, w * h / 200)
        let drawn = lines(stars: true)
        for i in 0..<w * h where sky.pixels[i] == 0 { XCTAssertEqual(drawn.pixels[i], .zero) }
        // A bright star is there all the time, also between the frames.
        var looked = 0
        for star in scene.stars where star.color.y > 0.3 {
            let points = (0...160).compactMap { scene.project(scene.turn(0.1 + Double($0) / 160 * 4.7).act(star.direction)) }
            guard points.count == 161, points.allSatisfy({ $0.x > 10 && $0.x < 470 && $0.y > 10 && $0.y < 145 }) else { continue }
            looked += 1
            for point in points { XCTAssertGreaterThan(drawn.sample(Float(point.x), Float(point.y))?.y ?? 0, 0.02) }
        }
        XCTAssertGreaterThan(looked, 2)
    }

    func testFindsTreesThatTheSkyModelMissed() throws {
        let scene = scene(frames: 8)
        let finder = StackGroundFinder(width: 360, height: 240, sky: StackPlane(width: 1, height: 1, pixels: [1]))
        for frame in 0..<8 {
            var way = StackTransform.identity(width: 720, height: 480)
            if frame != 4 { way = try matched(scene, frame, 4).inverse }
            finder.add(scene.render(frame).halfSizeLight(), transform: way)
        }
        let found = finder.refined()
        var trees = 0, seen = 0, open = 0, wrong = 0
        for y in 20..<220 {
            for x in 4..<350 {
                let isGround = found.pixels[y * 360 + x] < 0.5
                if scene.isTree(2 * x, 2 * y), scene.isTree(2 * x + 1, 2 * y + 1) { trees += 1; seen += isGround ? 1 : 0 }
                if y < 120 { open += 1; wrong += isGround ? 1 : 0 }
            }
        }
        XCTAssertGreaterThan(Double(seen) / Double(trees), 0.7)
        XCTAssertLessThan(Double(wrong) / Double(open), 0.01)
    }

    private static let ridgeModel = StackPlane(
        width: 160, height: 120, pixels: [Float](repeating: 1, count: 160 * 100) + [Float](repeating: 0, count: 160 * 20)
    )
    private static let sinkingStars: [SIMD2<Double>] = (0..<12).map { index in
        let x = 12 + index * 12, y = 45 + index % 3 * 15
        return SIMD2(Double(x), Double(y))
    }

    /// Twenty frames of a sky over a dark ridge at row 100, all at half the
    /// size. The stars sink by four pixels per frame and twinkle.
    private func sinkingSky(_ body: (Int, StackPlane, StackTransform) -> Void) {
        let w = 160, h = 120
        var random = TrialRandom(state: 5)
        for frame in 0..<20 {
            let sunk = Double(frame - 10) * 4
            var pixels = [Float](repeating: 0, count: w * h)
            for i in pixels.indices {
                let calm: Float = i / w >= 100 ? 0.001 : 0.03
                pixels[i] = calm + 0.002 * random.gaussians().x
            }
            for star in Self.sinkingStars {
                let light: Float = 0.6 * (1 + 0.15 * random.gaussians().x)
                let column = Int(star.x), row = Int(star.y + sunk)
                for y in row - 5...row + 5 where y >= 0 && y < 100 {
                    for x in column - 5...column + 5 {
                        let far = Float((x - column) * (x - column) + (y - row) * (y - row))
                        pixels[y * w + x] += light * exp(-far / 2)
                    }
                }
            }
            var way = StackTransform.identity(width: 2 * w, height: 2 * h)
            way.projection.columns.2.y = 2 * sunk / way.scale
            body(frame, StackPlane(width: w, height: h, pixels: pixels), way)
        }
    }

    /// A bright star is brighter in one frame than in the next, and the sky next
    /// to the ridge comes from behind it. Neither belongs to the ground.
    func testTwinklingStarsAndTheSkyNextToTheRidgeAreNoGround() {
        let finder = StackGroundFinder(width: 160, height: 120, sky: Self.ridgeModel)
        sinkingSky { finder.add($1, transform: $2) }
        let found = finder.refined()
        for star in Self.sinkingStars { XCTAssertGreaterThan(found.pixels[Int(star.y) * 160 + Int(star.x)], 0.9, "star at \(star)") }
        for y in 60..<100 { XCTAssertGreaterThan(found.pixels[y * 160 + 6], 0.9, "row \(y)") }
    }

    /// The model may be wrong by many pixels in a dark photo.
    func testTheBorderOfTheSkyGoesToTheRealRidge() {
        let w = 600, h = 400
        func ridge(_ x: Int) -> Int { 300 + Int(5 * sin(Double(x) / 40)) - (x > 350 ? 25 : 0) }
        func light(ground: Float) -> StackPlane {
            var random = TrialRandom(state: 3)
            var pixels = [Float](repeating: 0, count: w * h)
            for i in pixels.indices {
                let sky: Float = 0.02 + 0.01 * Float(i % w) / Float(w)
                pixels[i] = (i / w > ridge(i % w) ? ground : sky) + 0.002 * random.gaussians().x
            }
            return StackPlane(width: w, height: h, pixels: pixels)
        }
        // Plain steps, up to nine pixels off, at a quarter of the size.
        var pixels = [Float](repeating: 1, count: 150 * 100)
        for i in pixels.indices where i / 150 > (i % 150 > 86 ? 68 : 75) { pixels[i] = 0 }
        let model = StackPlane(width: 150, height: 100, pixels: pixels)
        for ground: Float in [0.001, 0.12] {
            let found = StackSkyBorder.snapped(model, to: light(ground: ground))
            var wrong = 0
            for x in 0..<w {
                for y in 0..<h where abs(y - ridge(x)) > 2 {
                    if (found.pixels[y * w + x] > 0.5) != (y < ridge(x)) { wrong += 1 }
                }
            }
            XCTAssertLessThan(wrong, 60, "ground \(ground)")
        }
        // Nobody can see a border here, so the one of the model stays.
        let same = StackSkyBorder.snapped(model, to: light(ground: 0.025))
        XCTAssertEqual(same.pixels[200 * w + 100], 1)
        XCTAssertEqual(same.pixels[350 * w + 100], 0)
        XCTAssertEqual(same.pixels[297 * w + 100], 1)
        XCTAssertEqual(same.pixels[320 * w + 100], 0)
    }

    /// A car lights the sky in some photos. Where they end must not be a line.
    func testAPhotoThatEndsInsideThePictureLeavesNoEdge() {
        let stack = StackAccumulator(width: 700, height: 200, cleans: true)
        for frame in 0..<12 {
            let image = StackImage(width: 700, height: 200)
            let light: Float16 = frame > 7 ? 0.06 : 0.03
            for i in 0..<image.count { image.pixels[i] = SIMD4(light, light, light, 0) }
            var way = StackTransform.identity(width: 700, height: 200)
            way.projection.columns.2.y = Double(frame > 7 ? 60 : 0) / way.scale
            stack.add(image, grid: frame == 0 ? nil : StackWarpGrid(way, width: 700, height: 200))
        }
        let result = stack.result()
        let rows = (0..<200).map { y in (0..<700).map { result.value($0, y).y }.reduce(0, +) / 700 }
        XCTAssertEqual(rows[20], 0.04, accuracy: 0.0005)
        XCTAssertEqual(rows[180], 0.03, accuracy: 0.0005)
        for (a, b) in zip(rows, rows.dropFirst()) { XCTAssertLessThan(abs(a - b), 0.0035) }
    }

    func testSkyNextToTheRidgeStaysAsBrightAsItIs() {
        let stack = StackAccumulator(width: 320, height: 240, cleans: true, sky: Self.ridgeModel)
        sinkingSky { frame, plane, way in
            let image = StackImage(width: 320, height: 240)
            for i in 0..<320 * 240 {
                let light = Float16(plane.pixels[i / 640 * 160 + i % 320 / 2])
                image.pixels[i] = SIMD4(repeating: light)
            }
            stack.add(image, grid: frame == 10 ? nil : StackWarpGrid(way, width: 320, height: 240))
        }
        let result = stack.result()
        for y in stride(from: 100, to: 200, by: 9) {
            let light = (0..<12).map { result.value($0, y).y }.reduce(0, +) / 12
            XCTAssertEqual(light, 0.03, accuracy: 0.0015, "row \(y)")
        }
        XCTAssertEqual(result.value(6, 210).y, 0.001, accuracy: 0.002)
    }
}
