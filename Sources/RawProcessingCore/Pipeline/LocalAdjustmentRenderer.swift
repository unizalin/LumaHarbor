@preconcurrency import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics
import Foundation

/// Applies `PhotoAdjustments.localAdjustments` to an already-decoded image
/// (design spec §6.6, roadmap Phase 4 "Task 4.2: Linear gradient render").
///
/// Runs *after* `GeometryRenderer` in both `CoreImagePreviewRenderer` and
/// `PhotoExporter`, matching `GeometryRenderer`'s own crop-goes-last
/// reasoning: a linear gradient's `x`/`y` anchor is a point the user placed
/// by dragging on the displayed (already rotated/cropped/straightened)
/// preview, so it must be interpreted in that same coordinate space, not the
/// pre-geometry source.
///
/// Both `.linearGradient` (Task 4.2) and `.spotHeal` (Task 4.4) entries are
/// applied here. A `.spotHeal` entry's own `.adjustments` (the shared mini
/// basic-adjustment patch) is ignored -- design spec §6.7 lists no
/// mini-adjustment fields for spot heal the way §6.6 does for gradients;
/// heal/clone is a content operation, not a tonal one.
public enum LocalAdjustmentRenderer {
    /// `skyMask` is the sky mask in the same (post-geometry) space as `image`,
    /// from `SkyMaskResolution.renderMask`. `nil` renders every `.sky` mask empty.
    public static func apply(
        _ localAdjustments: [LocalAdjustment], to image: CIImage, scaleFactor: Double = 1, skyMask: CIImage? = nil,
        skyMaskStrength: Double = 1
    ) -> CIImage {
        var working = image
        let strength = min(max(skyMaskStrength, 0), 1)
        for adjustment in localAdjustments where adjustment.isEnabled {
            if adjustment.kind == .spotHeal {
                working = applySpotHeal(adjustment, to: working)
                continue
            }
            guard working.extent.width > 0, working.extent.height > 0 else { continue }
            let original = working
            if !adjustment.adjustments.isMaskedPatchEmpty {
                if adjustment.components?.isEmpty == false {
                    guard let mask = combinedMask(
                        for: adjustment, in: original, skyMask: skyMask, skyMaskStrength: strength
                    ) else { continue }
                    working = applyMaskedAdjustment(adjustment, mask: mask, isInverted: false, to: original, scaleFactor: scaleFactor, isCombined: true)
                } else if let kind = LocalMaskKind(rawValue: adjustment.kind.rawValue) {
                    // As in a combined mask, background is the inverted subject.
                    let isBackground = kind == .background && invertsTransparentEdges(adjustment)
                    var mask = makeMask(
                        isBackground ? .subject : kind, geometry: adjustment.geometry, in: original, skyMask: skyMask,
                        exactOval: usesExactOval(adjustment), subjectFollowsCrop: subjectFollowsCrop(adjustment)
                    )
                    if kind == .sky { mask = fadeSkyCoverage(mask, strength: strength, baseline: 0) }
                    working = applyMaskedAdjustment(
                        adjustment, mask: mask, isInverted: adjustment.isInverted != isBackground,
                        to: original, scaleFactor: scaleFactor
                    )
                }
            }
            if adjustment.kind == .linearGradient, let colors = adjustment.adjustments.gradientColors, !colors.isIdentity {
                working = applyGradientColors(
                    colors, for: adjustment, to: working, maskSource: original, skyMask: skyMask, skyMaskStrength: strength
                )
            }
        }
        return working
    }

    /// `true` when an enabled entry uses a `.sky` mask, as its base or as a
    /// component. Renderers fetch the sky mask only then.
    public static func usesSkyMask(_ localAdjustments: [LocalAdjustment]) -> Bool {
        localAdjustments.contains(where: usesSkyMask)
    }

    private static func usesSkyMask(_ adjustment: LocalAdjustment) -> Bool {
        guard adjustment.isEnabled, adjustment.kind != .spotHeal else { return false }
        if let components = adjustment.components, !components.isEmpty {
            return components.contains { $0.kind == .sky }
        }
        return adjustment.kind == .sky
    }

