import Localization
import SwiftUI

/// Shared layout around a native numeric field. Draft ownership and event
/// ordering live in AdjustmentInputState rather than deferred SwiftUI hooks.
@MainActor
public struct AdjustmentValueInput: View {
    @Binding private var value: Double
    @Environment(\.adjustmentEditingContext) private var editingContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var fontSize = AdjustmentControlMetrics.numericFontSize
    @ScaledMetric(relativeTo: .body) private var fieldWidth = AdjustmentControlMetrics.numericFieldWidth
    private let range: ClosedRange<Double>
    private let fractionDigits: Int
    private let step: Double
    private let label: String
    private let identity: AnyHashable
    private let revision: UInt64
    private let unit: String
    private let onReset: () -> Void
    private let isChanged: Bool
    @StateObject private var controller: AdjustmentInputController

    public init(label: String, value: Binding<Double>, range: ClosedRange<Double>,
                fractionDigits: Int, step: Double = 0.1,
                onReset: @escaping () -> Void, isChanged: Bool = true,
                identity: AnyHashable = AnyHashable("default"),
                revision: UInt64 = 0, unit: String = "") {
        self.label = label
        self._value = value
        self.range = range
        self.fractionDigits = fractionDigits
        self.step = step.isFinite && step > 0 ? step : 0.1
        self.onReset = onReset
        self.isChanged = isChanged
        self.identity = identity
        self.revision = revision
        self.unit = unit
        self._controller = StateObject(wrappedValue: AdjustmentInputController(
            value: value, range: range, fractionDigits: fractionDigits,
            identity: identity, revision: revision, unit: unit))
    }

    public var body: some View {
        let palette = InputPalette(colorScheme, contrast)
        VStack(alignment: .leading, spacing: 5) {
            #if os(iOS)
            TouchRowContainer(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize) {
                AdjustmentRowLabel(text: fieldLabel)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
                actionButtons(palette: palette)
                numericField(palette: palette)
            }
            #else
            AdaptiveRowContainer(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize) {
                Text(fieldLabel)
                    .panelSettingFont()
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                HStack(spacing: AdjustmentControlMetrics.actionSpacing) {
                    changedResetButton(palette: palette)
                    numericField(palette: palette)
                }
                HStack(spacing: 2) { stepButtons(palette: palette) }
            }
            #endif

            if let message = controller.presentation.message {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(InputPalette.color(palette.errorText))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        #if os(macOS)
        .accessibilityAdjustableAction { direction in
            configureController()
            switch direction {
            case .increment: controller.nudge(by: step)
            case .decrement: controller.nudge(by: -step)
            @unknown default: break
            }
        }
        #endif
    }

    private var fieldLabel: String {
        unit.isEmpty ? label : "\(label) (\(unit))"
    }

    private func numericField(palette: InputPalette) -> some View {
        AdjustmentNativeTextField(controller: controller, label: fieldLabel, value: $value,
            range: range, fractionDigits: fractionDigits, identity: identity,
            revision: currentContext().1, unit: unit, readContext: contextReader,
            fontSize: fontSize, textColor: InputPalette.color(palette.text))
            .padding(.horizontal, Self.fieldPadding)
            .frame(idealWidth: fieldWidth, maxWidth: fieldWidth)
            .background {
                EditorFieldBackground(palette: palette, focused: controller.presentation.isEditing,
                                      invalid: controller.presentation.message != nil, isQuiet: Self.isTouch)
                    .frame(maxHeight: Self.isTouch ? max(fieldHeight, fontSize * 1.6) : .infinity)
            }
    }

    #if os(iOS)
    private static let isTouch = true
    static let fieldPadding: CGFloat = 7
    #else
    private static let isTouch = false
    static let fieldPadding: CGFloat = 5
    #endif
    private var fieldHeight: CGFloat { AdjustmentControlMetrics.fieldVisualHeight }

    #if os(iOS)
    private func actionButtons(palette: InputPalette) -> some View {
        HStack(spacing: AdjustmentControlMetrics.actionSpacing) {
            changedResetButton(palette: palette)
                .padding(.trailing, AdjustmentControlMetrics.resetSpacing - AdjustmentControlMetrics.actionSpacing)
            stepButtons(palette: palette)
        }
    }
    #endif

    @ViewBuilder private func stepButtons(palette: InputPalette) -> some View {
        stepButton(systemName: "minus", accessibilityKey: "Decrease", delta: -step, palette: palette)
        stepButton(systemName: "plus", accessibilityKey: "Increase", delta: step, palette: palette)
    }

    /// It keeps its space, so nothing moves when a value changes.
    private func changedResetButton(palette: InputPalette) -> some View {
        actionButton(systemName: "arrow.counterclockwise", accessibilityKey: "Reset", palette: palette,
                     hitTarget: AdjustmentControlMetrics.resetHitTarget,
                     diameter: AdjustmentControlMetrics.resetVisualDiameter, isFilled: false) {
            controller.cancel()
            onReset()
            configureController()
        }
        .opacity(isChanged ? 1 : 0)
        .disabled(!isChanged)
        .accessibilityHidden(!isChanged)
    }

    private func configureController() {
        controller.configure(value: $value, range: range, fractionDigits: fractionDigits,
            identity: currentContext().0, revision: currentContext().1, unit: unit,
            readContext: contextReader)
    }

    private func currentContext() -> (AnyHashable, UInt64) { contextReader() }

    private var contextReader: () -> (AnyHashable, UInt64) {
        let identity = identity
        let label = label
        let revision = revision
        let context = editingContext
        return {
            (AnyHashable([identity, AnyHashable(label), AnyHashable(context.identity())]),
             revision &+ context.revision())
        }
    }

    private func stepButton(
        systemName: String, accessibilityKey: String, delta: Double, palette: InputPalette
    ) -> some View {
        actionButton(systemName: systemName, accessibilityKey: accessibilityKey, palette: palette,
                     hitTarget: AdjustmentControlMetrics.nudgeHitTarget,
                     diameter: AdjustmentControlMetrics.nudgeVisualDiameter) {
            configureController()
            controller.nudge(by: delta)
        }
    }

    private func actionButton(
        systemName: String, accessibilityKey: String, palette: InputPalette,
        hitTarget: CGFloat, diameter: CGFloat, isFilled: Bool = true, action: @escaping () -> Void
    ) -> some View {
        let description = "\(L10n.t(accessibilityKey)) \(label)"
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: Self.isTouch ? 13 : 11, weight: .semibold))
                .foregroundStyle(InputPalette.color(palette.text))
                .frame(width: diameter, height: diameter)
                .background(isFilled ? InputPalette.color(palette.quietFill) : .clear, in: Circle())
                .frame(width: hitTarget, height: hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(description))
        .help(description)
    }
}
