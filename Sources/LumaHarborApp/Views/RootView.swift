import AdjustmentUI
import AppKit
import SwiftUI
import Localization

/// Spec §6.2's three regions: library status on the left, preview and filmstrip
/// in the middle, adjustments on the right.
///
/// Phase 2.3 (spec §6.3, Mac focus workspace): whether the sidebar,
/// inspector, and filmstrip are showing -- plus the inspector's width and
/// whether focus mode is hiding all three -- are pure `@AppStorage`
/// preferences, never written to a photo's sidecar. `WorkspaceLayoutState`
/// holds the actual policy (focus mode's effect on visibility, the width
/// clamp); this view only reads/writes the five `@AppStorage` values that
/// back its fields and renders accordingly.
struct RootView: View {
    @EnvironmentObject private var model: LibraryViewModel
    /// Roadmap Phase 5 Task 5.3. Same key `SettingsView`'s picker binds, so
    /// a change there is visible here immediately.
    @AppStorage("appTheme") private var theme: AppTheme = .default

    @AppStorage(WorkspaceLayoutState.StorageKey.showSidebar) private var showSidebar = true
    @AppStorage(WorkspaceLayoutState.StorageKey.showInspector) private var showInspector = true
    @AppStorage(WorkspaceLayoutState.StorageKey.showFilmstrip) private var showFilmstrip = true
    @AppStorage(WorkspaceLayoutState.StorageKey.focusMode) private var focusMode = false
    @AppStorage(WorkspaceLayoutState.StorageKey.inspectorWidth) private var inspectorWidth = WorkspaceLayoutState.defaultInspectorWidth

    /// The inspector width at the start of the current divider drag, so
    /// each `DragGesture` update is `baseline - translation` (dragging left
    /// widens the right-hand inspector) rather than accumulating error
    /// across frames.
    @State private var inspectorWidthDragBaseline: Double?
    @State private var isHoveringInspectorResizeHandle = false

    private var layout: WorkspaceLayoutState {
        WorkspaceLayoutState(
            showSidebar: showSidebar,
            showInspector: showInspector,
            showFilmstrip: showFilmstrip,
            focusMode: focusMode,
            inspectorWidth: inspectorWidth
        )
    }

