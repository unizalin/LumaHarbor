import CoreImage
import CryptoKit
import XCTest
import simd
@testable import LumaHarborStackTrial
@testable import RawProcessingCore

/// The whole way from a list of photos to one DNG.
final class StarStackerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("StarStackerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try FileManager.default.removeItem(at: folder)
    }

    /// Frames from the made-up sky, with one thing wrong for some of them.
    private struct Reader: StackFrameReading {
        enum Flaw { case missing, stacked, otherLens, clouds, halfClouds, shaken, pushed, otherSky, turned, litByACar, lamp, breaksLater, breaksInTheAnalysis, otherSize }

        let scene: NightScene
        var flaws: [Int: Flaw] = [:]
        var findsSky = true
        var hasGround = true
        /// How many rows too high the horizon of a photo is.
        var horizonShift: [Int: Int] = [:]
        enum Vanishing { case beforeTheHorizon, afterTheHorizon, replacedByASmallerOne }
        var vanishing: Vanishing?
        private let horizons = Steps()
        var onLoad: @Sendable (Int) -> Void = { _ in }

        static func index(_ url: URL) -> Int { Int(url.deletingPathExtension().lastPathComponent.dropFirst(3))! }

        func metadata(of url: URL) throws -> RawMetadata {
            let index = Self.index(url)
            if flaws[index] == .missing { throw RawDecodingError.corruptedFile(path: url.path) }
            return RawMetadata(
                pixelWidth: scene.width, pixelHeight: scene.height, captureDate: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 22),
                cameraMake: "SONY", cameraModel: "ILCE-7M4", lensModel: "20mm F1.8", isoSpeed: 3200, shutterSpeed: 20, aperture: 1.8,
                focalLengthMillimeters: flaws[index] == .otherLens ? 35 : 20
            )
        }

        func isStacked(_ url: URL) -> Bool { flaws[Self.index(url)] == .stacked }

        func frame(at url: URL, halfSize: Bool) throws -> StackImage {
            let index = Self.index(url)
            if vanishing == .afterTheHorizon, !horizons.all.isEmpty { throw RawDecodingError.corruptedFile(path: url.path) }
            if vanishing == .replacedByASmallerOne, !horizons.all.isEmpty { return StackImage(width: 100, height: 80) }
            if !halfSize {
                onLoad(index)
                if flaws[index] == .breaksLater { throw RawDecodingError.corruptedFile(path: url.path) }
            }
            if flaws[index] == .breaksInTheAnalysis { throw RawDecodingError.corruptedFile(path: url.path) }
            if flaws[index] == .otherSize { return StackImage(width: 100, height: 80) }
            var image = scene.render(index, stars: flaws[index] != .clouds)
            if flaws[index] == .otherSky { image = NightScene.mirrored(image) }
            if flaws[index] == .turned {
                // The first half shows this sky and the second half another one.
                let other = NightScene.mirrored(image)
                for i in 0..<image.count { image.pixels[i] = narrow((wide(image.pixels[i]) + wide(other.pixels[i])) / 2) }
            }
            if flaws[index] == .litByACar {
                for i in 0..<image.count {
                    let light = Float16(0.06 * exp(-Double(i % scene.width) / 120))
                    image.pixels[i] += SIMD4(light / 2, light * 0.8, light, 0)
                }
            }
            if flaws[index] == .lamp {
                // Somebody walks past with a lamp on the head.
                for i in 0..<image.count {
                    let far = hypot(Double(i % scene.width) - 330, Double(i / scene.width) - 130)
                    let light = Float16(min(1.5, 2 * exp(-far / 7)) + 0.03 * exp(-far / 30))
                    image.pixels[i] += SIMD4(light, light * 0.9, light * 0.8, 0)
                }
            }
            if flaws[index] == .halfClouds {
                let cloudy = scene.render(index, stars: false)
                for i in 0..<image.count where i % scene.width < scene.width / 2 { image.pixels[i] = cloudy.pixels[i] }
            }
            if flaws[index] == .shaken { image = NightScene.shaken(image) }
            if flaws[index] == .pushed { image = NightScene.pushed(image) }
            return halfSize ? NightScene.halved(image) : image
        }

        func origin(of url: URL) throws -> LinearDNG.Origin {
            LinearDNG.Origin(metadata: try metadata(of: url), white: SIMD2(0.38, 0.38), baselineExposure: 0.4)
        }

        func sky(in url: URL) async throws -> StackPlane? {
            horizons.add(1, 1)
            if vanishing == .beforeTheHorizon { throw RawDecodingError.corruptedFile(path: url.path) }
            guard findsSky else { return nil }
            let w = scene.width / 2, h = scene.height / 2
            let shift = horizonShift[Self.index(url)] ?? 0
            return StackPlane(width: w, height: h, pixels: (0..<w * h).map { hasGround && scene.isGround($0 % w * 2, min(scene.height - 1, $0 / w * 2 + shift)) ? 0 : 1 })
        }
    }

    private func scene(_ frames: Int, lines: [NightScene.Line] = []) -> NightScene {
        // In so small a picture the stars need more time to move two pixels.
        NightScene(width: 480, height: 320, frames: frames, seconds: 90, starCount: 1100, lines: lines)
    }

    private func photos(_ count: Int) -> [URL] { (0..<count).map { URL(fileURLWithPath: "/photos/DSC\($0).ARW") } }

    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    // MARK: - Planning

    func testPlanSaysWhyAPhotoIsLeftOut() async throws {
        let flaws: [Int: Reader.Flaw] = [0: .missing, 1: .stacked, 2: .otherLens, 4: .clouds, 7: .shaken, 9: .otherSky]
        let steps = Steps()
        // Any order of the files gives the order of the capture times.
        let plan = try await StarStacker(reader: Reader(scene: scene(12), flaws: flaws))
            .plan(photos(12).reversed()) { done, all in steps.add(done, all) }
        let reasons = plan.frames.filter { $0.metadata != nil }.map(\.skipReason)
        XCTAssertEqual(plan.frames.first { Reader.index($0.url) == 0 }?.skipReason, .unreadable)
        XCTAssertEqual(reasons, [.alreadyStacked, .differentPhoto, nil, .fewStars, nil, nil, .longStars, nil, .noMatch, nil, nil])
        XCTAssertEqual(plan.usableCount, 6)
        XCTAssertNil(plan.frames[plan.referenceIndex].skipReason)
        XCTAssertTrue(plan.findsGround)
        XCTAssertEqual(steps.all.last?.done, steps.all.last?.count)
    }

    /// Otherwise the window goes on looking for stars while it looks for the ground.
    func testTheProgressReachesTheEndWhenTheLastPhotosAreLeftOut() async throws {
        for flaw in [Reader.Flaw.otherLens, .breaksInTheAnalysis, .otherSize] {
            let steps = Steps()
            _ = try await StarStacker(reader: Reader(scene: scene(5), flaws: [4: flaw])).plan(photos(5)) { done, all in steps.add(done, all) }
            XCTAssertEqual(steps.all.last?.done, 5, "\(flaw)")
            XCTAssertEqual(steps.all.map(\.done), steps.all.map(\.done).sorted(), "\(flaw)")
        }
    }

    func testASatelliteDoesNotMakeAPhotoUseless() async throws {
        let line = NightScene.Line(frame: 1, from: SIMD2(10, 20), to: SIMD2(470, 150), light: 0.4)
        let plan = try await StarStacker(reader: Reader(scene: scene(4, lines: [line]))).plan(photos(4))
        XCTAssertEqual(plan.usableCount, 4, "\(plan.frames.map(\.skipReason))")
    }

    /// The first photo is often a try, and the hand on the camera moves it.
    func testPhotosFromBeforeTheCameraMovedAreLeftOut() async throws {
        let moved = NightScene(
            width: 480, height: 320, frames: 9, seconds: 90, starCount: 1100, pushedFrames: 2, push: SIMD2(9, -6)
        )
        let plan = try await StarStacker(reader: Reader(scene: moved)).plan(photos(9))
        XCTAssertEqual(plan.frames.map(\.skipReason), [.cameraMoved, .cameraMoved] + [StarStackPlan.SkipReason?](repeating: nil, count: 7))
        // A pause does not count, and a photo that is missing does not either.
        let paused = try await StarStacker(reader: Reader(scene: scene(12), flaws: [3: .clouds, 4: .clouds, 5: .clouds])).plan(photos(12))
        XCTAssertEqual(paused.usableCount, 9, "\(paused.frames.map(\.skipReason))")
    }

    /// A knock moves one photo, and the next one is back in its place.
    func testOneBadPhotoDoesNotTakeTheOthersAlong() async throws {
        let plan = try await StarStacker(reader: Reader(scene: scene(9), flaws: [3: .pushed])).plan(photos(9))
        XCTAssertEqual(plan.frames.map(\.skipReason), (0..<9).map { $0 == 3 ? .cameraMoved : nil })
    }

    func testCloudsInTheReferenceDoNotBlameTheOthers() async throws {
        let plan = try await StarStacker(reader: Reader(scene: scene(8), flaws: [4: .halfClouds])).plan(photos(8))
        XCTAssertEqual(plan.referenceIndex, 4)
        XCTAssertEqual(plan.usableCount, 8, "\(plan.frames.map(\.skipReason))")
    }

    /// All others are aligned to the photo in the middle, so it must be a good one.
    func testABadPhotoInTheMiddleDoesNotBecomeTheReference() async throws {
        let expected: [(Reader.Flaw, StarStackPlan.SkipReason)] = [
            (.otherSky, .noMatch), (.pushed, .cameraMoved), (.shaken, .longStars), (.turned, .cameraMoved)
        ]
        for (flaw, reason) in expected {
            let plan = try await StarStacker(reader: Reader(scene: scene(9), flaws: [4: flaw])).plan(photos(9))
            XCTAssertEqual(plan.frames.map(\.skipReason), (0..<9).map { $0 == 4 ? reason : nil }, "\(flaw)")
            XCTAssertNotEqual(plan.referenceIndex, 4, "\(flaw)")
        }
    }

    /// Without a majority the good photos still decide, and not the bad one between them.
    func testABadPhotoInTheMiddleOfAFewGoodOnes() async throws {
        let flaws: [Int: Reader.Flaw] = [0: .otherSky, 1: .otherSky, 2: .otherSky, 6: .otherSky, 4: .shaken]
        let plan = try await StarStacker(reader: Reader(scene: scene(8), flaws: flaws)).plan(photos(8))
        XCTAssertNotEqual(plan.referenceIndex, 4)
        XCTAssertEqual(plan.frames[4].skipReason, .longStars, "\(plan.frames.map(\.skipReason))")
    }

    /// A photo of the ground in between once took the stars of all others away.
    func testAPhotoWithAnotherHorizonDoesNotDecideWhereTheSkyIs() async throws {
        func skyShare(_ flaws: [Int: Reader.Flaw], _ shift: [Int: Int], usable: Int) async throws -> Double {
            let plan = try await StarStacker(reader: Reader(scene: scene(9), flaws: flaws, horizonShift: shift)).plan(photos(9))
            XCTAssertEqual(plan.usableCount, usable, "\(plan.frames.map(\.skipReason))")
            let sky = try XCTUnwrap(plan.sky).pixels
            return Double(sky.filter { $0 > 0.5 }.count) / Double(sky.count)
        }
        let right = try await skyShare([:], [:], usable: 9), ground = 245
        let one = try await skyShare([4: .otherSky], [4: ground], usable: 8)
        XCTAssertEqual(one, right, accuracy: 0.01)
        // The third one decides, and it is a bad one as well.
        let three = try await skyShare([5: .pushed], [4: ground, 3: ground, 5: 60], usable: 8)
        XCTAssertEqual(three, right, accuracy: 0.01)
    }

    /// Two photos of another sky fit nobody and once took the place of the reference.
    func testPhotosThatFitNobodyAreNoReference() async throws {
        let flaws: [Int: Reader.Flaw] = [2: .shaken, 3: .shaken, 4: .shaken, 5: .otherSky, 6: .otherSky]
        let plan = try await StarStacker(reader: Reader(scene: scene(9), flaws: flaws)).plan(photos(9))
        XCTAssertFalse([5, 6].contains(plan.referenceIndex))
        XCTAssertGreaterThanOrEqual(plan.usableCount, 4, "\(plan.frames.map(\.skipReason))")
    }

    func testAPhotoThatVanishesDuringTheAnalysisIsNamed() async throws {
        for vanishes in [Reader.Vanishing.beforeTheHorizon, .afterTheHorizon, .replacedByASmallerOne] {
            var reader = Reader(scene: scene(4))
            reader.vanishing = vanishes
            do {
                _ = try await StarStacker(reader: reader).plan(photos(4))
                XCTFail("The photo is gone")
            } catch {
                guard case .unreadable = error as? StarStackError else { return XCTFail("\(vanishes): \(error)") }
            }
        }
    }

    /// Whoever takes the camera away before the last photo ends turns it.
    func testAPhotoWithTwoViewsIsLeftOut() async throws {
        let plan = try await StarStacker(reader: Reader(scene: scene(8), flaws: [0: .turned, 7: .turned])).plan(photos(8))
        XCTAssertEqual(plan.frames.map(\.skipReason), [.cameraMoved, nil, nil, nil, nil, nil, nil, .cameraMoved])
    }

    func testTooFewPhotosAreRefused() async throws {
        do {
            _ = try await StarStacker(reader: Reader(scene: scene(4), flaws: [0: .missing, 1: .otherLens])).plan(photos(4))
            XCTFail("Two photos are not enough")
        } catch { XCTAssertEqual(error as? StarStackError, .tooFewPhotos(usable: 2)) }
    }

    // MARK: - Stacking

    func testMakesBothProductsNextToTheOtherPhotos() async throws {
        let line = NightScene.Line(frame: 2, from: SIMD2(10, 20), to: SIMD2(470, 150), light: 0.4)
        let scene = scene(5, lines: [line]), stacker = StarStacker(reader: Reader(scene: scene))
        let plan = try await stacker.plan(photos(5))
        var results: [StackImage] = []
        for product in [StarStackOptions.Product.milkyWay, .trails] {
            let steps = Steps()
            let done = try await stacker.stack(plan, options: StarStackOptions(product: product), in: folder, name: "DSC2") { steps.add($0, $1) }
            XCTAssertEqual(done.frameCount, 5)
            XCTAssertEqual(done.url.lastPathComponent, product == .milkyWay ? "DSC2.dng" : "DSC2-1.dng")
            XCTAssertEqual(steps.all.map(\.done), Array(1...(product == .milkyWay ? 5 : 10)))
            XCTAssertTrue(steps.all.allSatisfy { $0.done < $0.count })
            results.append(try RawStackFrameReader().frame(at: done.url, halfSize: false))
        }
        XCTAssertEqual(try names(), ["DSC2-1.dng", "DSC2.dng"])
        // The satellite of one photo is in neither of them.
        for result in results {
            var left: Float = 0
            for x in 40..<440 { left += result.value(x, 20 + (x - 10) * 130 / 460).y }
            XCTAssertLessThan(left / 400, 0.05)
        }
        // A star is a point in the first and a line in the second.
        let bright = { (image: StackImage) in (0..<240 * 480).filter { image.pixels[$0].y > 0.06 }.count }
        XCTAssertGreaterThan(bright(results[1]), bright(results[0]) * 2)
        // The ground is the same in both.
        for x in stride(from: 5, to: 470, by: 11) {
            XCTAssertEqual(results[0].value(x, 310).y, results[1].value(x, 310).y, accuracy: 0.0002)
        }
    }

    /// Nobody sees a little more light until the stack is edited.
    func testTheSkyIsAsBrightAsInTheReference() async throws {
        // Also when nobody could tell where the sky is.
        for findsSky in [true, false] {
            var results: [StackImage] = []
            let reader = Reader(scene: scene(6), flaws: [5: .litByACar], findsSky: findsSky)
            let plan = try await StarStacker(reader: reader).plan(photos(6))
            XCTAssertEqual(plan.usableCount, 6)
            XCTAssertEqual(plan.findsGround, findsSky)
            for flaws in [[:], [5: .litByACar]] as [[Int: Reader.Flaw]] {
                var reader = reader
                reader.flaws = flaws
                results.append(try await StarStacker(reader: reader).render(plan, options: StarStackOptions()).picture.image)
            }
            for y in stride(from: 0, to: 168, by: 24) {
                for x in stride(from: 0, to: 480, by: 24) {
                    let light = results.map { image in stackMedian((0..<24 * 24).map { image.value(x + $0 % 24, y + $0 / 24).z }) }
                    XCTAssertEqual(light[1], light[0], accuracy: 0.0012, "at \(x), \(y), \(findsSky)")
                }
            }
        }
    }

    /// The glow of a lamp is no light of the sky. Matching it once left a dark
    /// hole in the stack and a bright spot in the trails.
    func testALampInOnePhotoLeavesNoTrace() async throws {
        func made(_ flaws: [Int: Reader.Flaw]) async throws -> (plan: StarStackPlan, pictures: [StackImage]) {
            let stacker = StarStacker(reader: Reader(scene: scene(5), flaws: flaws)), plan = try await stacker.plan(photos(5))
            XCTAssertEqual(plan.usableCount, 5, "\(plan.frames.map(\.skipReason))")
            var pictures: [StackImage] = []
            for product in [StarStackOptions.Product.milkyWay, .trails] {
                pictures.append(try await stacker.render(plan, options: StarStackOptions(product: product)).picture.image)
            }
            return (plan, pictures)
        }
        async let middle = made([2: .lamp]), next = made([3: .lamp])
        let dark = try await made([:])
        XCTAssertEqual(dark.plan.referenceIndex, 2)
        XCTAssertFalse(dark.plan.hasLamps)
        for (name, lit) in [("the middle one", try await middle), ("the next one", try await next)] {
            XCTAssertTrue(lit.plan.hasLamps, name)
            // Everything takes its light from the reference.
            XCTAssertEqual(lit.plan.referenceIndex == 2, name == "the next one", name)
            for (product, pictures) in zip(["Milky Way", "trails"], zip(dark.pictures, lit.pictures)) {
                for y in stride(from: 0, to: 168, by: 12) {
                    for x in stride(from: 0, to: 480, by: 12) {
                        let light = [pictures.0, pictures.1].map { image in stackMedian((0..<144).map { image.value(x + $0 % 12, y + $0 / 12).y }) }
                        XCTAssertEqual(light[1], light[0], accuracy: 0.004, "\(product), \(name) at \(x), \(y)")
                    }
                }
            }
            // No small bright spots around the place of the lamp either, and
            // it is no ground.
            let sky = try [dark, lit].map { try XCTUnwrap($0.plan.sky) }
            for i in 0..<120 * 100 {
                let x = 270 + i % 120, y = 80 + i / 120
                // With another reference the stars are in other places.
                for (was, now) in zip(dark.pictures, lit.pictures) where lit.plan.referenceIndex == 2 {
                    XCTAssertLessThan(now.value(x, y).y - was.value(x, y).y, 0.15, "\(name) at \(x), \(y)")
                }
                XCTAssertEqual(sky[1].pixels[y / 2 * 240 + x / 2], sky[0].pixels[y / 2 * 240 + x / 2], accuracy: 0.3, "\(name) at \(x), \(y)")
            }
        }
    }

    /// Only the photos next to the reference are looked at for a better one,
    /// but a lamp can shine in any.
    func testALampFarFromTheReferenceIsFound() async throws {
        for (flaws, hasLamps) in [([:], false), ([8: .lamp], true)] as [([Int: Reader.Flaw], Bool)] {
            let plan = try await StarStacker(reader: Reader(scene: scene(9), flaws: flaws)).plan(photos(9))
            XCTAssertEqual(plan.hasLamps, hasLamps)
            XCTAssertEqual(plan.referenceIndex, 4)
        }
    }

    /// Photos of nothing but sky have no ground that could stay still.
    func testASkyWithoutGroundOffersNoGround() async throws {
        let plan = try await StarStacker(reader: Reader(scene: scene(4), hasGround: false)).plan(photos(4))
        XCTAssertEqual(plan.usableCount, 4)
        XCTAssertFalse(plan.findsGround)
    }

    func testPhotosTakenOutByTheUserAreNotUsed() async throws {
        let loaded = Steps()
        let reader = Reader(scene: scene(5), onLoad: { loaded.add($0, 0) }), stacker = StarStacker(reader: reader)
        let plan = try await stacker.plan(photos(5)), reference = plan.frames[plan.referenceIndex].url
        let done = try await stacker.stack(plan, options: StarStackOptions(), photos: Set(photos(5)).subtracting([reference]), in: folder, name: "a")
        XCTAssertEqual(done.frameCount, 4)
        XCTAssertFalse(loaded.all.contains { $0.done == Reader.index(reference) })
        do {
            _ = try await stacker.stack(plan, options: StarStackOptions(), photos: Set(photos(5).suffix(2)), in: folder, name: "b")
            XCTFail("Two photos are not enough")
        } catch { XCTAssertEqual(error as? StarStackError, .tooFewPhotos(usable: 2)) }
    }

    func testThePreviewFollowsEveryChoiceAndLooksLikeTheResult() async throws {
        let line = NightScene.Line(frame: 1, from: SIMD2(10, 20), to: SIMD2(470, 150), light: 0.4)
        let loaded = Steps()
        let night = NightScene(width: 480, height: 320, frames: 6, seconds: 90, starCount: 1100, lines: [line], hotPixelCount: 60)
        let reader = Reader(scene: night, onLoad: { loaded.add($0, 0) }), stacker = StarStacker(reader: reader)
        // Room for pictures of half the size.
        let plan = try await stacker.plan(photos(6), previewBytes: 6 * 240 * 160 * 8)
        let single = try XCTUnwrap(stacker.smallReference(plan))
        XCTAssertEqual([single.width, single.height], [240, 160])

        func light(_ options: StarStackOptions) async throws -> [Float] {
            let found = try await stacker.preview(plan, options: options)
            return try XCTUnwrap(found).image.light().pixels
        }
        let clean = try await light(StarStackOptions()), dirty = try await light(StarStackOptions(cleans: false))
        let trails = try await light(StarStackOptions(product: .trails))
        // The line stays when nothing is cleaned, and trails cover more sky.
        let withLine = zip(dirty, clean).filter { $0 - $1 > 0.02 }.count, withTrails = zip(trails, clean).filter { $0 - $1 > 0.02 }.count
        XCTAssertGreaterThan(withLine, 150)
        XCTAssertGreaterThan(withTrails, 150)
        XCTAssertTrue(loaded.all.isEmpty, "No photo is read again")
        let again = try await light(StarStackOptions())
        XCTAssertTrue(again == clean, "Looking at the trails changes nothing else")

        let result = try await stacker.render(plan, options: StarStackOptions())
        let real = result.picture.image.halfSizeLight().pixels
        let difference = zip(real, clean).map { abs($0 - $1) }.sorted()
        XCTAssertLessThan(difference[difference.count / 2], 0.0015)
        XCTAssertEqual(try names(), [], "Looking writes no file")
    }

    func testAPhotoLeftOutOnlyComesBackWhenItsPlaceIsKnown() async throws {
        let reader = Reader(scene: scene(7), flaws: [1: .clouds, 5: .shaken]), stacker = StarStacker(reader: reader)
        let plan = try await stacker.plan(photos(7), previewBytes: 1_000_000)
        XCTAssertEqual(plan.frames.map(\.canBeStacked), (0..<7).map { $0 != 1 })
        XCTAssertEqual(plan.frames.map(\.skipReason), [nil, .fewStars, nil, nil, nil, .longStars, nil])
        let all = try await stacker.stack(plan, options: StarStackOptions(), photos: Set(photos(7)), in: folder, name: "all")
        XCTAssertEqual(all.frameCount, 6)
        let good = try await stacker.stack(plan, options: StarStackOptions(), in: folder, name: "good")
        XCTAssertEqual(good.frameCount, 5)
    }

    func testASmallCopyOfAThinPictureStaysInsideIt() {
        let image = StackImage(width: 40, height: 3)
        for i in 0..<image.count { image.pixels[i] = SIMD4(1, 1, 1, 0) }
        let small = image.shrunk(by: 5)
        XCTAssertEqual([small.width, small.height], [13, 1])
        for i in 0..<small.count { XCTAssertEqual(small.pixels[i].x, 1, accuracy: 0.001) }
    }

    func testThePreviewStaysSmallHoweverManyPhotosThereAre() {
        for count in [3, 100, 3_000, 20_000] {
            let frames = StarStackSmallFrames(width: 3504, height: 2336, count: count, bytes: 300_000_000)
            let pixels = (3504 * 2 / frames.scale) * (2336 * 2 / frames.scale)
            XCTAssertLessThanOrEqual(pixels * 8 * count, 300_000_000, "\(count) photos")
        }
    }

    /// The decoder of a camera nobody tried may give values that are no number.
    func testValuesThatAreNoNumberDoNotStopTheFile() throws {
        let image = StackImage(width: 64, height: 48), url = folder.appendingPathComponent("odd.dng")
        for i in 0..<image.count { image.pixels[i] = SIMD4(0.2, 0.2, 0.2, 0) }
        image.pixels[100] = SIMD4(.nan, .infinity, -.infinity, .nan)
        let metadata = RawMetadata(pixelWidth: 64, pixelHeight: 48)
        try LinearDNG.write(image, origin: LinearDNG.Origin(metadata: metadata, white: SIMD2(0.38, 0.38), baselineExposure: 0), frameCount: 3, to: url)
        let bytes = try Data(contentsOf: url), start = bytes.count - 64 * 48 * 6 + 100 * 6
        let values = (0..<3).map { Int(bytes[start + 2 * $0]) + Int(bytes[start + 2 * $0 + 1]) << 8 }
        XCTAssertEqual(values, [0, 65535, 0])
    }

    /// A photo with an odd number of rows or columns has no black line at its edge.
    func testAnOddSizeHasNoBlackEdge() throws {
        let image = StackImage(width: 301, height: 201), url = folder.appendingPathComponent("odd.dng")
        for i in 0..<image.count { image.pixels[i] = SIMD4(0.2, 0.2, 0.2, 0) }
        let metadata = RawMetadata(pixelWidth: 301, pixelHeight: 201)
        try LinearDNG.write(image, origin: LinearDNG.Origin(metadata: metadata, white: SIMD2(0.38, 0.38), baselineExposure: 0), frameCount: 3, to: url)
        let half = try RawStackFrameReader().frame(at: url, halfSize: true), full = try RawStackFrameReader().frame(at: url, halfSize: false)
        XCTAssertEqual([half.width, half.height, full.width, full.height], [151, 101, 301, 201])
        // The size of the plan is twice the half.
        let whole = full.cropped(width: 302, height: 202)
        for i in 0..<whole.count { XCTAssertGreaterThan(whole.pixels[i].y, 0.1) }
    }

    func testAPartOfAPictureStaysInsideIt() throws {
        let image = StackImage(width: 40, height: 30)
        for i in 0..<image.count { image.pixels[i] = SIMD4(repeating: Float16(i % 40) / 400) }
        let picture = StarStackPicture(image), tone = StarStackTone(reference: image)
        let corner = try XCTUnwrap(picture.part(center: CGPoint(x: 1, y: 1), width: 10, height: 8, tone: tone))
        XCTAssertEqual([corner.width, corner.height], [10, 8])
        let large = try XCTUnwrap(picture.part(center: .zero, width: 99, height: 99, tone: tone))
        XCTAssertEqual([large.width, large.height], [40, 30])
        let bytes = try XCTUnwrap(large.dataProvider?.data as Data?), last = try XCTUnwrap(corner.dataProvider?.data as Data?)
        XCTAssertEqual(last[0], bytes[(22 * 40 + 30) * 4])
        XCTAssertLessThan(bytes[4 * 5], bytes[4 * 35])
    }

    func testAProblemLeavesNoFileBehind() async throws {
        let reader = Reader(scene: scene(4), flaws: [3: .breaksLater])
        let plan = try await StarStacker(reader: reader).plan(photos(4))
        func problem(_ stacker: StarStacker, _ target: URL? = nil) async -> StarStackError? {
            do {
                _ = try await stacker.stack(plan, options: StarStackOptions(), in: target ?? folder, name: "a")
                return nil
            } catch { return error as? StarStackError }
        }
        let broken = await problem(StarStacker(reader: reader))
        XCTAssertEqual(broken, .unreadable(path: "/photos/DSC3.ARW"))
        let full = await problem(StarStacker(reader: reader, freeBytes: { _ in 1_000_000 }))
        XCTAssertEqual(full, .notEnoughSpace(neededBytes: Int64(LinearDNG.byteCount(width: 480, height: 320)) + 200_000_000))
        let gone = folder.appendingPathComponent("gone")
        let missing = await problem(StarStacker(reader: reader), gone)
        XCTAssertEqual(missing, .folderUnavailable(path: gone.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let locked = await problem(StarStacker(reader: reader))
        XCTAssertEqual(locked, .folderNotWritable(path: folder.path))
        XCTAssertEqual(try names(), [])
    }

    func testCancellingLeavesNoFileBehind() async throws {
        let plan = try await StarStacker(reader: Reader(scene: scene(4))).plan(photos(4))
        for product in [StarStackOptions.Product.milkyWay, .trails] {
            let started = expectation(description: "second photo")
            started.assertForOverFulfill = false
            let gate = DispatchSemaphore(value: 0)
            let stacker = StarStacker(reader: Reader(scene: scene(4), onLoad: { if $0 == 1 { started.fulfill(); gate.wait() } }))
            let work = Task { [folder] in
                try await stacker.stack(plan, options: StarStackOptions(product: product), in: folder!, name: "a")
            }
            await fulfillment(of: [started], timeout: 60)
            work.cancel()
            gate.signal()
            do {
                _ = try await work.value
                XCTFail("The work was cancelled")
            } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
            XCTAssertEqual(try names(), [])
        }
    }

    // MARK: - Files

    func testTheFileOpensAsARAWWithTheValuesAndDataOfThePhotos() throws {
        let image = StackImage(width: 256, height: 128)
        for y in 0..<128 {
            for x in 0..<256 {
                let light = 0.002 * pow(750, Float(x / 32) / 7)
                image.pixels[y * 256 + x] = narrow(SIMD4(light, light * (y < 64 ? 1 : 0.7), light * (y < 64 ? 1 : 0.4), 0))
            }
        }
        let url = folder.appendingPathComponent("a.dng")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let metadata = RawMetadata(
            captureDate: date, cameraMake: "SONY", cameraModel: "ILCE-7M4", lensModel: "FE 20mm F1.8 G",
            isoSpeed: 3200, shutterSpeed: 1 / 30, aperture: 1.8, focalLengthMillimeters: 20
        )
        // About 3900 K.
        try LinearDNG.write(image, origin: .init(metadata: metadata, white: SIMD2(0.3853, 0.3815), baselineExposure: 0.4), frameCount: 15, to: url)

        let read = try RawStackFrameReader().frame(at: url, halfSize: false)
        XCTAssertEqual([read.width, read.height], [256, 128])
        for step in 0..<8 {
            for y in [32, 96] {
                let a = image.value(step * 32 + 16, y), b = read.value(step * 32 + 16, y)
                for channel in 0..<3 { XCTAssertEqual(b[channel], a[channel], accuracy: max(0.00005, a[channel] * 0.005), "step \(step) channel \(channel)") }
            }
        }
        let decoder = CoreImageRawDecoder()
        XCTAssertTrue(decoder.supportsFile(at: url))
        let found = try decoder.readMetadata(at: url)
        XCTAssertEqual(found.captureDate, date)
        XCTAssertEqual(found.cameraDisplayName, "SONY ILCE-7M4")
        XCTAssertEqual(found.lensModel, "FE 20mm F1.8 G")
        XCTAssertEqual(found.isoSpeed, 3200)
        XCTAssertEqual(try XCTUnwrap(found.shutterSpeed), 1 / 30, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(found.aperture), 1.8, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(found.focalLengthMillimeters), 20, accuracy: 1e-6)
        XCTAssertEqual(decoder.stackedPhotoCount(at: url), 15)
        let origin = try RawStackFrameReader().origin(of: url)
        XCTAssertEqual(origin.white.x, 0.3853, accuracy: 0.003)
        XCTAssertEqual(origin.white.y, 0.3815, accuracy: 0.003)
        XCTAssertEqual(origin.baselineExposure, 0.4, accuracy: 0.001)
    }

    func testTheFileLooksLikeThePhotosItWasMadeFrom() throws {
        let image = StackImage(width: 512, height: 256)
        let steps: [Float] = [0.001, 0.004, 0.008, 0.012, 0.02, 0.03, 0.05, 0.08, 0.12, 0.2, 0.3, 0.45, 0.6, 0.8, 1, 1.4]
        for i in 0..<image.count { image.pixels[i] = narrow(SIMD4(SIMD3(repeating: steps[(i % 512) / 32]), 0)) }
        let photo = folder.appendingPathComponent("photo.dng"), stack = folder.appendingPathComponent("stack.dng")
        try RawFile.write(image, to: photo, date: "2026:12:20 01:00:00")
        let reader = RawStackFrameReader()
        try LinearDNG.write(try reader.frame(at: photo, halfSize: false), origin: try reader.origin(of: photo), frameCount: 15, to: stack)
        let context = CIContext(options: [.workingColorSpace: LinearDNG.colorSpace])
        func look(_ url: URL) throws -> StackImage {
            let shown = try CoreImageRawDecoder().decode(RawDecodeRequest(url: url, quality: .full)), result = StackImage(width: 512, height: 256)
            context.render(
                shown.image, toBitmap: result.pixels, rowBytes: 512 * 8, bounds: shown.image.extent, format: .RGBAh,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
            )
            return result
        }
        let before = try look(photo), after = try look(stack)
        for (index, step) in steps.enumerated() {
            for channel in 0..<3 {
                XCTAssertEqual(after.value(index * 32 + 16, 128)[channel], before.value(index * 32 + 16, 128)[channel], accuracy: 0.006, "light \(step)")
            }
        }
    }

    /// The decoder darkens the shadows of every camera by another amount.
    func testTheFileKeepsHowTheCameraDarkensItsShadows() throws {
        let image = StackImage(width: 512, height: 256)
        for i in 0..<image.count { image.pixels[i] = SIMD4(0.012, 0.012, 0.012, 0) }
        func light(_ bias: Double?) throws -> Float {
            let url = folder.appendingPathComponent("\(bias ?? -1).dng")
            var origin = LinearDNG.Origin(metadata: RawMetadata(cameraMake: "SONY"), white: SIMD2(0.38, 0.38), baselineExposure: 0.4)
            if let bias { origin.shadowBias = bias }
            try LinearDNG.write(image, origin: origin, frameCount: 30, to: url)
            XCTAssertEqual(CoreImageRawDecoder().stackedPhotoCount(at: url), 30)
            XCTAssertEqual(try RawStackFrameReader().frame(at: url, halfSize: false).value(32, 32).y, 0.012, accuracy: 0.0001)
            let shown = try CoreImageRawDecoder().decode(RawDecodeRequest(url: url, quality: .full)).image
            var pixel = [Float](repeating: 0, count: 4)
            CIContext().render(
                shown, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 32, y: 32, width: 1, height: 1), format: .RGBAf,
                colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
            )
            return pixel[1]
        }
        let usual = try light(5), sony = try light(3), none = try light(0)
        XCTAssertEqual(try light(nil), usual, accuracy: 0.00001)
        // A thousandth each, raised by the baseline exposure of the camera.
        XCTAssertEqual(none - usual, 0.0066, accuracy: 0.0015)
        XCTAssertEqual((none - sony) / (none - usual), 0.6, accuracy: 0.05)
    }

    func testTheFileCanBeEditedAndExportedLikeAPhoto() async throws {
        let scene = scene(3), url = folder.appendingPathComponent("stack.dng")
        let metadata = RawMetadata(captureDate: Date(timeIntervalSince1970: 1_800_000_000), cameraMake: "SONY", cameraModel: "ILCE-7M4")
        try LinearDNG.write(
            scene.render(1), origin: .init(metadata: metadata, white: SIMD2(0.3853, 0.3815), baselineExposure: 0.4), frameCount: 3, to: url
        )
        var lights: [Int] = []
        for exposure in [0.0, 2] {
            var adjustments = PhotoAdjustments()
            adjustments.exposure = exposure
            let done = try await PhotoExporter().export(ExportRequest(
                sourceURL: url, adjustments: adjustments, destinationDirectory: folder, baseFilename: "export"
            ))
            XCTAssertEqual(done.pixelSize, CGSize(width: 480, height: 320))
            let picture = try XCTUnwrap(CIImage(contentsOf: done.url))
            var mean = [UInt8](repeating: 0, count: 4)
            CIContext().render(
                picture.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: picture.extent)]),
                toBitmap: &mean, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
            )
            lights.append(Int(mean[1]))
        }
        XCTAssertGreaterThan(lights[0], 2)
        XCTAssertGreaterThan(lights[1], lights[0] + 20)
    }

    func testDamagedCameraValuesDoNotStopTheFile() throws {
        let metadata = RawMetadata(isoSpeed: 9_999_999, shutterSpeed: 1e30, aperture: -1, focalLengthMillimeters: .infinity)
        for white in [SIMD2(0.0, 0.0), SIMD2(Double.nan, 0.3)] {
            let url = folder.appendingPathComponent("\(UUID().uuidString).dng")
            let origin = LinearDNG.Origin(metadata: metadata, white: white, baselineExposure: -1e8)
            try LinearDNG.write(StackImage(width: 256, height: 256), origin: origin, frameCount: 3, to: url)
            XCTAssertTrue(CoreImageRawDecoder().supportsFile(at: url))
        }
    }

    func testReadingARAWInStripsGivesTheSamePixelsAndLeavesItAlone() throws {
        // Higher than one strip.
        let scene = NightScene(width: 320, height: 1300, frames: 1, starCount: 900, hotPixelCount: 60)
        let url = folder.appendingPathComponent("a.dng")
        try RawFile.write(scene.render(0), to: url, date: "2026:12:20 01:00:00")
        let before = SHA256.hash(data: try Data(contentsOf: url))
        let strips = try RawStackFrameReader().frame(at: url, halfSize: false)

        let image = try CoreImageRawDecoder().decodeLinear(at: url, halfSize: false).image
        let whole = StackImage(width: 320, height: 1300)
        CIContext(options: [.workingColorSpace: LinearDNG.colorSpace, .workingFormat: CIFormat.RGBAh]).render(
            image.clampedToExtent(), toBitmap: whole.pixels, rowBytes: 320 * 8, bounds: image.extent, format: .RGBAh, colorSpace: LinearDNG.colorSpace
        )
        for i in 0..<whole.count where whole.pixels[i] != strips.pixels[i] {
            return XCTFail("Another value in row \(i / 320), column \(i % 320)")
        }
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: url)), before)
    }
}

