import CoreGraphics
import CoreImage
import XCTest
@testable import RawProcessingCore

final class FirstEditCloudTests: XCTestCase {
    /// A sky over dark ground. Every brightness is gamma-encoded.
    private struct Scene {
        var width = 160
        var height = 120
        var horizon = 0.6
        var sky = 0.65
        var clouds = 0.04
        var noise = 0.0
        var ground = 0.05
        /// Bright ground that rises into the sky band on the right.
        var hill = 0.0
        /// Share of the sky, from the left, that is pure white.
        var blown = 0.0
        /// Brightness of the ground in the picture before the highlights came down.
        var groundBefore: Double?
        /// A dark lens corner at the top left, as a share of the width.
        var corner = 0.0
        /// Strength of upright streaks, like water that falls in front of the sky.
        var streaks = 0.0
    }

    private func isSky(_ scene: Scene, x: Int, y: Int) -> Bool {
        let top = x > scene.width / 2 ? scene.horizon - scene.hill : scene.horizon
        return Double(y) < top * Double(scene.height)
    }

    private func solver(_ scene: Scene) throws -> FirstEditCloudSolver {
        var before = scene
        before.ground = scene.groundBefore ?? scene.ground
        return try FirstEditCloudSolver(frame: frame(scene), shown: frame(before), sky: skyGrid(scene))
    }

    private func skyGrid(_ scene: Scene) -> FirstEditSkyGrid {
        let cells = (0..<scene.width * scene.height).map { isSky(scene, x: $0 % scene.width, y: $0 / scene.width) }
        return FirstEditSkyGrid(width: scene.width, height: scene.height, isSky: cells)
    }