    private static func applyMaskedAdjustment(
        _ adjustment: LocalAdjustment, mask: CIImage, isInverted: Bool, to image: CIImage, scaleFactor: Double,
        isCombined: Bool = false
    ) -> CIImage {
        let extent = image.extent
        let adjustedImage = LocalAdjustmentPatchRenderer.apply(adjustment.adjustments, to: image, scaleFactor: scaleFactor)
        guard adjustedImage !== image else { return image }

        var finalMask = mask.cropped(to: extent)

        // A combined mask is already inverted per component.
        if isInverted {
            // Inversion keeps alpha, so a transparent edge would stay empty.
            // Make the mask opaque first.
            if invertsTransparentEdges(adjustment) {
                finalMask = finalMask.composited(over: CIImage(color: .black).cropped(to: extent))
            }
            let invert = CIFilter.colorInvert()
            invert.inputImage = finalMask
            finalMask = invert.outputImage?.cropped(to: extent) ?? finalMask
        }

        // Legacy single masks scale the mask's alpha too, which applies
        // opacity twice (D-018 item 6). Keep that only for old entries.
        let linear = isCombined || adjustment.blendVersion >= LocalAdjustment.linearBlendVersion
        return blend(adjustedImage, over: image, mask: finalMask, opacity: adjustment.opacity, opaqueMask: linear)
    }

    /// `opaqueMask` keeps the mask's alpha, so opacity scales the mix once.
    private static func blend(
        _ adjustedImage: CIImage, over image: CIImage, mask: CIImage, opacity percent: Double, opaqueMask: Bool
    ) -> CIImage {
        let extent = image.extent
        var finalMask = mask
        let opacity = Swift.min(Swift.max(percent, 0), 100) / 100.0
        if opacity < 0.999 {
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = finalMask
            matrix.rVector = CIVector(x: CGFloat(opacity), y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: 0, y: CGFloat(opacity), z: 0, w: 0)
            matrix.bVector = CIVector(x: 0, y: 0, z: CGFloat(opacity), w: 0)
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: opaqueMask ? 1 : CGFloat(opacity))
            finalMask = matrix.outputImage?.cropped(to: extent) ?? finalMask
        }

