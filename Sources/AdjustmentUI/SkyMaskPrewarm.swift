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
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.t("Preparing the sky model…"))
                            if editor.isFirstSkyModelPreparation {
                                Text(L10n.t("The first sky selection may take about 6 seconds."))
                                    .font(.caption2)
                            }
                        }
                    }
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding()
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(
                        editor.isFirstSkyModelPreparation
                            ? "\(L10n.t("Preparing the sky model…")) \(L10n.t("The first sky selection may take about 6 seconds."))"
                            : L10n.t("Preparing the sky model…")
                    ))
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
