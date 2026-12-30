import XCTest
import simd
@testable import LumaHarborStackTrial
@testable import RawProcessingCore

/// A clean sky from made-up stacks, with every value known.
final class CleanSkyTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CleanSky-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: - A made-up stack

    /// Everything is in values of the file above black.
    private struct Sky {
        struct Star {
            var place: SIMD2<Float>
            var light: Float
            /// The part of it that the lens spreads far around.
            var glow: Float = 0
        }

        // As small as the work allows, because it is slow without optimisation.
        var width = 576
        var height = 384
        var air = SIMD3<Float>(300, 340, 290)
        /// How much brighter the right end and the lower end are.
        var slope = SIMD2<Float>(110, 60)
        /// The middle of the Milky Way, with dark clouds in it.
        var band: Float = 130
        var noise: Float = 9
        /// How much of the noise there is more in the corners.
        var corners: Float = 0.4
        var aurora: Float = 0
        /// A band of yellow light above the horizon. Below it the air swallows
        /// the blue light.
        var haze: Float = 0
        /// The light of the ground, `nil` without one.
        var ground: Float?
        var groundColor = SIMD3<Float>(1.05, 1, 0.9)
        /// How far down the ridge is.
        var horizon: Float = 0.84
        /// A blue lamp on the ground.
        var lamp: SIMD2<Float>?
        /// A lit wall on the ground.
        var wall: SIMD2<Float>?
        /// A dark hut on the ridge, from its middle.
        var hut: Float?
        var hotPoints = 0
        /// All light is this many times as strong, and the noise too.
        var exposure: Float = 1
        /// The colours as another camera gives them.
        var tint = SIMD3<Float>(1, 1, 1)
        var stars: [Star] = []

        func ridge(_ x: Int) -> Float {
            let t = Float(x) / Float(width)
            return Float(height) * (horizon + 0.03 * sin(t * 9 + 1) + 0.012 * sin(t * 31))
        }

        /// From 0 to 1, along a line through the whole picture.
        func milkyWay(_ x: Float, _ y: Float) -> Float {
            let long = Float(max(width, height)), u = (x - Float(width) / 2) / long, v = (y - Float(height) * 0.42) / long
            let across = u * 0.45 + v * 0.893, along = u * 0.893 - v * 0.45
            // From the middle of a dark cloud to the next bright one it is 82 pixels.
            let clouds = 0.5 + 0.5 * sin(along * 22 + 3 * across)
            return exp(-across * across / 0.0085) * (0.55 + 0.45 * clouds)
        }

        func light(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let u = Float(x) / Float(width), v = Float(y) / Float(height)
            if let ground, Float(y) > ridge(x) {
                let own = groundColor * ground * (1 + 0.25 * sin(Float(x) / 21) * sin(Float(y) / 13))
                if let lamp, hypot(Float(x) - lamp.x, Float(y) - lamp.y) < 8 { return SIMD3(3000, 5000, 9000) }
                if let wall, abs(Float(x) - wall.x) < 48, abs(Float(y) - wall.y) < 24 { return SIMD3(1800, 1200, 400) }
                return own
            }
            if let hut, abs(Float(x) - hut) < 45, Float(y) > ridge(x) - 40 { return SIMD3(repeating: 25) }
            var result = air * (1 + (slope.x * u + slope.y * v) / 340) + SIMD3(1.05, 1, 0.95) * band * milkyWay(Float(x), Float(y))
            if haze > 0 {
                let above = (v - 0.62) / 0.15, below = cleanSkyStep(v, 0.62, 0.84)
                result += SIMD3(0.95, 1, 0.3) * haze * exp(-above * above) - SIMD3(0.1, 0.12, 0.4) * air * below
            }
            if aurora > 0 {
                let place = (u - 0.86) * 0.8 + (v - 0.7) * 0.6, strength = aurora * exp(-place * place / 0.03)
                result += SIMD3(0.12, 1, 0.45) * strength
            }
            return result
        }

        func image() -> StackImage {
            let image = StackImage(width: width, height: height)
            var random = TrialRandom(state: 5)
            var fixed = [SIMD4<Float>](repeating: .zero, count: width * height)
            for y in 0..<height {
                for x in 0..<width {
                    let u = Float(x) / Float(width) * 2 - 1, v = Float(y) / Float(height) * 2 - 1, isGround = ground != nil && Float(y) > ridge(x)
                    let grain = random.gaussians() * noise * (1 + corners * (u * u + v * v) / 2) * (isGround ? 0.5 : 1)
                    fixed[y * width + x] = SIMD4(light(x, y), 0) + grain
                }
            }
            for star in stars {
                let reach = star.glow > 0 ? 40 : 8
                for y in max(0, Int(star.place.y) - reach)...min(height - 1, Int(star.place.y) + reach) {
                    for x in max(0, Int(star.place.x) - reach)...min(width - 1, Int(star.place.x) + reach) {
                        if ground != nil, Float(y) > ridge(x) { continue }
                        let dx = Float(x) - star.place.x, dy = Float(y) - star.place.y
                        let far = dx * dx + dy * dy
                        fixed[y * width + x] += SIMD4(repeating: star.light * (exp(-far / 4.5) + star.glow * exp(-far.squareRoot() / 6)))
                    }
                }
            }
            for _ in 0..<hotPoints {
                let x = Int(random.uniform(0, Double(width))), top = Int(ridge(x)) + 14
                guard top < height - 2 else { continue }
                fixed[Int(random.uniform(Double(top), Double(height))) * width + x].z += 900
            }
            for i in fixed.indices {
                let value = fixed[i] * SIMD4(tint, 1) * exposure / 31743.5
                image.pixels[i] = narrow(SIMD4(value.x, value.y, value.z, 1))
            }
            return image
        }

        /// Many faint ones, and a few of every other light.
        static func crowd(_ width: Int, _ height: Int) -> [Star] {
            var random = TrialRandom(state: 11)
            var result: [Star] = []
            // On a grid, so that no two bright ones touch.
            for row in 0..<height / 48 {
                for column in 0..<width / 48 {
                    let place = SIMD2(Float(column * 48 + 24) + Float(random.uniform(-6, 6)), Float(row * 48 + 24) + Float(random.uniform(-6, 6)))
                    result.append(Star(place: place, light: [40, 120, 500, 1800, 6000][(row * 5 + column * 2) % 5]))
                }
            }
            for _ in 0..<width * height / 700 {
                result.append(Star(place: SIMD2(Float(random.uniform(0, Double(width))), Float(random.uniform(0, Double(height)))), light: Float(random.uniform(8, 30))))
            }
            return result
        }
    }

    private struct Reader: StackFrameReading {
        var horizon: StackPlane?
        var problem: (any Error)?
        func metadata(of url: URL) throws -> RawMetadata { throw RawDecodingError.corruptedFile(path: url.path) }
        func isStacked(_ url: URL) -> Bool { true }
        func frame(at url: URL, halfSize: Bool) throws -> StackImage { throw RawDecodingError.corruptedFile(path: url.path) }
        func origin(of url: URL) throws -> LinearDNG.Origin { throw RawDecodingError.corruptedFile(path: url.path) }
        func sky(in url: URL) async throws -> StackPlane? {
            if let problem { throw problem }
            return horizon
        }
    }

    /// Small parts, so that several cores have something to do.
    private func clean(_ reader: Reader = Reader(), freeBytes: Int64 = 1 << 40) -> CleanSky {
        CleanSky(reader: reader, freeBytes: { _ in freeBytes }, sizes: CleanSkyPainter.PartSizes(look: 128, clouds: 96, finish: 192))
    }

    private let origin = LinearDNG.Origin(
        metadata: RawMetadata(
            pixelWidth: 576, pixelHeight: 384, captureDate: Date(timeIntervalSince1970: 1_800_000_000), cameraMake: "SONY", cameraModel: "ILCE-7M4",
            lensModel: "20mm F1.8", isoSpeed: 3200, shutterSpeed: 20, aperture: 1.8, focalLengthMillimeters: 20
        ),
        white: SIMD2(0.38, 0.38), baselineExposure: 0.4, shadowBias: 3
    )

    private func stack(_ sky: Sky, _ name: String = "stack", kind: LinearDNG.Kind = .stars) throws -> URL {
        let url = folder.appendingPathComponent(name + ".dng")
        try LinearDNG.write(sky.image(), origin: origin, frameCount: 25, kind: kind, to: url)
        return url
    }

    /// The pixels of a file, above black.
    private struct Picture {
        let width: Int
        let height: Int
        let values: [UInt16]

        init(_ url: URL) throws {
            let file = try StackedFile(url), (w, h) = (file.layout.width, file.layout.height)
            var values = [UInt16](repeating: 0, count: 3 * w * h)
            XCTAssertTrue(values.withUnsafeMutableBufferPointer { file.read(x: 0, y: 0, width: w, height: h, into: $0.baseAddress!) })
            (width, height, self.values) = (w, h, values)
        }

        subscript(x: Int, y: Int) -> SIMD3<Float> {
            let i = 3 * (y * width + x)
            return SIMD3(Float(values[i]), Float(values[i + 1]), Float(values[i + 2])) - LinearDNG.black
        }

        func light(_ x: Int, _ y: Int) -> Float { simd_dot(self[x, y], SIMD3(0.25, 0.5, 0.25)) }

        /// The middle value of each colour in a square around a place.
        func middle(_ x: Int, _ y: Int, _ radius: Int = 12) -> SIMD3<Float> {
            var colors: [[Float]] = [[], [], []]
            for v in max(0, y - radius)...min(height - 1, y + radius) {
                for u in max(0, x - radius)...min(width - 1, x + radius) { for k in 0..<3 { colors[k].append(self[u, v][k]) } }
            }
            return SIMD3(stackMedian(colors[0]), stackMedian(colors[1]), stackMedian(colors[2]))
        }

        /// The light of a star above its surroundings.
        func star(_ star: Sky.Star) -> Float {
            let x = Int(star.place.x.rounded()), y = Int(star.place.y.rounded()), sky = simd_dot(middle(x, y, 9), SIMD3(0.25, 0.5, 0.25))
            var sum: Float = 0
            for v in y - 5...y + 5 { for u in x - 5...x + 5 { sum += light(u, v) - sky } }
            return sum
        }

        /// How wide a star is, as the mean distance of its light from the middle.
        func size(_ star: Sky.Star) -> Float {
            let x = Int(star.place.x.rounded()), y = Int(star.place.y.rounded()), sky = simd_dot(middle(x, y, 9), SIMD3(0.25, 0.5, 0.25))
            var sum: Float = 0, far: Float = 0
            let top = light(x, y) - sky
            for v in y - 6...y + 6 {
                for u in x - 6...x + 6 where light(u, v) - sky > 0.15 * top {
                    sum += light(u, v) - sky
                    far += (light(u, v) - sky) * simd_length_squared(SIMD2(Float(u), Float(v)) - star.place)
                }
            }
            return (far / sum / 2).squareRoot()
        }
    }

    private func cleaned(_ stack: URL, _ options: CleanSkyOptions = CleanSkyOptions(), horizon: StackPlane? = nil) async throws -> (Picture, PhotoAdjustments) {
        let done = try await clean(Reader(horizon: horizon)).clean(stack, options: options, in: folder, name: "clean")
        return (try Picture(done.url), done.adjustments)
    }

    /// Places without Milky Way, ground and aurora, over the whole picture.
    private func open(_ sky: Sky) -> [SIMD2<Int>] {
        var result: [SIMD2<Int>] = []
        for y in stride(from: 12, to: sky.height, by: 12) {
            for x in stride(from: 12, to: sky.width, by: 12) where sky.milkyWay(Float(x), Float(y)) < 0.01 {
                if sky.ground != nil, Float(y) > sky.ridge(x) - 30 { continue }
                result.append(SIMD2(x, y))
            }
        }
        return result
    }

    private func spread(_ values: [Float]) -> Float {
        let middle = values.reduce(0, +) / Float(values.count)
        return (values.reduce(0) { $0 + ($1 - middle) * ($1 - middle) } / Float(values.count)).squareRoot()
    }

    // MARK: - Light of the air

    /// The colours of the camera must not matter, because the white balance
    /// from the stars comes later.
    func testTheLightOfTheAirGoesAndTheMilkyWayStays() async throws {
        for tint in [SIMD3<Float>(1, 1, 1), SIMD3(0.9, 1, 1.7)] {
            var sky = Sky()
            sky.tint = tint
            sky.stars = Sky.crowd(sky.width, sky.height)
            let (picture, adjustments) = try await cleaned(try stack(sky, "tint\(tint.z)")), places = open(sky)
            XCTAssertGreaterThan(places.count, 200)
            let dark = places.map { picture.middle($0.x, $0.y) - 110 }, middle = (0..<3).map { k in stackMedian(dark.map { $0[k] }) }
            // The Milky Way is `band` bright: at most a twentieth is left, in every colour.
            XCTAssertLessThan(middle.max()! - middle.min()!, 0.05 * sky.band, "\(middle)")
            for color in middle { XCTAssertLessThan(abs(color), 0.08 * sky.band, "\(middle)") }
            // Nothing is left of the slope: it was 170 from corner to corner.
            let lights = dark.map { simd_dot($0, SIMD3(0.25, 0.5, 0.25)) }
            XCTAssertLessThan(spread(lights), 9)
            XCTAssertEqual(picture.values.filter { $0 == 0 }.count, 0)

            // Dark clouds keep their contrast to the bright ones beside them.
            let clouds = (-3...2).map { k -> (was: Float, now: Float) in
                let along = (Float(k) + 0.5) * .pi / 22
                let x = Int(288 + 0.893 * along * 576), y = Int(0.42 * 384 - 0.45 * along * 576)
                return (sky.band * sky.milkyWay(Float(x), Float(y)), simd_dot(picture.middle(x, y, 4) / tint, SIMD3(0.25, 0.5, 0.25)))
            }
            for (one, next) in zip(clouds, clouds.dropFirst()) {
                XCTAssertGreaterThan(abs(one.was - next.was), 40)
                XCTAssertGreaterThan((one.now - next.now) / (one.was - next.was), 0.9, "\(clouds)")
                XCTAssertLessThan((one.now - next.now) / (one.was - next.was), 1.7, "\(clouds)")
            }
            XCTAssertGreaterThan(adjustments.exposure, 3.8)
            XCTAssertLessThan(adjustments.exposure, 4.6)
        }
    }

    /// Close to the horizon there is more light, and below it less, above all
    /// less blue. That once stayed as brown and black bands, because it is
    /// greener than the rest of the sky and was taken for an aurora.
    func testTheBandsAboveTheHorizonGo() async throws {
        var sky = Sky()
        (sky.haze, sky.ground) = (150, 20)
        let (picture, _) = try await cleaned(try stack(sky))
        var clear = sky
        clear.haze = 0
        let (wanted, _) = try await cleaned(try stack(clear, "clear"))
        var bands: [String] = [], places = 0
        for y in stride(from: 12, to: 318, by: 18) {
            for x in stride(from: 12, to: sky.width - 12, by: 24) where Float(y) < sky.ridge(x) - 16 {
                let left = picture.middle(x, y) - wanted.middle(x, y)
                places += 1
                // It was 150, and its colours more than 50 apart.
                if abs(left.y) > 0.4 * sky.band || left.max() - left.min() > 0.15 * sky.band { bands.append("\(x), \(y): \(left)") }
            }
        }
        XCTAssertGreaterThan(places, 200)
        XCTAssertEqual(bands, [])
    }

    func testTheUserCanKeepTheLightOfTheAir() async throws {
        let sky = Sky(), url = try stack(sky)
        let (all, _) = try await cleaned(url, CleanSkyOptions(skyLight: 0)), (half, _) = try await cleaned(url, CleanSkyOptions(skyLight: 0.5))
        for (picture, share) in [(all, Float(1)), (half, 0.5)] {
            let light = picture.middle(30, 350).y - 110, there = sky.light(30, 350).y
            XCTAssertEqual(light, there * share, accuracy: 0.08 * there)
        }
    }

    func testAnAuroraKeepsItsColour() async throws {
        var sky = Sky()
        sky.aurora = 900
        sky.stars = Sky.crowd(sky.width, sky.height)
        let (picture, _) = try await cleaned(try stack(sky)), light = picture.middle(sky.width * 86 / 100, sky.height * 7 / 10) - 110
        XCTAssertGreaterThan(light.y, 450)
        XCTAssertGreaterThan(light.y, 1.5 * light.x)
        XCTAssertGreaterThan(light.x, 100, "red has not been pushed out of range")
        XCTAssertGreaterThan(light.z, 100)
        // Where it is dim, the picture has to be made much brighter, and a low
        // colour would end at 0 there.
        var dim = 0
        for y in stride(from: 12, to: sky.height, by: 6) {
            for x in stride(from: sky.width / 2, to: sky.width, by: 6) {
                let color = picture.middle(x, y, 4)
                guard color.y > 130, color.y < 170, color.y > color.x + 20 else { continue }
                dim += 1
                XCTAssertGreaterThan(min(color.x, color.z), 0.7 * color.y, "\(color)")
            }
        }
        XCTAssertGreaterThan(dim, 50)
        // It is no light to be taken away, so the dark side stays as dark as before.
        let dark = open(sky).filter { $0.x < sky.width / 3 }.map { picture.middle($0.x, $0.y) - 110 }
        for k in 0..<3 { XCTAssertLessThan(abs(stackMedian(dark.map { $0[k] })), 0.08 * sky.band) }
    }

    /// The colour of a star is its own, not that of the light around it.
    func testAWhiteStarInAnAuroraStaysWhite() async throws {
        var sky = Sky()
        (sky.aurora, sky.band) = (700, 60)
        let places: [SIMD2<Float>] = [SIMD2(440, 230), SIMD2(500, 200), SIMD2(470, 300), SIMD2(540, 150)]
        sky.stars = places.map { Sky.Star(place: $0, light: 900) }
        let (picture, _) = try await cleaned(try stack(sky))
        for star in sky.stars {
            let x = Int(star.place.x), y = Int(star.place.y), around = picture.middle(x + 12, y, 3) + picture.middle(x - 12, y, 3)
            let own = picture.middle(x, y, 1) - around / 2
            XCTAssertGreaterThan(own.y, 100)
            XCTAssertEqual(own.x / own.y, 1, accuracy: 0.2)
            XCTAssertEqual(own.z / own.y, 1, accuracy: 0.2)
        }
    }

    /// Without a Milky Way nothing may be invented, and the noise must not be
    /// brightened as if the photos were too dark.
    func testASkyWithoutAMilkyWayStaysEven() async throws {
        var sky = Sky()
        (sky.band, sky.slope) = (0, .zero)
        let (picture, _) = try await cleaned(try stack(sky))
        for y in stride(from: 12, to: sky.height, by: 24) {
            for x in stride(from: 12, to: sky.width, by: 24) { XCTAssertLessThan(abs(picture.middle(x, y).y - 110), 12) }
        }
        var spread: Float = 0, count: Float = 0
        for y in stride(from: 12, to: sky.height, by: 3) {
            for x in stride(from: 12, to: sky.width, by: 3) { (spread, count) = (spread + abs(picture[x, y].y - 110), count + 1) }
        }
        XCTAssertLessThan(spread / count, 3)
    }

    // MARK: - Noise and stars

    func testTheNoiseGoesAndTheBrightStarsStay() async throws {
        var sky = Sky()
        sky.stars = Sky.crowd(sky.width, sky.height)
        let url = try stack(sky), before = try Picture(url)
        var kept: [Double: [Float: Float]] = [:]
        for slider in [0, 0.5, 1] {
            let (after, _) = try await cleaned(url, CleanSkyOptions(faintStars: slider))
            for light in [40, 120, 500, 1800, 6000] as [Float] {
                let stars = sky.stars.filter { $0.light == light && $0.place.x > 30 && $0.place.y > 30 && $0.place.x < 546 && $0.place.y < 354 }
                XCTAssertGreaterThan(stars.count, 8)
                let shares = stars.map { after.star($0) / before.star($0) }
                kept[slider, default: [:]][light] = stackMedian(shares)
                guard light >= 500 else { continue }
                // Every one is still there, and no wider.
                XCTAssertEqual(stars.filter { after.star($0) > 60 }.count, stars.count, "\(light) at \(slider)")
                XCTAssertEqual(stackMedian(stars.map { after.size($0) / before.size($0) }), 1, accuracy: 0.1, "\(light) at \(slider)")
            }
            // Pixels without stars: colours and brightness.
            var colors: [[Float]] = [[], []], lights: [[Float]] = [[], []]
            for (k, picture) in [before, after].enumerated() {
                for y in stride(from: 48, to: 360, by: 24) {
                    for x in stride(from: 48, to: 550, by: 24) {
                        for i in 0..<8 {
                            let a = picture[x + i, y], b = picture[x + i, y + 2]
                            colors[k].append(abs(a.x - a.y - b.x + b.y))
                            lights[k].append(abs(simd_dot(a - b, SIMD3(0.25, 0.5, 0.25))))
                        }
                    }
                }
            }
            XCTAssertLessThan(stackMedian(colors[1]), 0.3 * stackMedian(colors[0]), "\(slider)")
            XCTAssertLessThan(stackMedian(lights[1]), 0.6 * stackMedian(lights[0]), "\(slider)")
        }
        // Faint stars follow the slider, and bright ones only lose what the photo could not show.
        for light in [40, 120] as [Float] {
            XCTAssertLessThan(kept[0]![light]!, kept[0.5]![light]! - 0.02, "\(kept)")
            XCTAssertLessThan(kept[0.5]![light]!, kept[1]![light]! - 0.1, "\(kept)")
        }
        XCTAssertGreaterThan(kept[1]![120]!, 0.8, "\(kept)")
        XCTAssertLessThan(kept[0.5]![6000]!, kept[0.5]![500]!, "\(kept)")
    }

    /// Three photos have three times the noise of a long series. What stays of
    /// it must not grow with it, and the stars must not get lost in it.
    func testFewPhotosLeaveNoMoreNoiseThanManyDo() async throws {
        var left: [Float] = [], sky = Sky()
        sky.stars = Sky.crowd(sky.width, sky.height)
        let calm = try Picture(try stack(sky, "calm"))
        // As strong as in real stacks of 23 and of 3 photos.
        for noise in [50, 125] as [Float] {
            sky.noise = noise
            let url = try stack(sky, "stack-\(Int(noise))"), before = try Picture(url), (after, _) = try await cleaned(url)
            var lights: [[Float]] = [[], []]
            for (k, picture) in [before, after].enumerated() {
                for y in stride(from: 48, to: 360, by: 12) {
                    for x in stride(from: 48, to: 550, by: 12) {
                        for i in 0..<8 { lights[k].append(abs(picture.light(x + i, y) - picture.light(x + i, y + 2))) }
                    }
                }
            }
            left.append(stackMedian(lights[1]))
            XCTAssertLessThan(stackMedian(lights[1]), 0.6 * stackMedian(lights[0]), "\(noise)")
            for light in [1800, 6000] as [Float] {
                let stars = sky.stars.filter { $0.light == light && $0.place.x > 30 && $0.place.y > 30 && $0.place.x < 546 && $0.place.y < 354 }
                XCTAssertGreaterThan(stars.count, 8)
                XCTAssertEqual(stars.filter { after.star($0) > 60 }.count, stars.count, "\(light) with \(noise)")
                XCTAssertEqual(stackMedian(stars.map { after.size($0) / calm.size($0) }), 1, accuracy: 0.1, "\(light) with \(noise)")
            }
        }
        XCTAssertLessThan(left[1], 1.2 * left[0], "\(left)")
    }

    func testNoDarkRingAroundABrightStar() async throws {
        var sky = Sky()
        sky.stars = [Sky.Star(place: SIMD2(150, 150), light: 60000, glow: 0.016), Sky.Star(place: SIMD2(400, 210), light: 30000, glow: 0.01)]
        let (picture, _) = try await cleaned(try stack(sky))
        for star in sky.stars {
            func ring(_ radius: Float) -> Float {
                stackMedian((0..<72).map { i in
                    let angle = Float(i) / 72 * 2 * .pi
                    return picture.light(Int((star.place.x + radius * cos(angle)).rounded()), Int((star.place.y + radius * sin(angle)).rounded()))
                })
            }
            // The light falls all the way. Where it rises again, the place before looks like a ring.
            let far = ring(45)
            var lowest = Float.infinity
            for radius in 5...40 {
                let light = ring(Float(radius))
                lowest = min(lowest, light)
                XCTAssertGreaterThan(light, far - 14, "\(radius) pixels from the star")
                XCTAssertLessThan(light - lowest, 11, "\(radius) pixels from the star")
            }
        }
    }

    // MARK: - Brightness of the stars

    /// Only the stars change: at 1 not a single byte, and below that neither
    /// the clouds nor the sky nor an aurora, and no star gets a dark ring.
    func testTheBrightnessOfTheStarsChangesNothingElse() async throws {
        var sky = Sky()
        sky.aurora = 900
        sky.stars = Sky.crowd(sky.width, sky.height)
        let url = try stack(sky), cleaner = clean()
        let plain = try await cleaner.clean(url, options: CleanSkyOptions(faintStars: 0.3), in: folder, name: "plain")
        let all = try await cleaner.clean(url, options: CleanSkyOptions(faintStars: 0.3, starLight: 1), in: folder, name: "all")
        let some = try await cleaner.clean(url, options: CleanSkyOptions(faintStars: 0.3, starLight: 0.4), in: folder, name: "some")
        XCTAssertEqual(try Data(contentsOf: plain.url), try Data(contentsOf: all.url))
        XCTAssertEqual(all.adjustments, some.adjustments)
        XCTAssertTrue(all.hasAurora)
        let before = try Picture(all.url), after = try Picture(some.url)

        let bright = sky.stars.filter { $0.light >= 500 && $0.place.x > 30 && $0.place.y > 30 && $0.place.x < 546 && $0.place.y < 354 }
        XCTAssertGreaterThan(bright.count, 20)
        for star in bright {
            // The noise beside a star, which stays, counts as well.
            XCTAssertEqual(after.star(star) / before.star(star), 0.4, accuracy: 0.1)
            // In the light of a small one the noise beside it counts as well.
            if star.light > 1000 { XCTAssertEqual(after.size(star) / before.size(star), 1, accuracy: 0.1) }
        }
        let light = (before: bright.map(before.star).reduce(0, +), after: bright.map(after.star).reduce(0, +))
        XCTAssertEqual(light.after / light.before, 0.4, accuracy: 0.02)
        // Nothing gets brighter. Away from the stars only a few specks of noise
        // that look like faint stars get darker.
        var free = 0, changed = 0
        for y in 0..<sky.height {
            for x in 0..<sky.width {
                let change = after[x, y] - before[x, y]
                XCTAssertLessThanOrEqual(change.max(), 1)
                guard !sky.stars.contains(where: { simd_distance($0.place, SIMD2(Float(x), Float(y))) < 12 }) else { continue }
                free += 1
                if change.min() < -2 { changed += 1 }
                XCTAssertGreaterThan(change.min(), -14, "\(x), \(y)")
            }
        }
        XCTAssertLessThan(changed * 20, free)
        XCTAssertGreaterThan(free, 5000)
    }

    func testNoDarkRingAroundADimmedStar() async throws {
        var sky = Sky()
        sky.stars = [Sky.Star(place: SIMD2(150, 150), light: 60000, glow: 0.016), Sky.Star(place: SIMD2(400, 210), light: 30000, glow: 0.01)]
        let url = try stack(sky)
        for light in [0.1, 0.4] {
            let (picture, _) = try await cleaned(url, CleanSkyOptions(faintStars: 0.05, starLight: light))
            for star in sky.stars {
                func ring(_ radius: Float) -> Float {
                    stackMedian((0..<72).map { i in
                        let angle = Float(i) / 72 * 2 * .pi
                        return picture.light(Int((star.place.x + radius * cos(angle)).rounded()), Int((star.place.y + radius * sin(angle)).rounded()))
                    })
                }
                let far = ring(45)
                for radius in 5...40 { XCTAssertGreaterThan(ring(Float(radius)), far - 14, "\(radius) pixels from the star at \(light)") }
            }
        }
    }

    // MARK: - Versions

    func testAnAuroraIsToldFromOtherLight() throws {
        func hasAurora(_ name: String, knowsSky: Bool = false, _ change: (inout Sky) -> Void) throws -> Bool {
            var sky = Sky()
            change(&sky)
            let work = CleanSkyWork(progress: { _, _ in })
            let painter = CleanSkyPainter(try StackedFile(stack(sky, name)), sky: knowsSky ? model(sky) : nil, options: CleanSkyOptions(), work: work)
            let look = try painter.look()
            return painter.hasAurora(look, painter.findGround(look)?.share)
        }
        for (i, tint) in [SIMD3<Float>(1, 1, 1), SIMD3(0.9, 1, 1.7), SIMD3(0.8, 1, 0.6)].enumerated() {
            for light in [200, 900] as [Float] {
                let found = try hasAurora("aurora\(i)-\(light)") { ($0.aurora, $0.tint) = (light, tint) }
                XCTAssertTrue(found, "\(light), \(tint)")
            }
            let clear = try hasAurora("clear\(i)") { $0.tint = tint }
            XCTAssertFalse(clear, "\(tint)")
        }
        // The yellow band above the horizon has too little blue, and is no aurora.
        let haze = try hasAurora("haze") { ($0.haze, $0.ground) = (150, 20) }
        XCTAssertFalse(haze)
        let lamp = try hasAurora("lamp") { ($0.ground, $0.lamp) = (300, SIMD2(300, 350)) }
        XCTAssertFalse(lamp)
        // Ground that is dark, or lit, over more than half of the photo.
        for ground in [3, 1500] as [Float] {
            let without = try hasAurora("much-ground-\(ground)", knowsSky: true) { ($0.ground, $0.horizon) = (ground, 0.4) }
            XCTAssertFalse(without, "\(ground)")
            let with = try hasAurora("much-ground-aurora-\(ground)", knowsSky: true) { ($0.ground, $0.horizon, $0.aurora) = (ground, 0.45, 900) }
            XCTAssertTrue(with, "\(ground)")
        }
        let empty = try hasAurora("empty") { ($0.band, $0.slope) = (0, .zero) }
        XCTAssertFalse(empty)
    }

    func testTheVersionsOfTheLook() {
        var automatic = PhotoAdjustments()
        (automatic.exposure, automatic.highlights, automatic.saturation) = (4.2, -30, 8)
        automatic.advancedToneCurve.points = [ToneCurvePoint(x: 0, y: 0), ToneCurvePoint(x: 0.3, y: 0.25), ToneCurvePoint(x: 1, y: 1)]

        var natural = automatic
        natural.presence.texture = -10
        XCTAssertEqual(SkyVersion.natural.adjustments(automatic, hasAurora: false), natural)
        XCTAssertEqual(SkyVersion.natural.adjustments(automatic, hasAurora: true), natural)
        XCTAssertEqual([SkyVersion.natural.skyLight, SkyVersion.natural.faintStars, SkyVersion.natural.starLight], [0.92, 0.3, 1])

        var ultimate = automatic
        (ultimate.exposure, ultimate.highlights, ultimate.contrast, ultimate.vibrance) = (4.7, -40, 6, 14)
        ultimate.presence = PresenceAdjustments(texture: -35, clarity: 7, dehaze: 3)
        XCTAssertEqual(SkyVersion.ultimate.adjustments(automatic, hasAurora: false), ultimate)
        (ultimate.highlights, ultimate.vibrance, ultimate.saturation) = (-30, 4, 0)
        XCTAssertEqual(SkyVersion.ultimate.adjustments(automatic, hasAurora: true), ultimate)
        XCTAssertEqual([SkyVersion.ultimate.skyLight, SkyVersion.ultimate.faintStars, SkyVersion.ultimate.starLight], [0.98, 0.05, 0.4])
        automatic.exposure = 4.8
        XCTAssertEqual(SkyVersion.ultimate.adjustments(automatic, hasAurora: false).exposure, 5)
    }

    // MARK: - Ground

    func testTheGroundIsCalmAndTheRidgeHasNoEdge() async throws {
        var sky = Sky()
        (sky.ground, sky.hotPoints) = (70, 250)
        let url = try stack(sky), before = try Picture(url), (after, _) = try await cleaned(url)
        func points(_ picture: Picture) -> Int {
            var count = 0
            for y in 300..<sky.height {
                for x in 0..<sky.width where Float(y) > sky.ridge(x) + 10 {
                    let color = picture[x, y], around = picture.middle(x, y, 2)
                    if max(color.x - around.x, color.y - around.y, color.z - around.z) > 60 { count += 1 }
                }
            }
            return count
        }
        XCTAssertGreaterThan(points(before), 60)
        XCTAssertEqual(points(after), 0)
        for x in stride(from: 20, to: sky.width - 20, by: 9) {
            let ridge = Int(sky.ridge(x)), above = after.middle(x, ridge - 22, 4), below = after.middle(x, ridge + 22, 4)
            XCTAssertLessThan(below.y, 60)
            // Not wider than in the photo, where it is one step.
            let row = Float(ridge) - sky.ridge(x), half = (above.y + below.y) / 2
            XCTAssertLessThan(abs(row), 1)
            XCTAssertGreaterThan(after.middle(x, ridge - 4, 1).y, half + 0.25 * (above.y - below.y), "\(x)")
            XCTAssertLessThan(after.middle(x, ridge + 5, 1).y, half - 0.25 * (above.y - below.y), "\(x)")
            // Between sky and ground there is nothing brighter, darker or more colourful than both.
            for y in ridge - 12...ridge + 12 {
                let color = after.middle(x, y, 1)
                for k in 0..<3 {
                    XCTAssertGreaterThan(color[k], min(above[k], below[k]) - 14, "\(x) \(y - ridge)")
                    XCTAssertLessThan(color[k], max(above[k], below[k]) + 14, "\(x) \(y - ridge)")
                }
            }
        }
    }

    /// Snow or a lit field is as bright as the sky. Only the model can tell.
    func testBrightGroundIsFoundWithTheModel() async throws {
        var sky = Sky()
        sky.ground = 420
        let w = 144, h = 96, horizon = StackPlane(width: w, height: h, pixels: (0..<w * h).map { Float($0 / w * 4) > sky.ridge($0 % w * 4) ? 0 : 1 })
        let (picture, _) = try await cleaned(try stack(sky), horizon: horizon)
        // A quarter of its light, and not what is left after the light of the air is gone.
        for x in [100, 300, 500] { XCTAssertEqual(picture.middle(x, 372, 6).y, 105 + 20, accuracy: 35) }
        // A cloud that the model takes for ground is still sky.
        let island = StackPlane(width: w, height: h, pixels: (0..<w * h).map {
            min(horizon.pixels[$0], min(1, max(0, (hypot(Float($0 % w) - 70, Float($0 / w) - 40) - 9) / 6)))
        })
        let (other, _) = try await cleaned(folder.appendingPathComponent("stack.dng"), horizon: island)
        for y in stride(from: 90, to: 230, by: 4) {
            for x in stride(from: 200, to: 360, by: 4) { XCTAssertEqual(other[x, y], picture[x, y], "\(x) \(y)") }
        }
        // Without the model the photo still works.
        _ = try await cleaned(folder.appendingPathComponent("stack.dng"))
    }

    private func model(_ sky: Sky, moved: Float = 0) -> StackPlane {
        StackPlane(width: 144, height: 96, pixels: (0..<144 * 96).map { Float($0 / 144 * 4) > sky.ridge($0 % 144 * 4) + moved ? 0 : 1 })
    }

    /// The green light of a red roof is as strong as that of the sky, so its
    /// edge was not found. The upper part of the roof was taken for sky.
    func testARedRoofBeginsWhereItIs() async throws {
        var sky = Sky()
        (sky.ground, sky.groundColor) = (400, SIMD3(6, 1, 0.4))
        let (picture, _) = try await cleaned(try stack(sky), horizon: model(sky, moved: 14))
        for x in stride(from: 40, to: sky.width - 20, by: 10) {
            let ridge = Int(sky.ridge(x)), roof = picture.middle(x, ridge + 4, 2), above = picture.middle(x, ridge - 12, 5)
            XCTAssertGreaterThan(roof.x, 2 * roof.y, "\(x) \(roof)")
            XCTAssertLessThan(above.x - above.y, 15, "\(x) \(above)")
        }
    }

    /// The lower edge is bright here, so nothing dark reaches it.
    func testADarkHutBehindBrightGrassIsNoSky() async throws {
        var sky = Sky()
        (sky.ground, sky.hut) = (900, 400)
        let (picture, _) = try await cleaned(try stack(sky), horizon: model(sky))
        // As sky it would be darker than the light of the air and end at 0.
        for x in stride(from: 370, to: 432, by: 6) { XCTAssertGreaterThan(picture.middle(x, Int(sky.ridge(x)) - 18, 3).y, 10, "\(x)") }
    }

    /// Snow over more than half of the picture makes the sky look dark, but
    /// the sky does not become ground.
    func testMuchBrightGroundLeavesTheSkyAlone() async throws {
        var pictures: [Picture] = [], sky = Sky()
        sky.horizon = 0.4
        for ground in [Float(420), 1100] {
            sky.ground = ground
            pictures.append(try await cleaned(try stack(sky, "ground\(ground)"), horizon: model(sky)).0)
        }
        for x in stride(from: 20, to: sky.width - 20, by: 40) {
            for y in stride(from: 20, to: Int(sky.ridge(x)) - 20, by: 30) {
                XCTAssertEqual(pictures[1].middle(x, y).y, pictures[0].middle(x, y).y, accuracy: 10, "\(x) \(y)")
            }
        }
        XCTAssertGreaterThan(pictures[1].middle(300, 300).y, 1.5 * pictures[0].middle(300, 300).y)
    }

    /// A Milky Way that lies above the horizon leaves whole rows of the sky
    /// without a free place. The light of the horizon ends slowly in them.
    func testRowsWithoutAFreePlaceLieBetweenTheOthers() {
        func rows(_ values: [Float?]) -> [Float] {
            let all = CleanSkyPainter.acrossRows(values.flatMap { [Float?](repeating: $0, count: 4) }, 4, values.count)
            return values.indices.map { all[4 * $0 + 3] }
        }
        XCTAssertEqual(rows([nil, nil, 8, nil, nil, nil, 24, nil]), [2, 4, 8, 12, 16, 20, 24, 24])
        XCTAssertEqual(rows([0, nil, nil, nil, 100]), [0, 25, 50, 75, 100])
        XCTAssertEqual(rows([nil, nil]), [0, 0])
        // Two places are too few to stand for a row.
        XCTAssertEqual(CleanSkyPainter.acrossRows([5, 5, nil, 1, 1, 1], 3, 2), [0.5, 0.5, 0.5, 1, 1, 1])
    }

    /// Above snow the sky looks the same as above dark ground.
    func testTheSkyAboveBrightGroundHasNoLine() async throws {
        var pictures: [Picture] = [], sky = Sky()
        (sky.horizon, sky.band) = (0.6, 250)
        for ground in [Float(70), 1100] {
            sky.ground = ground
            pictures.append(try await cleaned(try stack(sky, "ground\(ground)"), horizon: model(sky)).0)
        }
        for x in stride(from: 40, to: sky.width - 20, by: 10) {
            for y in stride(from: 20, through: 4, by: -2) {
                let place = Int(sky.ridge(x)) - y
                XCTAssertEqual(pictures[1].middle(x, place, 1).y, pictures[0].middle(x, place, 1).y, accuracy: 30, "\(x) \(y)")
            }
        }
    }

    /// Ground with light on it keeps the colour that it has.
    func testALampDoesNotColourTheGroundAroundIt() async throws {
        for color in [SIMD3<Float>(1, 1, 1), SIMD3(1.6, 1, 0.5)] {
            var sky = Sky()
            (sky.ground, sky.groundColor, sky.lamp) = (420, color, SIMD2(400, 356))
            let (picture, _) = try await cleaned(try stack(sky, "ground\(color.x)"), horizon: model(sky)), far = picture.middle(200, 356, 6)
            for x in [372, 380, 420, 428] {
                let near = picture.middle(x, 356, 3)
                XCTAssertEqual(near.x / near.y, far.x / far.y, accuracy: 0.15, "\(x) \(near) \(far)")
                XCTAssertEqual(near.z / near.y, far.z / far.y, accuracy: 0.15, "\(x) \(near) \(far)")
            }
            XCTAssertEqual(far.x > 1.15 * far.y && far.z < 0.85 * far.y, color.x > 1, "\(far)")
        }
    }

    /// A lit wall or tent on dark ground is no sky, and its dark surroundings
    /// do not take its colour away.
    func testALitWallOnDarkGroundKeepsItsColour() async throws {
        for exposure in [Float(1), 2.5] {
            var sky = Sky()
            (sky.ground, sky.horizon, sky.wall, sky.exposure) = (15, 0.6, SIMD2(400, 320), exposure)
            let (picture, _) = try await cleaned(try stack(sky, "wall\(exposure)"), horizon: model(sky)), wall = picture.middle(400, 320, 6)
            XCTAssertGreaterThan(wall.x, 1.15 * wall.y, "\(wall)")
            XCTAssertLessThan(wall.z, 0.8 * wall.y, "\(wall)")
            // The ground above it stays ground, and is not black.
            XCTAssertEqual(picture.middle(400, 275, 3).y, picture.middle(300, 300, 3).y, accuracy: 3)
        }
    }

    /// It can be wrong on a dark photo, and then the sky must not become ground.
    func testAModelThatIsWrongAboutTheSkyChangesNothing() async throws {
        let sky = Sky(), w = 144, h = 96, url = try stack(sky)
        let (wanted, _) = try await cleaned(url)
        let nothing = StackPlane(width: w, height: h, pixels: [Float](repeating: 0.2, count: w * h))
        let little = StackPlane(width: w, height: h, pixels: (0..<w * h).map { $0 < 4 * w ? 1 : 0 })
        let hole = StackPlane(width: w, height: h, pixels: (0..<w * h).map { hypot(Float($0 % w) - 70, Float($0 / w) - 40) < 12 ? 0 : 1 })
        for (name, horizon) in [("no sky", nothing), ("hardly any sky", little), ("a hole in the sky", hole)] {
            let (picture, _) = try await cleaned(url, horizon: horizon)
            XCTAssertEqual(picture.values, wanted.values, name)
        }
    }

    // MARK: - Other photos

    /// These are more than two exposure values apart, and in the end less than one.
    func testADarkerSeriesLooksTheSameInTheEnd() async throws {
        var looks: [[Float]] = []
        for exposure in [1, 0.2, 5] as [Float] {
            var sky = Sky()
            sky.exposure = exposure
            sky.stars = Sky.crowd(sky.width, sky.height)
            let (picture, adjustments) = try await cleaned(try stack(sky, "exposure\(exposure)")), gain = Float(exp2(adjustments.exposure))
            looks.append([(288, 161), (150, 230), (420, 95), (30, 30), (550, 350)].map { picture.middle($0.0, $0.1).y * gain })
        }
        for look in looks.dropFirst() {
            for (value, wanted) in zip(look, looks[0]) { XCTAssertLessThan(abs(log2(value / wanted)), 1, "\(looks)") }
        }
    }

    /// The parts are worked on one by one. Nobody may see where they meet.
    func testTheResultIsTheSameForEverySizeOfTheParts() throws {
        var sky = Sky()
        (sky.ground, sky.aurora, sky.hotPoints) = (70, 500, 100)
        sky.stars = Sky.crowd(sky.width, sky.height)
        try compareParts(sky)
    }

    /// The glow of the brightest stars reaches far into the parts beside theirs.
    func testABrightStarNearTheEdgeOfAPartLeavesNoSeam() throws {
        var sky = Sky()
        for i in 0..<8 {
            let place = SIMD2(Float(230 + 2 * i), Float(24 + 48 * i))
            sky.stars.append(Sky.Star(place: place, light: 60000, glow: 0.016))
        }
        try compareParts(sky)
    }

    /// Ground that is not much darker than the sky, so the noise decides how
    /// sure a pixel at the ridge is.
    func testTheRidgeOfLightGroundLeavesNoSeam() throws {
        var sky = Sky()
        (sky.ground, sky.noise) = (125, 50)
        try compareParts(sky)
    }

    private func compareParts(_ sky: Sky) throws {
        let url = try stack(sky)
        var pictures: [Picture] = []
        // With the smallest ones every core works on several, with the same planes.
        for (i, sizes) in [CleanSkyPainter.PartSizes(), .init(look: 128, clouds: 96, finish: 64)].enumerated() {
            let target = folder.appendingPathComponent("parts\(i).dng"), work = CleanSkyWork(progress: { _, _ in })
            _ = try CleanSkyPainter(StackedFile(url), sky: nil, options: CleanSkyOptions(), work: work, sizes: sizes).paint(to: target)
            pictures.append(try Picture(target))
        }
        let differences = zip(pictures[0].values, pictures[1].values).map { abs(Int($0) - Int($1)) }
        XCTAssertLessThanOrEqual(differences.max()!, 1)
        XCTAssertLessThan(differences.filter { $0 > 0 }.count, differences.count / 1000)
    }

    func testOddAndVerySmallSizesWork() async throws {
        for (width, height) in [(1, 1), (3, 2), (4, 300), (300, 4), (9, 200), (333, 101)] {
            var sky = Sky()
            (sky.width, sky.height, sky.ground) = (width, height, height > 90 ? 70 : nil)
            let (picture, adjustments) = try await cleaned(try stack(sky, "\(width)x\(height)"))
            XCTAssertEqual([picture.width, picture.height], [width, height])
            XCTAssertTrue(adjustments.exposure.isFinite)
        }
    }

    /// A picture of up to four pixels has one single small one beside it.
    func testAColumnOfOnePixelIsStretchedWithoutItsNeighbours() throws {
        var sky = Sky()
        (sky.width, sky.height) = (4, 12)
        let work = CleanSkyWork(progress: { _, _ in }), painter = CleanSkyPainter(try StackedFile(stack(sky)), sky: nil, options: CleanSkyOptions(), work: work)
        let plane = CleanSkyPlane(1, 3)
        (plane.pixels[0], plane.pixels[1], plane.pixels[2]) = (.infinity, 5, 5)
        var row = [Float](repeating: 0, count: 4)
        painter.stretch(plane, y: 8, x: 0, count: 4, scale: 4, into: &row)
        XCTAssertEqual(row, [5, 5, 5, 5])
    }

    /// The stars are what is left above the quiet clouds, so these stay as they are.
    func testTheFinishedColoursLeaveTheQuietCloudsAlone() throws {
        var sky = Sky()
        (sky.width, sky.height) = (64, 48)
        let work = CleanSkyWork(progress: { _, _ in }), painter = CleanSkyPainter(try StackedFile(stack(sky)), sky: nil, options: CleanSkyOptions(), work: work)
        let quiet = CleanSkyPainter.Clouds(light: CleanSkyPlane(16, 12), red: CleanSkyPlane(16, 12), blue: CleanSkyPlane(16, 12))
        quiet.light.fill { Float($0) }
        quiet.red.fill { _ in -30 }
        quiet.blue.fill { _ in 20 }
        _ = painter.colors(quiet, 1)
        for i in 0..<16 * 12 { XCTAssertEqual([quiet.light.pixels[i], quiet.red.pixels[i], quiet.blue.pixels[i]], [Float(i), -30, 20]) }
    }

    func testValuesThatMakeNoSenseAreNotUsed() {
        var options = CleanSkyOptions(faintStars: 7, skyLight: -.infinity, white: SIMD3(.nan, 0, 2))
        XCTAssertEqual(options, CleanSkyOptions(faintStars: 1, skyLight: 0, white: SIMD3(1, 1, 2)))
        (options.faintStars, options.skyLight, options.white) = (-3, .nan, SIMD3(-1, .infinity, 1))
        XCTAssertEqual(options.usable, CleanSkyOptions(faintStars: 0, skyLight: 0))
        XCTAssertEqual(CleanSkyOptions(white: SIMD3(1e20, 1e-20, 0.5)), CleanSkyOptions(white: SIMD3(1, 1, 0.5)))
    }

    // MARK: - Files

    func testTheFileKeepsWhatIsKnownAboutThePhotosAndTheStackStaysAsItWas() async throws {
        let url = try stack(Sky()), before = try Data(contentsOf: url)
        let done = try await clean().clean(url, in: folder, name: "stack")
        XCTAssertEqual(done.url.lastPathComponent, "stack-1.dng")
        XCTAssertEqual(try Data(contentsOf: url), before)
        let new = try StackedFile(done.url).layout, old = try StackedFile(url).layout
        XCTAssertEqual([new.width, new.height, new.frameCount], [old.width, old.height, 25])
        XCTAssertEqual(new.kind, .clean)
        let decoder = CoreImageRawDecoder(), metadata = try decoder.readMetadata(at: done.url), wanted = try decoder.readMetadata(at: url)
        XCTAssertEqual(metadata, wanted)
        XCTAssertEqual(metadata.cameraModel, "ILCE-7M4")
        XCTAssertEqual(decoder.stackedPhotoCount(at: done.url), 25)
        XCTAssertTrue(done.adjustments != PhotoAdjustments())
    }

    func testOnlyAStackOfStarsCanBecomeClean() async throws {
        var sky = Sky()
        (sky.width, sky.height) = (240, 160)
        func problem(_ url: URL) async -> CleanSkyError? {
            do { _ = try await clean().clean(url, in: folder, name: "new") } catch { return error as? CleanSkyError }
            return nil
        }
        let stars = try stack(sky)
        XCTAssertTrue(CleanSky.canClean(stars))
        for kind in [LinearDNG.Kind.trails, .clean] {
            let other = try stack(sky, kind.rawValue, kind: kind), found = await problem(other)
            XCTAssertFalse(CleanSky.canClean(other))
            XCTAssertEqual(found, .notAStackOfStars(path: other.path))
        }
        let photo = folder.appendingPathComponent("photo.ARW")
        try Data(repeating: 7, count: 5000).write(to: photo)
        let found = await problem(photo)
        XCTAssertFalse(CleanSky.canClean(photo))
        XCTAssertEqual(found, .notAStackOfStars(path: photo.path))
        // Files from before the kind was written down show stars.
        var data = try Data(contentsOf: stars)
        let mark = try XCTUnwrap(data.range(of: Data("LumaHarbor stack 25 3.00 stars".utf8)))
        data.replaceSubrange(mark, with: Data("LumaHarbor stack 25 3.00".utf8) + Data(count: 6))
        let old = folder.appendingPathComponent("old.dng")
        try data.write(to: old)
        XCTAssertTrue(CleanSky.canClean(old))
        _ = try await clean().clean(old, in: folder, name: "new")
    }

    func testItSaysWhenThereIsHardlyAnyClearSky() async throws {
        var sky = Sky()
        let much = try await clean(Reader(horizon: model(sky))).clean(try stack(sky), in: folder, name: "much")
        XCTAssertTrue(much.foundClearSky)
        sky.ground = 60
        sky.horizon = 0.12
        let little = try await clean(Reader(horizon: model(sky))).clean(try stack(sky), in: folder, name: "little")
        XCTAssertFalse(little.foundClearSky)
    }

    /// The window works in a folder of its own and only copies the file at the end.
    func testTheFinishedFileCanBePutSomewhereElse() async throws {
        var sky = Sky()
        (sky.width, sky.height) = (240, 160)
        let url = try stack(sky), cleaner = clean(), work = folder.appendingPathComponent("work"), target = folder.appendingPathComponent("photos")
        for new in [work, target] { try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true) }
        let outcome = try await cleaner.clean(url, in: work, name: "new")
        try cleaner.check(target, for: url)
        let first = try await cleaner.copy(outcome, to: target, name: "A-sky"), second = try await cleaner.copy(outcome, to: target, name: "A-sky")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).sorted(), [first.lastPathComponent, second.lastPathComponent].sorted())
        for copy in [first, second] { XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: outcome.url)) }
        let full = clean(freeBytes: 1_000_000)
        XCTAssertThrowsError(try full.check(target, for: url)) { XCTAssertEqual($0 as? StarStackError, .notEnoughSpace(neededBytes: Int64(LinearDNG.byteCount(width: 240, height: 160)) + 200_000_000)) }
        do {
            _ = try await full.copy(outcome, to: target, name: "B")
            XCTFail("the drive is full")
        } catch { XCTAssertNotNil(error as? StarStackError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).count, 2)
    }

    func testAProblemLeavesNoFileBehind() async throws {
        var sky = Sky()
        (sky.width, sky.height) = (240, 160)
        let url = try stack(sky)
        func problem(_ url: URL, _ clean: CleanSky, _ target: URL? = nil) async -> StarStackError? {
            do { _ = try await clean.clean(url, in: target ?? folder, name: "new") } catch { return error as? StarStackError }
            return nil
        }
        let cleaner = clean()
        let data = try Data(contentsOf: url), short = folder.appendingPathComponent("short.dng")
        try data.prefix(data.count - 9000).write(to: short)
        let cut = await problem(short, cleaner)
        XCTAssertEqual(cut, .unreadable(path: short.path))
        let missing = folder.appendingPathComponent("missing.dng"), nothing = await problem(missing, cleaner)
        XCTAssertEqual(nothing, .unreadable(path: missing.path))
        let full = await problem(url, clean(freeBytes: 1_000_000))
        XCTAssertEqual(full, .notEnoughSpace(neededBytes: Int64(LinearDNG.byteCount(width: 240, height: 160)) + 200_000_000))
        let gone = folder.appendingPathComponent("gone"), nowhere = await problem(url, cleaner, gone)
        XCTAssertEqual(nowhere, .folderUnavailable(path: gone.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let locked = await problem(url, cleaner)
        XCTAssertEqual(locked, .folderNotWritable(path: folder.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["short.dng", "stack.dng"])
    }

    /// The file is cut off while the work reads it, like a drive that is taken out.
    func testAFileThatEndsDuringTheWorkIsNamed() async throws {
        let url = try stack(Sky()), once = NSLock()
        nonisolated(unsafe) var isCut = false
        do {
            _ = try await clean().clean(url, in: folder, name: "new") { _, _ in
                once.withLock {
                    if !isCut { try? FileHandle(forWritingTo: url).truncate(atOffset: 9000) }
                    isCut = true
                }
            }
            XCTFail("The file has ended")
        } catch { XCTAssertEqual(error as? StarStackError, .unreadable(path: url.path)) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["stack.dng"])
    }

    func testCancellingLeavesNoFileBehind() async throws {
        let url = try stack(Sky()), cleaner = clean()
        for at in [0.1, 0.5, 0.9] {
            let lock = NSLock()
            nonisolated(unsafe) var work: Task<CleanSkyOutcome, any Error>?
            nonisolated(unsafe) var stopped = false
            lock.withLock {
                work = Task { [folder, cleaner] in
                    try await cleaner.clean(url, in: folder!, name: "new") { done, count in
                        guard Double(done) >= at * Double(count) else { return }
                        lock.withLock {
                            work?.cancel()
                            stopped = true
                        }
                    }
                }
            }
            do {
                _ = try await lock.withLock { work! }.value
                XCTFail("The work was cancelled at \(at)")
            } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
            XCTAssertTrue(lock.withLock { stopped })
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["stack.dng"])
        }
        // Also while the model looks for the ground.
        do {
            _ = try await clean(Reader(problem: CancellationError())).clean(url, in: folder, name: "new")
            XCTFail("The work was cancelled")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }

    func testTheProgressOnlyGoesUpAndReachesTheEnd() async throws {
        let url = try stack(Sky()), lock = NSLock()
        nonisolated(unsafe) var steps: [SIMD2<Int>] = []
        // Without the model the work goes on.
        let cleaner = clean(Reader(problem: RawDecodingError.corruptedFile(path: "model")))
        _ = try await cleaner.clean(url, in: folder, name: "new") { done, count in lock.withLock { steps.append(SIMD2(done, count)) } }
        XCTAssertGreaterThan(steps.count, 10)
        XCTAssertEqual(Set(steps.map(\.y)).count, 1)
        XCTAssertEqual(steps.map(\.x), steps.map(\.x).sorted())
        XCTAssertEqual(steps.last?.x, steps.last?.y)
    }
}
