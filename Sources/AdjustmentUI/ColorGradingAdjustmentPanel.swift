import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// Shadows/Midtones/Highlights/Global three-zone colour grading (P4, design
/// spec §6.3), plus Balance and Blending. Slider-based, same convention as
/// every other non-`AdjustmentKind` group panel (`EffectsAdjustmentPanel`,
/// `ColorAdjustmentPanel`) -- Split Toning, this feature's simpler
/// predecessor, has no dedicated colour-wheel UI either. Drag previews
/// through the shared continuous-edit transaction (inspector hierarchy/
/// preview spec §5.6) so a whole drag becomes exactly one Undo entry.
public struct ColorGradingAdjustmentPanel: View {
    @ObservedObject private var editor: EditorSession

    public init(editor: EditorSession) {
        self.editor = editor
    }

    private static let zones: [(keyPath: WritableKeyPath<ColorGradingAdjustments, ColorGradeBand>, labelKey: String)] = [
        (\.shadows, "Shadows"), (\.midtones, "Midtones"), (\.highlights, "Highlights"), (\.global, "Global")
    ]

    public var body: some View {
        ForEach(Array(Self.zones.enumerated()), id: \.offset) { index, zone in
            Level2DisclosureGroup(L10n.t(zone.labelKey), isFirst: index == 0) {
                AdjustmentRowGrid {
                    zoneRow(zone.keyPath, fieldKey: "Hue", range: 0...360) { $0.hue }
                    zoneRow(zone.keyPath, fieldKey: "Saturation", range: 0...100) { $0.saturation }
                    zoneRow(zone.keyPath, fieldKey: "Luminance", range: -100...100) { $0.luminance }
                }
            }
        }
        #if os(macOS)
        // On iPad the last zone draws this line itself.
        Divider()
        #endif
        AdjustmentRowGrid {
            AdjustmentSliderRow(
                label: L10n.t("Balance"), value: editor.displayedAdjustments.colorGrading.balance,
                range: -100...100, neutral: ColorGradingAdjustments.neutral.balance, fractionDigits: 1,
                onChange: { newValue in editor.updateAdjustments { $0.colorGrading.balance = newValue } },
                onReset: {
                    editor.updateAdjustmentsWithAutoSync {
                        $0.colorGrading.balance = ColorGradingAdjustments.neutral.balance
                    }
                },
                onEditingChanged: editor.adjustmentSliderEditingChanged,
                onPreview: { newValue in editor.previewContinuousEdit { $0.colorGrading.balance = newValue } },
                onCommitPreview: { editor.commitContinuousEdit() }
            )
            AdjustmentSliderRow(
                label: L10n.t("Blending"), value: editor.displayedAdjustments.colorGrading.blending,
                range: 0...100, neutral: ColorGradingAdjustments.neutral.blending, fractionDigits: 1,
                onChange: { newValue in editor.updateAdjustments { $0.colorGrading.blending = newValue } },
                onReset: {
                    editor.updateAdjustmentsWithAutoSync {
                        $0.colorGrading.blending = ColorGradingAdjustments.neutral.blending
                    }
                },
                onEditingChanged: editor.adjustmentSliderEditingChanged,
                onPreview: { newValue in editor.previewContinuousEdit { $0.colorGrading.blending = newValue } },
                onCommitPreview: { editor.commitContinuousEdit() }
            )
        }
    }

    private func zoneRow(
        _ keyPath: WritableKeyPath<ColorGradingAdjustments, ColorGradeBand>,
        fieldKey: String,
        range: ClosedRange<Double>,
        _ field: @escaping (ColorGradeBand) -> Double
    ) -> some View {
        AdjustmentSliderRow(
            label: L10n.t(fieldKey),
            value: field(editor.displayedAdjustments.colorGrading[keyPath: keyPath]),
            range: range,
            neutral: 0,
            fractionDigits: 1,
            onChange: { newValue in
                editor.updateAdjustments { adjustments in
                    Self.set(fieldKey, on: &adjustments.colorGrading[keyPath: keyPath], to: newValue)
                }
            },
            onReset: {
                editor.updateAdjustmentsWithAutoSync { adjustments in
                    Self.set(fieldKey, on: &adjustments.colorGrading[keyPath: keyPath], to: 0)
                }
            },
            onEditingChanged: editor.adjustmentSliderEditingChanged,
            onPreview: { newValue in
                editor.previewContinuousEdit { adjustments in
                    Self.set(fieldKey, on: &adjustments.colorGrading[keyPath: keyPath], to: newValue)
                }
            },
            onCommitPreview: { editor.commitContinuousEdit() }
        )
    }

    private static func set(_ fieldKey: String, on band: inout ColorGradeBand, to value: Double) {
        switch fieldKey {
        case "Hue": band.hue = value
        case "Saturation": band.saturation = value
        case "Luminance": band.luminance = value
        default: break
        }
    }
}
