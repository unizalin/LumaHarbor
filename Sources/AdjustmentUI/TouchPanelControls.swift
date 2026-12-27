import Localization
import SwiftUI

/// A full-width action in a panel, for example "Edit Crop".
public extension Color {
    /// The accent color behind white text. The accent color of the iPad app is
    /// a lighter blue in dark mode, for text. White text needs the darker one.
    static var accentFill: Color {
        #if os(iOS)
        Color(.sRGB, red: 0.078, green: 0.463, blue: 0.824)
        #else
        .accentColor
        #endif
    }
}

public struct PanelButtonStyle: ButtonStyle {
    private let isProminent: Bool

    public init(isProminent: Bool = false) {
        self.isProminent = isProminent
    }

    public func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, isProminent: isProminent)
    }

    private struct Face: View {
        let configuration: Configuration
        let isProminent: Bool
        @Environment(\.isEnabled) private var isEnabled

        #if os(iOS)
        private static let textColor = Color.accentColor
        private static let fillOpacity = 0.07
        private static let minimumHeight: CGFloat = 44
        private static let cornerRadius: CGFloat = 10
        #else
        private static let textColor = Color.primary
        private static let fillOpacity = 0.1
        private static let minimumHeight: CGFloat = 28
        private static let cornerRadius: CGFloat = 7
        #endif

        var body: some View {
            configuration.label
                .panelSettingFont()
                .fontWeight(isProminent ? .semibold : .regular)
                .multilineTextAlignment(.center)
                .foregroundStyle(isProminent ? Color.white : isEnabled ? Self.textColor : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: Self.minimumHeight)
                .background(
                    isProminent ? Color.accentFill : Color.primary.opacity(Self.fillOpacity),
                    in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                )
                .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
        }
    }
}

#if os(iOS)
/// A text action in a panel row, for example "Add Mask".
private struct PanelLinkButtonStyle: ButtonStyle {
    let alignment: Alignment

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, alignment: alignment)
    }

    private struct Face: View {
        let configuration: Configuration
        let alignment: Alignment
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .multilineTextAlignment(.leading)
                .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
                .frame(minWidth: 44, minHeight: 44, alignment: alignment)
                .opacity(!isEnabled ? 0.6 : configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
        }
    }
}
#endif

/// The titles of a panel, from the page down to a part of a group. No title is
/// smaller than the names of the settings below it: 16 points on iPad and 13
/// points on the Mac.
public enum PanelTitleLevel: CaseIterable, Sendable {
    /// The name of an iPad page, for example "Adjustments", or of a Mac window.
    case page
    /// A group of settings, for example "Basic".
    case group
    /// A part of a group, for example "White Balance" in "Color".
    case subgroup
    /// A part of a subgroup, for example "Shadows" in "Split Toning".
    case part

    var touchSize: CGFloat {
        switch self {
        case .page: 22
        case .group: 20
        case .subgroup: 17
        case .part: 16
        }
    }

    var pointerSize: CGFloat {
        switch self {
        case .page, .group: 17
        case .subgroup: 14
        case .part: 13
        }
    }

    var weight: Font.Weight {
        switch self {
        case .page, .group: .bold
        case .subgroup, .part: .semibold
        }
    }

    /// The level of a section's title follows from the number of sections around it.
    init(sectionDepth: Int) {
        self = sectionDepth <= 0 ? .group : sectionDepth == 1 ? .subgroup : .part
    }
}

private struct PanelTitleModifier: ViewModifier {
    private let level: PanelTitleLevel
    @ScaledMetric private var size: CGFloat

    /// Grows in step with the names of the settings, which are `.callout`. The
    /// system rounds a scaled value, so this scales the points, not a factor.
    init(level: PanelTitleLevel) {
        self.level = level
        #if os(iOS)
        let points = level.touchSize
        #else
        let points = level.pointerSize
        #endif
        _size = ScaledMetric(wrappedValue: points, relativeTo: .callout)
    }

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: level.weight))
            .foregroundStyle(Color.primary)
    }
}

#if os(macOS)
private struct PanelBoxModifier: ViewModifier {
    @Environment(\.panelInset) private var inset
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content
            .padding(.horizontal, inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.4 : 0.08)))
    }
}
#endif

