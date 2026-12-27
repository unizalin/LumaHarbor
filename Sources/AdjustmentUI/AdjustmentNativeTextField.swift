import SwiftUI

#if os(macOS)
import AppKit

@MainActor
private final class AdjustmentNSTextField: NSTextField {
    var onFocus: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        onFocus?()
        return super.becomeFirstResponder()
    }
}

@MainActor
final class AdjustmentFieldContainer: NSView {
    fileprivate let field = AdjustmentNSTextField()

    init() {
        super.init(frame: .zero)
        addSubview(field)
        field.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
    }
}

@MainActor
struct AdjustmentNativeTextField: NSViewRepresentable {
    let controller: AdjustmentInputController
    let label: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let fractionDigits: Int
    let identity: AnyHashable
    let revision: UInt64
    let unit: String
    let readContext: () -> (AnyHashable, UInt64)
    let fontSize: CGFloat
    let textColor: Color

    func makeCoordinator() -> Coordinator { Coordinator(controller) }

    func makeNSView(context: Context) -> AdjustmentFieldContainer {
        let container = AdjustmentFieldContainer()
        let field = container.field
        field.isBordered = false
        field.drawsBackground = false
        field.alignment = .right
        field.usesSingleLineMode = true
        field.focusRingType = .none
        field.setAccessibilityLabel(label)
        field.delegate = context.coordinator
        field.onFocus = { [weak controller] in controller?.focus() }

        controller.render = { [weak field] text, error in
            guard let field else { return }
            if let editor = field.currentEditor() as? NSTextView {
                if !editor.hasMarkedText(), editor.string != text { editor.string = text }
            } else if field.stringValue != text {
                field.stringValue = text
            }
            field.setAccessibilityHelp(error)
        }
        return container
    }

    func updateNSView(_ container: AdjustmentFieldContainer, context: Context) {
        let field = container.field
        if field.font?.pointSize != fontSize {
            field.font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
        }
        field.textColor = NSColor(textColor)
        configure()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AdjustmentFieldContainer, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: max(AdjustmentControlMetrics.fieldMinimumHeight, ceil(fontSize * 1.35)))
    }

    private func configure() {
        controller.configure(value: value, range: range, fractionDigits: fractionDigits,
            identity: readContext().0, revision: readContext().1, unit: unit,
            readContext: readContext)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let controller: AdjustmentInputController
        init(_ controller: AdjustmentInputController) { self.controller = controller }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let editor = field.currentEditor() as? NSTextView else { return }
            controller.edit(editor.string, isComposing: editor.hasMarkedText())
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            controller.submit()
        }

        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                controller.submit()
                clearTypingHistory(in: textView)
                if controller.state.error == nil, control.window?.firstResponder === textView {
                    // End the field-editor session so Edit > Undo reaches the
                    // photo adjustment that was just committed.
                    control.window?.makeFirstResponder(nil)
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                controller.cancel()
                clearTypingHistory(in: textView)
                return true
            default:
                return false
            }
        }

        private func clearTypingHistory(in editor: NSTextView) {
            guard let history = editor.undoManager, history !== editor.window?.undoManager else { return }
            // Submitting or cancelling can replace the entire draft in place.
            // The field's typing actions still refer to the old text ranges.
            history.removeAllActions()
        }
    }
}
#else
import UIKit

@MainActor
private final class AdjustmentUITextField: UITextField {
    var onCancel: (() -> Void)?
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancelDraft))]
    }
    @objc private func cancelDraft() { onCancel?() }
}

@MainActor
struct AdjustmentNativeTextField: UIViewRepresentable {
    let controller: AdjustmentInputController
    let label: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let fractionDigits: Int
    let identity: AnyHashable
    let revision: UInt64
    let unit: String
    let readContext: () -> (AnyHashable, UInt64)
    let fontSize: CGFloat
    let textColor: Color

    func makeCoordinator() -> Coordinator { Coordinator(controller) }

    func makeUIView(context: Context) -> UITextField {
        let field = AdjustmentUITextField()
        field.textAlignment = .right
        field.keyboardType = .numbersAndPunctuation
        field.returnKeyType = .done
        field.accessibilityLabel = label
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.onCancel = { [weak controller] in controller?.cancel() }

        controller.showsSign = true
        controller.render = { [weak field] text, error in
            guard let field else { return }
            if field.markedTextRange == nil, field.text != text { field.text = text }
            field.accessibilityHint = error
        }
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        if field.font?.pointSize != fontSize {
            field.font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
        }
        field.textColor = UIColor(textColor)
        configure()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: max(AdjustmentControlMetrics.fieldMinimumHeight, ceil(fontSize * 1.35) + 6))
    }

    private func configure() {
        controller.configure(value: value, range: range, fractionDigits: fractionDigits,
            identity: readContext().0, revision: readContext().1, unit: unit,
            readContext: readContext)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        let controller: AdjustmentInputController
        init(_ controller: AdjustmentInputController) { self.controller = controller }
        func textFieldDidBeginEditing(_ textField: UITextField) { controller.focus() }
        @objc func changed(_ field: UITextField) {
            controller.edit(field.text ?? "", isComposing: field.markedTextRange != nil)
        }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            guard textField.markedTextRange == nil else { return false }
            controller.submit()
            textField.resignFirstResponder()
            return true
        }
        func textFieldDidEndEditing(_ textField: UITextField) { controller.submit() }
    }
}
#endif
