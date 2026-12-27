import SwiftUI

/// A section that opens and closes, used by the Mac and the iPad. The host owns
/// the expansion binding, so changing tabs, rotating the iPad, or resizing a
/// Mac window never resets adjustment values or section state.
///
/// `trailing` holds the section's own buttons, such as the favorite star and
/// the actions menu of the Mac.
public struct InspectorLevel1DisclosureGroup<Content: View, Trailing: View>: View {
    private let title: String
    private let summary: String?
    private let isFirst: Bool
    @Binding private var isExpanded: Bool
    @ViewBuilder private let content: () -> Content
    @ViewBuilder private let trailing: () -> Trailing

    public init(
        _ title: String,
        summary: String? = nil,
        isExpanded: Binding<Bool>,
        isFirst: Bool = false,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.summary = summary
        self.isFirst = isFirst
        self._isExpanded = isExpanded
        self.content = content
        self.trailing = trailing
    }

    public var body: some View {
        PanelSection(showsContent: isExpanded, isFirst: isFirst) {
            PanelDisclosureHeader(title: title, summary: summary, isExpanded: $isExpanded, trailing: trailing)
        } content: {
            content()
        }
        #if os(iOS)
        .animation(.easeOut(duration: 0.18), value: isExpanded)
        #endif
    }
}

public extension InspectorLevel1DisclosureGroup where Trailing == EmptyView {
    init(
        _ title: String,
        summary: String? = nil,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(title, summary: summary, isExpanded: isExpanded, content: content, trailing: { EmptyView() })
    }
}
