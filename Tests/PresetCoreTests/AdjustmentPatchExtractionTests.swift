import XCTest
@testable import PresetCore
import RawProcessingCore

/// Spec §9.2: creating a preset from a photo needs to go from a full
/// `PhotoAdjustments` to a caller-selected subset, and to default that
/// selection to "whatever differs from neutral".
final class AdjustmentPatchExtractionTests: XCTestCase {
    func testModifiedFieldsFindsEveryChangedLeaf() {
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1.0
        adjustments.hsl.red.hue = -20
        adjustments.splitToning.balance = 10
        adjustments.sharpening.amount = 40

        let modified = AdjustmentPatch.modifiedFields(in: adjustments)
        XCTAssertEqual(modified, [.basicExposure, .hslRedHue, .splitToningBalance, .sharpeningAmount])
    }

    func testModifiedFieldsIsEmptyForNeutral() {
        XCTAssertTrue(AdjustmentPatch.modifiedFields(in: .neutral).isEmpty)
    }

    func testModifiedFieldsIncludesToneCurveWhenNotIdentity() {
        var adjustments = PhotoAdjustments.neutral
        adjustments.advancedToneCurve = AdvancedToneCurve(points: [ToneCurvePoint(x: 0.5, y: 0.6)])
        XCTAssertTrue(AdjustmentPatch.modifiedFields(in: adjustments).contains(.advancedToneCurve))
    }

    // MARK: - modifiedFields(in:comparedTo:) -- Phase 3 Task 3.3 (batch sync
    // needs to diff two arbitrary snapshots -- a drag's before/after -- not
    // just "differs from neutral").

    func testModifiedFieldsComparedToFindsOnlyLeavesThatDifferBetweenTheTwoSnapshots() {
        var before = PhotoAdjustments.neutral
        before.exposure = 1.0
        before.contrast = 20

        var after = before
        after.exposure = 1.5 // changed
        after.highlights = -10 // newly set

        XCTAssertEqual(AdjustmentPatch.modifiedFields(in: after, comparedTo: before), [.basicExposure, .basicHighlights])
    }

    func testModifiedFieldsComparedToIsEmptyWhenTheTwoSnapshotsAreIdentical() {
        var adjustments = PhotoAdjustments.neutral
        adjustments.saturation = 30
        XCTAssertTrue(AdjustmentPatch.modifiedFields(in: adjustments, comparedTo: adjustments).isEmpty)
    }

    /// Unlike `modifiedFields(in:)` (always compared to `.neutral`), a field
    /// that's non-neutral in *both* snapshots but equal to each other must
    /// not show up -- this is what makes it usable for a drag's before/after
    /// rather than only "create preset from photo"'s neutral baseline.
    func testModifiedFieldsComparedToExcludesANonNeutralFieldThatDidntActuallyChange() {
        var before = PhotoAdjustments.neutral
        before.vibrance = 15
        var after = before
        after.blacks = -5 // only this one actually changed

        let modified = AdjustmentPatch.modifiedFields(in: after, comparedTo: before)
        XCTAssertEqual(modified, [.basicBlacks])
        XCTAssertFalse(modified.contains(.basicVibrance))
    }

    func testModifiedFieldsComparedToDetectsAChangedToneCurve() {
        let before = PhotoAdjustments.neutral
        var after = before
        after.advancedToneCurve = AdvancedToneCurve(points: [ToneCurvePoint(x: 0.5, y: 0.6)])
        XCTAssertEqual(AdjustmentPatch.modifiedFields(in: after, comparedTo: before), [.advancedToneCurve])
    }

    func testExtractingOnlyIncludesSelectedFields() {
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1.0
        adjustments.contrast = 20 // not selected below

        let patch = AdjustmentPatch.extracting([.basicExposure], from: adjustments)
        XCTAssertEqual(patch.basic?.exposure, 1.0)
        XCTAssertNil(patch.basic?.contrast, "Only the selected field should be present")
    }