        let blend = CIFilter.blendWithMask()
        blend.inputImage = adjustedImage
        blend.backgroundImage = image
        blend.maskImage = finalMask
        return blend.outputImage?.cropped(to: extent) ?? image
    }

    private static func applyGradientColors(
        _ colors: LinearGradientColors, for adjustment: LocalAdjustment, to image: CIImage, maskSource: CIImage,
        skyMask: CIImage?, skyMaskStrength: Double
    ) -> CIImage {
        guard adjustment.opacity > 0 else { return image }
        let extent = image.extent
        let ramp = linearGradientMask(adjustment.geometry, extent: extent)
        let start = adjustment.isInverted ? colors.end : colors.start
        let end = adjustment.isInverted ? colors.start : colors.end
        let tinted = LocalAdjustmentPatchRenderer.applyGradientColors(start: start, end: end, ramp: ramp, to: image)
        guard tinted !== image else { return image }

        // The two ends cover the frame together. Use the gradient's ramp to
        // mix tints, and start the coverage stack at 1 for this effect alone.
        let white = CIImage(color: .white).cropped(to: extent)
        if (adjustment.components?.count ?? 0) > 1 {
            guard let mask = combinedMask(
                for: adjustment, in: maskSource, baseWeight: white, skyMask: skyMask, skyMaskStrength: skyMaskStrength
            ) else { return image }
            return blend(tinted, over: image, mask: mask, opacity: adjustment.opacity, opaqueMask: true)
        }
        if adjustment.opacity >= 100 { return tinted }
        return blend(tinted, over: image, mask: white, opacity: adjustment.opacity, opaqueMask: true)
    }

    private static let maskWeightKernel: CIColorKernel? = {
        guard let library = AdjustmentPipeline.kernelLibrary else { return nil }
        return try? CIColorKernel(functionName: "localMaskWeight", fromMetalLibraryData: library)
    }()

    private static let combineKernel: CIColorKernel? = {
        guard let library = AdjustmentPipeline.kernelLibrary else { return nil }
        return try? CIColorKernel(functionName: "combineLocalMaskWeights", fromMetalLibraryData: library)
    }()

    static func combinedMask(
        for adjustment: LocalAdjustment, in image: CIImage, baseWeight: CIImage? = nil,
        skyMask: CIImage? = nil, skyMaskStrength: Double = 1
    ) -> CIImage? {
        guard let components = adjustment.components, let base = components.first else { return nil }
        let extent = image.extent
        var foreground: CIImage?

        func weights(for component: LocalMaskComponent, isBase: Bool = false) -> CIImage? {
            let mask: CIImage
            switch component.kind {
            case .subject, .background:
                let subject = foreground ?? VisionSegmentationService.generateForegroundMask(
                    for: image, followsCrop: subjectFollowsCrop(adjustment)
                )
                foreground = subject
                mask = subject
            default:
                mask = makeMask(
                    component.kind, geometry: component.geometry, in: image, skyMask: skyMask,
                    exactOval: usesExactOval(adjustment)
                )
            }
            let inverted = component.isInverted != (component.kind == .background)
            let weight = maskWeightKernel?.apply(extent: extent, arguments: [mask, Float(inverted ? 1 : 0)])
            guard component.kind == .sky, let weight else { return weight }
            // Intersection starts at its identity weight while sky detection
            // is pending. The preceding brush or gradient stays visible.
            let baseline: CGFloat = inverted || (!isBase && component.operation == .intersect) ? 1 : 0
            return fadeSkyCoverage(weight, strength: skyMaskStrength, baseline: baseline)
        }

        guard var result = baseWeight ?? weights(for: base, isBase: true) else { return nil }
        for component in components.dropFirst() {
            guard let next = weights(for: component),
                  let combined = combine(result, next, using: component.operation, extent: extent) else { return nil }
            result = combined
        }
        return result
    }

    private static func fadeSkyCoverage(_ mask: CIImage, strength: Double, baseline: CGFloat) -> CIImage {
        guard strength < 1 else { return mask }
        let scale = CGFloat(strength)
        let bias = baseline * (1 - scale)
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = mask
        matrix.rVector = CIVector(x: scale, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: scale, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: scale, w: 0)
        matrix.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
        return matrix.outputImage?.cropped(to: mask.extent) ?? mask
    }

    static func combine(_ a: CIImage, _ b: CIImage, using operation: LocalMaskOperation, extent: CGRect) -> CIImage? {
        let mode: Float
        switch operation {
        case .add: mode = 0
        case .subtract: mode = 1
        case .intersect: mode = 2
        }
        return combineKernel?.apply(extent: extent, arguments: [a, b, mode])
    }

    /// Edits saved before D-057 keep their larger tall ovals.
    private static func usesExactOval(_ adjustment: LocalAdjustment) -> Bool {
        adjustment.blendVersion >= LocalAdjustment.exactOvalBlendVersion
    }

    /// Edits saved before D-059 keep the look of a mask that does nothing.
    private static func invertsTransparentEdges(_ adjustment: LocalAdjustment) -> Bool {
        adjustment.blendVersion >= LocalAdjustment.singleMaskInvertBlendVersion
    }

    /// Edits saved before D-062 keep the look of a mask beside its subject.
    private static func subjectFollowsCrop(_ adjustment: LocalAdjustment) -> Bool {
        adjustment.blendVersion >= LocalAdjustment.croppedSubjectBlendVersion
    }

    static func makeMask(
        _ kind: LocalMaskKind, geometry: LocalAdjustmentGeometry, in image: CIImage, skyMask: CIImage? = nil,
        exactOval: Bool = true, subjectFollowsCrop: Bool = true
    ) -> CIImage {
        let extent = image.extent
        switch kind {
        case .sky: return Self.skyMask(skyMask, extent: extent)
        case .linearGradient: return linearGradientMask(geometry, extent: extent)
        case .radialGradient: return radialGradientMask(geometry, extent: extent, exactOval: exactOval)
        case .brush: return brushMask(geometry, extent: extent)
        case .luminanceRange: return luminanceRangeMask(geometry, extent: extent, sourceImage: image)
        case .colorRange: return colorRangeMask(geometry, extent: extent, sourceImage: image)
        case .subject: return VisionSegmentationService.generateForegroundMask(for: image, followsCrop: subjectFollowsCrop)
        case .background:
            let foreground = VisionSegmentationService.generateForegroundMask(for: image, followsCrop: subjectFollowsCrop)
            let invert = CIFilter.colorInvert()
            invert.inputImage = foreground
            return invert.outputImage?.cropped(to: extent) ?? foreground
        }
    }

    /// The sky mask cropped to `extent`, black outside it. An empty mask
    /// (no sky found, no source) is all black, so the effect does nothing
    /// until the user paints with a brush component (D-018 item 4).
    private static func skyMask(_ mask: CIImage?, extent: CGRect) -> CIImage {
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: extent)
        guard let mask else { return black }
        return mask.cropped(to: extent).composited(over: black)
    }

    /// Builds a black-to-white `CILinearGradient` mask from
    /// `LocalAdjustmentGeometry`'s position/angle/range/feather (design spec
    /// §6.6: "位置、角度、範圍、羽化").
    ///
    /// Convention, chosen to match `GeometryRenderer.clockwiseRadians(_:)`
    /// for consistency across this codebase's two renderers: `angleDegrees`
    /// is measured clockwise, with `0` meaning the effect grows stronger
    /// toward the visual *right* of the anchor and weaker toward the left;
    /// `90` grows stronger toward the visual *bottom*.
    ///
    /// `range` (normalized `[0, 1]`, `0.3` default) sets the half-length of
    /// the transition band as a fraction of the image's diagonal, anchored
    /// symmetrically around the pivot point; `feather` (`0...100`) widens
    /// that same band further -- `0` is as hard an edge as this
    /// implementation produces, `100` roughly doubles the transition
    /// distance. The two knobs are deliberately allowed to overlap in
    /// effect (both widen the band) rather than trying to keep them
    /// analytically orthogonal, which is more precision than a first-pass
    /// linear gradient tool needs (spec: "先做...不追求 AI 修圖").
    private static func linearGradientMask(_ geometry: LocalAdjustmentGeometry, extent: CGRect) -> CIImage {
        let anchor = imagePoint(x: geometry.x, y: geometry.y, extent: extent)

        let diagonal = (extent.width * extent.width + extent.height * extent.height).squareRoot()
        let halfLength = max(CGFloat(geometry.range), 0.01) * diagonal / 2
        let featherMultiplier = 1 + CGFloat(geometry.feather) / 100
        let totalHalfLength = halfLength * featherMultiplier

        // Positive on-screen angle rotates clockwise; Core Image's own
        // trigonometric convention is counterclockwise in its y-up space,
        // so the y component is negated -- the same sign flip
        // `GeometryRenderer.clockwiseRadians(_:)` applies for the same
        // reason, pinned here by
        // `LocalAdjustmentRendererTests.testAngleZeroAppliesMoreEffect...`
        // and `...testAngle90AppliesMoreEffect...`.
        let radians = CGFloat(geometry.angleDegrees) * .pi / 180
        let direction = CGVector(dx: cos(radians), dy: -sin(radians))

        let point0 = CGPoint(x: anchor.x - direction.dx * totalHalfLength, y: anchor.y - direction.dy * totalHalfLength)
        let point1 = CGPoint(x: anchor.x + direction.dx * totalHalfLength, y: anchor.y + direction.dy * totalHalfLength)

        let filter = CIFilter.linearGradient()
        filter.point0 = point0
        filter.point1 = point1
        filter.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        filter.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        let mask = filter.outputImage ?? CIImage(color: .clear)
        return mask.cropped(to: extent)
    }

    /// Converts `LocalAdjustmentGeometry`'s normalized, origin-top-left
    /// coordinates (matching `NormalizedCropRect`'s own convention) into
    /// Core Image's bottom-left-origin, y-up pixel space -- the same
    /// conversion `GeometryRenderer.cropped(_:to:)` already does for crop.
    /// Shared by the linear gradient anchor and every spot heal point below.
    private static func imagePoint(x: Double, y: Double, extent: CGRect) -> CGPoint {
        CGPoint(
            x: extent.minX + CGFloat(x) * extent.width,
            y: extent.minY + CGFloat(1 - y) * extent.height
        )
    }

    /// Squeezes a circle with the longer radius into the oval. `exactOval` is
    /// `false` for old edits: they squeeze the height only, so a mask taller
    /// than wide comes out larger than its outline on both axes.
    private static func radialGradientMask(
        _ geometry: LocalAdjustmentGeometry, extent: CGRect, exactOval: Bool
    ) -> CIImage {
        let center = imagePoint(x: geometry.x, y: geometry.y, extent: extent)
        let minDim = min(extent.width, extent.height)
        let radiusX = max(CGFloat(geometry.radius), 0.001) * minDim
        let radiusY = max(CGFloat(geometry.radialRadiusY ?? geometry.radius), 0.001) * minDim
        let maxRadius = max(radiusX, radiusY)

        let featherFraction = CGFloat(min(max(geometry.feather / 100, 0), 1))
        let innerRadius = max(maxRadius * (1 - featherFraction), 0)

        guard let filter = CIFilter(name: "CIRadialGradient") else {
            return CIImage(color: .white).cropped(to: extent)
        }
        filter.setValue(CIVector(cgPoint: center), forKey: "inputCenter")
        filter.setValue(Float(innerRadius), forKey: "inputRadius0")
        filter.setValue(Float(maxRadius), forKey: "inputRadius1")
        filter.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor0")
        filter.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 0), forKey: "inputColor1")

        var mask = filter.outputImage ?? CIImage(color: .clear)

        if radiusY > 0 && radiusX > 0 && abs(radiusX - radiusY) > 0.001 {
            let scaleX = exactOval ? radiusX / maxRadius : 1
            let scaleY = radiusY / (exactOval ? maxRadius : radiusX)
            var t = CGAffineTransform(translationX: -center.x, y: -center.y)
            t = t.concatenating(CGAffineTransform(scaleX: scaleX, y: scaleY))
            t = t.concatenating(CGAffineTransform(translationX: center.x, y: center.y))
            mask = mask.transformed(by: t)
        }
        return mask.cropped(to: extent)
    }

    private static func brushMask(_ geometry: LocalAdjustmentGeometry, extent: CGRect) -> CIImage {
        let strokes = geometry.brushStrokes
        guard !strokes.isEmpty else {
            let center = imagePoint(x: geometry.x, y: geometry.y, extent: extent)
            let radiusPixels = max(CGFloat(geometry.radius), 0.001) * min(extent.width, extent.height)
            return healMask(center: center, radius: radiusPixels, feather: geometry.feather, extent: extent)
        }

        var accumulatedMask = CIImage(color: .clear).cropped(to: extent)
        for stroke in strokes {
            let radiusPixels = max(CGFloat(stroke.radius), 0.001) * min(extent.width, extent.height)
            var previous: (center: CGPoint, radius: CGFloat)?
            for point in stroke.points {
                let center = imagePoint(x: point.x, y: point.y, extent: extent)
                let pressureScale = CGFloat(point.pressure ?? 1.0)
                let effectiveRadius = max(radiusPixels * pressureScale, 1.0)
                let segmentMask = previous.flatMap {
                    brushSegmentMask(from: $0, to: (center, effectiveRadius), feather: stroke.feather, extent: extent)
                }
                previous = (center, effectiveRadius)
                let composite = CIFilter.sourceOverCompositing()
                composite.inputImage = segmentMask
                    ?? healMask(center: center, radius: effectiveRadius, feather: stroke.feather, extent: extent)
                composite.backgroundImage = accumulatedMask
                accumulatedMask = composite.outputImage?.cropped(to: extent) ?? accumulatedMask
            }
        }
        return accumulatedMask
    }

    private static let brushSegmentKernel: CIColorKernel? = {
        guard let library = AdjustmentPipeline.kernelLibrary else { return nil }
        return try? CIColorKernel(functionName: "localBrushSegment", fromMetalLibraryData: library)
    }()

    /// The dot at `end` and the dots that close the gap before it, or `nil` if
    /// there is no gap. A fast drag records points further apart than the brush
    /// is wide. The dots are at most a quarter of the radius apart, as in
    /// `BrushMaskRenderer`. One kernel draws them all, because each composited
    /// image slows the preview down.
    private static func brushSegmentMask(
        from start: (center: CGPoint, radius: CGFloat), to end: (center: CGPoint, radius: CGFloat),
        feather: Double, extent: CGRect
    ) -> CIImage? {
        let distance = hypot(end.center.x - start.center.x, end.center.y - start.center.y)
        let count = (distance / (min(start.radius, end.radius) / 4)).rounded(.up)
        let reach = max(start.radius, end.radius)
        let bounds = CGRect(
            x: min(start.center.x, end.center.x), y: min(start.center.y, end.center.y),
            width: abs(end.center.x - start.center.x), height: abs(end.center.y - start.center.y)
        ).insetBy(dx: -reach, dy: -reach).integral.intersection(extent)
        guard count > 1, !bounds.isEmpty else { return nil }
        return brushSegmentKernel?.apply(extent: bounds, arguments: [
            CIVector(x: start.center.x, y: start.center.y, z: end.center.x, w: end.center.y),
            CIVector(x: start.radius, y: end.radius), count, min(max(feather / 100, 0), 1),
        ])
    }

    private static let luminanceRangeKernel: CIColorKernel? = {
        guard let library = AdjustmentPipeline.kernelLibrary else { return nil }
        return try? CIColorKernel(functionName: "localLuminanceRange", fromMetalLibraryData: library)
    }()

    private static func luminanceRangeMask(_ geometry: LocalAdjustmentGeometry, extent: CGRect, sourceImage: CIImage) -> CIImage {
        let lower = Float(geometry.luminanceMin ?? 0)
        let upper = Float(geometry.luminanceMax ?? 1)
        let feather = Float(geometry.feather / 100 * 0.2)
        return luminanceRangeKernel?.apply(extent: extent, arguments: [sourceImage, lower, upper, feather])
            ?? CIImage(color: .white).cropped(to: extent)
    }

    private static func colorRangeMask(_ geometry: LocalAdjustmentGeometry, extent: CGRect, sourceImage: CIImage) -> CIImage {
        let targetHue = geometry.colorTargetHue ?? 0.0
        let tolerance = geometry.colorHueTolerance ?? 30.0

        let angleRadians = -CGFloat(targetHue * .pi / 180.0)
        let hueAdjust = CIFilter.hueAdjust()
        hueAdjust.inputImage = sourceImage
        hueAdjust.angle = Float(angleRadians)
        guard let shifted = hueAdjust.outputImage?.cropped(to: extent) else {
            return CIImage(color: .white).cropped(to: extent)
        }

        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = shifted
        matrix.rVector = CIVector(x: 1, y: -0.5, z: -0.5, w: 0)
        matrix.gVector = CIVector(x: 1, y: -0.5, z: -0.5, w: 0)
        matrix.bVector = CIVector(x: 1, y: -0.5, z: -0.5, w: 0)
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        guard let redDominance = matrix.outputImage?.cropped(to: extent) else {
            return CIImage(color: .white).cropped(to: extent)
        }

        let scale = CGFloat(max(180.0 / max(tolerance, 5.0), 1.0))
        let scaleFilter = CIFilter.colorMatrix()
        scaleFilter.inputImage = redDominance
        scaleFilter.rVector = CIVector(x: scale, y: 0, z: 0, w: 0)
        scaleFilter.gVector = CIVector(x: 0, y: scale, z: 0, w: 0)
        scaleFilter.bVector = CIVector(x: 0, y: 0, z: scale, w: 0)
        scaleFilter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

        let clampFilter = CIFilter.colorClamp()
        clampFilter.inputImage = scaleFilter.outputImage
        clampFilter.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
        clampFilter.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)

        return clampFilter.outputImage?.cropped(to: extent) ?? redDominance
    }

    // MARK: - Spot heal / clone / red-eye

    private static func applySpotHeal(_ adjustment: LocalAdjustment, to image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }

        let geometry = adjustment.geometry
        if geometry.healMode == .redEye {
            return applyRedEye(adjustment, to: image)
        }

        let target = imagePoint(x: geometry.x, y: geometry.y, extent: extent)
        let source = resolvedSourcePoint(for: geometry, extent: extent)

        let dx = target.x - source.x
        let dy = target.y - source.y
        guard dx != 0 || dy != 0 else { return image }

        let translated = image.transformed(by: CGAffineTransform(translationX: dx, y: dy))
        let radiusPixels = max(CGFloat(geometry.radius), 0.001) * min(extent.width, extent.height)
        let mask = healMask(center: target, radius: radiusPixels, feather: geometry.feather, extent: extent)

        let blend = CIFilter.blendWithMask()
        blend.inputImage = translated
        blend.backgroundImage = image
        blend.maskImage = mask
        return blend.outputImage?.cropped(to: extent) ?? image
    }

    private static func applyRedEye(_ adjustment: LocalAdjustment, to image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let geometry = adjustment.geometry
        let target = imagePoint(x: geometry.x, y: geometry.y, extent: extent)
        let pupilRadius = max(CGFloat(geometry.redEyePupilRadius ?? geometry.radius), 0.001) * min(extent.width, extent.height)
        let mask = healMask(center: target, radius: pupilRadius, feather: geometry.feather, extent: extent)

        let desatRed = CIFilter.colorMatrix()
        desatRed.inputImage = image
        desatRed.rVector = CIVector(x: 0.0, y: 0.5, z: 0.5, w: 0)
        desatRed.gVector = CIVector(x: 0.0, y: 1.0, z: 0.0, w: 0)
        desatRed.bVector = CIVector(x: 0.0, y: 0.0, z: 1.0, w: 0)
        desatRed.aVector = CIVector(x: 0.0, y: 0.0, z: 0.0, w: 1)
        guard let desaturated = desatRed.outputImage?.cropped(to: extent) else { return image }

        let blend = CIFilter.blendWithMask()
        blend.inputImage = desaturated
        blend.backgroundImage = image
        blend.maskImage = mask
        return blend.outputImage?.cropped(to: extent) ?? image
    }

    /// Resolves which point this spot heal entry actually samples from,
    /// re-evaluated from `geometry` on every render call (nothing here is
    /// cached across calls) -- design spec §6.7: "模式切換時，當前選取點必須
    /// 立即更新，不只影響下一個新點" (switching mode must immediately update
    /// the currently selected point, not only affect the next new point).
    /// `.heal` always ignores `sourceX`/`sourceY`, even a value left over
    /// from a previous `.clone` selection, so flipping `healMode` alone
    /// changes rendered behavior with no other field needing to change.
    private static func resolvedSourcePoint(for geometry: LocalAdjustmentGeometry, extent: CGRect) -> CGPoint {
        switch geometry.healMode {
        case .clone:
            if let sourceX = geometry.sourceX, let sourceY = geometry.sourceY {
                return imagePoint(x: sourceX, y: sourceY, extent: extent)
            }
            // Clone mode selected but no source point placed yet -- fall
            // back to the same conservative auto-offset heal mode uses,
            // rather than sampling the target itself (a guaranteed no-op)
            // or crashing.
            return autoSourcePoint(for: geometry, extent: extent)
        case .heal:
            return autoSourcePoint(for: geometry, extent: extent)
        case .redEye:
            return imagePoint(x: geometry.x, y: geometry.y, extent: extent)
        }
    }

    /// `.heal`'s "auto-sampled surrounding texture" (design spec §6.7),
    /// implemented as a fixed offset directly above the target by a
    /// multiple of the brush radius -- mirrored below the target instead
    /// when that would fall outside the image (too close to the top edge).
    /// Conservative and deterministic, not content-aware: it reads fine
    /// against a roughly uniform nearby background, but can visibly sample
    /// unrelated content on a busy image. `.clone` mode with an explicit
    /// source point is the reliable path for anything but a small blemish
    /// on a flat area.
    private static func autoSourcePoint(for geometry: LocalAdjustmentGeometry, extent: CGRect) -> CGPoint {
        let offsetNormalized = min(geometry.radius * autoHealOffsetMultiplier, 0.45)
        let above = geometry.y - offsetNormalized
        let normalizedY = above >= 0 ? above : min(geometry.y + offsetNormalized, 1)
        return imagePoint(x: geometry.x, y: normalizedY, extent: extent)
    }

    private static let autoHealOffsetMultiplier: Double = 2.5

    /// A white-centered, soft-edged circular mask (`CIRadialGradient`),
    /// analogous to `AdjustmentPipeline.applyVignette`'s own radial mask:
    /// `feather` `0` produces as hard an edge as this implementation
    /// produces (a thin fixed-width transition, never literally zero-width,
    /// to avoid degenerate `radius0 == radius1` artifacts); `100` fades the
    /// full radius from the center outward.
    private static func healMask(center: CGPoint, radius: CGFloat, feather: Double, extent: CGRect) -> CIImage {
        let outerRadius = max(radius, 1)
        let featherFraction = CGFloat(min(max(feather / 100, 0), 1))
        let featherDistance = max(featherFraction * outerRadius, 0.5)
        let innerRadius = max(outerRadius - featherDistance, 0)

        let gradient = CIFilter.radialGradient()
        gradient.center = center
        gradient.radius0 = Float(innerRadius)
        gradient.radius1 = Float(outerRadius)
        gradient.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        gradient.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        let mask = gradient.outputImage ?? CIImage(color: .clear)
        return mask.cropped(to: extent)
    }
}

