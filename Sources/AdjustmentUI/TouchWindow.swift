#if os(iOS)
import Localization
import SwiftUI

/// A button of an iPad window that is not a row.
public struct TouchWindowAction {
    let title: String
    let isEnabled: Bool
    let run: () -> Void

    public init(_ title: String, isEnabled: Bool = true, run: @escaping () -> Void) {
        self.title = title
        self.isEnabled = isEnabled
        self.run = run
    }
}

private enum TouchWindowMetrics {
    static let inset: CGFloat = 24
    static let rowHeight: CGFloat = 52
    /// Text fields and sliders of one window start at the same line.
    static let fieldWidth: CGFloat = 360
    static let numberFieldWidth: CGFloat = 150
    static let scrollingPictureHeight: CGFloat = 420
}

/// The one layout of the iPad windows: a small title in the middle, flat rows
/// with the name on the left and the control on the right, and the main action
/// across the bottom.
public struct TouchWindow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var barHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var visibleHeight: CGFloat = 0
    @State private var mainActionHeight: CGFloat = 0

    private let title: String
    private let leading: TouchWindowAction?
    private let trailing: TouchWindowAction?
    private let main: TouchWindowAction?
    private let mainNote: String?
    private let fitsContent: Bool
    private let picture: AnyView?
    private let content: Content

    /// - Parameters:
    ///   - leading: Closes the window without a change, for example "Cancel".
    ///   - mainNote: What nobody may miss before the main action. It does not scroll away.
    ///   - fitsContent: Makes the window only as tall as its rows.
    ///   - picture: Stays in view while the rows scroll, so that a slider shows what it does.
    public init(
        _ title: String, leading: TouchWindowAction? = nil, trailing: TouchWindowAction? = nil,
        main: TouchWindowAction? = nil, mainNote: String? = nil, fitsContent: Bool = false,
        picture: AnyView? = nil, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.leading = leading
        self.trailing = trailing
        self.main = main
        self.mainNote = mainNote
        self.fitsContent = fitsContent
        self.picture = picture
        self.content = content()
    }

    /// The system's title bar does not grow with the largest text sizes.
    private var drawsOwnBar: Bool { dynamicTypeSize.isAccessibilitySize }

    private var hasMoreRows: Bool { contentHeight > visibleHeight + 1 }

    private var hasMainArea: Bool { main != nil || mainNote != nil }

    /// The Escape key closes the window, also when its way out is on the right.
    private var trailingShortcut: KeyboardShortcut? { leading == nil ? .cancelAction : nil }

    public var body: some View {
        NavigationStack {
            Group {
                if let picture, !dynamicTypeSize.isAccessibilitySize {
                    PictureAndRows(picture: picture, rows: rows)
                } else {
                    rows
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { mainButton }
            .safeAreaInset(edge: .top, spacing: 0) { if drawsOwnBar, leading != nil || trailing != nil { ownBar } }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(drawsOwnBar ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if let leading, !drawsOwnBar {
                    ToolbarItem(placement: .cancellationAction) { barButton(leading).keyboardShortcut(.cancelAction) }
                }
                if let trailing, !drawsOwnBar {
                    ToolbarItem(placement: .topBarTrailing) { barButton(trailing).keyboardShortcut(trailingShortcut) }
                }
            }
        }
        .modifier(FittedWindow(height: fitsContent ? barHeight + contentHeight + (hasMainArea ? mainActionHeight : 0) : nil))
        // The system makes its windows see-through, which leaves gray text on gray.
        .presentationBackground(Color(uiColor: .systemBackground))
    }

    private var rows: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if drawsOwnBar {
                    Text(title)
                        .panelTitle(.page)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 8)
                    // The largest text needs the whole window for itself.
                    if let picture { picture.frame(height: TouchWindowMetrics.scrollingPictureHeight) }
                }
                content
            }
            .panelSettingFont()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlayPreferenceValue(TouchWindowRowBounds.self) { rows in RowLines(rows: rows) }
            .padding(.horizontal, TouchWindowMetrics.inset)
            .padding(.top, 8)
            .padding(.bottom, main == nil ? 20 : 8)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
        }
        .scrollIndicatorsFlash(onAppear: true)
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.top }) { barHeight = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { visibleHeight = $0 }
    }

    private func barButton(_ action: TouchWindowAction) -> some View {
        Button(action: action.run) {
            Text(action.title).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .disabled(!action.isEnabled)
    }

    private var ownBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                if let leading { ownBarButton(leading).fixedSize().keyboardShortcut(.cancelAction) }
                Spacer(minLength: 0)
                if let trailing { ownBarButton(trailing).fixedSize().keyboardShortcut(trailingShortcut) }
            }
            VStack(alignment: .leading, spacing: 0) {
                if let leading { ownBarButton(leading).keyboardShortcut(.cancelAction) }
                if let trailing { ownBarButton(trailing).keyboardShortcut(trailingShortcut) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, TouchWindowMetrics.inset)
        .padding(.vertical, 4)
        .background(Color(uiColor: .systemBackground))
    }

    private func ownBarButton(_ action: TouchWindowAction) -> some View {
        Button(action: action.run) {
            Text(action.title)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(!action.isEnabled)
    }

    @ViewBuilder private var mainButton: some View {
        if hasMainArea {
            VStack(alignment: .leading, spacing: 12) {
                if let mainNote {
                    Text(mainNote).panelNoteFont().fixedSize(horizontal: false, vertical: true)
                }
                if let main {
                    Button(action: main.run) {
                        Text(main.title)
                            .fontWeight(.semibold)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentFill)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!main.isEnabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TouchWindowMetrics.inset)
            .padding(.vertical, 12)
            // On the gray of a bar, a button that is off would not be visible.
            .background(Color(uiColor: .systemBackground))
            // A last row that ends at the button would hide that more rows follow.
            .overlay(alignment: .top) { if hasMoreRows { Divider() } }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { mainActionHeight = $0 }
        }
    }
}

/// The picture is above the rows, or beside them in a wide window.
private struct PictureAndRows<Rows: View>: View {
    let picture: AnyView
    let rows: Rows

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // A keyboard takes height away and must not move everything around.
            let isWide = size.width > size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                picture
                    .panelSettingFont()
                    .padding(.leading, TouchWindowMetrics.inset)
                    .padding(.trailing, isWide ? 0 : TouchWindowMetrics.inset)
                    .padding(.vertical, 8)
                    .frame(width: isWide ? size.width / 2 : nil, height: isWide ? nil : size.height * 0.45)
                rows
            }
        }
    }
}

