import Localization
import SwiftUI

public enum InspectorHierarchyMetrics {
    /// The height of a section's title row.
    #if os(iOS)
    public static let headerRowHeight: CGFloat = 44
    #else
    public static let headerRowHeight: CGFloat = 30
    #endif

    /// The margins of an iPad panel. Headers, search and tabs start at the
    /// title margin. Section names and all controls share the content margin.
    public static let touchTitleInset: CGFloat = 16
    public static let touchContentInset: CGFloat = 28
    public static let touchTrailingInset: CGFloat = 16
    public static let touchSectionBottom: CGFloat = 8
    /// The extra space between the settings of an open iPad group and the
    /// title of the next one. A closed group is one row and needs none.
    public static let touchGroupGap: CGFloat = 12

    /// The space between the boxes of the Mac pane, and between the rows of a
    /// section on both devices.
    public static let boxSpacing: CGFloat = 8

    /// The space between two sections. On iPad each section ends with a line
    /// and has its own margins.
    #if os(iOS)
    public static let sectionSpacing: CGFloat = 0
    #else
    public static let sectionSpacing: CGFloat = boxSpacing
    #endif

    /// The margin around the boxes of the Mac pane, and the margin inside them.
    public static func panelInset(paneWidth: CGFloat) -> CGFloat {
        paneWidth < 360 ? 10 : 12
    }

    /// The text "3 Adjusted" beside the title of a closed group.
    static let summaryFontSize: CGFloat = 13
}

private struct PanelInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 12
}

private struct InspectorSectionDepthKey: EnvironmentKey {
    static let defaultValue = 0
}

public extension EnvironmentValues {
    /// The number of sections around a view.
    internal var inspectorSectionDepth: Int {
        get { self[InspectorSectionDepthKey.self] }
        set { self[InspectorSectionDepthKey.self] = newValue }
    }

    /// The margin inside a box of the Mac pane.
    var panelInset: CGFloat {
        get { self[PanelInsetKey.self] }
        set { self[PanelInsetKey.self] = newValue }
    }
}

/// Pure expansion-state rules shared by the Mac and iPad inspector hosts.
/// Keeping the policy outside a view makes the default and toggle behavior
/// testable without a SwiftUI renderer.
public enum InspectorSectionExpansionPolicy {
    public static let initialExpanded: Set<InspectorSectionID> = [.basic]

    /// An iPad page shows its main sections open. The Mac pane, which lists
    /// every section in one column, starts with them closed.
    #if os(iOS)
    public static let opensPageSections = true
    #else
    public static let opensPageSections = false
    #endif

    public static func toggled(
        _ section: InspectorSectionID,
        in expanded: Set<InspectorSectionID>
    ) -> Set<InspectorSectionID> {
        var next = expanded
        if next.contains(section) {
            next.remove(section)
        } else {
            next.insert(section)
        }
        return next
    }
}

/// The name of a section, and beside a closed one how much was changed in it.
struct PanelSectionTitle: View {
    let title: String
    var summary: String?
    @Environment(\.inspectorSectionDepth) private var depth
    @ScaledMetric(relativeTo: .caption) private var summaryFontSize = InspectorHierarchyMetrics.summaryFontSize

    var body: some View {
        Group {
            if let summary {
                // In a narrow pane, or at a large text size, the summary goes
                // below the title.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        name
                        Spacer(minLength: 0)
                        note(summary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        name
                        note(summary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                name
            }
        }
        .frame(maxWidth: .infinity, minHeight: InspectorHierarchyMetrics.headerRowHeight, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var name: some View {
        Text(title)
            .panelTitle(PanelTitleLevel(sectionDepth: depth))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: summaryFontSize))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The title of a part of a section that is always open, for example
/// "Luminance" in "Noise Reduction".
struct PanelPartTitle: View {
    let title: String
    @Environment(\.inspectorSectionDepth) private var depth

    var body: some View {
        Text(title)
            .panelTitle(PanelTitleLevel(sectionDepth: depth))
            .accessibilityAddTraits(.isHeader)
    }
}

/// Points right while its section is closed, and down while it is open.
struct PanelArrow: View {
    let isExpanded: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: Self.size, weight: .semibold))
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .foregroundStyle(.secondary)
            .frame(width: Self.width)
            .accessibilityHidden(true)
    }

    #if os(iOS)
    private static let size: CGFloat = 14
    private static let width: CGFloat = 20
    #else
    private static let size: CGFloat = 11
    private static let width: CGFloat = 12
    #endif
}

#if os(macOS)
/// A `DisclosureGroup` with its arrow at the trailing edge, as in every other
/// section and as the iPad draws it.
struct PanelDisclosureGroupStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: InspectorHierarchyMetrics.boxSpacing) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    configuration.label
                    Spacer(minLength: 0)
                    PanelArrow(isExpanded: configuration.isExpanded)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(L10n.t(configuration.isExpanded ? "Expanded" : "Collapsed")))
            if configuration.isExpanded { configuration.content }
        }
    }
}

