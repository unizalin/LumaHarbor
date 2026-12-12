import EditorCore
import RawProcessingCore
import SwiftUI

struct SkyMaskPrewarm: ViewModifier {
    @ObservedObject var editor: EditorSession

    nonisolated static func eligibleSourceURL(_ url: URL?, adjustments: [LocalAdjustment]) -> URL? {
        guard let url, LocalAdjustmentRenderer.usesSkyMask(adjustments) else { return nil }
        return url
    }

    func body(content: Content) -> some View {
        let url = Self.eligibleSourceURL(editor.sourceURL, adjustments: editor.adjustments.localAdjustments)
        content.task(id: url) {
            guard let url, !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                _ = SkyMaskStore.shared.coarseMask(for: url)
            }.value
        }
    }
}

public extension View {
    /// Starts preparing the open photo's sky mask alongside preview decoding.
    @MainActor
    func prewarmSkyMask(for editor: EditorSession) -> some View {
        modifier(SkyMaskPrewarm(editor: editor))
    }
}
