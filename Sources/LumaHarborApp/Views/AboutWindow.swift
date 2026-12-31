import AdjustmentUI
import AppKit
import Localization
import SwiftUI

/// The system's own panel has no place for the artwork and the tagline.
@MainActor
enum AboutWindow {
    private static var window: NSWindow?

    static func show() {
        let window = window ?? make()
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    static func make() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: AboutView()))
        window.title = L10n.t("About Rinascura")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.center()
        return window
    }
}

private struct AboutView: View {
    @AppStorage("appTheme") private var theme: AppTheme = .default

    var body: some View {
        AboutAppContent()
            .padding(.horizontal, 20)
            .padding(.vertical, 28)
            .frame(width: 380)
            .preferredColorScheme(theme.colorScheme)
    }
}
