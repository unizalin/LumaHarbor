import AdjustmentUI
import EditorCore
import Localization
import PresetCore
import SwiftUI

/// Owns the one Inspector surface in both its trailing-dock and movable
/// compact presentations. The parent owns only document-scoped geometry and
/// receives movement/minimize events through closures.
struct PadEditorInspectorContainer: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var inspector: PadInspectorCoordinator
    @ObservedObject var navigation: InspectorNavigationModel
    @ObservedObject var editor: EditorSession
    @ObservedObject var presetLibrary: PadPresetLibrary
    @ObservedObject var library: PadLibraryModel
    @ObservedObject var batchCoordinator: PadBatchAdjustmentCoordinator
    @Binding var isMinimized: Bool
    @Binding var floatingPanelOffset: CGSize
    let availableSize: CGSize
    let floatingPanelMeasuredSize: CGSize
    let presentation: PadInspectorPresentation
    let dockWidth: CGFloat?
    let onMeasurePanel: (CGSize) -> Void
    let onCommitDrag: (CGSize, CGSize) -> Void
    let onMinimize: () -> Void
    let onRestore: () -> Void
    let isRestoreTile: Bool

    @GestureState private var dragTranslation: CGSize = .zero

    var body: some View {
        if isRestoreTile {
            restoreTile
        } else {
            switch presentation {
            case .trailingDock:
                inspectorPanelContent(showsDomainBar: false)
                    .frame(width: dockWidth ?? PadEditorLayoutPolicy.minimumInspectorWidth)
                    .background(.thickMaterial)
            case .bottomDrawer:
                movablePanel
            }
        }
    }

    private var movablePanel: some View {
        inspectorPanelContent(showsDomainBar: true)
            .frame(width: PadEditorLayoutPolicy.movableInspectorWidth(for: availableSize))
            .frame(maxHeight: PadEditorLayoutPolicy.movableInspectorHeight(for: availableSize))
            .frame(maxHeight: isReviewingFirstEdit
                ? PadEditorLayoutPolicy.firstEditInspectorHeight(for: availableSize) : nil)
            .background {
                RoundedRectangle(cornerRadius: PadBottomDrawerMetrics.cornerRadius)
                    .fill(.thickMaterial)
                    .shadow(color: .black.opacity(0.24), radius: 12, y: 4)
            }
            .background(sizeReader)
            .offset(
                x: movableInspectorOrigin.x + floatingPanelOffset.width + dragTranslation.width,
                y: movableInspectorOrigin.y + floatingPanelOffset.height + dragTranslation.height
            )
    }

    private var isReviewingFirstEdit: Bool { editor.firstEdit?.isReviewing == true }

    private var movableInspectorOrigin: CGPoint {
        PadEditorLayoutPolicy.movableInspectorOrigin(
            for: availableSize,
            panelSize: floatingPanelMeasuredSize
        )
    }

    private var sizeReader: some View {
        GeometryReader { proxy in
            Color.clear
                .preference(key: FloatingPanelSizeKey.self, value: proxy.size)
        }
        .onPreferenceChange(FloatingPanelSizeKey.self) { size in
            guard size != .zero else { return }
            onMeasurePanel(size)
        }
    }

    @ViewBuilder
    private func inspectorPanelContent(showsDomainBar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDomainBar && (dynamicTypeSize.isAccessibilitySize || isReviewingFirstEdit) {
                compactInspectorHeader
                EditorHistoryObservedContent(historyState: editor.historyState) {
                    if case .failed = editor.saveState {
                        saveStatusIndicator
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 4)
                    }
                }
            } else {
                inspectorPanelHeader
            }
            Divider()
            PadInspectorHost(
                inspector: inspector,
                navigation: navigation,
                editor: editor,
                presetLibrary: presetLibrary,
                library: library,
                batchCoordinator: batchCoordinator,
                showsDomainBar: showsDomainBar
            )
        }
    }

    private var compactInspectorHeader: some View {
        HStack(spacing: 4) {
            inspectorPanelDragHandle
            Spacer(minLength: 0)
            EditorHistoryObservedContent(historyState: editor.historyState) {
                undoRedoButtons(iconOnly: true)
            }
            inspectorMinimizeButton
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private var inspectorPanelHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                inspectorPanelDragHandle
                EditorHistoryObservedContent(historyState: editor.historyState) {
                    saveStatusIndicator
                    undoRedoControls
                }
            }
            Spacer(minLength: 0)
            inspectorMinimizeButton
        }
        .padding()
    }

    private var inspectorPanelDragHandle: some View {
        HStack(spacing: 12) {
            if presentation == .bottomDrawer {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if presentation != .bottomDrawer || !dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("Adjustments"))
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if presentation == .bottomDrawer {
                        Text(L10n.t("Drag to move this panel."))
                            .editorSupportingText()
                    }
                }
            }
        }
        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(L10n.t("Adjustments")))
        .accessibilityHint(Text(presentation == .bottomDrawer ? L10n.t("Drag to move this panel.") : ""))
        .gesture(
            DragGesture(minimumDistance: 8)
                .updating($dragTranslation) { value, state, _ in
                    if presentation == .bottomDrawer {
                        state = value.translation
                    }
                }
                .onEnded { value in
                    guard presentation == .bottomDrawer else { return }
                    if PadEditorLayoutPolicy.shouldDismissMovableInspector(for: value.translation) {
                        onMinimize()
                    } else {
                        onCommitDrag(value.translation, availableSize)
                    }
                }
        )
    }

    private var inspectorMinimizeButton: some View {
        Button(action: onMinimize) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary)
        .accessibilityLabel(Text(L10n.t("Hide Inspector")))
        .accessibilityHint(Text(L10n.t("Show Inspector")))
        .help(Text(L10n.t("Minimize Inspector")))
    }

    private var restoreTile: some View {
        Button(action: onRestore) {
            Image(systemName: "slider.horizontal.3")
                .font(.headline)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityLabel(Text(L10n.t("Show Inspector")))
        .help(Text(L10n.t("Show Inspector")))
    }

    @ViewBuilder
    private var saveStatusIndicator: some View {
        switch editor.saveState {
        case .unchanged, .saved:
            Label {
                Text(L10n.t("Saved"))
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .foregroundStyle(.primary)
        case .pending:
            Label(L10n.t("Unsaved"), systemImage: "clock")
                .foregroundStyle(.secondary)
        case .saving:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(L10n.t("Saving…"))
            }
            .foregroundStyle(.secondary)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Label {
                    Text(L10n.t("Save failed"))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .foregroundStyle(.primary)
                Text(message)
                    .editorSupportingText()
                Text(L10n.t("Your RAW original was not changed."))
                    .editorSupportingText()
            }
        }
    }

    private var undoRedoControls: some View {
        ViewThatFits(in: .horizontal) {
            undoRedoButtons(iconOnly: false)
                .fixedSize(horizontal: true, vertical: false)
            undoRedoButtons(iconOnly: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func undoRedoButtons(iconOnly: Bool) -> some View {
        HStack(spacing: 8) {
            historyButton("Undo", symbol: "arrow.uturn.backward", enabled: editor.canUndo,
                          iconOnly: iconOnly, action: editor.undo)
            historyButton("Redo", symbol: "arrow.uturn.forward", enabled: editor.canRedo,
                          iconOnly: iconOnly, action: editor.redo)
        }
    }

    private func historyButton(
        _ title: String, symbol: String, enabled: Bool, iconOnly: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if iconOnly {
                    Image(systemName: symbol)
                        .font(.system(size: 20))
                } else {
                    Label(L10n.t(title), systemImage: symbol)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .accessibilityLabel(Text(L10n.t(title)))
    }
}

private struct FloatingPanelSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}
