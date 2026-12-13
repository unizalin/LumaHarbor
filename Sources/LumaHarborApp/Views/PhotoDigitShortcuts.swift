import AppKit
import PhotoLibraryCore
import SwiftUI

enum PhotoDigitShortcut: Equatable {
    case rating(Int)
    case colorLabel(PhotoColorLabel)

    static func action(
        for characters: String?, modifiers: NSEvent.ModifierFlags, firstResponder: NSResponder?
    ) -> Self? {
        guard modifiers.intersection([.command, .control, .option, .shift]).isEmpty,
              !(firstResponder is NSText),
              !(firstResponder is NSTextField),
              !(firstResponder?.nextResponder is NSText),
              let characters, characters.utf8.count == 1, let digit = Int(characters)
        else { return nil }

        switch digit {
        case 0...5: return .rating(digit)
        case 6: return .colorLabel(.red)
        case 7: return .colorLabel(.yellow)
        case 8: return .colorLabel(.green)
        case 9: return .colorLabel(.blue)
        default: return nil
        }
    }
}

/// The background view anchors the monitor to the grid/editor's own window.
struct PhotoDigitShortcuts: NSViewRepresentable {
    var handle: (PhotoDigitShortcut) -> Bool

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) { view.handle = handle }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.removeMonitor() }

    final class Anchor: NSView {
        var handle: ((PhotoDigitShortcut) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window,
                      event.window === window, window.isKeyWindow,
                      window.attachedSheet == nil, NSApp.modalWindow == nil,
                      let action = PhotoDigitShortcut.action(
                          for: event.characters, modifiers: event.modifierFlags, firstResponder: window.firstResponder
                      ),
                      self.handle?(action) == true
                else { return event }
                return nil
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