/// Renders the patch on the full image so neighborhood filters can sample
/// across the mask boundary. The caller blends the result through the mask.
enum LocalAdjustmentPatchRenderer {
    private static let colorOverlayKernel: CIColorKernel? = {
        guard let library = AdjustmentPipeline.kernelLibrary else { return nil }
        return try? CIColorKernel(functionName: "localColorOverlay", fromMetalLibraryData: library)
    }()

    private static let gradientColorsKernel: CIColorKernel? = {
        guard let library = AdjustmentPipeline.kernelLibrary else { return nil }
        return try? CIColorKernel(functionName: "localGradientColors", fromMetalLibraryData: library)
    }()

    static func apply(_ patch: LocalAdjustmentPatch, to image: CIImage, scaleFactor: Double) -> CIImage {
        var working = image

        let noiseAmount = patch.noiseReduction ?? 0
        let tone = patch.splitToning ?? .neutral
        // Use the same shadow/highlight bands and default blending as the global panel.
        let colorGrading = ColorGradingAdjustments(
            shadows: ColorGradeBand(hue: tone.shadowHue, saturation: tone.shadowSaturation),
            highlights: ColorGradeBand(hue: tone.highlightHue, saturation: tone.highlightSaturation),
            balance: tone.balance
        )
        let adjustments = PhotoAdjustments(
            exposure: patch.exposure ?? 0,
            contrast: patch.contrast ?? 0,
            highlights: patch.highlights ?? 0,
            shadows: patch.shadows ?? 0,
            whites: patch.whites ?? 0,
            blacks: patch.blacks ?? 0,
            saturation: patch.saturation ?? 0,
            sharpening: Sharpening(amount: patch.sharpness ?? 0),
            // Masks have one amount and keep the original response.
            noiseReduction: noiseAmount == 0 ? .neutral : NoiseReduction(
                luminanceAmount: noiseAmount, colorAmount: noiseAmount,
                algorithmVersion: NoiseReduction.legacyAlgorithmVersion
            ),
            presence: PresenceAdjustments(clarity: patch.clarity ?? 0, dehaze: patch.dehaze ?? 0),
            colorGrading: colorGrading
        )
        if !adjustments.isNeutral {
            working = AdjustmentPipeline().apply(adjustments, to: working, scaleFactor: scaleFactor)
        }

        // Global white balance runs at RAW decode. Local white balance runs here.
        if let temperature = patch.temperature, temperature != 0 {
            working = applyTemperatureShift(temperature, to: working)
        }
        if let tint = patch.tint, tint != 0 {
            working = applyTintShift(tint, to: working)
        }
        if let swatch = patch.colorOverlay, swatch.saturation > 0 {
            working = applyColorOverlay(swatch, to: working)
        }

        // Soft-light colour grading composites opaque colour layers, which
        // raises the alpha of semi-transparent pixels. Local effects change
        // colour only, so keep the source alpha.
        if working !== image, let restoreAlphaKernel,
           let restored = restoreAlphaKernel.apply(extent: image.extent, arguments: [working, image]) {
            working = restored
        }
        return working
    }

