import SwiftUI

/// A full-width action in an iPad panel, for example "Edit Crop".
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

        var body: some View {
            configuration.label
                .font(.callout.weight(isProminent ? .semibold : .regular))
                .multilineTextAlignment(.center)
                .foregroundStyle(isProminent ? Color.white : isEnabled ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    isProminent ? Color.accentColor : Color.primary.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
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

/// The titles of an iPad panel, from the page down to a part of a group. The
/// names of the settings themselves are `.callout`, 16 points and regular.
public enum PanelTitleLevel: CaseIterable, Sendable {
    /// The name of the page, for example "Adjustments".
    case page
    /// A group of settings, for example "Basic".
    case group
    /// A part of a group, for example "Luminance" in "Noise Reduction".
    case subgroup

    var size: CGFloat {
        switch self {
        case .page: 20
        case .group: 18
        case .subgroup: 14
        }
    }

    var weight: Font.Weight { self == .subgroup ? .semibold : .bold }
    var opacity: Double { self == .subgroup ? 0.6 : 1 }
}

private struct PanelTitleModifier: ViewModifier {
    private let level: PanelTitleLevel
    private let macFont: Font
    @ScaledMetric private var size: CGFloat

    /// Grows in step with the names of the settings, which are `.callout`. The
    /// system rounds a scaled value, so this scales the points, not a factor.
    init(level: PanelTitleLevel, macFont: Font) {
        self.level = level
        self.macFont = macFont
        _size = ScaledMetric(wrappedValue: level.size, relativeTo: .callout)
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .font(.system(size: size, weight: level.weight))
            .foregroundStyle(Color.primary.opacity(level.opacity))
        #else
        content.font(macFont)
        #endif
    }
}

public extension View {
    /// Gives a title the look of its level on iPad. The Mac keeps its own font.
    func panelTitle(_ level: PanelTitleLevel, macFont: Font = .headline) -> some View {
        modifier(PanelTitleModifier(level: level, macFont: macFont))
    }

    /// The margins shared by all controls of an iPad panel page.
    func panelContentInsets() -> some View {
        padding(.leading, InspectorHierarchyMetrics.touchContentInset)
            .padding(.trailing, InspectorHierarchyMetrics.touchTrailingInset)
    }
}

extension View {
    /// Gives a text button or menu a tap area of 44 points on iPad. A frame
    /// around the button would only add space: the text alone takes the tap.
    @ViewBuilder func panelLink(alignment: Alignment = .leading, macHeight: CGFloat? = 44) -> some View {
        #if os(iOS)
        menuStyle(.button).buttonStyle(PanelLinkButtonStyle(alignment: alignment))
        #else
        frame(minHeight: macHeight)
        #endif
    }

    /// The whole square takes the tap, not only the symbol in it.
    func rowActionTarget() -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    /// Puts the name of a menu picker in front of it on iPad, where a picker
    /// shows only its value. The Mac draws the name itself.
    @ViewBuilder func adjustmentMenuRow(_ title: String) -> some View {
        #if os(iOS)
        HStack(spacing: 8) {
            Text(title)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            // The system's menu button has a margin of its own. Without it the
            // value ends where the other rows end.
            labelsHidden().accessibilityLabel(Text(title)).padding(.trailing, -12)
        }
        .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
        #else
        self
        #endif
    }
}
