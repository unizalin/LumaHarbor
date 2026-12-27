import SwiftUI

/// Neutral colors for reading controls near a photo. Hue is reserved for status and focus.
struct InputPalette {
    let isDark: Bool
    let increasedContrast: Bool

    var text: UInt32 { isDark ? 0xf4f5f6 : 0x202428 }
    #if os(iOS)
    var fieldBackground: UInt32 { isDark ? 0x2b2e33 : 0xf7f8f9 }
    /// A quiet gray for iPad values and round buttons, which have no outline.
    var quietFill: UInt32 { isDark ? 0x3a3d42 : 0xeeeff2 }
    #else
    /// Deeper than the box around the field, which is a light gray itself.
    var fieldBackground: UInt32 { isDark ? 0x1a1b1d : 0xffffff }
    var quietFill: UInt32 { isDark ? 0x3d3f44 : 0xdfe1e5 }
    #endif
    var supportingText: UInt32 {
        if increasedContrast { return text }
        return isDark ? 0xc0c6ce : 0x535d68
    }
    var errorText: UInt32 { isDark ? 0xffb0a7 : 0x982723 }
    var border: UInt32 {
        if increasedContrast { return supportingText }
        return isDark ? 0x89919b : 0x76808b
    }

    init(isDark: Bool, increasedContrast: Bool) {
        self.isDark = isDark
        self.increasedContrast = increasedContrast
    }

    init(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) {
        self.init(isDark: scheme == .dark, increasedContrast: contrast == .increased)
    }

    static func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double((rgb >> 16) & 0xff) / 255,
              green: Double((rgb >> 8) & 0xff) / 255, blue: Double(rgb & 0xff) / 255)
    }
}

struct EditorFieldBackground: View {
    let palette: InputPalette
    let focused: Bool
    var invalid = false
    /// No outline until the field is in use, or when more contrast is asked for.
    var isQuiet = false
    #if os(iOS)
    private static let cornerRadius: CGFloat = 7
    #else
    private static let cornerRadius: CGFloat = 6
    #endif

    private var borderColor: Color {
        if invalid { return InputPalette.color(palette.errorText) }
        if focused { return .accentColor }
        if isQuiet, !palette.increasedContrast { return .clear }
        #if os(macOS)
        // The fill already sets the field apart from its box.
        if !palette.increasedContrast { return Color.primary.opacity(0.15) }
        #endif
        return InputPalette.color(palette.border)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius)
        shape.fill(fill)
            .overlay(shape.strokeBorder(borderColor, lineWidth: focused || invalid ? 2 : 1))
    }

    private var fill: Color {
        guard isQuiet else { return InputPalette.color(palette.fieldBackground) }
        #if os(iOS)
        return InputPalette.color(palette.quietFill)
        #else
        return Color.primary.opacity(0.06)
        #endif
    }
}

/// An editable form or search field with a readable prompt and a visible focus outline.
public struct EditorTextField: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focused: Bool
    @Binding private var text: String

    private let label: String
    private let prompt: String?
    private let showsLabel: Bool
    private let systemImage: String?
    private let numeric: Bool

    public init(_ label: String, text: Binding<String>, prompt: String? = nil,
                systemImage: String? = nil, numeric: Bool = false, showsLabel: Bool = false) {
        self.label = label
        self._text = text
        self.prompt = prompt ?? (showsLabel ? nil : label)
        self.showsLabel = showsLabel
        self.systemImage = systemImage
        self.numeric = numeric
    }

    #if os(iOS)
    private static let verticalPadding: CGFloat = 5
    private static let minimumHeight = AdjustmentControlMetrics.fieldMinimumHeight
    private static let searchHeight = AdjustmentControlMetrics.fieldMinimumHeight
    private static let quietSearch = false
    #else
    private static let verticalPadding: CGFloat = 3
    private static let minimumHeight: CGFloat = 24
    private static let searchHeight: CGFloat = 30
    private static let quietSearch = true
    #endif

    public var body: some View {
        let palette = InputPalette(colorScheme, contrast)
        VStack(alignment: .leading, spacing: 4) {
            if showsLabel {
                Text(label)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
            field(palette: palette)
        }
    }

    private func field(palette: InputPalette) -> some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(InputPalette.color(palette.supportingText))
                    .accessibilityHidden(true)
            }
            TextField(label, text: $text, prompt: Text(prompt ?? "")
                .foregroundStyle(InputPalette.color(palette.supportingText)))
                .labelsHidden()
                .accessibilityLabel(Text(label))
                .textFieldStyle(.plain)
                .focused($focused)
                .font(numeric ? .body.monospacedDigit() : .body)
                .foregroundStyle(InputPalette.color(palette.text))
                .multilineTextAlignment(numeric ? .trailing : .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, Self.verticalPadding)
        .frame(minHeight: systemImage == nil ? Self.minimumHeight : Self.searchHeight)
        .background {
            EditorFieldBackground(palette: palette, focused: focused, isQuiet: Self.quietSearch && systemImage != nil)
                .onTapGesture { focused = true }
        }
    }
}

#if os(macOS)
/// A box for more than one line of text, with the look of `EditorTextField`.
public struct EditorTextBox: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focused: Bool
    @Binding private var text: String
    private let label: String

    public init(_ label: String, text: Binding<String>) {
        self.label = label
        _text = text
    }

    public var body: some View {
        let palette = InputPalette(colorScheme, contrast)
        TextEditor(text: $text)
            .focused($focused)
            .font(.body)
            .foregroundStyle(InputPalette.color(palette.text))
            .scrollContentBackground(.hidden)
            // The text view adds 5 on each side itself.
            .padding(.horizontal, 5)
            .padding(.vertical, 5)
            .background { EditorFieldBackground(palette: palette, focused: focused) }
            .accessibilityLabel(Text(label))
    }
}
#endif

private struct EditorSupportingTextStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .font(.footnote)
            #else
            .font(.callout)
            #endif
            .foregroundStyle(InputPalette.color(InputPalette(colorScheme, contrast).supportingText))
            .fixedSize(horizontal: false, vertical: true)
    }
}

public extension View {
    func editorSupportingText() -> some View {
        modifier(EditorSupportingTextStyle())
    }
}