    private func frame(_ scene: Scene) throws -> FirstEditFrame {
        let width = scene.width, height = scene.height
        var generator = SystemLikeGenerator(state: 7)
        var values = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let cell = y * width + x
                var value = scene.ground
                if isSky(scene, x: x, y: y) {
                    let u = Double(x) / Double(width), v = Double(y) / Double(height)
                    value = scene.sky + scene.clouds * sin(u * 16) * cos(v * 20)
                        + scene.noise * Double.random(in: -1...1, using: &generator)
                        + scene.streaks * sin(u * 60)
                    if u < scene.blown { value = 1 }
                    value -= max(0, scene.corner - u - v) * 2
                }
                let linear = value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                for channel in 0..<3 { values[cell * 4 + channel] = Float(linear) }
            }
        }
        let image = CIImage(
            bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: width * 16,
            size: CGSize(width: width, height: height), format: .RGBAf,
            colorSpace: ImageRenderService.workingColorSpace
        )
        return try XCTUnwrap(FirstEditFrame.make(from: image, scaleFactor: 1))
    }

    private struct SystemLikeGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private func refusal(_ scene: Scene) throws -> FirstEditCloudRefusal? {
        guard case .leftAlone(let reason) = try solver(scene).solve(highlights: nil) else { return nil }
        return reason
    }

    // MARK: - Solver

    func testCloudsThatAreInThePhotoBecomeStronger() throws {
        guard case .suggested(let recipe) = try solver(Scene()).solve(highlights: nil) else {
            return XCTFail("a sky with soft clouds must get a suggestion")
        }
        XCTAssertGreaterThan(recipe.contrast, 0)
        XCTAssertLessThan(recipe.exposure, 0)
        XCTAssertNil(recipe.highlights)
        XCTAssertGreaterThan(recipe.fade.y, 0.3)
        XCTAssertLessThan(recipe.fade.y, 0.6)
    }

    func testLeavesThePhotoAloneForEveryReason() throws {
        XCTAssertEqual(try refusal(Scene(horizon: 0.06)), .noSky)
        XCTAssertEqual(try refusal(Scene(sky: 0.12)), .tooDark)
        XCTAssertEqual(try refusal(Scene(clouds: 0)), .noClouds)
        XCTAssertEqual(try refusal(Scene(clouds: 0.15)), .tooWeak)
        XCTAssertEqual(try refusal(Scene(noise: 0.04)), .noise)
        XCTAssertEqual(try refusal(Scene(horizon: 0.22, sky: 0.8)), .brightEdges)
        XCTAssertEqual(try refusal(Scene(horizon: 0.8, ground: 0.75, hill: 0.75)), .darkGround)
    }

    func testAWaterfallInFrontOfTheSkyIsNotACloud() throws {
        XCTAssertEqual(try refusal(Scene(clouds: 0.01, streaks: 0.03)), .noClouds)
        XCTAssertNil(try refusal(Scene(clouds: 0.04, streaks: 0.002)))
    }

    /// Darkening a white sky paints it grey and brings out nothing.
    func testAWhiteSkyWithoutDetailIsLeftAlone() throws {
        XCTAssertEqual(try refusal(Scene(sky: 0.9, blown: 0.3)), .noClouds)
        XCTAssertFalse(try solver(Scene(sky: 0.9, blown: 0.3)).needsHighlightRecovery)
        XCTAssertNotEqual(try refusal(Scene(sky: 0.9, blown: 0.1)), .noClouds)
    }

    func testADarkLensCornerIsNotACloud() throws {
        XCTAssertEqual(try refusal(Scene(clouds: 0.002, corner: 0.25)), .falseBands)
        XCTAssertNil(try refusal(Scene()))
    }

    /// Bringing the highlights down darkens faces and waterfalls too, before
    /// any cloud layer exists.
    func testPeopleThatTurnDarkWithTheHighlightsCount() throws {
        XCTAssertNil(try refusal(Scene(ground: 0.4)))
        XCTAssertEqual(try refusal(Scene(ground: 0.4, groundBefore: 0.5)), .darkGround)
    }

    func testSkyInThinStripesIsNotCalledDark() throws {
        let stripes = (0..<160 * 120).map { ($0 % 160) % 8 < 4 }
        let solver = try FirstEditCloudSolver(
            frame: solver(Scene()).frame, sky: FirstEditSkyGrid(width: 160, height: 120, isSky: stripes)
        )
        XCTAssertEqual(try solver.solve(highlights: nil), .leftAlone(.noSky))
    }

    /// False bands rarely survive the lighter touch, so this checks the rule itself.
    func testTheFinishedPictureIsCheckedInOrder() {
        func refusal(
            gain: Double = 1.5, falseShare: Double = 0.5, noise: Double = 0.01, edge: Double = 0, ground: Double = 0,
            spill: Double = 0
        ) -> FirstEditCloudRefusal? {
            FirstEditCloudSolver.refusal(
                gain: gain, falseShare: falseShare, limit: 0.7, noise: noise, edge: edge, ground: ground,
                spill: spill
            )
        }
        XCTAssertNil(refusal())
        XCTAssertEqual(refusal(falseShare: 0.71), .falseBands)
        XCTAssertEqual(refusal(gain: 1.14, falseShare: 0.71), .tooWeak)
        XCTAssertEqual(refusal(noise: 0.017), .noise)
        XCTAssertEqual(refusal(edge: 0.051), .brightEdges)
        XCTAssertEqual(refusal(ground: 0.031), .darkGround)
        XCTAssertEqual(refusal(spill: 0.51), .darkGround)
    }

    func testOnlyAVeryBrightSkyNeedsItsHighlightsBack() throws {
        XCTAssertTrue(try solver(Scene(sky: 0.85)).needsHighlightRecovery)
        XCTAssertFalse(try solver(Scene(sky: 0.7)).needsHighlightRecovery)
        XCTAssertFalse(try solver(Scene(horizon: 0.06, sky: 0.85)).needsHighlightRecovery)
    }

    func testCancellingStopsTheSearch() throws {
        XCTAssertThrowsError(try solver(Scene()).solve(highlights: nil, isCancelled: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    // MARK: - Layers

    private let recipe = FirstEditCloudRecipe(
        highlights: -60, luminanceMin: 0.3, fade: FirstEditFade(y: 0.45, range: 0.2),
        exposure: -0.9, contrast: 100, saturation: -40, secondExposure: -0.1, secondContrast: 60
    )

    func testLayersAreBrightnessRangesWithAStraightFade() throws {
        let layers = recipe.layers(strength: 70)
        XCTAssertEqual(layers.count, 2)
        for layer in layers {
            XCTAssertEqual(layer.kind, .luminanceRange)
            XCTAssertEqual(layer.name, FirstEditCloudLayer.name)
            XCTAssertEqual(layer.opacity, 70)
            XCTAssertEqual(layer.components?.map(\.kind), [.luminanceRange, .linearGradient])
            XCTAssertEqual(layer.components?.last?.operation, .intersect)
            XCTAssertEqual(FirstEditCloudLayer.fade(of: layer), recipe.fade)
        }
        XCTAssertFalse(LocalAdjustmentRenderer.usesSkyMask(layers))
        XCTAssertEqual(recipe.layers(strength: 70), layers, "a rebuilt preview must be equal")

        let saved = try JSONDecoder().decode([LocalAdjustment].self, from: JSONEncoder().encode(layers))
        XCTAssertEqual(saved, layers)
        XCTAssertTrue(FirstEditCloudLayer.contains(saved))
    }

    func testARenamedLayerBelongsToTheUser() {
        var layer = recipe.layers()[0]
        XCTAssertTrue(FirstEditCloudLayer.isAutomatic(layer))
        layer.name = "My clouds"
        XCTAssertFalse(FirstEditCloudLayer.isAutomatic(layer))
        XCTAssertNil(FirstEditCloudLayer.fade(of: layer))
        let moved = FirstEditCloudLayer.setting(FirstEditFade(y: 0.1, range: 0.1), on: layer)
        XCTAssertEqual(moved, layer)
    }

    func testRequestIgnoresAutomaticLayersOnly() {
        var adjustments = PhotoAdjustments()
        let own = LocalAdjustment(kind: .linearGradient, name: "Mine")
        adjustments.localAdjustments = recipe.layers() + [own]
        let request = FirstEditRequest(url: URL(fileURLWithPath: "/tmp/x"), adjustments: adjustments)
        XCTAssertEqual(request.adjustments.localAdjustments, [own])
    }

    // MARK: - Crop conversion

    private let sizes = CGSize(width: 240, height: 360)

    private func picture() -> CIImage {
        let width = Int(sizes.width), height = Int(sizes.height)
        var values = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value = Float(0.35 + 0.3 * sin(Double(x) / 17) * cos(Double(y) / 23))
                for channel in 0..<3 { values[(y * width + x) * 4 + channel] = value }
            }
        }
        return CIImage(
            bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: width * 16, size: sizes,
            format: .RGBAf, colorSpace: ImageRenderService.workingColorSpace
        )
    }

    private func bytes(_ image: CIImage) throws -> [UInt8] {
        let extent = image.extent.integral
        var values = [UInt8](repeating: 0, count: Int(extent.width * extent.height) * 4)
        values.withUnsafeMutableBytes {
            FirstEditPixels.context.render(
                image, toBitmap: $0.baseAddress!, rowBytes: Int(extent.width) * 4, bounds: extent,
                format: .RGBA8, colorSpace: ImageRenderService.outputColorSpace
            )
        }
        return values
    }

    private func layers(_ fade: FirstEditFade) -> [LocalAdjustment] {
        recipe.layers().map { FirstEditCloudLayer.setting(fade, on: $0) }
    }

    /// The right answer is the full picture with clouds, cropped afterwards.
    func testConvertedFadeMatchesTheCroppedPicture() throws {
        // Crops on whole pixels, so both pictures contain the same pixels.
        let first = NormalizedCropRect(x: 0.1, y: 0.2, width: 0.75, height: 0.75)
        let second = NormalizedCropRect(x: 0.25, y: 0.05, width: 0.5, height: 0.9)
        let picture = picture()
        let whole = LocalAdjustmentRenderer.apply(layers(recipe.fade), to: picture)

        var fade = recipe.fade, previous: NormalizedCropRect?
        for crop in [first, second, nil] {
            fade = fade.converted(from: previous, to: crop, fullFrameSize: sizes)
            XCTAssertTrue(fade.isRepresentable)
            var geometry = GeometryAdjustments()
            geometry.crop = crop
            let expected = try bytes(GeometryRenderer.apply(geometry, to: whole))
            let actual = try bytes(LocalAdjustmentRenderer.apply(
                layers(fade), to: GeometryRenderer.apply(geometry, to: picture)
            ))
            XCTAssertEqual(actual.count, expected.count)
            let worst = zip(actual, expected).map { abs(Int($0) - Int($1)) }.max()
            XCTAssertLessThanOrEqual(try XCTUnwrap(worst), 1, "crop \(String(describing: crop))")
            previous = crop
        }
        XCTAssertEqual(fade.y, recipe.fade.y, accuracy: 1e-12)
        XCTAssertEqual(fade.range, recipe.fade.range, accuracy: 1e-12)
    }

    func testAFadeOutsideTheCropIsReportedInsteadOfClamped() {
        let ground = NormalizedCropRect(x: 0, y: 0.5, width: 1, height: 0.5)
        let fade = recipe.fade.converted(from: nil, to: ground, fullFrameSize: sizes)
        XCTAssertLessThan(fade.y, 0)
        XCTAssertFalse(fade.isRepresentable)
        // Going back restores the position, because nothing was clamped.
        let back = fade.converted(from: ground, to: nil, fullFrameSize: sizes)
        XCTAssertEqual(back.y, recipe.fade.y, accuracy: 1e-12)
    }
}
