import EditorCore
import Localization
import SwiftUI
#if os(iOS)
import UIKit
#endif

private struct SkyMaskPrewarm: ViewModifier {
    @ObservedObject var editor: EditorSession

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if editor.isPreparingSkyModel {
                    ProgressView {
                        Text(L10n.t("Preparing the sky model…"))
                    }
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding()
                    .allowsHitTesting(false)
                    .accessibilityLabel(Text(L10n.t("Preparing the sky model…")))
                }
            }
        #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                editor.releaseSkyModelForMemoryPressure()
            }
        #endif
    }
}

public extension View {
    /// Displays first-use model preparation without blocking the editor.
    @MainActor
    func prewarmSkyMask(for editor: EditorSession) -> some View {
        modifier(SkyMaskPrewarm(editor: editor))
    }
}