    private static let restoreAlphaKernel: CIColorKernel? = {
        guard let library = AdjustmentPipeline.kernelLibrary else { return nil }
        return try? CIColorKernel(functionName: "localRestoreAlpha", fromMetalLibraryData: library)
    }()

    private static func applyColorOverlay(_ swatch: LocalColorOverlay, to image: CIImage) -> CIImage {
        // Match the swatch's sRGB primaries, including in wide-gamut contexts.
        let linearSRGB = ImageRenderService.workingColorSpace
        guard let colorOverlayKernel,
              let linearImage = image.matchedFromWorkingSpace(to: linearSRGB),
              let tinted = colorOverlayKernel.apply(
                  extent: image.extent,
                  arguments: [linearImage, Float(swatch.hue / 360), Float(swatch.saturation)]
              ) else { return image }
        return tinted.matchedToWorkingSpace(from: linearSRGB) ?? image
    }

    static func applyGradientColors(
        start: LocalColorOverlay?, end: LocalColorOverlay?, ramp: CIImage, to image: CIImage
    ) -> CIImage {
        let linearSRGB = ImageRenderService.workingColorSpace
        guard let gradientColorsKernel,
              let linearImage = image.matchedFromWorkingSpace(to: linearSRGB),
              let tinted = gradientColorsKernel.apply(extent: image.extent, arguments: [
                  linearImage, ramp,
                  Float((start?.hue ?? 0) / 360), Float(start?.saturation ?? 0),
                  Float((end?.hue ?? 0) / 360), Float(end?.saturation ?? 0)
              ]) else { return image }
        return tinted.matchedToWorkingSpace(from: linearSRGB) ?? image
    }

