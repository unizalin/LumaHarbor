import XCTest
@testable import PresetCore
import PhotoLibraryCore
import RawProcessingCore

final class PresetApplicatorTests: XCTestCase {
    private let applicator = PresetApplicator()

    // MARK: - Merge vs replace

    func testMergeChangesOnlyPresentLeaves() throws {
        let current = PhotoAdjustments(exposure: 2, contrast: 30, saturation: 40)
        let patch = AdjustmentPatch(basic: .init(exposure: 0, saturation: -20))
        let result = applicator.apply(patch, to: current, mode: .merge, context: .none)
        XCTAssertEqual(result.adjustments.exposure, 0)
        XCTAssertEqual(result.adjustments.contrast, 30)
        XCTAssertEqual(result.adjustments.saturation, -20)
    }

    func testReplaceStartsFromNeutral() throws {
        let current = PhotoAdjustments(exposure: 2, contrast: 30)
        let patch = AdjustmentPatch(basic: .init(exposure: 1))
        let result = applicator.apply(patch, to: current, mode: .replace, context: .none)
        XCTAssertEqual(result.adjustments.exposure, 1)
        XCTAssertEqual(result.adjustments.contrast, 0)
    }

    func testNativePresetMergeAndReplacePreserveCurrentBrushMasks() {
        let mask = BrushMask(name: "keep")
        let current = PhotoAdjustments(brushMasks: [mask])
        let patch = AdjustmentPatch(basic: .init(exposure: 1))

        for mode in [PresetApplicationMode.merge, .replace] {
            let result = applicator.apply(patch, to: current, mode: mode, context: .none)
            XCTAssertEqual(result.adjustments.brushMasks, [mask], "mode=\(mode)")
        }
    }