/// The menu in the title row of a section of the Mac pane.
public struct PanelActionsMenu<Items: View>: View {
    private let title: String
    @ViewBuilder private let items: () -> Items

    public init(_ title: String, @ViewBuilder items: @escaping () -> Items) {
        self.title = title
        self.items = items
    }

    public var body: some View {
        let name = String(format: L10n.t("%@ Actions"), title)
        Menu(content: items) {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.secondary)
                .frame(width: AdjustmentControlMetrics.actionMinimumHeight, height: InspectorHierarchyMetrics.headerRowHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(name))
        .help(name)
    }
}
#endif

/// The title row of a section that opens and closes. The arrow is at the
/// trailing edge, after the section's own buttons. Those are beside the two
/// toggle buttons, never inside them, so a click on one does not also toggle.
struct PanelDisclosureHeader<Trailing: View>: View {
    let title: String
    var summary: String?
    @Binding var isExpanded: Bool
    /// `false` leaves out the arrow while the section is open.
    var showsOpenArrow = true
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 0) {
            titleButton
            trailing()
            if showsOpenArrow || !isExpanded {
                Button {
                    isExpanded.toggle()
                } label: {
                    PanelArrow(isExpanded: isExpanded)
                        .padding(.leading, 8)
                        .frame(minHeight: InspectorHierarchyMetrics.headerRowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var titleButton: some View {
        Button {
            isExpanded.toggle()
        } label: {
            PanelSectionTitle(title: title, summary: isExpanded ? nil : summary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(Text(L10n.t(isExpanded ? "Expanded" : "Collapsed")))
    }
}

/// The frame of every section: its title row, and its settings on the same
/// leading edge. The iPad draws a line below each group, the Mac a box around
/// it. Both draw a line above each part of a group except the first.
struct PanelSection<Header: View, Content: View>: View {
    let showsContent: Bool
    var isFirst = false
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content
    @Environment(\.inspectorSectionDepth) private var depth

    var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 0) {
            if depth > 0, !isFirst { Divider() }
            header()
            if showsContent {
                settings.padding(.bottom, InspectorHierarchyMetrics.touchSectionBottom)
            }
            if depth == 0 {
                Divider().padding(.bottom, showsContent ? InspectorHierarchyMetrics.touchGroupGap : 0)
            }
        }
        #else
        if depth == 0 {
            VStack(alignment: .leading, spacing: 0) {
                header()
                if showsContent {
                    settings.padding(.top, 4).padding(.bottom, 8)
                }
            }
            .padding(.vertical, 4)
            .panelBox()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !isFirst { Divider().padding(.bottom, 4) }
                header()
                if showsContent {
                    settings.padding(.top, 2)
                }
            }
        }
        #endif
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: InspectorHierarchyMetrics.boxSpacing) { content() }
            .environment(\.inspectorSectionDepth, depth + 1)
    }
}

/// A section that is always open, for example White Balance or Snapshots.
public struct Level2Section<Trailing: View, Content: View>: View {
    private let title: String
    private let showsContent: Bool
    private let isFirst: Bool
    @ViewBuilder private let trailing: () -> Trailing
    @ViewBuilder private let content: () -> Content

    /// - Parameters:
    ///   - showsContent: `false` while the section is only its header, for
    ///     example a switch that is off.
    ///   - isFirst: The first part of a group has no line above it on the Mac.
    public init(
        _ title: String,
        showsContent: Bool = true,
        isFirst: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.showsContent = showsContent
        self.isFirst = isFirst
        self.trailing = trailing
        self.content = content
    }

    public var body: some View {
        PanelSection(showsContent: showsContent, isFirst: isFirst) {
            // A long title at a large text size puts the buttons below it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { header }
                VStack(alignment: .leading, spacing: 0) { header }
            }
        } content: {
            content()
        }
    }

    @ViewBuilder private var header: some View {
        PanelSectionTitle(title: title).accessibilityAddTraits(.isHeader)
        trailing()
    }
}

/// A section that keeps for itself whether it is open.
public struct Level2DisclosureGroup<Trailing: View, Content: View>: View {
    private let title: String
    private let isFirst: Bool
    @State private var isExpanded: Bool
    @ViewBuilder private let trailing: () -> Trailing
    @ViewBuilder private let content: () -> Content

    public init(
        _ title: String,
        initiallyExpanded: Bool = false,
        isFirst: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.isFirst = isFirst
        self._isExpanded = State(initialValue: initiallyExpanded)
        self.trailing = trailing
        self.content = content
    }

    public var body: some View {
        InspectorLevel1DisclosureGroup(
            title, isExpanded: $isExpanded, isFirst: isFirst, content: content, trailing: trailing
        )
    }
}

public extension Level2DisclosureGroup where Trailing == EmptyView {
    init(
        _ title: String,
        initiallyExpanded: Bool = false,
        isFirst: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            title, initiallyExpanded: initiallyExpanded, isFirst: isFirst,
            trailing: { EmptyView() }, content: content
        )
    }
}
