import CoreGraphics
import CoreImage
import Foundation

/// The edited photo, small and in linear light, before any cloud layer.
package struct FirstEditFrame: @unchecked Sendable {
    /// Longest edge at most `FirstEditFrame.maximumPixelDimension`.
    let image: CGImage
    /// Pixel scale of `image` relative to the native photo.
    let scaleFactor: Double
    /// Size of the rendered frame that `image` was made from.
    let sourceSize: CGSize

    static let maximumPixelDimension: CGFloat = 700

    static func make(from image: CIImage, scaleFactor: Double) -> FirstEditFrame? {
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return nil }
        let scale = min(1, maximumPixelDimension / max(extent.width, extent.height))
        let bounds = CGRect(
            x: 0, y: 0, width: max(1, (extent.width * scale).rounded(.down)),
            height: max(1, (extent.height * scale).rounded(.down))
        )
        let small = image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: bounds)
        guard let baked = FirstEditPixels.context.createCGImage(
            small, from: bounds, format: .RGBAh, colorSpace: ImageRenderService.workingColorSpace
        ) else { return nil }
        return FirstEditFrame(image: baked, scaleFactor: scaleFactor * Double(scale), sourceSize: extent.size)
    }
}

/// Strengthens the clouds that are already in the photo, or says why not.
///
/// The constants come from the offline trial that the user accepted
/// (docs/superpowers/specs/2026-12-23-one-tap-clouds-and-crop.md, appendix A).
struct FirstEditCloudSolver {
    static let gridDimension = 384
    static let minimumSkyShare = 0.08
    static let brightSkyMedian = 0.75
    static let recoveredHighlights = -60.0
    static let maximumBlownShare = 0.15
    static let maximumSpill = 0.5
    static let minimumEvenness = 0.6
    static let maximumUprightness = 1.1

    let frame: FirstEditFrame
    let sky: FirstEditSkyGrid
    private let start: CIImage
    /// The picture that the user sees now, before the highlights came down.
    private let shown: CIImage
    private let cells: [Int]

    init(frame: FirstEditFrame, shown: FirstEditFrame? = nil, sky: FirstEditSkyGrid) {
        self.frame = frame
        self.sky = sky
        start = CIImage(cgImage: frame.image)
        self.shown = shown.map { CIImage(cgImage: $0.image) } ?? start
        let inner = FirstEditSkyGrid.eroded(sky.isSky, width: sky.width, height: sky.height, steps: 4)
        cells = inner.indices.filter { inner[$0] }
    }

    static func gridSize(for size: CGSize, dimension: Int) -> (width: Int, height: Int) {
        let scale = CGFloat(dimension) / max(size.width, size.height)
        return (max(1, Int(size.width * scale)), max(1, Int(size.height * scale)))
    }

    private func pixels(_ image: CIImage) -> FirstEditPixels {
        FirstEditPixels.sample(image, width: sky.width, height: sky.height)
    }

    /// A very bright sky needs its highlights back before clouds can grow.
    var needsHighlightRecovery: Bool {
        guard sky.share >= Self.minimumSkyShare else { return false }
        let pixels = pixels(start)
        return FirstEditSkyMeasure.median(pixels, in: cells) > Self.brightSkyMedian
            && blownShare(pixels) <= Self.maximumBlownShare
    }

    /// Pure white sky holds no clouds. Darkening it only paints it grey.
    private func blownShare(_ pixels: FirstEditPixels) -> Double {
        let blown = cells.filter { cell in (0..<3).allSatisfy { pixels.values[cell * 4 + $0] > 0.985 } }
        return Double(blown.count) / Double(max(1, cells.count))
    }

    /// Brightness change from side to side, relative to the change from top to bottom.
    private func uprightness(_ pixels: FirstEditPixels) -> Double {
        let luma = pixels.luma, width = sky.width
        var across = 0.0, down = 0.0
        for cell in cells {
            let x = cell % width, y = cell / width
            guard x > 0, y > 0, x < width - 1, y < sky.height - 1 else { continue }
            across += Double(abs(luma[cell + 1] - luma[cell - 1]))
            down += Double(abs(luma[cell + width] - luma[cell - width]))
        }
        return across / max(down, 1e-9)
    }

