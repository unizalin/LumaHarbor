import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// The ten basic adjustments, usable in a Mac inspector or an iPad editing surface.
public struct BasicAdjustmentPanel: View {
    @ObservedObject private var editor: EditorSession
    private let kinds: [AdjustmentKind]

    public init(editor: EditorSession, kinds: [AdjustmentKind]? = nil) {
        self.editor = editor
        self.kinds = kinds ?? AdjustmentCatalog.ordered.map(\.kind)
    }

    public var body: some View {
        AdjustmentRowGrid {
            ForEach(BasicAdjustmentPanelModel.rows, id: \.kind) { definition in
                if kinds.contains(definition.kind) {
                    if definition.kind == .temperature {
                        if let baseline = editor.whiteBalanceBaseline?.temperatureKelvin,
                           WhiteBalancePresentation.isValidBaseline(baseline) {
                            temperatureRow(definition, baselineKelvin: baseline)
                        } else {
                            Text(BasicAdjustmentPanelModel.unavailableWhiteBalanceMessage(
                                for: editor.whiteBalanceCapability
                            ))
                            .editorSupportingText()
                        }
                    } else {
                        row(definition)
                    }
                }
            }
        }
        .adjustmentEditingContext(editor)
    }

    /// Built on the shared `AdjustmentSliderRow` (inspector hierarchy/preview
    /// spec §5.6, §5.4): the numeric field's nudge/typed entry stays a
    /// discrete, immediate commit via `setAdjustment(_:to:)`, while the
    /// slider drag previews through `previewContinuousEdit`/
    /// `commitContinuousEdit` so a whole drag becomes exactly one Undo entry
    /// and one autosave, and the row adopts the same adaptive width
    /// composition every other continuous control uses.
    private func row(_ definition: AdjustmentDefinition) -> some View {
        AdjustmentSliderRow(
            label: definition.kind.displayName,
            value: editor.displayedAdjustments[definition.kind],
            range: definition.range,
            neutral: definition.defaultValue,
            fractionDigits: definition.fractionDigits,
            step: definition.step,
            onChange: { editor.setAdjustment(definition.kind, to: $0) },
            onReset: { editor.resetAdjustment(definition.kind) },
            onEditingChanged: { isEditing in
                if isEditing {
                    editor.beginAdjustmentGesture()
                } else {
                    editor.endAdjustmentGesture()
                }
            },
            onPreview: { newValue in
                editor.previewContinuousEdit { $0[definition.kind] = newValue }
            },
            onCommitPreview: { editor.commitContinuousEdit() }
        )
    }

    /// Temperature is shown as absolute Kelvin while persistence continues to
    /// use the decoder-relative stored offset. The shared resolver supplies the
    /// per-photo legal range and prevents a missing baseline from fabricating a
    /// value during a typed edit.
    private func temperatureRow(
        _ definition: AdjustmentDefinition,
        baselineKelvin: Double
    ) -> some View {
        let kelvinBinding = Binding<Double>(
            get: {
                WhiteBalancePresentation.kelvinIfResolvable(
                    forStoredOffset: editor.displayedAdjustments.temperature,
                    baselineKelvin: baselineKelvin
                ) ?? baselineKelvin
            },
            set: { kelvin in
                guard let stored = WhiteBalancePresentation.storedOffsetIfResolvable(
                    forKelvin: kelvin,
                    baselineKelvin: baselineKelvin
                ) else { return }
                editor.beginAdjustmentGesture()
                editor.setAdjustment(.temperature, to: stored)
                editor.endAdjustmentGesture()
            }
        )
        let sliderBinding = Binding<Double>(
            get: { WhiteBalancePresentation.sliderValue(forKelvin: kelvinBinding.wrappedValue) },
            set: { value in
                let kelvin = WhiteBalancePresentation.kelvin(forSliderValue: value)
                guard let stored = WhiteBalancePresentation.storedOffsetIfResolvable(
                    forKelvin: kelvin,
                    baselineKelvin: baselineKelvin
                ) else { return }
                editor.previewContinuousEdit { $0.temperature = stored }
            }
        )
        let sliderRange = WhiteBalancePresentation.sliderRange(baselineKelvin: baselineKelvin)

        return VStack(alignment: .leading, spacing: AdjustmentSliderRow.sliderSpacing) {
            AdjustmentValueInput(
                label: definition.kind.displayName, value: kelvinBinding,
                range: WhiteBalancePresentation.minimumKelvin...WhiteBalancePresentation.maximumKelvin,
                fractionDigits: 0, step: 50,
                onReset: { editor.resetAdjustment(.temperature) },
                isChanged: editor.displayedAdjustments.temperature != 0,
                identity: AnyHashable(editor.photo?.id.rawValue.uuidString ?? ""),
                revision: editor.adjustmentRevision, unit: "K"
            )
            OriginSlider(
                value: sliderBinding,
                range: sliderRange,
                origin: WhiteBalancePresentation.sliderValue(forKelvin: baselineKelvin),
                onEditingChanged: { editing in
                    if editing { editor.beginAdjustmentGesture() }
                    else { editor.commitContinuousEdit(); editor.endAdjustmentGesture() }
                }
            )
            #if os(iOS)
            .frame(minHeight: AdjustmentControlMetrics.sliderHeight)
            #endif
            .accessibilityLabel(Text(definition.kind.displayName))
            .accessibilityValue(Text("\(Int(kelvinBinding.wrappedValue.rounded())) K"))
        }
        .contextMenu {
            Button("\(L10n.t("Reset")) \(definition.kind.displayName)") {
                editor.resetAdjustment(.temperature)
            }
        }
    }

}
