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
        content
    }
}

public extension View {
    /// Attaches sky model preparation to the editor surface.
    @MainActor
    func prewarmSkyMask(for editor: EditorSession) -> some View {
        modifier(SkyMaskPrewarm(editor: editor))
    }
}
