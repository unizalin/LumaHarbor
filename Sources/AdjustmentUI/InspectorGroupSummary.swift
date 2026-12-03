import Localization
import RawProcessingCore

/// A top-level inspector group's collapsed summary (inspector hierarchy/
/// typography spec §5.1): "Neutral: `未調整`. Modified: localized count such
/// as `3 項已調整`." Pure function over `PhotoAdjustments` -- independent of
/// `EditorSession`, so a collapsed group's summary never depends on any live
/// render or preview state.
public enum InspectorGroupSummary: Equatable, Sendable {
    case notAdjusted
    case adjusted(count: Int)

    public var localizedText: String {
        switch self {
        case .notAdjusted:
            return L10n.t("Not Adjusted")
        case .adjusted(let count):
            return String(format: L10n.t("%d Adjusted"), count)
        }
    }

    /// Looks for enabled masks with a local effect. Spot Heal is a separate
    /// retouch operation, and an unfinished brush does not yet apply a mask.
    public static func usesMasks(in adjustments: PhotoAdjustments) -> Bool {
        adjustments.localAdjustments.contains {
            let patch = $0.adjustments
            return $0.kind != .spotHeal && $0.isEnabled && $0.opacity > 0
                && [patch.exposure, patch.contrast, patch.highlights, patch.shadows, patch.whites,
                    patch.blacks, patch.saturation, patch.temperature, patch.tint].contains { ($0 ?? 0) != 0 }
        } || adjustments.brushMasks.contains { mask in
            let patch = mask.adjustments
            return mask.isEnabled && mask.rendererVersion == BrushMask.currentRendererVersion
                && [patch.exposure, patch.contrast, patch.highlights, patch.shadows, patch.whites,
                    patch.blacks, patch.saturation, patch.temperature, patch.tint].contains { ($0 ?? 0) != 0 }
                && mask.strokes.contains { $0.mode == .paint && !$0.points.isEmpty && $0.flow > 0 && $0.density > 0 }
        }
    }

    public static func summary(for sectionID: InspectorSectionID, in adjustments: PhotoAdjustments) -> InspectorGroupSummary {
        let count = modifiedFieldCount(for: sectionID, in: adjustments)
        return count == 0 ? .notAdjusted : .adjusted(count: count)
    }

    /// Counts individually modified fields where doing so is cheap and
    /// exact (every field default is `0`, so a simple non-zero test is
    /// correct). Sections without a convenient per-field breakdown here
    /// (Curve and Geometry) fall back to
    /// `InspectorCatalog.isNeutral(_:in:)`'s coarse 0/1 -- still correct
    /// (a modified section always reports at least 1), just not an exact
    /// per-control tally.
    private static func modifiedFieldCount(for sectionID: InspectorSectionID, in adjustments: PhotoAdjustments) -> Int {
        switch sectionID {
        case .basic, .whiteBalance:
            let sliderCount = InspectorCatalog.section(sectionID).adjustmentKinds.filter { kind in
                adjustments[kind] != AdjustmentCatalog.definition(for: kind).defaultValue
            }.count
            guard sectionID == .basic else { return sliderCount }
            let profileCount = adjustments.renderingProfile.isIdentity ? 0 : 1
            let rawProfileCount = adjustments.rawCameraProfile.isEmpty ? 0 : 1
            return sliderCount + profileCount + rawProfileCount

        case .hsl:
            let bands: [RawProcessingCore.HSLBand] = [
                adjustments.hsl.red, adjustments.hsl.orange, adjustments.hsl.yellow, adjustments.hsl.green,
                adjustments.hsl.aqua, adjustments.hsl.blue, adjustments.hsl.purple, adjustments.hsl.magenta,
            ]
            let hslCount = bands.reduce(0) { partial, band in
                partial + [band.hue, band.saturation, band.luminance].filter { $0 != 0 }.count
            }
            let monoCount: Int
            if adjustments.monochrome.isEnabled {
                let monoFields = [
                    adjustments.monochrome.red, adjustments.monochrome.orange, adjustments.monochrome.yellow, adjustments.monochrome.green,
                    adjustments.monochrome.aqua, adjustments.monochrome.blue, adjustments.monochrome.purple, adjustments.monochrome.magenta,
                ]
                monoCount = 1 + monoFields.filter { $0 != 0 }.count
            } else {
                monoCount = 0
            }
            return hslCount + monoCount

        case .presence:
            return [adjustments.presence.texture, adjustments.presence.clarity, adjustments.presence.dehaze]
                .filter { $0 != 0 }.count

        case .local:
            return adjustments.localAdjustments.count + adjustments.brushMasks.count

        default:
            return InspectorCatalog.isNeutral(sectionID, in: adjustments) ? 0 : 1
        }
    }

    static func isNeutral(_ sectionID: InspectorSectionID, in adjustments: PhotoAdjustments) -> Bool {
        summary(for: sectionID, in: adjustments) == .notAdjusted
    }
}
