import Localization
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A labeled slider row for one sub-struct field (HSL band, sharpening
/// amount, vignette feather, ...) -- the same macOS reset affordances
/// `BasicAdjustmentPanel` established for the ten basic sliders (double-click
/// the row, or a context-menu "Reset <label>" item), reused here so every
/// grouped panel (Color/Detail/Effects) gets identical reset semantics
/// instead of each one inventing its own.
struct AdjustmentSliderRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(iOS)
    @Environment(\.layoutDirection) private var layoutDirection
    #endif

    let label: String
    /// The value to display -- the caller's live/previewed value, not
    /// necessarily the committed one, so the row reflects an in-progress
    /// drag (inspector hierarchy/preview spec §5.6).
    let value: Double
    let range: ClosedRange<Double>
    /// The value that `onReset` sets. On iPad the row offers Reset only when
    /// the value differs.
    let neutral: Double
    let fractionDigits: Int
    /// Fine-grained nudge and slider increment. All inspector controls use a
    /// tenth-step so the displayed one-decimal value is also the edit value.
    var step: Double = 0.1
    /// Writes an immediate, discrete commit -- used by the numeric field's
    /// nudge buttons and typed entry, where SwiftUI already reports exactly
    /// one call per user action (spec §5.6: "a single plus or minus click is
    /// one discrete commit").
    let onChange: (Double) -> Void
    let onReset: () -> Void
    /// Reports drag start (`true`) / drag end (`false`) -- distinct from
    /// `onChange`, which fires on every value tick during a drag. Phase 3
    /// Task 3.3: this is what a caller wires to
    /// `EditorSession.beginAdjustmentGesture()`/`.endAdjustmentGesture()`
    /// for batch sync. Defaults to a no-op so every existing caller keeps
    /// compiling unchanged.
    var onEditingChanged: (Bool) -> Void = { _ in }
    /// Continuous-drag preview write, called on every `Slider` tick.
    /// Defaults to `onChange` so a caller that has not migrated to the
    /// preview/commit transaction lifecycle keeps compiling and behaving
    /// exactly as before (each tick still its own commit). A migrated
    /// caller instead passes `EditorSession.previewContinuousEdit(_:)` here.
    var onPreview: ((Double) -> Void)?
    /// Fires once, after the final `onPreview` tick, when a slider drag ends
    /// -- wired to `EditorSession.commitContinuousEdit()` so a whole drag
    /// (however many ticks it reported) becomes exactly one Undo entry and
    /// one autosave (spec §5.6: "one gesture, one edit"). No-op by default.
    var onCommitPreview: () -> Void = {}
    var expandsSliderAtAccessibilitySize = false
    /// VoiceOver name for the slider when the visible label is ambiguous
    /// on its own, e.g. two "Hue" rows under different section headers.
    var accessibilityName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Self.sliderSpacing) {
            valueInput
            sizedSlider
        }
        .contextMenu {
            Button("\(L10n.t("Reset")) \(label)") { onReset() }
        }
    }

    #if os(iOS)
    static let sliderSpacing: CGFloat = 0
    #else
    static let sliderSpacing: CGFloat = 4
    #endif

    private var valueInput: some View {
        AdjustmentValueInput(
            label: label,
            // A tap on plus or minus and a typed value are whole gestures, so
            // batch sync hears about them the same way as about a drag.
            value: .init(get: { value }, set: { newValue in
                onEditingChanged(true)
                onChange(newValue)
                onEditingChanged(false)
            }),
            range: range,
            fractionDigits: fractionDigits,
            step: step,
            onReset: onReset,
            isChanged: value != neutral
        )
        .layoutPriority(1)
    }

    @ViewBuilder
    private var sizedSlider: some View {
        #if os(iOS)
        if expandsSliderAtAccessibilitySize && dynamicTypeSize.isAccessibilitySize {
            slider
                .controlSize(.large)
                .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
                .contentShape(Rectangle())
                .overlay(alignment: .top) { sliderTouchEdge }
                .overlay(alignment: .bottom) { sliderTouchEdge }
        } else {
            slider.frame(minHeight: AdjustmentControlMetrics.sliderHeight)
        }
        #else
        slider
        #endif
    }

    #if os(iOS)
    /// The native thumb only accepts touches in its central strip. Extend
    /// horizontal dragging into the remaining top and bottom of the target.
    private var sliderTouchEdge: some View {
        SliderEdgeTouchTarget(
            onProgress: { fraction in
                let progress = layoutDirection == .rightToLeft ? 1 - fraction : fraction
                previewSliderValue(range.lowerBound + progress * (range.upperBound - range.lowerBound))
            },
            onEditingChanged: sliderEditingChanged
        )
        .frame(maxWidth: .infinity)
        .frame(height: 8)
        .accessibilityHidden(true)
    }
    #endif

    private var slider: some View {
        OriginSlider(
            value: Binding(get: { value }, set: previewSliderValue),
            range: range,
            origin: range.lowerBound < 0 ? 0 : nil,
            onEditingChanged: { isEditing in
                sliderEditingChanged(isEditing)
            }
        )
        .accessibilityLabel(Text(accessibilityName ?? label))
        .accessibilityValue(Text(BasicAdjustmentPanelModel.formatted(value, fractionDigits: fractionDigits)))
    }

    private func previewSliderValue(_ value: Double) {
        let snapped = PadAdjustmentPolicy.snapped(
            value,
            step: step,
            range: range,
            fractionDigits: fractionDigits
        )
        (onPreview ?? onChange)(snapped)
    }

    private func sliderEditingChanged(_ isEditing: Bool) {
        // Commit the preview before ending the gesture so batch sync reads
        // the final value.
        if !isEditing {
            onCommitPreview()
        }
        onEditingChanged(isEditing)
    }
}

/// The system slider. On iPadOS 26 it fills from `origin`, so a value below
/// the neutral point is as easy to see as one above it.
struct OriginSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let origin: Double?
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        #if os(iOS)
        if #available(iOS 26, *), let origin {
            Slider(value: $value, in: range, neutralValue: origin, label: { EmptyView() },
                   onEditingChanged: onEditingChanged)
        } else {
            Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
        }
        #else
        Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
        #endif
    }
}

#if os(iOS)
private struct SliderEdgeTouchTarget: UIViewRepresentable {
    var onProgress: (Double) -> Void
    var onEditingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.accessibilityElementsHidden = true
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.target = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var target: SliderEdgeTouchTarget

        init(_ target: SliderEdgeTouchTarget) {
            self.target = target
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer.view is UIScrollView
        }

        @objc func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view, view.bounds.width > 0 else { return }
            let fraction = Double(min(max(pan.location(in: view).x / view.bounds.width, 0), 1))
            switch pan.state {
            case .began:
                target.onEditingChanged(true)
                target.onProgress(fraction)
            case .changed:
                target.onProgress(fraction)
            case .ended:
                target.onProgress(fraction)
                target.onEditingChanged(false)
            case .cancelled:
                target.onEditingChanged(false)
            default:
                break
            }
        }
    }
}
#endif