    /// Every strength searches the same steps, so most sky levels are known already.
    private struct TrialKey: Hashable {
        let contrast: Double
        let exposure: Double
    }

    private struct Trial {
        var recipe: FirstEditCloudRecipe
        var measure: FirstEditSkyMeasure
    }

    func solve(highlights: Double?, isCancelled: () -> Bool = { Task.isCancelled }) throws -> FirstEditCloudResult {
        let before = pixels(start), base = FirstEditSkyMeasure(before, cells: cells), shownPixels = pixels(shown)
        // Sky in pieces too thin to measure says nothing about its brightness.
        if sky.share < Self.minimumSkyShare || cells.count <= 200 { return .leftAlone(.noSky) }
        if base.median < 0.2 { return .leftAlone(.tooDark) }
        if base.cloud < 0.007 || blownShare(shownPixels) > Self.maximumBlownShare { return .leftAlone(.noClouds) }
        // Water that falls in front of the sky has upright streaks. Clouds lie flat.
        if uprightness(before) > Self.maximumUprightness { return .leftAlone(.noClouds) }
        // One dark lens corner is not a sky full of clouds.
        if base.evenness < Self.minimumEvenness { return .leftAlone(.falseBands) }

        // Dusk takes a light touch; a bright grey sky can take more.
        let brightness = min(max((base.median - 0.55) / 0.25, 0), 1)
        let fullGoal = min(1.25 + 0.95 * brightness, 0.057 / base.cloud)
        let drop = 0.09 + 0.05 * brightness
        let band = sky.bottom * 0.17
        let height = Double(sky.height), width = Double(sky.width)
        let plan = FirstEditCloudRecipe(
            highlights: highlights,
            luminanceMin: 0.6 * Self.linear(base.low),
            fade: FirstEditFade(y: sky.bottom - band, range: 2 * (band + 0.02) * height / hypot(width, height)),
            exposure: 0, contrast: 0, saturation: 0
        )

        // Too much false shading at full strength: try a lighter touch first.
        var strength = 1.0, limit = 0.92
        var medians: [TrialKey: Double] = [:]
        var best = try strongest(
            plan, base: base, goal: fullGoal, level: base.median - drop, light: false, &medians, isCancelled
        )
        while true {
            limit = strength == 1 ? 0.92 : 0.7
            if base.growth(to: best.measure).invented <= base.cloud * limit || strength < 0.25 { break }
            strength -= 0.1
            best = try strongest(
                plan, base: base, goal: 1 + (fullGoal - 1) * strength, level: base.median - drop * strength,
                light: true, &medians, isCancelled
            )
        }

        var recipe = best.recipe, measure = best.measure
        for saturation in stride(from: 0.0, through: -60, by: -10) {
            if isCancelled() { throw CancellationError() }
            recipe.saturation = saturation
            measure = FirstEditSkyMeasure(pixels(applying(recipe)), cells: cells)
            if measure.chroma <= base.chroma * 1.02 { break }
        }
        recipe.exposure = (recipe.exposure * 100).rounded() / 100

        let after = pixels(applying(recipe)).luma
        let change = zip(after, before.luma).map { Double($0 - $1) }
        let growth = base.growth(to: measure)
        let refusal = Self.refusal(
            gain: growth.gain, falseShare: growth.invented / base.cloud, limit: limit, noise: measure.noise,
            edge: brightEdge(change), ground: groundChange(change),
            spill: spill(zip(after, shownPixels.luma).map { Double($0 - $1) })
        )
        if let refusal { return .leftAlone(refusal) }
        return .suggested(recipe)
    }

    /// Checks the finished picture. The first problem found is the one to show.
    static func refusal(
        gain: Double, falseShare: Double, limit: Double, noise: Double, edge: Double, ground: Double, spill: Double
    ) -> FirstEditCloudRefusal? {
        if gain < 1.15 { return .tooWeak }
        if falseShare > limit { return .falseBands }
        if noise > 0.016 { return .noise }
        if edge > 0.05 { return .brightEdges }
        if ground > 0.03 || spill > maximumSpill { return .darkGround }
        return nil
    }

