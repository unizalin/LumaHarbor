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
        #if os(iOS)
        // A preference does not arrive from inside the iPad's scrolling panel.
        content(measuredWidth)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measuredWidth = $0 }
        #else
        content(measuredWidth)
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(key: AdaptiveWidthKey.self, value: geometry.size.width)
                }
            )
            .onPreferenceChange(AdaptiveWidthKey.self) { measuredWidth = $0 }
        #endif
    }
}

/// The Mac row header: label, field, buttons. The iPad uses `TouchRowContainer`.
/// Uses the parent's width proposal so a wide field cannot make a narrow row
/// report extra space. All three subviews keep their identity during reflow.
struct AdaptiveRowContainer: Layout {
    let isAccessibilitySize: Bool

    /// The Mac pane is narrower than any iPad column, so a row there stays on
    /// one line whenever its label fits instead of waiting for a fixed width.
    private let labelSpacing: CGFloat = 8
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
        let labelFits = subviews[0].sizeThatFits(.unspecified).width.rounded(.up)
            <= width - controlsWidth - labelSpacing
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

/// The iPad row header: label, buttons, then the value at the trailing edge,
/// so the values of a column line up. The label may use two lines beside the
/// controls. When it needs more, or one of its words is wider than the space,
/// it moves to a line of its own.
struct TouchRowContainer: Layout {
    let isAccessibilitySize: Bool
    private static let spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let ideal = subviews.reduce(Self.spacing * 2) { $0 + $1.sizeThatFits(.unspecified).width }
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? ideal
        return CGSize(width: width, height: frames(in: width, subviews: subviews).map(\.maxY).max() ?? 0)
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
        func size(_ index: Int, width: CGFloat) -> CGSize {
            subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
        let rowHeight = AdjustmentControlMetrics.rowHeaderHeight
        let buttons = subviews[1].sizeThatFits(.unspecified)
        let field = size(2, width: min(width, subviews[2].sizeThatFits(.unspecified).width))
        let controlsWidth = buttons.width + Self.spacing + field.width
        let labelSpace = width - controlsWidth - Self.spacing
        // A zero-width proposal makes the label report its widest word.
        let isInline = !isAccessibilitySize && labelSpace > 0
            && size(0, width: 0).width <= labelSpace && size(0, width: labelSpace).height <= rowHeight

        var labelFrame = CGRect(origin: .zero, size: size(0, width: isInline ? labelSpace : width))
        // A word wider than the whole row breaks. It must not leave the row.
        labelFrame.size.width = min(labelFrame.width, width)
        let top = isInline ? 0 : labelFrame.height
        let height = max(rowHeight, buttons.height, field.height)
        if isInline { labelFrame.origin.y = (height - labelFrame.height) / 2 }

        let fieldFrame = CGRect(x: width - field.width, y: top + (height - field.height) / 2,
                                width: field.width, height: field.height)
        guard controlsWidth <= width else {
            return [labelFrame, CGRect(x: max(0, width - buttons.width), y: top + height,
                                       width: buttons.width, height: buttons.height), fieldFrame]
        }
        return [labelFrame, CGRect(x: width - controlsWidth, y: top + (height - buttons.height) / 2,
                                   width: buttons.width, height: buttons.height), fieldFrame]
    }
}

/// Reports the label's widest word when the row asks for its smallest width.
/// Text on its own would report less and break inside the word.
struct AdjustmentRowLabel: View {
    let text: String

    var body: some View {
        ZStack(alignment: .leading) {
            Text(Self.widestWord(in: text)).fixedSize().hidden()
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Chinese, Japanese and Korean text can break after any character.
    static func widestWord(in text: String) -> String {
        text.split(whereSeparator: \.isWhitespace)
            .filter { word in word.unicodeScalars.allSatisfy { $0.value < 0x2E80 } }
            .max { $0.count < $1.count }.map(String.init) ?? ""
    }
}

private struct SpansColumnsKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// Gives this row the full width of an `AdjustmentRowGrid`.
    public func spansAdjustmentColumns() -> some View { layoutValue(key: SpansColumnsKey.self, value: true) }
}

/// Slider rows of one section. The iPad shows two columns when the panel is
/// wide enough. The Mac pane keeps its rows as they are.
public struct AdjustmentRowGrid<Content: View>: View {
    @ViewBuilder private let content: () -> Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    public var body: some View {
        #if os(iOS)
        AdjustmentColumns(allowsTwoColumns: !dynamicTypeSize.isAccessibilitySize) { content() }
        #else
        content()
        #endif
    }
}

/// Fills the columns row by row, so that reading order stays left to right.
struct AdjustmentColumns: Layout {
    static let spacing: CGFloat = 24
    var allowsTwoColumns = true

    static func count(forWidth width: CGFloat) -> Int {
        width >= AdaptiveRowLayout.stackedWidthThreshold * 2 + spacing ? 2 : 1
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? ideal
        return CGSize(width: width, height: frames(in: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(in: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(in width: CGFloat, subviews: Subviews) -> [CGRect] {
        let columns = allowsTwoColumns ? Self.count(forWidth: width) : 1
        let columnWidth = (width - CGFloat(columns - 1) * Self.spacing) / CGFloat(columns)
        var frames: [CGRect] = []
        var top: CGFloat = 0
        var rowHeight: CGFloat = 0
        var column = 0
        func startRow() {
            top += rowHeight
            rowHeight = 0
            column = 0
        }
        for subview in subviews {
            let spans = subview[SpansColumnsKey.self]
            if column == columns || (spans && column > 0) { startRow() }
            let itemWidth = spans ? width : columnWidth
            let height = subview.sizeThatFits(ProposedViewSize(width: itemWidth, height: nil)).height
            frames.append(CGRect(x: CGFloat(column) * (columnWidth + Self.spacing), y: top,
                                 width: itemWidth, height: height))
            rowHeight = max(rowHeight, height)
            column = spans ? columns : column + 1
        }
        return frames
    }
}
