#if os(macOS)
import Localization
import SwiftUI

/// A button of a Mac window that is not a row.
public struct SheetAction {
    let title: String
    let isEnabled: Bool
    let run: () -> Void

    public init(_ title: String, isEnabled: Bool = true, run: @escaping () -> Void) {
        self.title = title
        self.isEnabled = isEnabled
        self.run = run
    }
}

/// The one layout of the Mac windows: the title at the top left, rows below it,
/// the way out at the bottom left and the main action at the bottom right.
public struct SheetWindow<Content: View>: View {
    private let title: String
    private let width: CGFloat
    private let trailing: SheetAction?
    private let leave: SheetAction?
    private let main: SheetAction?
    private let mainNote: String?
    private let content: Content

    /// - Parameters:
    ///   - trailing: An action beside the title, for example "Clear Filters".
    ///   - leave: Closes the window without a change, also with the Escape key.
    ///   - main: Also runs with the Return key.
    ///   - mainNote: What nobody may miss before the main action.
    public init(
        _ title: String, width: CGFloat = 440, trailing: SheetAction? = nil, leave: SheetAction?,
        main: SheetAction? = nil, mainNote: String? = nil, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.width = width
        self.trailing = trailing
        self.leave = leave
        self.main = main
        self.mainNote = mainNote
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .panelTitle(.page)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let trailing { button(trailing) }
            }

            content

            if leave != nil || main != nil || mainNote != nil { Divider() }

            if let mainNote {
                Text(mainNote)
                    .panelNoteFont()
                    .fixedSize(horizontal: false, vertical: true)
            }

            if leave != nil || main != nil {
                HStack {
                    if let leave { button(leave).keyboardShortcut(.cancelAction) }
                    Spacer()
                    if let main { button(main).keyboardShortcut(.defaultAction) }
                }
            }
        }
        .padding(20)
        .frame(width: width)
    }

    private func button(_ action: SheetAction) -> some View {
        Button(action.title, action: action.run).disabled(!action.isEnabled)
    }
}

/// For a window whose content changes completely while it is open.
///
/// A sheet asks its content for toolbar buttons before it knows its own size.
/// `ViewThatFits` and lazy rows need the size first. When they appear in an open
/// sheet, each waits for the other, and with VoiceOver on the app hangs. In a
/// host of its own the content no longer gets that question.
struct SheetHost<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View { Host(content: content).fixedSize() }

    private struct Host: NSViewRepresentable {
        let content: Content
        func makeNSView(context: Context) -> NSHostingView<Content> { NSHostingView(rootView: content) }
        func updateNSView(_ view: NSHostingView<Content>, context: Context) { view.rootView = content }
    }
}

/// One line of a window: its name in a column of its own, and beside it the
/// control, with any note below the control. All controls of a window start on
/// the same line.
public struct SheetRow<Content: View>: View {
    private let label: String
    private let showsControlLabel: Bool
    private let content: () -> Content

    /// - Parameter showsControlLabel: For a checkbox, which has words of its
    ///   own beside it. The row names every other control.
    public init(_ label: String, showsControlLabel: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.showsControlLabel = showsControlLabel
        self.content = content
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: SheetRowMetrics.labelWidth, alignment: .leading)
                .frame(minHeight: SheetRowMetrics.controlHeight)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if showsControlLabel { content() } else { content().labelsHidden() }
            }
            .frame(maxWidth: .infinity, minHeight: SheetRowMetrics.controlHeight, alignment: .leading)
        }
        .font(.body)
        // Otherwise a window that grows squeezes the row with a note.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A `SheetRow` with text that nobody can change.
public struct SheetTextRow: View {
    private let label: String
    private let value: String

    public init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    public var body: some View {
        SheetRow(label) { Text(value) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityValue(Text(value))
    }
}

public extension View {
    /// The choices of a picker side by side, or in a menu where the words of a
    /// language are too long. A row that is too wide would push the window's
    /// left edge out of sight.
    func sheetChoices() -> some View {
        ViewThatFits(in: .horizontal) {
            pickerStyle(.segmented).fixedSize()
            pickerStyle(.menu)
        }
    }
}

public enum SheetRowMetrics {
    public static let labelWidth: CGFloat = 106
    public static let controlHeight: CGFloat = 24
}

/// A slider in a `SheetRow`, with its value in percent.
public struct SheetPercentSlider: View {
    private let label: String
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let usual: Double?

    /// - Parameter usual: Where the button that resets the slider brings it. It
    ///   is only there after a change, and its place stays free.
    public init(label: String, value: Binding<Double>, range: ClosedRange<Double>, usual: Double? = nil) {
        self.label = label
        _value = value
        self.range = range
        self.usual = usual
    }

    public var body: some View {
        let percent = "\(Int((value * 100).rounded()))%"
        HStack(spacing: 12) {
            Slider(value: $value, in: range) { Text(label) }
                .accessibilityValue(Text(verbatim: percent))
            Text(verbatim: percent)
                .monospacedDigit()
                .fixedSize()
                .frame(minWidth: 40, alignment: .trailing)
                .accessibilityHidden(true)
            if let usual {
                // A slider hardly ever comes back to the very same number.
                let name = String(format: L10n.t("Reset %@"), label), isUsual = abs(value - usual) < 0.005
                Button { value = usual } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.borderless)
                    .help(isUsual ? "" : name)
                    .accessibilityLabel(Text(name))
                    .opacity(isUsual ? 0 : 1)
                    .disabled(isUsual)
                    .accessibilityHidden(isUsual)
            }
        }
    }
}
#endif