private struct FittedWindow: ViewModifier {
    let height: CGFloat?

    func body(content: Content) -> some View {
        if let height = height.map({ max($0, 160) }) {
            if #available(iOS 18, *) {
                content
                    .frame(idealHeight: height)
                    .presentationSizing(.form.fitted(horizontal: false, vertical: true))
            } else {
                content.presentationDetents([.height(height)])
            }
        } else {
            content
        }
    }
}

private struct TouchWindowRowBounds: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value += nextValue()
    }
}

/// A line between two rows. The last row has none.
private struct RowLines: View {
    let rows: [Anchor<CGRect>]

    var body: some View {
        GeometryReader { proxy in
            ForEach(Array(rows.dropLast().enumerated()), id: \.offset) { _, row in
                Divider().offset(y: proxy[row].maxY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

public extension View {
    /// The height of one row of an iPad window. The window draws a line between its rows.
    func touchWindowRow() -> some View {
        padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: TouchWindowMetrics.rowHeight, alignment: .leading)
            .anchorPreference(key: TouchWindowRowBounds.self, value: .bounds) { [$0] }
    }
}

/// One setting of an iPad window. A control that does not fit beside its name
/// goes below it.
public struct TouchWindowRow<Control: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let title: String
    private let note: String?
    private let message: String?
    private let controlWidth: CGFloat?
    private let control: Control

    /// - Parameters:
    ///   - note: What the setting does. It is always there.
    ///   - message: What is wrong with the value. It comes and goes.
    public init(
        _ title: String, note: String? = nil, message: String? = nil, controlWidth: CGFloat? = nil,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.note = note
        self.message = message
        self.controlWidth = controlWidth
        self.control = control()
    }

    public var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                below.padding(.vertical, 6)
            } else if note == nil {
                ViewThatFits(in: .horizontal) {
                    beside
                    below
                }
            } else {
                // The note wraps, so the row always fits.
                beside.padding(.vertical, 6)
            }
        }
        .touchWindowRow()
    }

