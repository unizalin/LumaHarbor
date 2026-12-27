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

public extension View {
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