    /// ±100 maps to the same ±4500K span `AdjustmentMapping
    /// .kelvinPerTemperatureUnit` uses for the global slider, shifting away
    /// from a fixed 6500K neutral reference -- there is no per-region
    /// as-shot baseline to shift from the way the global control has one.
    private static func applyTemperatureShift(_ value: Double, to image: CIImage) -> CIImage {
        let neutralKelvin: CGFloat = 6500
        let offset = CGFloat(value) * CGFloat(AdjustmentMapping.kelvinPerTemperatureUnit)
        let filter = CIFilter.temperatureAndTint()
        filter.inputImage = image
        filter.neutral = CIVector(x: neutralKelvin, y: 0)
        filter.targetNeutral = CIVector(x: neutralKelvin - offset, y: 0)
        return filter.outputImage ?? image
    }

    private static func applyTintShift(_ value: Double, to image: CIImage) -> CIImage {
        let neutralKelvin: CGFloat = 6500
        let offset = CGFloat(value) * CGFloat(AdjustmentMapping.tintPerUnit)
        let filter = CIFilter.temperatureAndTint()
        filter.inputImage = image
        filter.neutral = CIVector(x: neutralKelvin, y: 0)
        filter.targetNeutral = CIVector(x: neutralKelvin, y: -offset)
        return filter.outputImage ?? image
    }
}
