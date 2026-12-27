import AdjustmentUI
import SwiftUI

/// One line of a window: its name in a column of its own, and beside it the
/// control, with any note below the control. All controls of a window start on
/// the same line.
struct SheetRow<Content: View>: View {
    let label: String
    let showsControlLabel: Bool
    @ViewBuilder let content: () -> Content

    /// - Parameter showsControlLabel: For a checkbox, which has words of its
    ///   own beside it. The row names every other control.
    init(_ label: String, showsControlLabel: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.showsControlLabel = showsControlLabel
        self.content = content
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: SheetRowMetrics.labelWidth, alignment: .leading)
                .frame(minHeight: SheetRowMetrics.controlHeight)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if showsControlLabel { content() } else { content().labelsHidden() }
            }
            .frame(maxWidth: .infinity, minHeight: SheetRowMetrics.controlHeight, alignment: .leading)
        }
        .font(.body)
        // Otherwise a window that grows squeezes the row with a note.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A `SheetRow` with text that nobody can change.
struct SheetTextRow: View {
    let label: String
    let value: String

    init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        SheetRow(label) { Text(value) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityValue(Text(value))
    }
}

enum SheetRowMetrics {
    static let labelWidth: CGFloat = 106
    static let controlHeight: CGFloat = 24
}

/// A slider in a `SheetRow`, with its value in percent.
struct SheetPercentSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        let percent = "\(Int((value * 100).rounded()))%"
        HStack(spacing: 12) {
            Slider(value: $value, in: range) { Text(label) }
                .accessibilityValue(Text(verbatim: percent))
            Text(verbatim: percent)
                .monospacedDigit()
                .fixedSize()
                .frame(minWidth: 40, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}