/// Collects what is reported from other threads.
private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [(done: Int, count: Int)] = []
    func add(_ done: Int, _ count: Int) { lock.withLock { steps.append((done, count)) } }
    var all: [(done: Int, count: Int)] { lock.withLock { steps } }
}

private extension NightScene {
    static func mirrored(_ image: StackImage) -> StackImage {
        let result = StackImage(width: image.width, height: image.height)
        for y in 0..<image.height { for x in 0..<image.width { result.pixels[y * image.width + x] = image.pixels[(y + 1) * image.width - 1 - x] } }
        return result
    }

    /// Every star becomes a line of fifteen pixels.
    static func shaken(_ image: StackImage) -> StackImage {
        let result = StackImage(width: image.width, height: image.height)
        for y in 0..<image.height {
            for x in 0..<image.width {
                var sum = SIMD4<Float>.zero
                for step in 0..<15 { sum += image.value(min(image.width - 1, x + step), y) }
                result.pixels[y * image.width + x] = narrow(sum / 15)
            }
        }
        return result
    }

    static func pushed(_ image: StackImage) -> StackImage {
        let result = StackImage(width: image.width, height: image.height)
        for y in 0..<image.height {
            for x in 0..<image.width {
                result.pixels[y * image.width + x] = narrow(image.value(min(image.width - 1, max(0, x - 9)), min(image.height - 1, y + 6)))
            }
        }
        return result
    }

    static func halved(_ image: StackImage) -> StackImage {
        let result = StackImage(width: image.width / 2, height: image.height / 2)
        for y in 0..<result.height {
            for x in 0..<result.width {
                let sum = image.value(2 * x, 2 * y) + image.value(2 * x + 1, 2 * y) + image.value(2 * x, 2 * y + 1) + image.value(2 * x + 1, 2 * y + 1)
                result.pixels[y * result.width + x] = narrow(sum / 4)
            }
        }
        return result
    }
}
