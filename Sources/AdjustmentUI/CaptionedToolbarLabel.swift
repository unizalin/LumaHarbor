import SwiftUI

/// A toolbar button that shows its name under the symbol, because a symbol
/// alone does not say what the button does and touch has no pointer to rest on
/// it. `caption` is a shorter name for the toolbar; VoiceOver reads `title`.
public struct CaptionedToolbarLabel: View {
    private let title: String
    private let caption: String
    private let systemImage: String
    private let symbolColor: Color?

    #if os(macOS)
    private static let captionSize: CGFloat = 10
    #else
    private static let captionSize: CGFloat = 12
    #endif

    public init(_ title: String, caption: String? = nil, systemImage: String, symbolColor: Color? = nil) {
        self.title = title
        self.caption = caption ?? title
        self.systemImage = systemImage
        self.symbolColor = symbolColor
    }

    public var body: some View {
        VStack(spacing: 2) {
            symbol
                .font(.system(size: 14))
                .frame(height: 17)
            Text(caption)
                .font(.system(size: Self.captionSize))
                .lineLimit(1)
                // A long word shrinks, so the last buttons stay out of the overflow menu.
                .minimumScaleFactor(0.75)
                // Only the width may shrink it. The iPad bar offers too little height.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: Self.captionSize * 5.2)
        }
        .frame(minWidth: 26)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder private var symbol: some View {
        if let symbolColor {
            Image(systemName: systemImage).foregroundStyle(symbolColor)
        } else {
            Image(systemName: systemImage)
        }
    }
}

public extension View {
    /// For the buttons and menus that carry a `CaptionedToolbarLabel`. The
    /// standard Mac toolbar button is too low for two lines, and the standard
    /// menu puts them side by side.
    @ViewBuilder func captionedToolbarControl() -> some View {
        #if os(macOS)
        menuStyle(.button).menuIndicator(.hidden).buttonStyle(CaptionedToolbarButtonStyle())
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct CaptionedToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(.primary)
                .padding(.horizontal, 2)
                .frame(height: 40)
                .background(
                    Color.primary.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.18 : isHovered ? 0.09 : 0),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .opacity(isEnabled ? 1 : 0.35)
                .onHover { isHovered = $0 }
        }
    }
}
#endif
