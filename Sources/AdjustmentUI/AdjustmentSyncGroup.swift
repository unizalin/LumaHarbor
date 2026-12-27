import Foundation
import Localization
import PresetCore

public enum AdjustmentSyncGroup: String, CaseIterable, Hashable, Sendable {
    case whiteBalance
    case basicTone
    case presence
    case toneCurve
    case color
    case detail
    case lensCorrections
    case effects
    case geometry
    case localAdjustments

    public static let all = Set(allCases)
    public static let defaults = all.subtracting([.geometry, .localAdjustments])

    public var label: String {
        switch self {
        case .whiteBalance: L10n.t("White Balance")
        case .basicTone: L10n.t("Basic Tone")
        case .presence: L10n.t("Presence")
        case .toneCurve: L10n.t("Tone Curve")
        case .color: L10n.t("HSL/Color")
        case .detail: L10n.t("Detail")
        case .lensCorrections: L10n.t("Lens Corrections")
        case .effects: L10n.t("Effects")
        case .geometry: L10n.t("Crop/Geometry")
        case .localAdjustments: L10n.t("Local Adjustments")
        }
    }

    /// A few of the settings in this group, to say what it copies.
    var contentSummary: String {
        let keys: [String]
        switch self {
        case .whiteBalance: keys = ["Temperature", "Tint"]
        case .basicTone: keys = ["Exposure", "Contrast", "Highlights", "Shadows"]
        case .presence: keys = ["Texture", "Clarity", "Dehaze"]
        case .toneCurve: keys = ["RGB", "Red", "Green", "Blue"]
        case .color: keys = ["Color", "Color Grading", "Black & White"]
        case .detail: keys = ["Sharpening", "Noise Reduction"]
        case .lensCorrections: keys = ["Distortion", "Vignetting"]
        case .effects: keys = ["Vignette", "Grain"]
        case .geometry, .localAdjustments: keys = ["Placed differently in each photo"]
        }
        return keys.map(L10n.t).joined(separator: L10n.t(", "))
    }

    public var fields: Set<AdjustmentFieldID> {
        let families: Set<XMPFeatureID>
        switch self {
        case .whiteBalance: families = [.whiteBalance]
        case .basicTone: families = [.basic]
        case .presence: families = [.presence]
        case .toneCurve: families = [.toneCurve]
        case .color: families = [.hsl, .splitToning, .colorGrading, .monochrome, .renderingProfile]
        case .detail: families = [.sharpening, .noiseReduction]
        case .lensCorrections: families = [.lensCorrection]
        case .effects: families = [.vignette, .grain]
        case .geometry, .localAdjustments: families = []
        }
        return Set(AdjustmentFieldID.allCases.filter { families.contains($0.xmpFeatureID) })
    }

    private static let preferenceKey = "AdjustmentSyncGroups"

    static func selection(in defaults: UserDefaults) -> Set<Self> {
        guard let saved = defaults.stringArray(forKey: preferenceKey) else { return Self.defaults }
        return Set(saved.compactMap(Self.init(rawValue:)))
    }

    static func remember(_ selection: Set<Self>, in defaults: UserDefaults) {
        defaults.set(allCases.filter(selection.contains).map(\.rawValue), forKey: preferenceKey)
    }
}
