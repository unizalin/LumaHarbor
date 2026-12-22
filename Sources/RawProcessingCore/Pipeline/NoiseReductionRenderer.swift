import CoreImage
import CoreImage.CIFilterBuiltins

/// Luminance and colour noise reduction built on `CINoiseReduction`, which has
/// no separate controls of its own.
enum NoiseReductionRenderer {
    static func apply(_ settings: NoiseReduction, to image: CIImage) -> CIImage {
        guard settings.algorithmVersion >= NoiseReduction.separateAlgorithmVersion,
              let blend = blendKernel, let combine = combineKernel
        else { return applyLegacy(settings, to: image) }

        let luminancePasses = Passes(image, detail: settings.luminanceDetail)
        let luminance = luminancePasses.smoothed(amount: settings.luminanceAmount, blend: blend)
        // One result serves both, so equal settings need no combining.
        if settings.luminanceAmount == settings.colorAmount, settings.luminanceDetail == settings.colorDetail {
            return luminance
        }
        let colorPasses = settings.colorDetail == settings.luminanceDetail
            ? luminancePasses : Passes(image, detail: settings.colorDetail)
        let color = colorPasses.smoothed(amount: settings.colorAmount, blend: blend)
        return combine.apply(extent: image.extent, arguments: [luminance, color]) ?? image
    }

    /// One and three filter passes. Core Image runs only the ones that are used.
    private struct Passes {
        let original: CIImage
        let once: CIImage
        let thrice: CIImage

        init(_ image: CIImage, detail: Double) {
            let level = 50 * AdjustmentMapping.noiseReductionNoiseLevelSpan
            original = image
            once = filtered(image, level: level, detail: detail)
            // Extra passes must not sharpen: that would amplify edges and strong noise.
            thrice = filtered(filtered(once, level: level, detail: 0), level: level, detail: 0)
        }

        /// 0...50 blends from the original to one pass. 50...100 blends on to
        /// three passes. A single pass at a lower level would add noise.
        func smoothed(amount: Double, blend: CIColorKernel) -> CIImage {
            switch amount {
            case ...0: return original
            case 50: return once
            case 100...: return thrice
            case ..<50:
                return blend.apply(extent: original.extent, arguments: [original, once, amount / 50]) ?? original
            default:
                return blend.apply(extent: original.extent, arguments: [once, thrice, (amount - 50) / 50]) ?? once
            }
        }
    }

    private static func applyLegacy(_ settings: NoiseReduction, to image: CIImage) -> CIImage {
        filtered(
            image,
            level: (settings.luminanceAmount + settings.colorAmount) / 2 * AdjustmentMapping.noiseReductionNoiseLevelSpan,
            detail: (settings.luminanceDetail + settings.colorDetail) / 2
        )
    }

    private static func filtered(_ image: CIImage, level: Double, detail: Double) -> CIImage {
        let filter = CIFilter.noiseReduction()
        filter.inputImage = image
        filter.noiseLevel = Float(level)
        filter.sharpness = Float(detail * AdjustmentMapping.noiseReductionSharpnessSpan)
        return filter.outputImage ?? image
    }

    private static let blendKernel = kernel("noiseReductionBlend")
    private static let combineKernel = kernel("noiseReductionCombine")

    private static func kernel(_ name: String) -> CIColorKernel? {
        guard let library = AdjustmentPipeline.kernelLibrary else { return nil }
        return try? CIColorKernel(functionName: name, fromMetalLibraryData: library)
    }
}
