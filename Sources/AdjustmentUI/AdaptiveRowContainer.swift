import SwiftUI

private struct AdaptiveWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = AdaptiveRowLayout.stackedWidthThreshold
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Measures its own rendered width via a background `GeometryReader` (rather
/// than wrapping content directly in one, which would collapse the row's
/// height) and hands the raw width to `content`. The single measurement
/// primitive every width-adaptive inspector view builds on, so macOS and
/// iPad react to the same live width rather than each re-implementing this.
struct AdaptiveWidthContainer<Content: View>: View {
    @State private var measuredWidth: CGFloat = AdaptiveRowLayout.stackedWidthThreshold
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        content(measuredWidth)
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(key: AdaptiveWidthKey.self, value: geometry.size.width)
                }
            )
            .onPreferenceChange(AdaptiveWidthKey.self) { measuredWidth = $0 }
    }
}

/// Uses the parent's width proposal so a wide field cannot make a narrow row
/// report extra space. All three subviews keep their identity during reflow.
struct AdaptiveRowContainer: Layout {
    let isAccessibilitySize: Bool

    /// The Mac pane is narrower than any iPad column, so a row there stays on
    /// one line whenever its label fits instead of waiting for a fixed width.
    #if os(macOS)
    private let labelSpacing: CGFloat = 8
    #else
    private let labelSpacing: CGFloat = 12
    #endif
    private let rowSpacing: CGFloat = 5
    private var actionSpacing: CGFloat { AdjustmentControlMetrics.actionSpacing }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let idealWidth = subviews.reduce(labelSpacing + actionSpacing) { width, subview in
            width + subview.sizeThatFits(.unspecified).width
        }
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? idealWidth
        guard width > 0 else { return .zero }

        let height = frames(in: width, subviews: subviews).map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3, bounds.width > 0 else { return }
        for (subview, frame) in zip(subviews, frames(in: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(in width: CGFloat, subviews: Subviews) -> [CGRect] {
        let actions = subviews[2].sizeThatFits(.unspecified)
        let valueWidth = min(width, subviews[1].sizeThatFits(.unspecified).width)
        let value = subviews[1].sizeThatFits(ProposedViewSize(width: valueWidth, height: nil))
        let controlsWidth = valueWidth + actionSpacing + actions.width
        let stackActions = AdaptiveRowLayout.stacksActions(
            availableWidth: width, valueWidth: valueWidth, actionsWidth: actions.width, spacing: actionSpacing
        )
        #if os(macOS)
        let labelFits = subviews[0].sizeThatFits(.unspecified).width.rounded(.up)
            <= width - controlsWidth - labelSpacing
        #else
        let labelFits = false
        #endif
        let inlineLabel = !isAccessibilitySize && controlsWidth + labelSpacing < width
            && (labelFits || AdaptiveRowLayout.composition(forAvailableWidth: width) == .inline)

        let labelWidth = inlineLabel ? width - controlsWidth - labelSpacing : width
        let labelHeight = subviews[0].sizeThatFits(ProposedViewSize(width: labelWidth, height: nil)).height
        let controlsY = inlineLabel ? 0 : labelHeight + rowSpacing
        var label = CGRect(x: 0, y: 0, width: labelWidth, height: labelHeight)
        var field = CGRect(x: width - valueWidth, y: controlsY, width: valueWidth, height: value.height)
        var buttons = CGRect(x: max(0, width - actions.width), y: controlsY,
                             width: actions.width, height: actions.height)

        if stackActions {
            buttons.origin.y = field.maxY + rowSpacing
        } else {
            let rowHeight = max(value.height, actions.height, inlineLabel ? labelHeight : 0)
            field.origin.x = width - controlsWidth
            field.origin.y += (rowHeight - value.height) / 2
            buttons.origin.y += (rowHeight - actions.height) / 2
            if inlineLabel { label.origin.y = (rowHeight - labelHeight) / 2 }
        }
        return [label, field, buttons]
    }
}