    /// The contrast whose cloud growth is nearest to the goal.
    private func strongest(
        _ plan: FirstEditCloudRecipe, base: FirstEditSkyMeasure, goal: Double, level: Double,
        light: Bool, _ medians: inout [TrialKey: Double], _ isCancelled: () -> Bool
    ) throws -> Trial {
        var best = try trial(plan, contrast: 20, level: level, &medians, isCancelled)
        func distance(_ trial: Trial) -> Double { abs(base.growth(to: trial.measure).gain - goal) }
        if light {
            for contrast in [0.0, 10] {
                let next = try trial(plan, contrast: contrast, level: level, &medians, isCancelled)
                if distance(next) < distance(best) { best = next }
            }
        }
        for contrast in stride(from: 40.0, through: 200, by: 20) {
            let next = try trial(plan, contrast: contrast, level: level, &medians, isCancelled)
            if distance(next) < distance(best) { best = next }
            if base.growth(to: next.measure).gain > goal { break }
        }
        return best
    }

    /// Finds the exposure that brings the sky to `level` at this contrast.
    private func trial(
        _ plan: FirstEditCloudRecipe, contrast: Double, level: Double,
        _ medians: inout [TrialKey: Double], _ isCancelled: () -> Bool
    ) throws -> Trial {
        var recipe = plan
        recipe.contrast = min(contrast, 100)
        recipe.secondContrast = max(0, contrast - 100)
        recipe.secondExposure = recipe.secondContrast > 0 ? -0.1 : 0
        var low = -2.5, high = 0.6
        var last: FirstEditPixels?
        for _ in 0..<8 {
            if isCancelled() { throw CancellationError() }
            recipe.exposure = (low + high) / 2
            let key = TrialKey(contrast: contrast, exposure: recipe.exposure)
            let median: Double
            if let known = medians[key] {
                median = known
                last = nil
            } else {
                let result = pixels(applying(recipe))
                median = FirstEditSkyMeasure.median(result, in: cells)
                medians[key] = median
                last = result
            }
            if median > level { high = recipe.exposure } else { low = recipe.exposure }
        }
        return Trial(recipe: recipe, measure: FirstEditSkyMeasure(last ?? pixels(applying(recipe)), cells: cells))
    }

    private func applying(_ recipe: FirstEditCloudRecipe) -> CIImage {
        LocalAdjustmentRenderer.apply(recipe.layers(), to: start, scaleFactor: frame.scaleFactor)
    }

    /// How much brighter the sky stays right next to the horizon.
    private func brightEdge(_ change: [Double]) -> Double {
        let distances = sky.distances()
        func average(_ range: ClosedRange<Int>) -> Double {
            Self.mean(change.indices.lazy.filter { range.contains(distances[$0]) }.map { change[$0] })
        }
        return average(2...4) - average(9...15)
    }

    private func groundChange(_ change: [Double]) -> Double {
        let ground = FirstEditSkyGrid.eroded(sky.isSky.map { !$0 }, width: sky.width, height: sky.height, steps: 3)
        return Self.mean(change.indices.lazy.filter { ground[$0] }.map { abs(change[$0]) })
    }

    /// Everything outside the sky that changes visibly, such as a face or a
    /// waterfall, as a share of the sky.
    private func spill(_ change: [Double]) -> Double {
        let other = FirstEditSkyGrid.eroded(sky.isSky.map { !$0 }, width: sky.width, height: sky.height, steps: 3)
        let changed = change.indices.lazy.filter { other[$0] && abs(change[$0]) > 0.04 }.count
        return Double(changed) / Double(max(1, cells.count))
    }

    private static func mean(_ values: some Sequence<Double>) -> Double {
        var sum = 0.0, count = 0.0
        for value in values { sum += value; count += 1 }
        return count == 0 ? 0 : sum / count
    }

    private static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
}
