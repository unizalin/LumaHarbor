import RawProcessingCore

/// A built-in set of adjustment values for an existing local mask.
public enum BuiltInLocalPreset: String, CaseIterable, Identifiable, Sendable {
    case ndOneStop = "ND 1 stop"
    case ndTwoStops = "ND 2 stops"
    case warmSky = "Warm sky"
    case coolSky = "Cool sky"
    case sunset = "Sunset"

    public var id: Self { self }

    public var patch: LocalAdjustmentPatch {
        switch self {
        case .ndOneStop:
            return LocalAdjustmentPatch(exposure: -1)
        case .ndTwoStops:
            return LocalAdjustmentPatch(exposure: -2)
        case .warmSky:
            return LocalAdjustmentPatch(colorOverlay: LocalColorOverlay(hue: 38, saturation: 0.24))
        case .coolSky:
            return LocalAdjustmentPatch(colorOverlay: LocalColorOverlay(hue: 215, saturation: 0.28))
        case .sunset:
            return LocalAdjustmentPatch(exposure: -0.35, colorOverlay: LocalColorOverlay(hue: 18, saturation: 0.38))
        }
    }
}
