import Localization
import RawProcessingCore

extension AdjustmentFieldID {
    /// The localized label for this individual adjustment in a preset.
    public var displayName: String {
        switch self {
        case .basicExposure: return AdjustmentKind.exposure.displayName
        case .basicTemperature: return AdjustmentKind.temperature.displayName
        case .basicTint: return AdjustmentKind.tint.displayName
        case .basicContrast: return AdjustmentKind.contrast.displayName
        case .basicHighlights: return AdjustmentKind.highlights.displayName
        case .basicShadows: return AdjustmentKind.shadows.displayName
        case .basicWhites: return AdjustmentKind.whites.displayName
        case .basicBlacks: return AdjustmentKind.blacks.displayName
        case .basicVibrance: return AdjustmentKind.vibrance.displayName
        case .basicSaturation: return AdjustmentKind.saturation.displayName

        case .advancedToneCurve: return L10n.t("Tone Curve")

        case .hslRedHue: return label("Red", "Hue")
        case .hslRedSaturation: return label("Red", "Saturation")
        case .hslRedLuminance: return label("Red", "Luminance")
        case .hslOrangeHue: return label("Orange", "Hue")
        case .hslOrangeSaturation: return label("Orange", "Saturation")
        case .hslOrangeLuminance: return label("Orange", "Luminance")
        case .hslYellowHue: return label("Yellow", "Hue")
        case .hslYellowSaturation: return label("Yellow", "Saturation")
        case .hslYellowLuminance: return label("Yellow", "Luminance")
        case .hslGreenHue: return label("Green", "Hue")
        case .hslGreenSaturation: return label("Green", "Saturation")
        case .hslGreenLuminance: return label("Green", "Luminance")
        case .hslAquaHue: return label("Aqua", "Hue")
        case .hslAquaSaturation: return label("Aqua", "Saturation")
        case .hslAquaLuminance: return label("Aqua", "Luminance")
        case .hslBlueHue: return label("Blue", "Hue")
        case .hslBlueSaturation: return label("Blue", "Saturation")
        case .hslBlueLuminance: return label("Blue", "Luminance")
        case .hslPurpleHue: return label("Purple", "Hue")
        case .hslPurpleSaturation: return label("Purple", "Saturation")
        case .hslPurpleLuminance: return label("Purple", "Luminance")
        case .hslMagentaHue: return label("Magenta", "Hue")
        case .hslMagentaSaturation: return label("Magenta", "Saturation")
        case .hslMagentaLuminance: return label("Magenta", "Luminance")

        case .splitToningShadowHue: return label("Split Toning", "Shadows", "Hue")
        case .splitToningShadowSaturation: return label("Split Toning", "Shadows", "Saturation")
        case .splitToningHighlightHue: return label("Split Toning", "Highlights", "Hue")
        case .splitToningHighlightSaturation: return label("Split Toning", "Highlights", "Saturation")
        case .splitToningBalance: return label("Split Toning", "Balance")

        case .sharpeningAmount: return label("Sharpening", "Amount")
        case .sharpeningRadius: return label("Sharpening", "Radius")
        case .sharpeningDetail: return label("Sharpening", "Detail")
        case .sharpeningMasking: return label("Sharpening", "Masking")
        case .noiseReductionLuminanceAmount: return label("Noise Reduction", "Luminance", "Amount")
        case .noiseReductionLuminanceDetail: return label("Noise Reduction", "Luminance", "Detail")
        case .noiseReductionColorAmount: return label("Noise Reduction", "Color", "Amount")
        case .noiseReductionColorDetail: return label("Noise Reduction", "Color", "Detail")

        case .vignetteAmount: return label("Vignette", "Amount")
        case .vignetteMidpoint: return label("Vignette", "Midpoint")
        case .vignetteRoundness: return label("Vignette", "Roundness")
        case .vignetteFeather: return label("Vignette", "Feather")
        case .grainAmount: return label("Grain", "Amount")
        case .grainSize: return label("Grain", "Size")
        case .grainRoughness: return label("Grain", "Roughness")

        case .presenceTexture: return L10n.t("Texture")
        case .presenceClarity: return L10n.t("Clarity")
        case .presenceDehaze: return L10n.t("Dehaze")
        case .colorGrading: return L10n.t("Color Grading")
        case .monochrome: return L10n.t("Black & White")
        case .renderingProfile: return L10n.t("Rendering Profile")
        case .rawCameraProfile: return L10n.t("Requested Camera Profile")
        case .lensCorrection: return L10n.t("Lens Correction")
        }
    }

    private func label(_ keys: String...) -> String {
        keys.map(L10n.t).joined(separator: " · ")
    }
}