    /// `NavigationSplitView`'s own sidebar collapse (its built-in toolbar
    /// button, or a user drag) is kept in sync with `showSidebar` in both
    /// directions -- except while focus mode is on, when the native control
    /// is ignored so it can never silently overwrite the preference focus
    /// mode is temporarily overriding.
    private var columnVisibilityBinding: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { layout.effectiveShowSidebar ? .all : .detailOnly },
            set: { newValue in
                guard !focusMode else { return }
                showSidebar = newValue != .detailOnly
            }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibilityBinding) {
            LibrarySidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            HStack(spacing: 0) {
                centerPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if layout.effectiveShowInspector {
                    inspectorResizeHandle
                    InspectorView(width: layout.inspectorWidth)
                }
            }
            .modifier(SourceAddConfirmationAlert())
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                WorkspaceMenu()
            }
        }
        .preferredColorScheme(theme.colorScheme)
        .task {
            await model.bootstrap()
        }
        .alert(item: $model.alert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text([alert.message, alert.nextStep]
                    .compactMap { $0 }
                    .joined(separator: "\n\n")),
                dismissButton: .default(Text(L10n.t("OK")))
            )
        }
        .sheet(item: $model.comparisonSelection) { selection in
            PhotoComparisonView(
                selection: selection, load: model.loadComparisonPreview(for:targetPixelDimension:),
                setRating: model.setComparisonRating(_:for:),
                setLabel: model.setComparisonColorLabel(_:for:)
            )
            .frame(minWidth: 720, idealWidth: 960, minHeight: 480, idealHeight: 660)
        }
        .sheet(item: $model.burstPicker) { picker in
            // As large as the window allows, to see faces and focus.
            let size = NSApp.mainWindow?.contentLayoutRect.size ?? CGSize(width: 1_000, height: 700)
            PhotoBurstPickView(
                picker: picker, grouping: model.burstGrouping,
                load: model.loadComparisonPreview(for:targetPixelDimension:),
                loadThumbnail: model.loadThumbnailData(for:),
                loadFaceCheck: model.loadFaceCheck(for:),
                edit: { model.requestSelectPhoto($0.id) }
            )
            .frame(minWidth: 720, idealWidth: max(720, size.width - 40),
                   minHeight: 520, idealHeight: max(520, size.height - 20))
        }
        .sheet(item: $model.lightroomImport) { lightroom in
            LightroomImportView(
                model: lightroom, loadThumbnail: model.loadThumbnailData(for:),
                start: { Task { await model.runLightroomImport(lightroom) } }
            )
            .preferredColorScheme(theme.colorScheme)
        }
        .sheet(isPresented: $model.isShowingStarStack) {
            if let session = model.starStack {
                StarStackWindow(
                    session: session, loadThumbnail: model.loadThumbnailData(for:), chooseFolder: model.chooseStarStackFolder,
                    hide: { model.isShowingStarStack = false }, cancel: model.endStarStack
                )
                .preferredColorScheme(theme.colorScheme)
            }
        }
        .sheet(item: Binding(get: { model.skyColor }, set: { if $0 == nil { model.endSkyColors() } })) { session in
            SkyColorWindow(session: session, close: model.endSkyColors)
                .preferredColorScheme(theme.colorScheme)
        }
        .sheet(isPresented: $model.isShowingExportSheet) {
            ExportSheet()
                .environmentObject(model)
                .preferredColorScheme(theme.colorScheme)
        }
        .sheet(isPresented: $model.isShowingBatchExportSheet) {
            BatchExportSheet()
                .environmentObject(model)
                .preferredColorScheme(theme.colorScheme)
        }
        .sheet(item: $model.adjustmentTransferAction) { action in
            adjustmentSettings(for: action)
                .preferredColorScheme(theme.colorScheme)
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            // Cheapest reliable way to notice the SSD came back or went away.
            Task { await model.refreshAvailability() }
        }
    }

    private var adjustFinishedStack: (() -> Void)? {
        guard model.canAdjustFinishedStack else { return nil }
        return { model.presentSkyColorsOfFinishedStack() }
    }

    private func adjustmentSettings(for action: AdjustmentTransferAction) -> some View {
        let capturedTargets = model.selectedPhotoIDs
        let openedPhotoID = model.editor.photo?.id
        let copySources = model.editor.photo.map { [$0] } ?? []
        return AdjustmentSettingsSheet(
            action: action,
            available: action == .paste ? (model.adjustmentClipboard?.groups ?? []) : AdjustmentSyncGroup.all,
            sources: action == .sync ? model.syncSettingsSources : action == .copy ? copySources : [],
            preferredSource: openedPhotoID ?? model.selectionAnchor,
            targetIDs: capturedTargets
        ) { groups, source in
            switch action {
            case .copy:
                if model.editor.photo?.id == openedPhotoID { model.copyAdjustments(groups: groups) }
            case .paste:
                if model.editor.photo?.id == openedPhotoID { model.pasteAdjustments(groups: groups) }
            case .sync:
                guard let source else { return }
                Task { await model.syncSettings(groups: groups, sourceID: source, targetIDs: capturedTargets) }
            }
        }
    }

    /// A wide, invisible hit area centred on the visible `Divider()`, so the
    /// inspector is comfortably resizable without needing pixel-perfect
    /// aim on a 1pt line (spec §6.3: inspector width adjustable, clamped to
    /// 280-420 pt -- the same clamp `WorkspaceLayoutState.clampedInspectorWidth`
    /// enforces, applied here on every drag update rather than once at the
    /// end, so the inspector never visibly overshoots mid-drag).
    private var inspectorResizeHandle: some View {
        ZStack {
            Color.clear
            VStack(spacing: 4) {
                Image(systemName: "arrow.left.and.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.secondary.opacity(isHoveringInspectorResizeHandle ? 0.9 : 0.65))
                Capsule()
                    .fill(Color.secondary.opacity(isHoveringInspectorResizeHandle ? 0.7 : 0.35))
                    .frame(width: 3, height: 28)
            }
        }
        .frame(width: 20)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .gesture(
            // The handle moves with the width it controls. A `.local`
            // translation would change on every layout pass, feed back into
            // the width, and abort in AppKit's constraint loop check.
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    let baseline = inspectorWidthDragBaseline ?? inspectorWidth
                    inspectorWidthDragBaseline = baseline
                    inspectorWidth = WorkspaceLayoutState.clampedInspectorWidth(
                        baseline - value.translation.width
                    )
                }
                .onEnded { _ in inspectorWidthDragBaseline = nil }
        )
        .onHover { hovering in
            isHoveringInspectorResizeHandle = hovering
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .help(L10n.t("Inspector Width"))
        .accessibilityElement()
        .accessibilityLabel(Text(L10n.t("Inspector Width")))
        .accessibilityHint(Text(L10n.t("Show, hide, or resize workspace panels")))
    }

    @ViewBuilder
    private var centerPane: some View {
        if model.libraries.isEmpty {
            WelcomeView()
        } else {
            Group {
                if model.selectedPhotoID == nil {
                    LibraryGridView()
                } else {
                    EditorView()
                }
            }
            .background {
                PhotoDigitShortcuts(isEnabled: { model.canApplyPhotoDigitShortcut },
                                    handle: model.applyPhotoDigitShortcut)
                .allowsHitTesting(false)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let session = model.starStack, !model.isShowingStarStack {
                    StarStackBar(
                        session: session, openTitle: model.isStarStackInLibrary ? L10n.t("Open Photo") : L10n.t("Show in Finder"),
                        open: model.openStarStack, adjustSky: adjustFinishedStack, showWindow: { model.isShowingStarStack = true }, close: model.endStarStack
                    )
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let lightroom = model.finishedLightroomImport {
                    LightroomImportBar(
                        model: lightroom,
                        undo: { Task { await model.undoLightroomImport() } },
                        close: { model.finishedLightroomImport = nil }
                    )
                }
            }
        }
    }
}

private struct WorkspaceMenu: View {
    @AppStorage(WorkspaceLayoutState.StorageKey.showSidebar) private var showSidebar = true
    @AppStorage(WorkspaceLayoutState.StorageKey.showInspector) private var showInspector = true
    @AppStorage(WorkspaceLayoutState.StorageKey.showFilmstrip) private var showFilmstrip = true
    @AppStorage(WorkspaceLayoutState.StorageKey.focusMode) private var focusMode = false
    @EnvironmentObject private var model: LibraryViewModel
    @AppStorage(WorkspaceLayoutState.StorageKey.inspectorWidth) private var inspectorWidth = WorkspaceLayoutState.defaultInspectorWidth

    private var inspectorWidthBinding: Binding<Double> {
        Binding(
            get: { WorkspaceLayoutState.clampedInspectorWidth(inspectorWidth) },
            set: { inspectorWidth = WorkspaceLayoutState.clampedInspectorWidth($0) }
        )
    }

    var body: some View {
        Menu {
            Toggle(L10n.t("Show Sidebar"), isOn: $showSidebar)
            // The suggestions and their Cancel button are in the inspector.
            Toggle(L10n.t("Show Inspector"), isOn: $showInspector)
                .disabled(model.editor.firstEdit != nil)
            Toggle(L10n.t("Show Filmstrip"), isOn: $showFilmstrip)
            Divider()
            Toggle(L10n.t("Distraction-Free Mode"), isOn: $focusMode)
                .disabled(model.editor.firstEdit != nil)
            Divider()
            Slider(
                value: inspectorWidthBinding,
                in: WorkspaceLayoutState.minimumInspectorWidth...WorkspaceLayoutState.maximumInspectorWidth
            ) { Text(L10n.t("Inspector Width")) }
            .disabled(!showInspector)
        } label: {
            CaptionedToolbarLabel(L10n.t("Workspace"), caption: L10n.t("Layout"), systemImage: "sidebar.squares.left")
        }
        .captionedToolbarControl()
        .help(L10n.t("Show, hide, or resize workspace panels"))
    }
}

/// The alert sits on a background view, never on `content` itself: an
/// `.alert(item:)` around the detail pane keeps the ones inside it from
/// appearing, such as the editor's save failure and the preset errors.
struct SourceAddConfirmationAlert: ViewModifier {
    @EnvironmentObject private var model: LibraryViewModel

    func body(content: Content) -> some View {
        content.background {
            Color.clear
                .alert(item: $model.sourceAddConfirmation) { confirmation in
                    Alert(
                        title: Text(L10n.t("Add Folder")),
                        message: Text(confirmation.message),
                        primaryButton: .default(Text(L10n.t("Add as New Source"))) {
                            Task {
                                await model.addLibrary(at: confirmation.url,
                                                       confirmAmbiguousSource: confirmation.ambiguousLibraryID)
                            }
                        },
                        secondaryButton: .cancel(Text(L10n.t("Cancel")))
                    )
                }
                .allowsHitTesting(false)
        }
    }
}

/// First launch: spec §6.1 asks for a single, obvious "add a photo folder".
struct WelcomeView: View {
    @EnvironmentObject private var model: LibraryViewModel

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.secondary)

            Text(L10n.t("Add a photo folder"))
                .font(.title2.weight(.semibold))

            Text(L10n.t(
                "Choose a folder on your drive. LumaHarbor reads your RAW files where they are and never moves or changes them."
            ))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            Button(L10n.t("Add Photo Folder…")) {
                model.presentAddFolderPanel()
            }
            .keyboardShortcut("o", modifiers: .command)
            .controlSize(.large)
            .padding(.top, 4)

            if let failure = model.startupFailure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}