    func testExtractingCanIncludeAFieldStillAtItsDefaultValue() {
        // Spec §9.2: the user may deliberately include a field that's still
        // at its default -- that's different from the field being absent.
        let patch = AdjustmentPatch.extracting([.basicContrast], from: .neutral)
        XCTAssertEqual(patch.basic?.contrast, 0)
        XCTAssertTrue(patch.contains(.basicContrast))
    }

    func testExtractingToneCurve() {
        var adjustments = PhotoAdjustments.neutral
        adjustments.advancedToneCurve = AdvancedToneCurve(points: [ToneCurvePoint(x: 0.25, y: 0.75)])
        let patch = AdjustmentPatch.extracting([.advancedToneCurve], from: adjustments)
        XCTAssertEqual(patch.advancedToneCurve, adjustments.advancedToneCurve)
    }

    func testExcludingRemovesOnlyTheGivenFields() {
        let patch = AdjustmentPatch(
            basic: BasicAdjustmentPatch(exposure: 1.0, contrast: 20),
            splitToning: SplitToningPatch(balance: 5)
        )
        let filtered = patch.excluding([.basicContrast])
        XCTAssertEqual(filtered.basic?.exposure, 1.0)
        XCTAssertNil(filtered.basic?.contrast)
        XCTAssertEqual(filtered.splitToning?.balance, 5, "Unrelated leaves must survive untouched")
    }

    func testExcludingToneCurve() {
        let curve = AdvancedToneCurve(points: [ToneCurvePoint(x: 0.5, y: 0.5)])
        let patch = AdjustmentPatch(basic: BasicAdjustmentPatch(exposure: 1.0), advancedToneCurve: curve)
        let filtered = patch.excluding([.advancedToneCurve])
        XCTAssertNil(filtered.advancedToneCurve)
        XCTAssertEqual(filtered.basic?.exposure, 1.0)
    }

    func testExcludingWithEmptySetReturnsEquivalentPatch() {
        let patch = AdjustmentPatch(basic: BasicAdjustmentPatch(exposure: 1.0))
        XCTAssertEqual(patch.excluding([]), patch)
    }

    // MARK: - Per-channel tone curves (P3): a change to only one non-composite
    // channel must still surface through the same whole-value `.advancedToneCurve`
    // leaf every copy/paste, batch-sync and preset code path already uses.

    func testModifiedFieldsDetectsARedOnlyChannelChangeWithNoCompositeEdit() {
        var adjustments = PhotoAdjustments.neutral
        adjustments.advancedToneCurve = adjustments.advancedToneCurve.settingPoints(
            [ToneCurvePoint(x: 0.2, y: 0.8)], for: .red
        )
        XCTAssertTrue(adjustments.advancedToneCurve.isIdentity(for: .composite))
        XCTAssertTrue(AdjustmentPatch.modifiedFields(in: adjustments).contains(.advancedToneCurve))
    }

    func testExtractingToneCurvePreservesAllFourChannels() {
        var adjustments = PhotoAdjustments.neutral
        adjustments.advancedToneCurve = AdvancedToneCurve(
            points: [ToneCurvePoint(x: 0, y: 0), ToneCurvePoint(x: 1, y: 1)],
            redPoints: [ToneCurvePoint(x: 0.2, y: 0.8)],
            greenPoints: [ToneCurvePoint(x: 0.3, y: 0.7)],
            bluePoints: [ToneCurvePoint(x: 0.4, y: 0.6)]
        )
        let patch = AdjustmentPatch.extracting([.advancedToneCurve], from: adjustments)
        XCTAssertEqual(patch.advancedToneCurve, adjustments.advancedToneCurve)
        XCTAssertEqual(patch.advancedToneCurve?.redPoints, [ToneCurvePoint(x: 0.2, y: 0.8)])
        XCTAssertEqual(patch.advancedToneCurve?.greenPoints, [ToneCurvePoint(x: 0.3, y: 0.7)])
        XCTAssertEqual(patch.advancedToneCurve?.bluePoints, [ToneCurvePoint(x: 0.4, y: 0.6)])
    }

