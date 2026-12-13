import AppKit
import Carbon.HIToolbox
import PhotoLibraryCore
import SwiftUI

enum PhotoDigitShortcut: Equatable {
    case rating(Int)
    case colorLabel(PhotoColorLabel)

    @MainActor
    static func action(for event: NSEvent, firstResponder: NSResponder?) -> Self? {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              !isTextInput(firstResponder), !isTextInput(firstResponder?.nextResponder),
              NSTextInputContext.current?.client.hasMarkedText() != true
        else { return nil }

        let digit: Int
        switch Int(event.keyCode) {
        case kVK_ANSI_0, kVK_ANSI_Keypad0: digit = 0
        case kVK_ANSI_1, kVK_ANSI_Keypad1: digit = 1
        case kVK_ANSI_2, kVK_ANSI_Keypad2: digit = 2
        case kVK_ANSI_3, kVK_ANSI_Keypad3: digit = 3
        case kVK_ANSI_4, kVK_ANSI_Keypad4: digit = 4
        case kVK_ANSI_5, kVK_ANSI_Keypad5: digit = 5
        case kVK_ANSI_6, kVK_ANSI_Keypad6: digit = 6
        case kVK_ANSI_7, kVK_ANSI_Keypad7: digit = 7
        case kVK_ANSI_8, kVK_ANSI_Keypad8: digit = 8
        case kVK_ANSI_9, kVK_ANSI_Keypad9: digit = 9
        default: return nil
        }

        switch digit {
        case 0...5: return .rating(digit)
        case 6: return .colorLabel(.red)
        case 7: return .colorLabel(.yellow)
        case 8: return .colorLabel(.green)
        case 9: return .colorLabel(.blue)
        default: return nil
        }
    }

    @MainActor
    static func route(
        _ event: NSEvent, firstResponder: NSResponder?, isEnabled: () -> Bool, handle: (Self) -> Void
    ) -> NSEvent? {
        guard let action = action(for: event, firstResponder: firstResponder), isEnabled() else { return event }
        if !event.isARepeat { handle(action) }
        return nil
    }

    @MainActor
    private static func isTextInput(_ responder: NSResponder?) -> Bool {
        responder is NSText || responder is NSTextField
            || (responder as? NSTextInputClient)?.hasMarkedText() == true
    }
}

/// The background view anchors the monitor to the grid/editor's own window.
struct PhotoDigitShortcuts: NSViewRepresentable {
    var isEnabled: () -> Bool
    var handle: (PhotoDigitShortcut) -> Void

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        view.route = { event, firstResponder in
            PhotoDigitShortcut.route(event, firstResponder: firstResponder, isEnabled: isEnabled, handle: handle)
        }
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.removeMonitor() }

    final class Anchor: NSView {
        var route: ((NSEvent, NSResponder?) -> NSEvent?)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window,
                      event.window === window, window.isKeyWindow,
                      window.attachedSheet == nil, NSApp.modalWindow == nil, let route = self.route
                else { return event }
                return route(event, window.firstResponder)
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