public extension View {
    /// Gives a title the look of its level.
    func panelTitle(_ level: PanelTitleLevel) -> some View {
        modifier(PanelTitleModifier(level: level))
    }

    /// The font of the names of the settings.
    func panelSettingFont() -> some View {
        #if os(iOS)
        font(.callout)
        #else
        font(.body)
        #endif
    }

    /// The name of a row with settings of its own, for example a mask. It is as
    /// large as the titles of the parts below it.
    func panelRowTitleFont() -> some View {
        #if os(iOS)
        font(.body)
        #else
        font(.system(size: PanelTitleLevel.subgroup.pointerSize))
        #endif
    }

    /// The font of a note, which is smaller than the names of the settings.
    func panelNoteFont() -> some View {
        #if os(iOS)
        font(.footnote)
        #else
        font(.callout)
        #endif
    }

    #if os(macOS)
    /// The box around one group of the Mac pane. The iPad has lines between them.
    func panelBox() -> some View { modifier(PanelBoxModifier()) }
    #endif

    /// The margins shared by all controls of an iPad panel page. A row, switch
    /// or button without a font of its own is as large as the settings, so it
    /// cannot be larger than the title above it.
    func panelContentInsets() -> some View {
        panelSettingFont()
            .padding(.leading, InspectorHierarchyMetrics.touchContentInset)
            .padding(.trailing, InspectorHierarchyMetrics.touchTrailingInset)
    }
}

extension View {
    /// Gives a text button or menu a tap area of 44 points on iPad. A frame
    /// around the button would only add space: the text alone takes the tap.
    @ViewBuilder func panelLink(alignment: Alignment = .leading) -> some View {
        #if os(iOS)
        menuStyle(.button).buttonStyle(PanelLinkButtonStyle(alignment: alignment))
        #else
        frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
        #endif
    }

    /// An action in the title row of a section, for example "Add".
    @ViewBuilder func sectionAction() -> some View {
        #if os(iOS)
        panelLink(alignment: .trailing)
        #else
        menuStyle(.button).buttonStyle(.bordered).menuIndicator(.hidden).fixedSize()
        #endif
    }

    /// The small switch of the Mac. The iPad keeps the size that a finger needs.
    @ViewBuilder func compactSwitch() -> some View {
        #if os(iOS)
        self
        #else
        controlSize(.mini)
        #endif
    }

    /// Marks the chosen row of a list. The color reaches into the margin, so
    /// the text of the row stays in line with everything around it.
    func panelRowHighlight(_ isSelected: Bool) -> some View {
        padding(.horizontal, 8)
            .background(isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, -8)
    }

    /// The whole square takes the tap, not only the symbol in it.
    func rowActionTarget() -> some View {
        frame(minWidth: AdjustmentControlMetrics.actionMinimumHeight, minHeight: AdjustmentControlMetrics.actionMinimumHeight)
            .contentShape(Rectangle())
    }

    /// Puts the name of a menu picker at the leading edge, in line with the
    /// names of the other settings, and the menu at the trailing edge. A menu
    /// that does not fit beside its name goes below it.
    func adjustmentMenuRow(_ title: String) -> some View {
        let name = Text(title)
            .panelSettingFont()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
        #if os(iOS)
        // The menu button reads the name of the picker and the choice. A name
        // set here would take the place of both.
        let menu = labelsHidden()
        #else
        let menu = labelsHidden().accessibilityLabel(Text(title))
        #endif
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                name
                Spacer(minLength: 0)
                #if os(iOS)
                // The system's menu button has a margin of its own. Without it
                // the value ends where the other rows end.
                menu.padding(.trailing, -12)
                #else
                menu.fixedSize()
                #endif
            }
            VStack(alignment: .leading, spacing: 4) {
                name
                #if os(iOS)
                menu.padding(.leading, -12)
                #else
                menu
                #endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
    }
}

/// The actions in the title row of a section, such as "Edit" and "Add".
struct PanelSectionActions<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(iOS)
        HStack(spacing: 20) { content() }.font(.callout)
        #else
        HStack(spacing: 6) { content() }
        #endif
    }
}

/// "Add" beside a section title that already names what is added. The button
/// around it needs a VoiceOver name of its own, for example "Add Mask".
struct PanelAddLabel: View {
    var body: some View {
        Label(L10n.t("Add Item"), systemImage: "plus").labelStyle(.titleAndIcon)
    }
}
