import XCTest
import os
import simd
@testable import LumaHarborStackTrial
@testable import RawProcessingCore

/// Which part of the sky a photo shows, and which colour its stars should have.
final class SkyRecognizerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SkyRecognizer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    /// The Milky Way in the Swan and the Eagle, turned a little.
    private let view = SkyView(
        width: 900, height: 600,
        turn: simd_double3x3(simd_quatd(angle: 0.3, axis: SIMD3(0, 0, 1))) * SkyRecognizerTests.camera(ascension: 300, declination: 25), focal: 500, second: -0.03, fourth: 0
    )
    private let sun = SIMD3(0.83, 1, 1.6)

    private static func camera(ascension: Double, declination: Double) -> simd_double3x3 {
        let ahead = StarCatalog.direction(ascension: ascension, declination: declination), right = simd_normalize(simd_cross(ahead, SIMD3(0, 0, 1)))
        return simd_double3x3(rows: [right, simd_cross(ahead, right), ahead])
    }

    /// - Parameter millimeters: What the camera wrote down. 20 mm fit the view.
    private func stack(_ name: String, millimeters: Double? = 20, kind: LinearDNG.Kind = .stars, image: StackImage? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name + ".dng")
        let metadata = RawMetadata(pixelWidth: 900, pixelHeight: 600, cameraModel: "ILCE-7M4", focalLengthMillimeters: millimeters)
        try LinearDNG.write(
            image ?? MadeUpSky.stack(view, catalog: .shared, sun: sun), origin: .init(metadata: metadata, white: SIMD2(0.38, 0.38), baselineExposure: 0), frameCount: 20, kind: kind, to: url
        )
        return url
    }

    private func error(_ other: SkyView) -> Double {
        [SIMD2(0.0, 0), SIMD2(899, 0), SIMD2(0, 599), SIMD2(450, 300)].map { acos(min(1, simd_dot(view.direction(at: $0), other.direction(at: $0)))) * 180 / .pi }.max()!
    }

    // MARK: - Recognition

    /// Trying everything takes long without optimisation.
    private var quick: SkyRecognizer {
        var result = SkyRecognizer()
        result.steps = [1]
        return result
    }

    func testAStackIsRecognizedAndAStarLikeTheSunBecomesWhite() throws {
        let photo = try NightSkyPhoto(try stack("a")), sky = try XCTUnwrap(photo.recognize(focalLength: 20))
        XCTAssertLessThan(error(sky.view), 0.15)
        XCTAssertLessThan(sky.typicalMiss, 1)
        XCTAssertGreaterThan(sky.matches.count, 40)
        XCTAssertEqual(StarCatalog.shared.stars[sky.matches[0].star].constellation, "Lyr")

        let white = try XCTUnwrap(photo.white(sky))
        guard case .knownStars(let count) = white.source else { return XCTFail("\(white)") }
        XCTAssertGreaterThan(count, 60)
        for (factor, light) in [(white.factors.x, sun.x), (white.factors.z, sun.z)] { XCTAssertEqual(Double(factor) * light, 1, accuracy: 0.03) }
        // Without the table it is only a guess, and the window says so.
        let guess = try XCTUnwrap(photo.white(nil))
        guard case .allStars = guess.source else { return XCTFail("\(guess)") }
        for (factor, light) in [(guess.factors.x, sun.x), (guess.factors.z, sun.z)] { XCTAssertEqual(Double(factor) * light, 1, accuracy: 0.2) }
    }

    /// Lenses are not exactly as long as it says on them.
    func testTheWrittenFocalLengthMayBeALittleWrong() throws {
        let photo = try NightSkyPhoto(try stack("a"))
        for millimeters in [19.0, 21] { XCTAssertLessThan(error(try XCTUnwrap(photo.recognize(focalLength: millimeters), "\(millimeters)").view), 0.15) }
        // 13 mm on a smaller sensor.
        XCTAssertLessThan(error(try XCTUnwrap(photo.recognize(focalLength: 13.07)).view), 0.15)
        XCTAssertNil(photo.recognize(focalLength: nil))
        XCTAssertNil(quick.recognize(photo.lights, width: 900, height: 600, focals: [900]), "Far off is not guessed")
    }

    func testStarsThatWereNotUpAreNoAnswer() throws {
        let photo = try NightSkyPhoto(try stack("a"))
        XCTAssertNotNil(photo.recognize(focalLength: 20, zenith: view.middle))
        XCTAssertNil(quick.recognize(photo.lights, width: 900, height: 600, focals: [500], zenith: -view.middle))
    }

    /// The whole sky is measured with the trial tool, a hundred directions at a time.
    func testPhotosInAnyDirectionAreRecognizedAndInventedOnesAreNot() {
        let recognizer = SkyRecognizer()
        var right = 0
        for seed in 0..<4 {
            let made = MadeUpSky(catalog: .shared, seed: UInt64(seed), millimeters: 20)
            if let found = recognizer.recognize(made.lights, width: made.view.width, height: made.view.height, focals: made.focals) {
                XCTAssertLessThan(made.error(of: found.view), 1, "\(seed)")
                right += 1
            }
        }
        XCTAssertGreaterThan(right, 2)
        let nothing = MadeUpSky(catalog: .shared, seed: 1, millimeters: 20, isInvented: true)
        XCTAssertNil(quick.recognize(nothing.lights, width: nothing.view.width, height: nothing.view.height, focals: nothing.focals))
    }

    /// Every thread has to hear of it, not only the one that belongs to the task.
    func testItStopsSoonWhenItIsCancelled() async throws {
        // Many lights that are no stars, and a long lens: there is much to try.
        let made = MadeUpSky(catalog: .shared, seed: 1, millimeters: 20, isInvented: true), recognizer = SkyRecognizer(), end = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
        XCTAssertGreaterThan(made.lights.count, 60)
        let task = Task.detached {
            let found = recognizer.recognize(made.lights, width: made.view.width, height: made.view.height, focals: made.focals.map { $0 * 5 })
            end.withLock { $0 = .now }
            return found
        }
        for wait in [300, 1500] {
            try await Task.sleep(for: .milliseconds(wait))
            XCTAssertNil(end.withLock { $0 }, "It should still be at work after \(wait) ms")
        }
        let start = ContinuousClock.now
        task.cancel()
        let found = await task.value
        XCTAssertNil(found)
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(700))
    }

    func testTooLittleToGoByIsNoAnswer() {
        let recognizer = SkyRecognizer(), light = SkyLight(place: SIMD2(10, 10), light: 1)
        XCTAssertNil(recognizer.recognize([], width: 900, height: 600, focals: [500]))
        XCTAssertNil(recognizer.recognize(Array(repeating: light, count: 40), width: 900, height: 600, focals: [500]))
        let lights = (0..<40).map { (i: Int) -> SkyLight in
            let x = Double(i * 37 % 900), y = Double(i * 91 % 600)
            return SkyLight(place: SIMD2(x, y), light: Double(i))
        }
        XCTAssertNil(recognizer.recognize(lights, width: 900, height: 600, focals: []))
        XCTAssertNil(recognizer.recognize(lights, width: 900, height: 600, focals: [.nan, 0, -5, .infinity, 1e12, 1e200, 1e-160]))
        // Lights that are nowhere in the picture change nothing.
        let nowhere = [SIMD2(100, 612), SIMD2(1e30, 5), SIMD2(-3, 5), SIMD2(.nan, 5), SIMD2(5, .infinity)].map { SkyLight(place: $0, light: 1e6) }
            + [SkyLight(place: SIMD2(5, 5), light: .nan)]
        let made = MadeUpSky(catalog: .shared, seed: 0, millimeters: 20), all = made.lights + nowhere.map {
            SkyLight(place: $0.place.y == 612 ? SIMD2(100, Double(made.view.height) * 1.1) : $0.place, light: $0.light)
        }
        let first = quick.recognize(made.lights, width: made.view.width, height: made.view.height, focals: made.focals)
        XCTAssertNotNil(first)
        XCTAssertEqual(quick.recognize(all, width: made.view.width, height: made.view.height, focals: made.focals)?.view, first?.view)
        XCTAssertNil(SkyRecognizer(catalog: StarCatalog(stars: [])).recognize(lights, width: 900, height: 600, focals: [500]))
    }

    func testOnlyFinishedStacksAreRead() throws {
        XCTAssertNil(StackKind(folder.appendingPathComponent("nothing.dng")))
        let trails = try stack("trails", kind: .trails)
        XCTAssertEqual(StackKind(trails), .trails)
        XCTAssertThrowsError(try NightSkyPhoto(trails)) { XCTAssertEqual($0 as? CleanSkyError, .notAStackOfStars(path: trails.path)) }
        let short = folder.appendingPathComponent("short.dng")
        try Data(contentsOf: trails).prefix(3000).write(to: short)
        XCTAssertThrowsError(try NightSkyPhoto(short))
    }

    // MARK: - Colours

    private func samples(_ count: Int, colors: (Int) -> Double, change: (Int) -> SIMD3<Double> = { _ in SIMD3(1, 1, 1) }) -> [StarColorFit.Sample] {
        (0..<count).map { (i: Int) -> StarColorFit.Sample in
            let color: Double = colors(i), away: Double = color - 0.65
            let own: SIMD3<Double> = SIMD3(exp(0.24 * away), 1, exp(-0.63 * away)) * change(i)
            let light: SIMD3<Double> = own * sun * 1000.0, peak: SIMD3<Double> = light * 0.1
            return StarColorFit.Sample(color: color, light: StarLight(light: light, peak: peak, noise: SIMD3(1, 1, 1)))
        }
    }

    func testBlueAndRedStarsGiveTheSameWhite() throws {
        for shift in [-0.4, 0, 0.6] {
            let fit = try XCTUnwrap(StarColorFit(samples(30) { 0.4 + shift + 0.02 * Double($0) }))
            XCTAssertEqual(fit.factors.x * sun.x, 1, accuracy: 0.01)
            XCTAssertEqual(fit.factors.z * sun.z, 1, accuracy: 0.01)
        }
    }

    func testAFewWrongStarsChangeLittle() throws {
        let fit = try XCTUnwrap(StarColorFit(samples(40, colors: { 0.05 * Double($0 % 30) }, change: { $0 % 5 == 0 ? SIMD3(2.5, 1, 0.3) : SIMD3(1, 1, 1) })))
        XCTAssertEqual(fit.factors.x * sun.x, 1, accuracy: 0.02)
        XCTAssertEqual(fit.factors.z * sun.z, 1, accuracy: 0.02)
    }

    func testStarsThatAreTooBrightOrTooFaintAreNotUsed() {
        var all = samples(10) { 0.1 * Double($0) }
        XCTAssertNotNil(StarColorFit(all))
        all[0].light.peak.z = 30000
        XCTAssertEqual(StarColorFit(all)?.count, 9)
        all[1].light.noise.x = 500
        XCTAssertEqual(StarColorFit(all)?.count, 8)
        all[2].color = nil
        XCTAssertNil(StarColorFit(all), "Fewer than eight say little")
    }
}
