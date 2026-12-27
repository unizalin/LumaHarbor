import SwiftUI

/// Neutral colors for reading controls near a photo. Hue is reserved for status and focus.
struct InputPalette {
    let isDark: Bool
    let increasedContrast: Bool

    var text: UInt32 { isDark ? 0xf4f5f6 : 0x202428 }
    var fieldBackground: UInt32 { isDark ? 0x2b2e33 : 0xf7f8f9 }
    /// A quiet gray for iPad values and round buttons, which have no outline.
    var quietFill: UInt32 { isDark ? 0x3a3d42 : 0xeeeff2 }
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

    private var borderColor: Color {
        if invalid { return InputPalette.color(palette.errorText) }
        if focused { return .accentColor }
        if isQuiet, !palette.increasedContrast { return .clear }
        return InputPalette.color(palette.border)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        shape.fill(InputPalette.color(isQuiet ? palette.quietFill : palette.fieldBackground))
            .overlay(shape.strokeBorder(borderColor, lineWidth: focused || invalid ? 2 : 1))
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
                .textFieldStyle(.plain)
                .focused($focused)
                .font(numeric ? .body.monospacedDigit() : .body)
                .foregroundStyle(InputPalette.color(palette.text))
                .multilineTextAlignment(numeric ? .trailing : .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(minHeight: AdjustmentControlMetrics.fieldMinimumHeight)
        .background {
            EditorFieldBackground(palette: palette, focused: focused)
                .onTapGesture { focused = true }
        }
    }
}

private struct EditorSupportingTextStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .font(.footnote)
            .foregroundStyle(InputPalette.color(InputPalette(colorScheme, contrast).supportingText))
            .fixedSize(horizontal: false, vertical: true)
    }
}

public extension View {
    func editorSupportingText() -> some View {
        modifier(EditorSupportingTextStyle())
    }
}