    func testExtractingEveryFieldRoundTripsThroughApplication() throws {
        var adjustments = PhotoAdjustments.neutral
        adjustments.exposure = 1.2
        adjustments.hsl.blue.saturation = 30
        adjustments.vignette.amount = -15
        adjustments.grain.roughness = 60

        let allFields = Set(AdjustmentFieldID.allCases)
        let patch = AdjustmentPatch.extracting(allFields, from: adjustments)
        let result = PresetApplicator().apply(patch, to: .neutral, mode: .replace, context: .none)
        XCTAssertEqual(result.adjustments, adjustments)
    }

    func testNoiseReductionFromAnOldEditKeepsItsAlgorithm() throws {
        let legacy = NoiseReduction.legacyAlgorithmVersion
        let source = PhotoAdjustments(noiseReduction: NoiseReduction(
            luminanceAmount: 30, colorAmount: 10, algorithmVersion: legacy
        ))
        let patch = AdjustmentPatch.extracting(Set(AdjustmentFieldID.allCases), from: source)
        let stored = try JSONDecoder().decode(AdjustmentPatch.self, from: JSONEncoder().encode(patch))
        let applied = PresetApplicator().apply(stored, to: .neutral, mode: .merge, context: .none).adjustments
        XCTAssertEqual(applied.noiseReduction, source.noiseReduction)
        XCTAssertEqual(stored.excluding([.basicExposure]).noiseReduction?.olderSource, source.noiseReduction)

        let unrelated = AdjustmentPatch.extracting([.basicExposure], from: source)
        XCTAssertNil(unrelated.noiseReduction)
        XCTAssertEqual(
            PresetApplicator().apply(unrelated, to: source, mode: .merge, context: .none).adjustments.noiseReduction,
            source.noiseReduction
        )
    }

    func testNoiseReductionPresetMovesAnOldEditToTheCurrentAlgorithm() {
        let old = PhotoAdjustments(noiseReduction: NoiseReduction(
            luminanceAmount: 30, colorAmount: 10, algorithmVersion: NoiseReduction.legacyAlgorithmVersion
        ))
        let patch = AdjustmentPatch(noiseReduction: NoiseReductionPatch(luminanceAmount: 30))
        XCTAssertNil(AdjustmentPatch.extracting([.noiseReductionColorAmount], from: .neutral).noiseReduction?.olderSource)
        XCTAssertEqual(
            PresetApplicator().apply(patch, to: old, mode: .merge, context: .none).adjustments.noiseReduction.algorithmVersion,
            NoiseReduction.currentAlgorithmVersion
        )
    }

    /// The old look depends on all four values, so part of it must not turn a
    /// newer edit back or mark an untouched photo as edited.
    func testPartOfAnOldNoiseReductionEditUsesTheCurrentAlgorithm() {
        let old = PhotoAdjustments(noiseReduction: NoiseReduction(
            luminanceAmount: 30, algorithmVersion: NoiseReduction.legacyAlgorithmVersion
        ))
        func apply(_ field: AdjustmentFieldID, to target: PhotoAdjustments) -> PhotoAdjustments {
            PresetApplicator().apply(
                .extracting([field], from: old), to: target, mode: .merge, context: .none
            ).adjustments
        }
        let newer = PhotoAdjustments(noiseReduction: NoiseReduction(colorAmount: 60))
        XCTAssertEqual(
            apply(.noiseReductionLuminanceAmount, to: newer).noiseReduction,
            NoiseReduction(luminanceAmount: 30, colorAmount: 60)
        )
        XCTAssertTrue(apply(.noiseReductionColorAmount, to: .neutral).isNeutral)
        XCTAssertEqual(apply(.noiseReductionLuminanceAmount, to: .neutral).noiseReduction, old.noiseReduction)
    }
}
