import CoreImage
import CoreImage.CIFilterBuiltins

/// Fast guided filter. Both box averages operate on the aspect-correct coarse
/// grid. Full-resolution reconstruction is pointwise, so Core Image tiles
/// share the same coefficients and do not need full-resolution mask buffers.
enum SkyMaskRefiner {
    private static let radiusInCoarseCells: Float = 4
    private static let boundaryRadiusInCoarseCells: Float = 5
    private static let boundaryFeatherInCoarseCells: Float = 1
    private static let guideDenoiseLongEdgeFraction: CGFloat = 1.0 / 2_800
    private static let regularization: Float = 0.0004

    private static let kernels: (moments: CIColorKernel, coefficients: CIColorKernel, reconstruct: CIColorKernel)? = {
        guard let library = AdjustmentPipeline.kernelLibrary,
              let moments = try? CIColorKernel(functionName: "skyGuidedMoments", fromMetalLibraryData: library),
              let coefficients = try? CIColorKernel(functionName: "skyGuidedCoefficients", fromMetalLibraryData: library),
              let reconstruct = try? CIColorKernel(functionName: "skyGuidedReconstruction", fromMetalLibraryData: library)
        else { return nil }
        return (moments, coefficients, reconstruct)
    }()

    static func refine(_ mask: SkyCoarseMask, coarse: CIImage, guide: CIImage) -> CIImage? {
        guard let kernels else { return nil }
        let extent = coarse.extent
        let longEdge = max(extent.width, extent.height)
        let coarseLongEdge = CGFloat(max(mask.width, mask.height))
        guard longEdge > 0, !extent.isInfinite else { return nil }
        let reducedSize = CGSize(
            width: max(1, (extent.width / longEdge * coarseLongEdge).rounded()),
            height: max(1, (extent.height / longEdge * coarseLongEdge).rounded())
        )
        let smallBounds = CGRect(origin: .zero, size: reducedSize)
        let toSmall = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: reducedSize.width / extent.width, y: reducedSize.height / extent.height))
        let toSource = toSmall.inverted()
        let lowMask = coarse.transformed(by: toSmall).cropped(to: smallBounds)

        let guideRadius = Float(max(1, longEdge * guideDenoiseLongEdgeFraction))
        let cleanGuide = box(guide.cropped(to: extent), radius: guideRadius)
        let reduceGuide = CIFilter.lanczosScaleTransform()
        reduceGuide.inputImage = cleanGuide.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        reduceGuide.scale = Float(toSmall.d)
        reduceGuide.aspectRatio = Float(toSmall.a / toSmall.d)
        let lowGuide = (reduceGuide.outputImage ?? cleanGuide.transformed(by: toSmall)).cropped(to: smallBounds)
        guard let products = kernels.moments.apply(extent: smallBounds, arguments: [lowGuide, lowMask]),
              let coefficients = kernels.coefficients.apply(extent: smallBounds, arguments: [
                box(products, radius: radiusInCoarseCells), box(lowMask, radius: radiusInCoarseCells), regularization
              ])
        else { return nil }

        let threshold = CIFilter.colorThreshold()
        threshold.inputImage = lowMask
        threshold.threshold = Float(SkyCoarseMask.presenceThreshold) / 255
        let edges = CIFilter.morphologyGradient()
        edges.inputImage = threshold.outputImage?.clampedToExtent()
        edges.radius = boundaryRadiusInCoarseCells
        guard let band = edges.outputImage?.cropped(to: smallBounds) else { return nil }

        // Extending the low-grid inputs gives the two box filters a halo at
        // the source perimeter. For an interior tile, Core Image requests the
        // two-radius low-grid halo from the graph's region-of-interest chain.
        let smoothCoefficients = box(coefficients, radius: radiusInCoarseCells)
            .samplingLinear().clampedToExtent().transformed(by: toSource)
        let smoothBand = box(band, radius: boundaryFeatherInCoarseCells)
            .samplingLinear().clampedToExtent().transformed(by: toSource)
        return kernels.reconstruct.apply(extent: extent, arguments: [smoothCoefficients, cleanGuide, coarse, smoothBand])
    }

    private static func box(_ image: CIImage, radius: Float) -> CIImage {
        let filter = CIFilter.boxBlur()
        filter.inputImage = image.clampedToExtent()
        filter.radius = radius
        return filter.outputImage?.cropped(to: image.extent) ?? image
    }
}
