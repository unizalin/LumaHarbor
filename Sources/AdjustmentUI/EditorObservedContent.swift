import EditorCore
import SwiftUI

/// Invalidates only the wrapped render surface when a preview frame changes.
/// The surrounding editor and inspector hierarchy keeps observing
/// `EditorSession` for semantic editing state. Shared by Mac and iPad.
public struct EditorRenderObservedContent<Content: View>: View {
    @ObservedObject private var renderState: EditorRenderState
    private let content: () -> Content

    public init(renderState: EditorRenderState, @ViewBuilder content: @escaping () -> Content) {
        _renderState = ObservedObject(wrappedValue: renderState)
        self.content = content
    }

    public var body: some View { content() }
}

/// Invalidates only the wrapped controls when undo, redo, or save state
/// changes. Shared by Mac and iPad.
public struct EditorHistoryObservedContent<Content: View>: View {
    @ObservedObject private var historyState: EditorHistoryState
    private let content: () -> Content

    public init(historyState: EditorHistoryState, @ViewBuilder content: @escaping () -> Content) {
        _historyState = ObservedObject(wrappedValue: historyState)
        self.content = content
    }

    public var body: some View { content() }
}
