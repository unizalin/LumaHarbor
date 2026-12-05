import XCTest
@testable import RawProcessingCore

final class WhiteBalanceEyedropperTests: XCTestCase {
    func testWarmNeutralSolvesNear3200KFromAnEditedWhiteBalance() throws {
        // Synthetic sRGB gray with the residual warm cast of 3200 K light
        // rendered at 3726 K. The photo started at 3226 K before a +500 K edit.
        let sample = WhiteBalanceEyedropper.Sample(red: 0.56, green: 0.47, blue: 0.38)
        let current = PhotoAdjustments(temperature: 500 / 45.0)
        let result = try XCTUnwrap(WhiteBalanceEyedropper.applyingResolved(
            delta: WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 3_726),
            to: current,
            baselineKelvin: 3_226
        ))
        let kelvin = try XCTUnwrap(WhiteBalancePresentation.kelvinIfResolvable(
            forStoredOffset: result.adjustments.temperature, baselineKelvin: 3_226
        ))
        XCTAssertEqual(kelvin, 3_200, accuracy: 75)
        XCTAssertEqual(result.diagnostic, .none)
    }

    func testTintStaysNearZeroAfterRemovingTheWarmCastFrom3200KGray() throws {
        // Render the same gray at 3726 K and 3200 K with both the red/blue
        // cast and the smaller green shift seen on native RAW previews.
        func renderGray(at kelvin: Double, tint: Double = 0) -> WhiteBalanceEyedropper.Sample {
            let cast = 0.019 * (1_000_000 / 3_200.0 - 1_000_000 / kelvin)
            func encode(_ linear: Double) -> Double {
                1.055 * pow(linear, 1.0 / 2.4) - 0.055
            }
            return .init(
                red: encode(0.18 * exp(cast / 2)),
                green: encode(0.18 * exp(0.15 * cast - 0.016 * tint)),
                blue: encode(0.18 * exp(-cast / 2))
            )
        }

        let delta = WhiteBalanceEyedropper.delta(neutralizing: renderGray(at: 3_726), currentKelvin: 3_726)
        let result = WhiteBalanceEyedropper.applying(
            delta: delta, to: .init(temperature: 500 / 45), baselineKelvin: 3_226
        )
        let correctedKelvin = try XCTUnwrap(WhiteBalancePresentation.kelvinIfResolvable(
            forStoredOffset: result.temperature, baselineKelvin: 3_226
        ))
        XCTAssertEqual(correctedKelvin, 3_200, accuracy: 25)
        XCTAssertEqual(result.tint, 0, accuracy: 0.75)

        let secondDelta = WhiteBalanceEyedropper.delta(
            neutralizing: renderGray(at: correctedKelvin, tint: result.tint), currentKelvin: correctedKelvin
        )
        XCTAssertEqual(secondDelta.temperature, 0, accuracy: 0.01)
        XCTAssertEqual(secondDelta.tint, 0, accuracy: 0.75)
        let currentTint = 12.0
        let unchanged = WhiteBalanceEyedropper.applying(
            delta: secondDelta, to: .init(tint: currentTint), baselineKelvin: correctedKelvin
        )
        XCTAssertEqual(unchanged.tint, currentTint + secondDelta.tint, accuracy: 0.0001)
    }

    func testAnAlreadyNeutralSampleProducesNoDelta() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.5, green: 0.5, blue: 0.5)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertEqual(delta.temperature, 0, accuracy: 0.0001)
        XCTAssertEqual(delta.tint, 0, accuracy: 0.0001)
    }

    /// Red higher than blue reads as a warm (orange) cast in the current
    /// render, so the correction must cool the image down -- a negative
    /// temperature delta, matching this codebase's own documented
    /// convention that a *positive* temperature slider value warms the
    /// image (`AdjustmentMapping.kelvinPerTemperatureUnit`'s own doc
    /// comment: "±100 on the temperature slider spans ±4500 K").
    func testAWarmCastSampleCoolsTheTemperatureDown() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.6, green: 0.5, blue: 0.4)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertLessThan(delta.temperature, 0)
    }

    func testACoolCastSampleWarmsTheTemperatureUp() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.4, green: 0.5, blue: 0.6)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertGreaterThan(delta.temperature, 0)
    }

    /// Green higher than the temperature-corrected neutral needs magenta.
    /// In the native RAW renderer this is a
    /// positive Tint delta; assert rendered direction rather than the old
    /// helper-sign convention.
    func testAGreenCastSampleAddsMagenta() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.5, green: 0.6, blue: 0.5)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertGreaterThan(delta.tint, 0)
    }

    func testAMagentaCastSampleAddsGreen() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.55, green: 0.4, blue: 0.55)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertLessThan(delta.tint, 0)
    }

    /// A warm-only cast (no green/magenta component) must not perturb tint,
    /// and vice versa -- the two axes are independent, matching how the
    /// temperature and tint sliders behave.
    func testAPureWarmCastDoesNotMoveTint() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.6, green: 0.524, blue: 0.4)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertEqual(delta.tint, 0, accuracy: 0.1)
    }

    func testAPureGreenCastDoesNotMoveTemperature() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.5, green: 0.6, blue: 0.5)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertEqual(delta.temperature, 0, accuracy: 0.0001)
    }

    func testALargerCastProducesALargerMagnitudeDelta() {
        let mild = WhiteBalanceEyedropper.delta(neutralizing: .init(red: 0.55, green: 0.5, blue: 0.45), currentKelvin: 5_500)
        let strong = WhiteBalanceEyedropper.delta(neutralizing: .init(red: 0.7, green: 0.5, blue: 0.3), currentKelvin: 5_500)
        XCTAssertLessThan(mild.temperature, 0)
        XCTAssertLessThan(strong.temperature, mild.temperature, "a stronger warm cast must cool down by more")
    }

    // MARK: - Safety

    func testNonFiniteChannelsProduceZeroDeltaRatherThanNaN() {
        let sample = WhiteBalanceEyedropper.Sample(red: .nan, green: 0.5, blue: 0.5)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertEqual(delta.temperature, 0)
        XCTAssertEqual(delta.tint, 0)
    }

    func testZeroOrNegativeChannelsDoNotCrashOrProduceNaN() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0, green: 0, blue: 0)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertFalse(delta.temperature.isNaN)
        XCTAssertFalse(delta.tint.isNaN)
    }

    func testResultIsAlwaysFinite() {
        let sample = WhiteBalanceEyedropper.Sample(red: 1, green: 0.0001, blue: 1)
        let delta = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertTrue(delta.temperature.isFinite)
        XCTAssertTrue(delta.tint.isFinite)
    }

    func testSameResidualCastNeedsLessKelvinCorrectionAtAWarmCurrentBalance() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.6, green: 0.5, blue: 0.4)
        let warm = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 3_200)
        let daylight = WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500)
        XCTAssertLessThan(daylight.temperature, warm.temperature)
        XCTAssertLessThan(warm.temperature, 0)
    }

    func testApplyingEyedropperDeltaClampsBothAxesWithAnExplicitBaseline() {
        let current = PhotoAdjustments(temperature: 1_190, tint: -95)

        let updated = WhiteBalanceEyedropper.applying(
            delta: (temperature: 100, tint: -100),
            to: current,
            baselineKelvin: 5_500
        )

        XCTAssertEqual(updated.temperature, (50_000 - 5_500) / 45.0, accuracy: 1e-9)
        XCTAssertEqual(updated.tint, -100)
    }

    func testApplyingEyedropperDeltaClampsTheFinalTemperatureAgainstThePhotoBaseline() {
        let baseline = 2_100.0
        let sample = WhiteBalanceEyedropper.Sample(red: 0.6, green: 0.5, blue: 0.4)
        let result = WhiteBalanceEyedropper.applyingResolved(
            delta: WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: baseline),
            to: .neutral,
            baselineKelvin: baseline
        )
        XCTAssertEqual(result?.diagnostic, .clamped)
        let updated = result?.adjustments ?? .neutral

        XCTAssertEqual(updated.temperature, (WhiteBalancePresentation.minimumKelvin - baseline) / 45, accuracy: 0.000001)
        XCTAssertEqual(
            baseline + updated.temperature * WhiteBalancePresentation.kelvinPerStoredUnit,
            WhiteBalancePresentation.minimumKelvin,
            accuracy: 0.000001
        )
    }

    func testFinalDeltaResolutionMatrixUsesIndependentKelvinBounds() throws {
        for baseline in [2_000.0, 4_536.72802734375, 5_500, 10_000, 50_000] {
            for oldOffset in [-2_000.0, -100, 0, 10, 2_000] {
                for delta in [-120.0, 0, 120] {
                    var current = PhotoAdjustments.neutral
                    current.temperature = oldOffset
                    let result = try XCTUnwrap(WhiteBalanceEyedropper.applyingResolved(
                        delta: (delta, 0), to: current, baselineKelvin: baseline
                    ))
                    let lower = max(-1_200, (2_000 - baseline) / 45)
                    let upper = min(1_200, (50_000 - baseline) / 45)
                    let start = min(max(oldOffset, lower), upper)
                    let expected = min(max(start + delta, lower), upper)
                    XCTAssertEqual(result.adjustments.temperature, expected, accuracy: 1e-9)
                    let kelvin = baseline + 45 * result.adjustments.temperature
                    XCTAssertGreaterThanOrEqual(kelvin, 2_000 - 1e-6)
                    XCTAssertLessThanOrEqual(kelvin, 50_000 + 1e-6)
                    XCTAssertEqual(result.diagnostic == .clamped, expected != start + delta)
                }
            }
        }
    }

    func testTooDarkSampleIsRejectedBeforeCalculatingAWhiteBalanceDelta() {
        let sample = WhiteBalanceEyedropper.Sample(red: 0.01, green: 0.02, blue: 0.01)

        XCTAssertEqual(WhiteBalanceEyedropper.issue(for: sample), .tooDark)
        XCTAssertEqual(WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500).temperature, 0)
        XCTAssertEqual(WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500).tint, 0)
    }

    func testClippedSampleIsRejectedBeforeCalculatingAWhiteBalanceDelta() {
        let sample = WhiteBalanceEyedropper.Sample(red: 1, green: 0.98, blue: 0.97)

        XCTAssertEqual(WhiteBalanceEyedropper.issue(for: sample), .clipped)
        XCTAssertEqual(WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500).temperature, 0)
        XCTAssertEqual(WhiteBalanceEyedropper.delta(neutralizing: sample, currentKelvin: 5_500).tint, 0)
    }

    func testNonFiniteOrOutOfRangeSampleIsRejected() {
        XCTAssertEqual(
            WhiteBalanceEyedropper.issue(for: .init(red: .nan, green: 0.5, blue: 0.5)),
            .nonFinite
        )
        XCTAssertEqual(
            WhiteBalanceEyedropper.issue(for: .init(red: -0.1, green: 0.5, blue: 0.5)),
            .outOfRange
        )
    }
}