    func testReplacePreservesKnownAndUnrecognizedLocalAdjustments() throws {
        let data = Data(#"{"contrast":30,"localAdjustments":[{"kind":"futureMask","strength":0.25}]}"#.utf8)
        var current = try JSONDecoder().decode(PhotoAdjustments.self, from: data)
        current.localAdjustments = [LocalAdjustment(kind: .sky)]
        XCTAssertEqual(current.unrecognizedLocalAdjustments.count, 1)

        let patch = AdjustmentPatch(basic: .init(exposure: 1))
        let result = applicator.apply(patch, to: current, mode: .replace, context: .none).adjustments

        XCTAssertEqual(result.exposure, 1)
        XCTAssertEqual(result.contrast, 0)
        XCTAssertEqual(result.localAdjustments, current.localAdjustments)
        XCTAssertEqual(result.unrecognizedLocalAdjustments, current.unrecognizedLocalAdjustments)
    }

    func testReplaceKeepsLegacyTemperatureWhenNativePatchHasNoBaseline() throws {
        let current = try JSONDecoder().decode(PhotoAdjustments.self, from: Data(#"{"temperature":5000}"#.utf8))
        let patch = AdjustmentPatch(basic: .init(temperature: 12))
        let result = applicator.apply(patch, to: current, mode: .replace, context: .none)

        XCTAssertEqual(result.adjustments.temperature, 5000)
        XCTAssertTrue(result.diagnostics.contains { $0.code == "missingWhiteBalanceBaseline" })
    }

    func testReplaceKeepsLegacyTemperatureWhenAbsolutePatchHasInvalidBaseline() throws {
        let current = try JSONDecoder().decode(PhotoAdjustments.self, from: Data(#"{"temperature":5000}"#.utf8))
        let patch = AdjustmentPatch(basic: .init(temperature: 6_000))
        let result = applicator.apply(
            patch,
            to: current,
            mode: .replace,
            context: PresetApplicationContext(baselineTemperatureKelvin: .nan),
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(result.adjustments.temperature, 5000)
        XCTAssertTrue(result.diagnostics.contains { $0.code == "invalidWhiteBalanceBaseline" })
    }

    func testEmptyPatchIsANoOpUnderMerge() throws {
        let current = PhotoAdjustments(exposure: 1, contrast: 20)
        let result = applicator.apply(AdjustmentPatch(), to: current, mode: .merge, context: .none)
        XCTAssertEqual(result.adjustments, current)
    }

    func testEmptyPatchResetsToNeutralUnderReplace() throws {
        let current = PhotoAdjustments(exposure: 1, contrast: 20)
        let result = applicator.apply(AdjustmentPatch(), to: current, mode: .replace, context: .none)
        XCTAssertEqual(result.adjustments, .neutral)
    }

    func testAdobePresetMarksTheAppliedStateAsProcess2012Compatible() throws {
        let patch = AdjustmentPatch(basic: .init(exposure: 1))
        let result = applicator.apply(
            patch,
            to: .neutral,
            mode: .replace,
            context: .none,
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(result.adjustments.rawRenderingCompatibility, .adobeProcess2012V1)
        XCTAssertEqual(result.adjustments.lensCorrection.mode, .automatic)
    }

    func testAdobeProfileRequestIsAppliedSeparatelyFromCreativeRenderingProfile() {
        let patch = AdjustmentPatch(
            renderingProfile: RenderingProfileSelection(profileID: "lumaharbor.vivid"),
            rawCameraProfile: RawCameraProfileSelection(requestedName: "Adobe Color")
        )
        let result = applicator.apply(
            patch,
            to: .neutral,
            mode: .merge,
            context: .none,
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(
            result.adjustments.rawCameraProfile.requestedName,
            "Adobe Color"
        )
        XCTAssertEqual(result.adjustments.renderingProfile.profileID, "lumaharbor.vivid")
        XCTAssertEqual(result.adjustments.rawRenderingCompatibility, RawRenderingCompatibility.adobeProcess2012V1)
        XCTAssertTrue(result.diagnostics.contains { $0.code == "profilePreservedNotApplied" })
    }

    func testAdobePresetWithExplicitLensOffKeepsLensOff() throws {
        let patch = AdjustmentPatch(
            lensCorrection: LensCorrectionAdjustments(mode: .off)
        )
        let result = applicator.apply(
            patch,
            to: .neutral,
            mode: .replace,
            context: .none,
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(result.adjustments.rawRenderingCompatibility, .adobeProcess2012V1)
        XCTAssertEqual(result.adjustments.lensCorrection.mode, .off)
    }

    func testAdobePresetWithExplicitLeafEqualToCurrentStillSelectsCompatibility() {
        let result = applicator.apply(
            AdjustmentPatch(basic: .init(exposure: 0)),
            to: .neutral,
            mode: .merge,
            context: .none,
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(result.adjustments.rawRenderingCompatibility, .adobeProcess2012V1)
        XCTAssertEqual(result.adjustments.lensCorrection.mode, .automatic)
    }

    func testEmptyAdobePatchRemainsANoop() {
        var current = PhotoAdjustments(exposure: 1, contrast: 20)
        current.rawRenderingCompatibility = .native
        let result = applicator.apply(
            AdjustmentPatch(),
            to: current,
            mode: .replace,
            context: .none,
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(result.adjustments, current)
        XCTAssertTrue(result.diagnostics.isEmpty)
    }

    func testSemanticallyEmptyNestedAdobePatchRemainsANoop() {
        let result = applicator.apply(
            AdjustmentPatch(hsl: HSLAdjustmentPatch(red: HSLBandPatch())),
            to: PhotoAdjustments(exposure: 1),
            mode: .merge,
            context: .none,
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(result.adjustments.exposure, 1)
        XCTAssertEqual(result.adjustments.rawRenderingCompatibility, .native)
        XCTAssertTrue(result.diagnostics.isEmpty)
    }

    func testSkippedAdobeWhiteBalanceLeafDoesNotSelectCompatibility() {
        let result = applicator.apply(
            AdjustmentPatch(basic: .init(temperature: 6000)),
            to: .neutral,
            mode: .merge,
            context: .none,
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(result.adjustments, .neutral)
        XCTAssertTrue(result.diagnostics.contains { $0.code == "missingWhiteBalanceBaseline" })
    }

    func testNativePresetPreservesExistingCompatibilityInMerge() throws {
        var current = PhotoAdjustments.neutral
        current.rawRenderingCompatibility = .adobeProcess2012V1
        let result = applicator.apply(
            AdjustmentPatch(basic: .init(exposure: 1)),
            to: current,
            mode: .merge,
            context: .none
        )

        XCTAssertEqual(result.adjustments.rawRenderingCompatibility, .adobeProcess2012V1)
    }

    func testReplaceStartsFromTheCurrentPhotoBaselinePolicy() {
        let current = PhotoAdjustments.neutral(using: .adobeProcess2012V1)
        let result = applicator.apply(
            AdjustmentPatch(basic: .init(exposure: 1)),
            to: current,
            mode: .replace,
            context: .none
        )

        XCTAssertEqual(result.adjustments.rawRenderingCompatibility, .adobeProcess2012V1)
        XCTAssertEqual(result.adjustments.exposure, 1)
    }

    func testAdobeXMPPreviewAndCommitUseAdobePolicyAndUndoRestoresPriorPolicy() {
        let preview = applicator.apply(
            AdjustmentPatch(basic: .init(exposure: 1)),
            to: .neutral,
            mode: .replace,
            context: .none,
            temperatureIsAbsoluteKelvin: true
        )
        var history = EditHistory(initial: PhotoAdjustments.neutral)

        history.record(preview.adjustments)

        XCTAssertEqual(preview.adjustments.rawRenderingCompatibility, .adobeProcess2012V1)
        XCTAssertEqual(history.current.rawRenderingCompatibility, .adobeProcess2012V1)
        XCTAssertEqual(history.undo()?.rawRenderingCompatibility, .native)
    }

    func testNonAdobeReplaceDoesNotSwitchAnExistingAdobePolicy() {
        let current = PhotoAdjustments.neutral(using: .adobeProcess2012V1)
        let result = applicator.apply(
            AdjustmentPatch(basic: .init(exposure: 1)),
            to: current,
            mode: .replace,
            context: .none
        )

        XCTAssertEqual(result.adjustments.rawRenderingCompatibility, .adobeProcess2012V1)
    }

    // MARK: - Every leaf group, table-driven

    func testMergeAppliesEveryNestedGroupIndependently() throws {
        let current = PhotoAdjustments.neutral
        let patch = AdjustmentPatch(
            basic: .init(contrast: 15),
            advancedToneCurve: AdvancedToneCurve(points: [ToneCurvePoint(x: 0.25, y: 0.4)]),
            hsl: HSLAdjustmentPatch(red: HSLBandPatch(hue: 10)),
            splitToning: SplitToningPatch(shadowSaturation: 20),
            sharpening: SharpeningPatch(amount: 40),
            noiseReduction: NoiseReductionPatch(luminanceAmount: 15),
            vignette: VignettePatch(amount: -10),
            grain: GrainPatch(amount: 25)
        )
        let result = applicator.apply(patch, to: current, mode: .merge, context: .none)
        XCTAssertEqual(result.adjustments.contrast, 15)
        XCTAssertEqual(result.adjustments.advancedToneCurve.points, [ToneCurvePoint(x: 0.25, y: 0.4)])
        XCTAssertEqual(result.adjustments.hsl.red.hue, 10)
        XCTAssertEqual(result.adjustments.splitToning.shadowSaturation, 20)
        XCTAssertEqual(result.adjustments.sharpening.amount, 40)
        XCTAssertEqual(result.adjustments.noiseReduction.luminanceAmount, 15)
        XCTAssertEqual(result.adjustments.vignette.amount, -10)
        XCTAssertEqual(result.adjustments.grain.amount, 25)
    }

    func testMergePreservesUntouchedLeavesWithinASharedGroup() throws {
        var current = PhotoAdjustments.neutral
        current.hsl.red.hue = 5
        current.hsl.orange.saturation = 12
        let patch = AdjustmentPatch(hsl: HSLAdjustmentPatch(red: HSLBandPatch(luminance: -7)))
        let result = applicator.apply(patch, to: current, mode: .merge, context: .none)
        // Explicitly patched leaf changes...
        XCTAssertEqual(result.adjustments.hsl.red.luminance, -7)
        // ...but sibling leaves in the same band, and other bands entirely,
        // are untouched -- merge is leaf-granular, not group-granular.
        XCTAssertEqual(result.adjustments.hsl.red.hue, 5)
        XCTAssertEqual(result.adjustments.hsl.orange.saturation, 12)
    }

    func testExplicitZeroOverwritesNonZeroCurrentValueUnderMerge() throws {
        let current = PhotoAdjustments(exposure: 2)
        let patch = AdjustmentPatch(basic: .init(exposure: 0))
        let result = applicator.apply(patch, to: current, mode: .merge, context: .none)
        XCTAssertEqual(result.adjustments.exposure, 0)
    }

    func testApplyingAPatchCarriesAllFourToneCurveChannelsAsOneUnit() throws {
        // The whole-value `.advancedToneCurve` leaf must not lose the three
        // per-channel arrays when it travels through a preset apply/batch
        // sync cycle (P3, design spec §11.2 item 8).
        let curve = AdvancedToneCurve(
            points: [ToneCurvePoint(x: 0, y: 0), ToneCurvePoint(x: 1, y: 1)],
            redPoints: [ToneCurvePoint(x: 0.1, y: 0.2)],
            greenPoints: [ToneCurvePoint(x: 0.3, y: 0.4)],
            bluePoints: [ToneCurvePoint(x: 0.5, y: 0.6)]
        )
        let patch = AdjustmentPatch(advancedToneCurve: curve)
        let result = applicator.apply(patch, to: .neutral, mode: .replace, context: .none)
        XCTAssertEqual(result.adjustments.advancedToneCurve, curve)
    }

    func testAbsentAdvancedToneCurveLeavesCurrentCurveUntouchedUnderMerge() throws {
        var current = PhotoAdjustments.neutral
        current.advancedToneCurve = AdvancedToneCurve(points: [ToneCurvePoint(x: 0.1, y: 0.2)])
        let result = applicator.apply(AdjustmentPatch(basic: .init(exposure: 1)), to: current, mode: .merge, context: .none)
        XCTAssertEqual(result.adjustments.advancedToneCurve, current.advancedToneCurve)
    }

    // MARK: - White balance context

    func testNativeTemperatureWithoutBaselineIsSkippedButOtherLeavesApply() {
        let result = applicator.apply(
            AdjustmentPatch(basic: .init(exposure: 1, temperature: -100)),
            to: PhotoAdjustments(temperature: 12),
            mode: .merge,
            context: .none
        )

        XCTAssertEqual(result.adjustments.temperature, 12)
        XCTAssertEqual(result.adjustments.exposure, 1)
        XCTAssertTrue(result.diagnostics.contains { $0.code == "missingWhiteBalanceBaseline" })
    }

    func testContextualTemperatureConvertsAbsoluteKelvinAgainstBaseline() throws {
        let current = PhotoAdjustments.neutral
        let patch = AdjustmentPatch(basic: .init(temperature: 6000))
        let context = PresetApplicationContext(baselineTemperatureKelvin: 5000, baselineTint: 0)
        let result = applicator.apply(
            patch, to: current, mode: .merge, context: context,
            temperatureIsAbsoluteKelvin: true
        )
        // (6000 - 5000) / 45 == 22.222...
        XCTAssertEqual(result.adjustments.temperature, (6000 - 5000) / AdjustmentMapping.kelvinPerTemperatureUnit, accuracy: 0.0001)
    }

    func testMissingBaselineKeepsCurrentTemperatureAndEmitsDiagnostic() throws {
        let current = PhotoAdjustments(temperature: 12)
        let patch = AdjustmentPatch(basic: .init(temperature: 6000))
        let result = applicator.apply(
            patch, to: current, mode: .merge, context: .none,
            temperatureIsAbsoluteKelvin: true
        )
        XCTAssertEqual(result.adjustments.temperature, 12)
        XCTAssertTrue(result.diagnostics.contains { $0.code == "missingWhiteBalanceBaseline" })
    }

    func testOutOfRangeContextualTemperatureClampsAndDiagnoses() throws {
        let current = PhotoAdjustments.neutral
        let patch = AdjustmentPatch(basic: .init(temperature: 60000))
        let context = PresetApplicationContext(baselineTemperatureKelvin: 5000, baselineTint: 0)
        let result = applicator.apply(
            patch, to: current, mode: .merge, context: context,
            temperatureIsAbsoluteKelvin: true
        )
        XCTAssertEqual(result.adjustments.temperature, (50_000 - 5_000) / 45.0)
        XCTAssertTrue(result.diagnostics.contains { $0.code == "clampedWhiteBalance" })
    }

    func testContextualTemperatureRejectsInvalidBaselineWithoutInventingAValue() {
        let current = PhotoAdjustments(temperature: 12)
        let patch = AdjustmentPatch(basic: .init(temperature: 6_000))
        let result = applicator.apply(
            patch,
            to: current,
            mode: .merge,
            context: PresetApplicationContext(baselineTemperatureKelvin: .nan),
            temperatureIsAbsoluteKelvin: true
        )

        XCTAssertEqual(result.adjustments.temperature, 12)
        XCTAssertTrue(result.diagnostics.contains { $0.code == "invalidWhiteBalanceBaseline" })
    }

    // MARK: - Single-call, pure-function contract

    func testApplyingSameResultTwiceProducesEqualOutput() throws {
        let current = PhotoAdjustments(exposure: 1)
        let patch = AdjustmentPatch(basic: .init(contrast: 20))
        let first = applicator.apply(patch, to: current, mode: .merge, context: .none)
        let second = applicator.apply(patch, to: current, mode: .merge, context: .none)
        XCTAssertEqual(first.adjustments, second.adjustments)
    }

    // MARK: - Finding #10: every AdjustmentFieldID actually reaches the render state
    //
    // `apply()`'s body isn't a `switch` over `AdjustmentFieldID` -- it reads
    // each nested `*Patch` group's named properties directly -- so unlike
    // `AdjustmentPatch.scalarValue(for:)` / `PhotoAdjustments.scalarValue(for:)`
    // / `AdjustmentPatchBuilder.set(_:to:)` (all genuine exhaustive switches
    // the compiler already refuses to build once a new `AdjustmentFieldID`
    // case exists and isn't handled there), nothing forces a newly added
    // field to also be wired into this function. This closes that specific
    // gap with a test, per the review's own "若...漏測...才做最小修正"
    // allowance -- deliberately not the shared field-metadata table a full
    // refactor would need, which is out of scope here.
    func testEveryFieldIDReachesTheAppliedResult() throws {
        // 1.0 rather than `makePatch`'s default of 12 -- several legal
        // ranges (exposure is ±5, sharpening's radius/amount/etc. are much
        // narrower than a percentage-style ±100 field) are narrower than 12,
        // so a value that large gets legitimately clamped by
        // `PhotoAdjustments`'s own subscript setter before this test's
        // comparison ever runs, which would be a false failure unrelated to
        // what's under test here: whether `apply()` wires the field through
        // at all, not what its legal range is.
        let value = 1.0
        for field in AdjustmentFieldID.allCases {
            let patch = AdjustmentPatchTests.makePatch(settingOnly: field, to: value)
            let result = applicator.apply(
                patch,
                to: .neutral,
                mode: .merge,
                context: .init(baselineTemperatureKelvin: 5_500, baselineTint: 0)
            )

            switch field {
            case .advancedToneCurve:
                XCTAssertEqual(
                    result.adjustments.advancedToneCurve, patch.advancedToneCurve,
                    "\(field) was set in the patch but never reached PresetApplicator's output"
                )
            case .colorGrading:
                XCTAssertEqual(
                    result.adjustments.colorGrading, patch.colorGrading,
                    "\(field) was set in the patch but never reached PresetApplicator's output"
                )
            case .monochrome:
                XCTAssertEqual(
                    result.adjustments.monochrome, patch.monochrome,
                    "\(field) was set in the patch but never reached PresetApplicator's output"
                )
            case .renderingProfile:
                XCTAssertEqual(
                    result.adjustments.renderingProfile, patch.renderingProfile,
                    "\(field) was set in the patch but never reached PresetApplicator's output"
                )
            case .rawCameraProfile:
                XCTAssertEqual(
                    result.adjustments.rawCameraProfile, patch.rawCameraProfile,
                    "\(field) was set in the patch but never reached PresetApplicator's output"
                )
            case .lensCorrection:
                XCTAssertEqual(
                    result.adjustments.lensCorrection, patch.lensCorrection,
                    "\(field) was set in the patch but never reached PresetApplicator's output"
                )
            default:
                XCTAssertEqual(
                    result.adjustments.scalarValue(for: field), value,
                    "\(field) was set in the patch but never reached PresetApplicator's output"
                )
            }
        }
    }
}
