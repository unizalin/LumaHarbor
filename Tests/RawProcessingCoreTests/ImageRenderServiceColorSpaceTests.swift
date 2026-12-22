import CoreImage
import XCTest
@testable import RawProcessingCore

final class ImageRenderServiceColorSpaceTests: XCTestCase {
    /// Thumbnails have a service of their own. A file must not depend on which
    /// service made it, nor on what that service rendered before.
    func testSeparateServicesMakeIdenticalJPEGBytes() throws {
        let noise = try XCTUnwrap(CIFilter(name: "CIRandomGenerator")?.outputImage)
            .cropped(to: CGRect(x: 0, y: 0, width: 512, height: 341))
        var edited = PhotoAdjustments(exposure: 0.4, contrast: 15, highlights: -40, shadows: 30)
        edited.noiseReduction = NoiseReduction(luminanceAmount: 75, colorAmount: 25)
        let mask = LocalAdjustment(
            kind: .linearGradient,
            geometry: LocalAdjustmentGeometry(x: 0.5, y: 0.5, angleDegrees: 30, range: 0.5, feather: 0.5),
            adjustments: LocalAdjustmentPatch(exposure: 1)
        )
        let developed = AdjustmentPipeline().apply(edited, to: noise, scaleFactor: 0.1)
        let masked = LocalAdjustmentRenderer.apply([mask], to: developed, scaleFactor: 0.1)
        let used = ImageRenderService(), fresh = ImageRenderService()
        var files: Set<Data> = []
        for image in [noise, developed, masked] {
            _ = try used.makeCGImage(image)
            let first = try used.jpegData(from: image, quality: 0.8)
            XCTAssertEqual(first, try fresh.jpegData(from: image, quality: 0.8))
            files.insert(first)
        }
        XCTAssertEqual(files.count, 3, "The edits must change the pixels, or this compares nothing")
    }

    func testConfiguredReusesServiceForIdenticalRecipeColorSpace() {
        let recipe = RawRenderRecipeResolver().resolve(
            RawRenderRecipeInput(policy: .native),
            capabilities: RawDecoderCapabilities()
        )
        let service = ImageRenderService(preferMetal: false, recipe: recipe)

        XCTAssertTrue(service.configured(for: recipe) === service)
    }

    func testConfiguredCreatesIsolatedServiceWhenOutputTransformChanges() {
        let resolver = RawRenderRecipeResolver()
        let recipe = resolver.resolve(
            RawRenderRecipeInput(policy: .native),
            capabilities: RawDecoderCapabilities()
        )
        let alternate = recipe.replacingOutputTransform(RawOutputTransformID.referenceTIFFSRGB16V1.rawValue)
        let service = ImageRenderService(preferMetal: false, recipe: recipe)
        let configured = service.configured(for: alternate)

        XCTAssertFalse(configured === service)
        XCTAssertEqual(configured.outputTransformID, alternate.outputTransformID)
        XCTAssertEqual(configured.workingColorSpaceID, alternate.workingColorSpaceID)
    }

    func testServiceUsesTheRecipeWorkingSpaceRatherThanInferringFromTheCallSite() {
        let resolver = RawRenderRecipeResolver()
        let nativeRecipe = resolver.resolve(
            RawRenderRecipeInput(policy: .native),
            capabilities: RawDecoderCapabilities()
        )
        let persistedAdobeRecipe = resolver.resolve(
            RawRenderRecipeInput(
                policy: .adobeProcess2012V1,
                featureFlags: RawRendererFeatureFlags(adobeProcess2012V1Enabled: true)
            ),
            capabilities: RawDecoderCapabilities()
        )
        XCTAssertEqual(persistedAdobeRecipe.policy, .adobeProcess2012V1)
        XCTAssertEqual(persistedAdobeRecipe.effectivePolicy, .native)

        // Exercise the service's admitted-Adobe color-space branch without
        // weakening the resolver's default Gate 2 fail-closed behavior.
        let adobeRecipe = persistedAdobeRecipe.replacingEffectivePolicy(.adobeProcess2012V1)

        let native = ImageRenderService(preferMetal: false, recipe: nativeRecipe)
        let adobe = ImageRenderService(preferMetal: false, recipe: adobeRecipe)

        XCTAssertEqual(native.workingColorSpaceID, RawWorkingColorSpaceID.nativeExtendedLinearSRGBV1.rawValue)
        XCTAssertEqual(adobe.workingColorSpaceID, RawWorkingColorSpaceID.adobeCompatibleLinearWideGamutV1.rawValue)
        XCTAssertNotEqual(native.workingColorSpaceID, adobe.workingColorSpaceID)
        XCTAssertEqual(native.outputTransformID, RawOutputTransformID.displaySRGBV1.rawValue)
        XCTAssertEqual(adobe.outputTransformID, RawOutputTransformID.displaySRGBV1.rawValue)
    }

    func testReferenceRecipeSelectsTheSRGBOutputTransformForSixteenBitTIFF() {
        let recipe = RawRenderRecipeResolver().resolve(
            RawRenderRecipeInput(
                policy: .adobeProcess2012V1,
                featureFlags: RawRendererFeatureFlags(adobeProcess2012V1Enabled: true)
            ),
            capabilities: RawDecoderCapabilities()
        ).replacingOutputTransform(RawOutputTransformID.referenceTIFFSRGB16V1.rawValue)
        let service = ImageRenderService(preferMetal: false, recipe: recipe)

        XCTAssertEqual(service.outputTransformID, RawOutputTransformID.referenceTIFFSRGB16V1.rawValue)
        XCTAssertEqual(
            RawColorSpaceCatalog.outputColorSpace(for: service.outputTransformID).name as String?,
            CGColorSpace.sRGB as String
        )
    }
}