    private var beside: some View {
        HStack(spacing: 16) {
            // The name takes the free width, so a message under it breaks as late as it can.
            name.frame(maxWidth: .infinity, alignment: .leading)
            control.frame(width: controlWidth).layoutPriority(1)
        }
    }

    private var below: some View {
        VStack(alignment: .leading, spacing: 4) {
            name
            control
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The control has the same name and tells the note, so VoiceOver reads them once.
    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).accessibilityHidden(true)
            if let note { Text(note).panelNoteFont().foregroundStyle(.secondary).accessibilityHidden(true) }
            if let message {
                // It has no say in how the row is laid out. Another layout
                // would take the keyboard away from the field.
                Text(message)
                    .editorSupportingText()
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A setting with a menu of choices.
public struct TouchWindowPicker<Value: Hashable>: View {
    private let title: String
    private let note: String?
    @Binding private var selection: Value
    private let options: [(value: Value, title: String)]

    public init(
        _ title: String, note: String? = nil, selection: Binding<Value>, options: [(value: Value, title: String)]
    ) {
        self.title = title
        self.note = note
        _selection = selection
        self.options = options
    }

    public var body: some View {
        let choice = options.first { $0.value == selection }?.title ?? ""
        TouchWindowRow(title, note: note) {
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 6) {
                    Text(choice)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .foregroundStyle(Color.accentColor)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(choice))
            .accessibilityHint(Text(note ?? ""))
        }
    }
}

/// A setting with a text field. The fields of one window start at the same line.
public struct TouchWindowField: View {
    private let title: String
    @Binding private var text: String
    private let prompt: String
    private let isNumber: Bool
    private let message: String?
    @ScaledMetric(relativeTo: .callout) private var numberFieldWidth = TouchWindowMetrics.numberFieldWidth

    /// - Parameters:
    ///   - prompt: What an empty field means, for example "No limit".
    ///   - message: What is wrong with the text.
    public init(_ title: String, text: Binding<String>, prompt: String = "", isNumber: Bool = false, message: String? = nil) {
        self.title = title
        _text = text
        self.prompt = prompt
        self.isNumber = isNumber
        self.message = message
    }

    public var body: some View {
        TouchWindowRow(
            title, message: message, controlWidth: isNumber ? numberFieldWidth : TouchWindowMetrics.fieldWidth
        ) {
            EditorTextField(title, text: $text, prompt: prompt, numeric: isNumber)
        }
    }
}

/// A setting with a slider and its value.
public struct TouchWindowSlider: View {
    private let title: String
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double
    private let valueText: String

    public init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, valueText: String) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.valueText = valueText
    }

    public var body: some View {
        TouchWindowRow(title, controlWidth: TouchWindowMetrics.fieldWidth) {
            HStack(spacing: 12) {
                // With a label of its own the slider draws a mark for every step.
                Slider(value: $value, in: range, step: step)
                    .accessibilityLabel(Text(title))
                    .accessibilityValue(Text(valueText))
                Text(valueText)
                    .monospacedDigit()
                    .fixedSize()
                    .frame(minWidth: 48, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
        }
    }
}
#endif
