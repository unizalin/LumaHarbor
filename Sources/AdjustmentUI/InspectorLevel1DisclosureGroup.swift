import Localization
import SwiftUI

/// Platform chrome for a first-level inspector section. The content
/// hierarchy, metrics, and accessibility semantics are identical; only the
/// surrounding presentation differs.
public enum InspectorLevel1Style: Sendable {
    /// iPad: the name and the content share one leading edge, the arrow is at
    /// the trailing edge, disclosure is animated, and a divider closes the section.
    case standard
    /// Mac sidebar: center-aligned chevron, no disclosure animation, and no
    /// built-in divider. The host draws a full-strength `Divider()` as a
    /// sibling so its stack spacing surrounds the line on both sides.
    case sidebar

    var drawsDivider: Bool { self == .standard }

    var disclosureAnimation: Animation? {
        self == .standard ? .easeOut(duration: 0.18) : nil
    }
}

/// A deterministic first-level inspector section used by both Mac and iPad.
/// The host owns the expansion binding so changing tabs, rotating the iPad,
/// or resizing a Mac window never resets adjustment values or section state.
///
/// `trailing` holds header accessories such as Mac's favorite star and
/// actions menu. They are siblings of the disclosure button, never nested
/// inside it, so tapping an accessory keeps its own hit target and never
/// also toggles disclosure.
public struct InspectorLevel1DisclosureGroup<Content: View, Trailing: View>: View {
    private let title: String
    private let summary: String?
    private let style: InspectorLevel1Style
    private let headerAccessibilityFocus: AccessibilityFocusState<Bool>.Binding?
    @Binding private var isExpanded: Bool
    @Environment(\.inspectorContentInset) private var contentInset
    @Environment(\.isNestedInspectorSection) private var isNested
    @ScaledMetric(relativeTo: .headline) private var titleFontSize: CGFloat = InspectorHierarchyMetrics.level1TitleBaseSize
    @ScaledMetric(relativeTo: .caption) private var summaryFontSize: CGFloat = InspectorHierarchyMetrics.level1SummaryBaseSize
    @ViewBuilder private let content: () -> Content
    @ViewBuilder private let trailing: () -> Trailing

    public init(
        _ title: String,
        summary: String? = nil,
        isExpanded: Binding<Bool>,
        style: InspectorLevel1Style = .standard,
        headerAccessibilityFocus: AccessibilityFocusState<Bool>.Binding? = nil,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.summary = summary
        self.style = style
        self.headerAccessibilityFocus = headerAccessibilityFocus
        self._isExpanded = isExpanded
        self.content = content
        self.trailing = trailing
    }

    public var body: some View {
        if style == .standard { standardBody } else { sidebarBody }
    }

    private var standardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                let header = Button {
                    isExpanded.toggle()
                } label: {
                    TouchSectionHeader(title: title, summary: isExpanded ? nil : summary, isExpanded: isExpanded)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(Text(L10n.t(isExpanded ? "Expanded" : "Collapsed")))
                if let headerAccessibilityFocus {
                    header.accessibilityFocused(headerAccessibilityFocus)
                } else {
                    header
                }
                trailing()
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) { content() }
                    .environment(\.isNestedInspectorSection, true)
                    .padding(.bottom, InspectorHierarchyMetrics.touchSectionBottom)
            }
            if style.drawsDivider {
                Divider().padding(.bottom, isExpanded && !isNested ? InspectorHierarchyMetrics.touchGroupGap : 0)
            }
        }
        .animation(style.disclosureAnimation, value: isExpanded)
    }

    private var sidebarBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: InspectorHierarchyMetrics.level1HeaderSpacing) {
                if let headerAccessibilityFocus {
                    header.accessibilityFocused(headerAccessibilityFocus)
                } else {
                    header
                }
                trailing()
            }
            .frame(minHeight: InspectorHierarchyMetrics.level1MinRowHeight)

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
                .padding(.top, 8)
                // By default this moves fields that render without their own
                // Level 2 host to the right of the Level 1 title text. The Mac
                // pane reduces it when it gets narrow. Level 2 components add
                // only the further Level 3 relative step and must not reapply
                // this inset.
                .padding(.leading, contentInset)
            }
        }
    }

    private var header: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(alignment: .center, spacing: InspectorHierarchyMetrics.level1HeaderSpacing) {
                // A fixed-width column, not the glyph's own bounding box, so
                // `level1TitleLeadingOffset` is an exact value the content
                // inset can rely on.
                Image(systemName: "chevron.right")
                    .font(.system(size: InspectorHierarchyMetrics.level1ChevronSize, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: InspectorHierarchyMetrics.level1ChevronColumnWidth, alignment: .center)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: titleFontSize, weight: .semibold))
                    if !isExpanded, let summary {
                        Text(summary)
                            .font(.system(size: summaryFontSize))
                            .foregroundStyle(.secondary)
                    }
                }
                // The blank gap belongs inside the button's label so tapping
                // anywhere in it toggles disclosure.
                Spacer(minLength: 8)
            }
            .frame(maxWidth: .infinity, minHeight: InspectorHierarchyMetrics.level1MinRowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(Text(L10n.t(isExpanded ? "Expanded" : "Collapsed")))
    }
}

public extension InspectorLevel1DisclosureGroup where Trailing == EmptyView {
    init(
        _ title: String,
        summary: String? = nil,
        isExpanded: Binding<Bool>,
        style: InspectorLevel1Style = .standard,
        headerAccessibilityFocus: AccessibilityFocusState<Bool>.Binding? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            title,
            summary: summary,
            isExpanded: isExpanded,
            style: style,
            headerAccessibilityFocus: headerAccessibilityFocus,
            content: content,
            trailing: { EmptyView() }
        )
    }
}
