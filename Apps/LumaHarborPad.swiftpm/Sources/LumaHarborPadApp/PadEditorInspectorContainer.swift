import AdjustmentUI
import EditorCore
import Localization
import PresetCore
import SwiftUI

/// Owns the one Inspector surface in both its trailing-dock and bottom-panel
/// presentations. The parent owns the panel's chosen height and receives
/// minimize events through closures.
struct PadEditorInspectorContainer: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var inspector: PadInspectorCoordinator
    @ObservedObject var navigation: InspectorNavigationModel
    @ObservedObject var editor: EditorSession
    @ObservedObject var presetLibrary: PadPresetLibrary
    @ObservedObject var library: PadLibraryModel
    @ObservedObject var batchCoordinator: PadBatchAdjustmentCoordinator
    @Binding var chosenPanelHeight: PadPanelHeight?
    let availableSize: CGSize
    let presentation: PadInspectorPresentation
    let dockWidth: CGFloat?
    let onMinimize: () -> Void
    let onRestore: () -> Void
    let isRestoreTile: Bool

    @AppStorage(FirstEditPreference.storageKey) private var isFirstEditOn = FirstEditPreference.defaultValue
    @GestureState(reset: { _, transaction in transaction.animation = Self.panelAnimation })
    private var dragTranslation: CGFloat = 0

    private static var panelAnimation: Animation? {
        UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.25)
    }

    private var page: PadPanelPage {
        inspector.page(
            isCompact: presentation == .bottomDrawer,
            showsFirstEdit: FirstEditPreference.showsTab(isOn: isFirstEditOn, isRunning: editor.firstEdit != nil)
        )
    }

    private var isCropping: Bool { page == .geometry && editor.toolMode == .crop }

    var body: some View {
        if isRestoreTile {
            restoreTile
        } else {
            switch presentation {
            case .trailingDock:
                inspectorPanelContent(showsDomainBar: false)
                    .frame(width: dockWidth ?? PadEditorLayoutPolicy.minimumInspectorWidth)
                    .background(Self.panelColor)
            case .bottomDrawer:
                bottomPanel
                    .transition(.move(edge: .bottom))
            }
        }
    }

    /// Attached to the bottom and side edges. Below its lowest height it
    /// slides out instead of squeezing its content.
    private var bottomPanel: some View {
        let height = PadEditorLayoutPolicy.bottomPanelHeight(panelHeight, draggedBy: dragTranslation, for: availableSize)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: PadBottomDrawerMetrics.cornerRadius,
            topTrailingRadius: PadBottomDrawerMetrics.cornerRadius
        )
        return inspectorPanelContent(showsDomainBar: true)
            .frame(maxWidth: .infinity)
            .frame(height: max(height, PadEditorLayoutPolicy.bottomPanelHeight(.low, for: availableSize)))
            .frame(height: height, alignment: .top)
            .clipShape(shape)
            .background { shape.fill(Self.panelColor).ignoresSafeArea(edges: .bottom) }
    }

    /// White on the light canvas, dark grey on the black one.
    private static let panelColor = Color(.secondarySystemGroupedBackground)

    private var heightRule: PadPanelHeightRule {
        PadPanelHeightRule(
            chosen: chosenPanelHeight,
            isCropping: isCropping,
            isReviewingSuggestions: isReviewingFirstEdit,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
    }

    private var panelHeight: PadPanelHeight { heightRule.shown }

    private func choosePanelHeight(_ height: PadPanelHeight) {
        chosenPanelHeight = heightRule.chosen(asking: height)
    }

    private var isReviewingFirstEdit: Bool { editor.firstEdit?.isReviewing == true }

    @ViewBuilder
    private func inspectorPanelContent(showsDomainBar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            inspectorPanelHeader
            EditorHistoryObservedContent(historyState: editor.historyState) {
                if case .failed(let message) = editor.saveState { saveFailureNote(message) }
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

    // MARK: - Header

    private var headerTitle: String {
        if isReviewingFirstEdit { return L10n.t(PadPanelPage.firstEdit.titleKey) }
        if isCropping { return L10n.t("Crop") }
        if presentation == .trailingDock, page.domain == .adjust { return L10n.t("Adjustments") }
        return L10n.t(page.titleKey)
    }

    /// One line for everything that every page has. A narrow window or a large
    /// text size first drops the words of the save state, then uses two lines.
    private var inspectorPanelHeader: some View {
        ViewThatFits(in: .horizontal) {
            headerLine(showsStatusText: true)
            headerLine(showsStatusText: false)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    inspectorPanelDragHandle(showsStatusText: false)
                    inspectorMinimizeButton
                }
                HStack(spacing: 0) {
                    headerGap
                    pageActions
                    undoRedoButtons
                }
            }
            // Room for the grabber above a title that uses the whole line.
            .padding(.top, presentation == .bottomDrawer && !dynamicTypeSize.isAccessibilitySize ? 10 : 0)
        }
        // The largest texts reach the grabber on one line too.
        .padding(.top, presentation == .bottomDrawer && dynamicTypeSize.isAccessibilitySize ? 10 : 0)
        .padding(.leading, InspectorHierarchyMetrics.touchTitleInset)
        .padding(.trailing, 6)
        .frame(minHeight: presentation == .bottomDrawer ? 56 : 60)
        .overlay(alignment: .top) {
            if presentation == .bottomDrawer {
                Capsule()
                    .fill(Color.primary.opacity(0.25))
                    .frame(width: 40, height: 5)
                    .padding(.top, 6)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .gesture(panelDrag, including: presentation == .bottomDrawer ? .all : .subviews)
    }

    private func headerLine(showsStatusText: Bool) -> some View {
        HStack(spacing: 0) {
            inspectorPanelDragHandle(showsStatusText: showsStatusText).fixedSize(horizontal: true, vertical: false)
            headerGap
            pageActions
            undoRedoButtons
            inspectorMinimizeButton.padding(.leading, 4)
        }
    }

    /// The free part of the title bar. VoiceOver changes the height here,
    /// because the grabber is small and a larger one would cover the buttons.
    @ViewBuilder
    private var headerGap: some View {
        if presentation == .bottomDrawer {
            Color.clear
                .frame(minWidth: 8, maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(.accessibility, Rectangle())
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel(Text(L10n.t("Panel Size")))
                .accessibilityValue(Text(L10n.t(panelHeight.titleKey)))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: choosePanelHeight(panelHeight.higher)
                    case .decrement: choosePanelHeight(panelHeight.lower)
                    @unknown default: break
                    }
                }
        } else {
            Spacer(minLength: 8)
        }
    }

    /// Portrait has no row of its own for these.
    @ViewBuilder
    private var pageActions: some View {
        if presentation == .bottomDrawer, !isCropping, !isReviewingFirstEdit, PadPanelActions.isAvailable(on: page) {
            PadPanelActions(page: page, inspector: inspector, navigation: navigation, editor: editor)
            Divider().frame(height: 24).padding(.horizontal, 6)
        }
    }

    private func inspectorPanelDragHandle(showsStatusText: Bool) -> some View {
        HStack(spacing: 10) {
            Text(headerTitle)
                .panelTitle(.page)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            EditorHistoryObservedContent(historyState: editor.historyState) {
                saveStatusLabel(showsText: showsStatusText)
            }
        }
        .frame(minHeight: 44, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Measured on the screen, because the title moves with the finger.
    private var panelDrag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($dragTranslation) { value, state, _ in
                if presentation == .bottomDrawer { state = value.translation.height }
            }
            .onEnded { value in
                guard presentation == .bottomDrawer else { return }
                let height = PadEditorLayoutPolicy.bottomPanelHeight(
                    after: panelHeight,
                    translation: value.translation.height,
                    predictedTranslation: value.predictedEndTranslation.height,
                    for: availableSize
                )
                withAnimation(Self.panelAnimation) {
                    if let height { choosePanelHeight(height) } else { onMinimize() }
                }
            }
    }

    private var inspectorMinimizeButton: some View {
        Button(action: onMinimize) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary)
        .accessibilityLabel(Text(L10n.t("Hide Inspector")))
        .help(Text(L10n.t("Minimize Inspector")))
    }

    private var restoreTile: some View {
        Button(action: onRestore) {
            Image(systemName: "slider.horizontal.3")
                .font(.headline)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.accentFill)
        .accessibilityLabel(Text(L10n.t("Show Inspector")))
        .help(Text(L10n.t("Show Inspector")))
    }

    private func saveStatusLabel(showsText: Bool) -> some View {
        let text: String
        let symbol: String
        let tint: Color
        switch editor.saveState {
        case .unchanged, .saved: (text, symbol, tint) = (L10n.t("Saved"), "checkmark.circle.fill", .green)
        case .pending: (text, symbol, tint) = (L10n.t("Unsaved"), "clock", .secondary)
        case .saving: (text, symbol, tint) = (L10n.t("Saving…"), "arrow.triangle.2.circlepath", .secondary)
        case .failed: (text, symbol, tint) = (L10n.t("Save failed"), "exclamationmark.triangle.fill", .orange)
        }
        return HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint)
            if showsText { Text(text).foregroundStyle(.secondary) }
        }
        .font(.footnote)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }

    private func saveFailureNote(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("Save failed")).font(.callout.weight(.semibold))
            Text(message)
                .editorSupportingText()
            Text(L10n.t("Your RAW original was not changed."))
                .editorSupportingText()
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, InspectorHierarchyMetrics.touchTitleInset)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }

    private var undoRedoButtons: some View {
        EditorHistoryObservedContent(historyState: editor.historyState) {
            HStack(spacing: 4) {
                historyButton("Undo", symbol: "arrow.uturn.backward", enabled: editor.canUndo, action: editor.undo)
                historyButton("Redo", symbol: "arrow.uturn.forward", enabled: editor.canRedo, action: editor.redo)
            }
        }
    }

    private func historyButton(
        _ title: String, symbol: String, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .accessibilityLabel(Text(L10n.t(title)))
    }
}
