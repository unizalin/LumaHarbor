import Foundation

/// Estimates a correction relative to the white balance baked into the sampled
/// preview. The sample has passed through RAW decoding, the adjustment pipeline,
/// and the sRGB display transform.
public enum WhiteBalanceEyedropper {
    public enum SampleIssue: Equatable, Sendable {
        case nonFinite
        case outOfRange
        case tooDark
        case clipped
        case tooSaturated
        case unavailableBaseline
        case staleFrame
    }

    /// One sampled colour, as gamma-encoded sRGB in `0...1` per channel --
    /// the same representation `ImageRenderService.makeCGImage(_:)`/
    /// `PixelSampler.sample(at:in:)` produce (what's actually on screen).
    public struct Sample: Equatable, Sendable {
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }
    }

    public static let minimumReliableLuminance = 0.01 // Linear sRGB.
    public static let clippingThreshold = 0.995
    private static let minimumChannelFraction = 0.04

    // Approximate log-linear red/blue response per mired, measured on native
    // RAW previews. The estimate varies with camera, profile and tone mapping.
    private static let logRedToBluePerMired = 0.019
    // Changing temperature also shifts green relative to red and blue.
    // Approximate that coupling in log-linear RGB from native RAW previews.
    private static let logGreenToNeutralPerLogRedToBlue = 0.16

    /// Returns offsets in stored adjustment units. The temperature response
    /// is estimated in reciprocal Kelvin so the same cast has a smaller
    /// Kelvin correction when the current white balance is already warm.
    public static func delta(
        neutralizing sample: Sample, currentKelvin: Double
    ) -> (temperature: Double, tint: Double) {
        guard issue(for: sample) == nil,
              WhiteBalancePresentation.isValidBaseline(currentKelvin) else { return (0, 0) }
        let red = linearSRGB(sample.red)
        let green = linearSRGB(sample.green)
        let blue = linearSRGB(sample.blue)
        let logRedToBlue = log(red / blue)
        let currentMired = WhiteBalancePresentation.miredPerKelvin / currentKelvin
        let targetMired = currentMired + logRedToBlue / logRedToBluePerMired
        // A nonpositive estimate falls beyond the cool end of the model.
        // Return a finite out-of-range value for the shared resolver to clamp.
        let targetKelvin = targetMired > 0
            ? WhiteBalancePresentation.miredPerKelvin / targetMired
            : WhiteBalancePresentation.maximumKelvin + 1
        // Opposite gains equalize red and blue at their geometric mean.
        // Remove the predicted temperature effect on green before measuring
        // what's left on the green–magenta axis of the current render.
        let neutral = sqrt(red * blue)
        let correctedGreen = green * exp(-logGreenToNeutralPerLogRedToBlue * logRedToBlue)
        let tintDelta = WhiteBalancePresentation.storedTintOffset(forGreenToNeutralRatio: correctedGreen / neutral)
        return ((targetKelvin - currentKelvin) / WhiteBalancePresentation.kelvinPerStoredUnit, tintDelta)
    }

    private static func linearSRGB(_ channel: Double) -> Double {
        if channel <= 0.04045 { return channel / 12.92 }
        return pow((channel + 0.055) / 1.055, 2.4)
    }

    public static func issue(for sample: Sample) -> SampleIssue? {
        let channels = [sample.red, sample.green, sample.blue]
        guard channels.allSatisfy(\.isFinite) else { return .nonFinite }
        guard channels.allSatisfy({ (0...1).contains($0) }) else { return .outOfRange }
        if channels.contains(where: { $0 >= clippingThreshold }) { return .clipped }
        let red = linearSRGB(sample.red)
        let green = linearSRGB(sample.green)
        let blue = linearSRGB(sample.blue)
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        if luminance < minimumReliableLuminance { return .tooDark }
        if min(red, green, blue) < minimumChannelFraction * max(red, green, blue) {
            return .tooSaturated
        }
        return nil
    }

    /// Applies a sampled delta through the same baseline-aware resolver used
    /// by the Kelvin input and decoder. When the baseline is unavailable, the
    /// edit remains untouched rather than manufacturing a baseline.
    public static func applying(
        delta: (temperature: Double, tint: Double),
        to adjustments: PhotoAdjustments,
        baselineKelvin: Double? = nil
    ) -> PhotoAdjustments {
        applyingResolved(delta: delta, to: adjustments, baselineKelvin: baselineKelvin)?.adjustments ?? adjustments
    }

    public struct ApplicationResult: Equatable, Sendable {
        public let adjustments: PhotoAdjustments
        public let diagnostic: WhiteBalancePresentation.ResolutionDiagnostic

        public init(adjustments: PhotoAdjustments, diagnostic: WhiteBalancePresentation.ResolutionDiagnostic) {
            self.adjustments = adjustments
            self.diagnostic = diagnostic
        }
    }

    /// Refines the live estimate against the same pixel rendered at trial
    /// white balances. The two probes measure how both controls affect both
    /// color ratios, including any coupling introduced by the render pipeline.
    public static func refine(
        _ estimate: ApplicationResult,
        baselineKelvin: Double,
        sample: @Sendable (PhotoAdjustments) async throws -> Sample?
    ) async throws -> ApplicationResult {
        func residual(at adjustments: PhotoAdjustments) async throws -> SIMD2<Double>? {
            try Task.checkCancellation()
            guard let color = try await sample(adjustments), issue(for: color) == nil else { return nil }
            let red = linearSRGB(color.red)
            let green = linearSRGB(color.green)
            let blue = linearSRGB(color.blue)
            return SIMD2(log(red / blue), log(green / sqrt(red * blue)))
        }

        guard var remaining = try await residual(at: estimate.adjustments) else { return estimate }
        var best = estimate
        for _ in 0..<3 {
            let current = best.adjustments
            guard magnitude(remaining) > 0.008,
                  let kelvin = WhiteBalancePresentation.kelvinIfResolvable(
                    forStoredOffset: current.temperature, baselineKelvin: baselineKelvin
                  ) else { break }

            // Probe by roughly eight mired, with a minimum step to clear
            // display quantization. Reverse the probes near an edit limit.
            let temperatureStep = max(2, 8 * kelvin * kelvin
                / WhiteBalancePresentation.miredPerKelvin / WhiteBalancePresentation.kelvinPerStoredUnit)
            var temperatureProbe = applying(delta: (temperatureStep, 0), to: current, baselineKelvin: baselineKelvin)
            if temperatureProbe.temperature - current.temperature < temperatureStep / 2 {
                temperatureProbe = applying(delta: (-temperatureStep, 0), to: current, baselineKelvin: baselineKelvin)
            }
            let tintStep = current.tint > 94 ? -6.0 : 6.0
            let tintProbe = applying(delta: (0, tintStep), to: current, baselineKelvin: baselineKelvin)
            guard let temperatureError = try await residual(at: temperatureProbe),
                  let tintError = try await residual(at: tintProbe) else { break }
            let temperatureResponse = temperatureError - remaining
            let tintResponse = tintError - remaining
            let determinant = temperatureResponse.x * tintResponse.y - temperatureResponse.y * tintResponse.x
            // A flat or nearly parallel response cannot distinguish the controls.
            guard abs(determinant) > 0.0001 else { break }

            let temperatureWeight = (tintResponse.x * remaining.y - tintResponse.y * remaining.x) / determinant
            let tintWeight = (temperatureResponse.y * remaining.x - temperatureResponse.x * remaining.y) / determinant
            let temperature = temperatureWeight * (temperatureProbe.temperature - current.temperature)
            let tint = tintWeight * (tintProbe.tint - current.tint)
            var improvement = false
            for scale in [1.0, 0.5] {
                guard let next = applyingResolved(delta: (temperature * scale, tint * scale),
                                                  to: current, baselineKelvin: baselineKelvin),
                      next.adjustments != current,
                      let error = try await residual(at: next.adjustments),
                      magnitude(error) < magnitude(remaining) else { continue }
                best = next
                remaining = error
                improvement = true
                break
            }
            if !improvement { break }
        }
        return best
    }

    private static func magnitude(_ residual: SIMD2<Double>) -> Double {
        hypot(residual.x, residual.y)
    }

    public static func applyingResolved(
        delta: (temperature: Double, tint: Double),
        to adjustments: PhotoAdjustments,
        baselineKelvin: Double?
    ) -> ApplicationResult? {
        guard let baselineKelvin, WhiteBalancePresentation.isValidBaseline(baselineKelvin),
              delta.temperature.isFinite, delta.tint.isFinite else { return nil }
        var updated = adjustments
        guard let startingTemperature = WhiteBalancePresentation.resolve(
            storedOffset: adjustments.temperature, baselineKelvin: baselineKelvin
        ).effectiveStoredOffset else { return nil }
        let resolution = WhiteBalancePresentation.resolve(
            storedOffset: startingTemperature + delta.temperature, baselineKelvin: baselineKelvin
        )
        guard let resolved = resolution.effectiveStoredOffset else { return nil }
        updated[.temperature] = resolved
        updated[.tint] = adjustments.tint + delta.tint
        return ApplicationResult(adjustments: updated.clamped(), diagnostic: resolution.diagnostic)
    }
}
