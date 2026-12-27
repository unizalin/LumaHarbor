import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import Photos
import PresetCore
import RawProcessingCore
import SwiftUI
import UniformTypeIdentifiers

/// The adaptive editing surface: one Inspector content hierarchy whose
/// container adapts to the available size. `PadEditorLayoutPolicy` decides
/// trailing dock vs. movable compact overlay purely from width/height; the
/// overlay's drag and minimize actions only change presentation state.
///
/// `editor` — and therefore the open photo, its adjustments, and its undo
/// stack — is the same `EditorSession` instance across every layout this
/// view ever renders; resizing, rotating, moving, or minimizing only changes
/// where the same controls render, never what document is open or what state
/// it holds.
///
/// `workspaceState` (canvas zoom, floating-panel offset) is
/// deliberately scoped to *one specific document*, not to this view's own
/// lifetime: `PadEditorView` is not recreated when `model.document` changes
/// from one document to another (`PadRootView` keeps showing the same
/// `PadEditorView` the whole time `model.document != nil`), so this view
/// explicitly resets that state via `PadDocumentScopedWorkspacePolicy`
/// whenever the open document's id actually changes — see `body`'s
/// `.onChange(of: model.document?.id)`.
struct PadEditorView: View {
    @ObservedObject var model: PadEditorModel
    @ObservedObject private var editor: EditorSession
    @ObservedObject private var library: PadLibraryModel
    @ObservedObject private var batchCoordinator: PadBatchAdjustmentCoordinator
    let exporter: PhotoExporter
    let services: PadAppServices
    @ObservedObject private var presetLibrary: PadPresetLibrary
    @Binding private var sceneWorkspaceState: PadWorkspaceState
    @Binding private var adjustmentClipboard: PadAdjustmentClipboard?

    /// Document-scoped canvas scale and floating-panel position.
    @State private var workspaceState = PadDocumentScopedWorkspaceState.initial

    /// Owns all inspector presentation state (active domain, Adjust submode,
    /// panel hosting) for this editor surface. Scoped to this view's lifetime,
    /// which is stable for the duration of one open-document session.
    /// Never holds a second copy of `PhotoAdjustments` or touches undo/redo.
    @StateObject private var inspector = PadInspectorCoordinator()
    @AppStorage(FirstEditPreference.storageKey) private var isFirstEditOn = FirstEditPreference.defaultValue

    /// P2 (`2026-09-10-shared-professional-inspector-catalog.md`): the same
    /// shared state machine Mac's `InspectorView` attaches -- search,
    /// favorites, pin, smart follow. `body`'s `.onChange` handlers below keep
    /// `inspector`'s domain/submode in sync whenever this model's
    /// `activeSectionID` moves, whether from an explicit tap (search result,
    /// favorite) or from Smart Follow reacting to `editor.toolMode`.
    @StateObject private var inspectorNavigation = InspectorNavigationModel()

    /// The single Inspector can be temporarily reduced to a visible restore
    /// tile so the photo stays unobstructed. This is presentation state only;
    /// adjustment values remain owned by `EditorSession`.
    @State private var isInspectorMinimized = false

    /// The most recent size `GeometryReader` reported. Kept as `@State`
    /// (rather than threaded through every computed property that needs
    /// it) so gesture callbacks — which run outside `body`'s own
    /// evaluation — can still read "what's the available size right now."
    @State private var availableSize: CGSize = .zero

    /// The floating panel's own measured size, captured by the Inspector
    /// container. Used only for clamping; defaults to a
    /// reasonable estimate so a re-clamp before the very first real
    /// measurement still behaves
    /// sanely rather than clamping against a degenerate zero-size box.
    @State private var floatingPanelMeasuredSize = CGSize(
        width: PadEditorLayoutPolicy.minimumInspectorWidth,
        height: 400
    )
    @State private var exportedURL: URL?
    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var exportGeneration = UUID()
    @State private var isPresentingExportOptions = false
    @State private var exportOptions = PadExportOptions()
    @State private var isSavingToPhotos = false
    @State private var savedExport: Set<PadExportDestination> = []
    /// Set while the user has to confirm leaving an export that is not saved.
    @State private var pendingExportExit: PadExportExit?
    @State private var adjustmentAction: AdjustmentTransferAction?
    @State private var batchMessage: String?
    @State private var colorLabelNotice: String?
    @State private var focusZoomTrigger = 0
    /// Drives the explicit "Save to Files" `fileExporter` flow (spec
    /// §5.5.1), alongside the existing ShareLink/Photos destinations --
    /// never a second export path, only a second *destination picker* over
    /// the same already-exported file at `exportedURL`.
    @State private var isPresentingFileExporter = false
    /// How much of the floating panel must stay reachable within the
    /// available area at all times — see `PadFloatingPanelLayout`.
    private static let floatingPanelMinimumVisibleEdge = PadEditorLayoutPolicy.floatingPanelMinimumVisibleEdge

    init(
        model: PadEditorModel,
        exporter: PhotoExporter,
        presetLibrary: PadPresetLibrary,
        library: PadLibraryModel,
        services: PadAppServices,
        sceneWorkspaceState: Binding<PadWorkspaceState>,
        adjustmentClipboard: Binding<PadAdjustmentClipboard?>
    ) {
        self.model = model
        self.editor = model.editor
        self.exporter = exporter
        self.presetLibrary = presetLibrary
        self.library = library
        self.services = services
        self._batchCoordinator = ObservedObject(wrappedValue: services.batchCoordinator)
        self._sceneWorkspaceState = sceneWorkspaceState
        self._adjustmentClipboard = adjustmentClipboard
        #if DEBUG
        var initialWorkspace = PadDocumentScopedWorkspaceState.initial
        initialWorkspace.canvasViewport = PadEditorCanvasView.debugInitialViewport
        self._workspaceState = State(initialValue: initialWorkspace)
        #endif
    }

    var body: some View {
        GeometryReader { proxy in
            // Use the same live size for the layout decision that SwiftUI is
            // currently proposing. `availableSize` is retained for gesture
            // callbacks, but it can lag one render behind during rotation or
            // Split View changes and must not decide whether the dock fits.
            workspaceContent(for: proxy.size)
                .accessibilityHidden(isExportStatusPresented)
                .onAppear {
                    availableSize = proxy.size
                    reclampFloatingPanelOffset(for: proxy.size)
                }
                .onChange(of: proxy.size) { _, newSize in
                    availableSize = newSize
                    reclampFloatingPanelOffset(for: newSize)
                }
        }
        .overlay {
            if isExportStatusPresented {
                ZStack {
                    Color.black.opacity(0.38)
                        .contentShape(Rectangle())
                        .onTapGesture { }
                        .accessibilityHidden(true)

                    PadSingleExportStatusCard(
                        isExporting: isExporting,
                        exportedURL: exportedURL,
                        isSavingToPhotos: isSavingToPhotos,
                        savedTo: savedExport,
                        onSaveToFiles: { isPresentingFileExporter = true },
                        onSaveToPhotos: { if let exportedURL { saveToPhotos(exportedURL) } },
                        onDone: { leaveExport(.card) }
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .alert(
                    L10n.t("Close without saving?"),
                    isPresented: Binding(
                        get: { pendingExportExit != nil },
                        set: { if !$0 { pendingExportExit = nil } }
                    ),
                    presenting: pendingExportExit
                ) { exit in
                    Button(L10n.t("Close Without Saving"), role: .destructive) { finishExport(exit) }
                    Button(L10n.t("Cancel"), role: .cancel) { }
                } message: { _ in
                    Text(L10n.t("The exported photo isn't in Files or Photos yet. If you already shared it, you can close."))
                }
            }
        }
        .prewarmSkyMask(for: editor)
        .overlay(alignment: .top) {
            if let colorLabelNotice {
                HStack {
                    Text(colorLabelNotice)
                        .font(.callout)
                    Button {
                        self.colorLabelNotice = nil
                    } label: {
                        Text(L10n.t("OK"))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(8)
            }
        }
        .toolbar {
            PadEditorToolbar(
                model: model,
                editor: editor,
                batchCoordinator: batchCoordinator,
                exportedURL: exportedURL,
                selectedPhotoCount: library.selectedPhotoIDs.count,
                isExporting: $isExporting,
                isPresentingExportOptions: $isPresentingExportOptions,
                isPresentingFileExporter: $isPresentingFileExporter,
                isSavingToPhotos: $isSavingToPhotos,
                hasAdjustmentsClipboard: adjustmentClipboard != nil,
                onAdjustmentAction: { adjustmentAction = $0 },
                onClose: closeEditor,
                neighbors: photoNeighbors,
                onOpenPhoto: openFilmstripPhoto,
                onPresentInspector: presentInspectorFromToolbar,
                onSaveToPhotos: saveToPhotos,
                onBatchMessage: { batchMessage = $0 },
                onColorLabelNotice: { colorLabelNotice = $0 },
                onZoomToFocusPoint: { focusZoomTrigger &+= 1 }
            )
        }
        .alert(item: $editor.alert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alertBody(alert)),
                dismissButton: .default(Text(L10n.t("OK")))
            )
        }
        // Spec §5.5.1/§5.5.2: a third, explicit destination over the exact
        // same full-resolution export `exportFullResolution()` already
        // produced -- never a second encode of the photo, just a
        // `FileDocument` wrapper (`ExportedPhotoFileDocument`) around the
        // bytes already on disk at `exportedURL`. It sits on its own
        // background view so it cannot disable the preset panel's pickers.
        .background {
            Color.clear
                .fileExporter(
                    isPresented: $isPresentingFileExporter,
                    document: exportedURL.map { ExportedPhotoFileDocument(fileURL: $0) },
                    contentType: exportedURL.flatMap { UTType(filenameExtension: $0.pathExtension) } ?? .data,
                    defaultFilename: exportedURL?.deletingPathExtension().lastPathComponent
                ) { result in
                    switch result {
                    case .success:
                        if exportedURL != nil { savedExport.insert(.files) }
                    case .failure(let error):
                        // Spec §5.5.3/§5.5.4: the user dismissing the picker is
                        // `cancelled`, never shown as a failure alert.
                        guard (error as? CocoaError)?.code != .userCancelled else { return }
                        model.alert = EditorAlert(
                            title: L10n.t("Couldn't save to Files"),
                            message: error.localizedDescription,
                            nextStep: L10n.t("Try again.")
                        )
                    }
                }
        }
        .sheet(item: $adjustmentAction) { action in
            adjustmentSettings(for: action)
        }
        .sheet(isPresented: $isPresentingExportOptions) {
            PadExportOptionsSheet(options: $exportOptions) {
                isPresentingExportOptions = false
                exportFullResolution()
            }
        }
        .alert(
            L10n.t("Batch action"),
            isPresented: Binding(
                get: { batchMessage != nil },
                set: { if !$0 { batchMessage = nil } }
            )
        ) {
            Button(L10n.t("OK"), role: .cancel) { batchMessage = nil }
        } message: {
            Text(batchMessage ?? "")
        }
        // The open document's identity, not this view's own lifetime, is
        // what scopes `workspaceState` — see the type's documentation.
        .onChange(of: model.document?.id) { oldValue, newValue in
            clearExportResult()
            colorLabelNotice = nil
            workspaceState = PadDocumentScopedWorkspacePolicy.resettingIfNeeded(
                workspaceState, previousDocumentID: oldValue, currentDocumentID: newValue
            )
            #if DEBUG
            if let oldValue, let newValue, oldValue != newValue {
                workspaceState.canvasViewport = PadEditorCanvasView.debugInitialViewport
            }
            #endif
        }
        .onChange(of: batchCoordinator.sourcePhotoID, initial: true) { _, _ in loadMorePhotosIfNeeded() }
        .onChange(of: showsFirstEdit) { _, isShown in
            if !isShown, inspector.activeDomain == .firstEdit { inspector.selectDomain(.adjust) }
        }
        .onChange(of: editor.toolMode) { _, newValue in
            inspectorNavigation.follow(toolMode: newValue)
        }
        .onChange(of: inspectorNavigation.activeSectionID) { _, newValue in
            applyInspectorNavigation(newValue)
        }
    }

    private func adjustmentSettings(for action: AdjustmentTransferAction) -> some View {
        let targets = library.selectedPhotoIDs
        let indexedSource = batchCoordinator.sourcePhotoID
        let indexedPhoto = library.photos.first { $0.id == indexedSource } ?? editor.photo.map { photo in
            var source = photo
            if let indexedSource { source.id = indexedSource }
            return source
        }
        let openedDocument = model.document?.id
        return AdjustmentSettingsSheet(
            action: action,
            available: action == .paste ? (adjustmentClipboard?.groups ?? []) : AdjustmentSyncGroup.all,
            sources: action == .sync ? [indexedPhoto].compactMap { $0 } : [],
            preferredSource: indexedSource,
            targetIDs: targets,
            defaults: services.userDefaults,
            loadThumbnail: services.loadThumbnailData(for:)
        ) { groups, _ in
            guard model.document?.id == openedDocument else { return }
            switch action {
            case .copy:
                adjustmentClipboard = .copying(from: editor.adjustments, groups: groups)
            case .paste:
                guard let clipboard = adjustmentClipboard?.restricted(to: groups) else { return }
                editor.pasteAdjustments(patch: clipboard.patch, geometry: clipboard.geometry,
                                        localAdjustments: clipboard.localAdjustments, brushMasks: clipboard.brushMasks)
            case .sync:
                guard let indexedSource else { return }
                Task {
                    if let transaction = await batchCoordinator.syncSettings(
                        groups: groups, sourceID: indexedSource, targetIDs: targets
                    ) {
                        batchMessage = PadBatchAdjustmentCoordinator.summaryMessage(transaction)
                    }
                }
            }
        }
    }

    /// Bridges a shared-catalog section (search tap, favorite tap, or Smart
    /// Follow) onto `inspector`'s domain/submode -- the one place iPad
    /// translates `InspectorSectionID` into `PadInspectorDomain`/
    /// `PadAdjustSubmode`, so search/favorites/smart-follow never need their
    /// own copy of that mapping.
    private func applyInspectorNavigation(_ sectionID: InspectorSectionID) {
        inspector.synchronizeSection(sectionID)
    }

    private func minimizeInspector() {
        isInspectorMinimized = true
    }

    private func restoreInspector() {
        isInspectorMinimized = false
        reclampFloatingPanelOffset(for: availableSize)
    }

    /// The toolbar action selects the Adjustments domain and restores the
    /// one Inspector only when it is minimized. A visible compact Inspector
    /// stays exactly where the user placed it.
    private func presentInspectorFromToolbar() {
        inspector.selectDomain(.adjust)

        if isInspectorMinimized {
            restoreInspector()
        }
    }

    /// Commits a direct drag of the compact Inspector without entering a
    /// second workspace mode. The offset is relative to the adaptive
    /// bottom-centered origin, so the panel keeps its current visual place
    /// when the available width changes.
    private func commitMovableInspectorDrag(with translation: CGSize, in size: CGSize) {
        let proposed = CGSize(
            width: workspaceState.floatingPanelOffset.width + translation.width,
            height: workspaceState.floatingPanelOffset.height + translation.height
        )
        workspaceState.floatingPanelOffset = PadFloatingPanelLayout.clampedOffset(
            proposedOffset: proposed,
            panelOrigin: PadEditorLayoutPolicy.movableInspectorOrigin(
                for: size,
                panelSize: floatingPanelMeasuredSize
            ),
            panelSize: floatingPanelMeasuredSize,
            availableSize: size,
            minimumVisibleEdge: Self.floatingPanelMinimumVisibleEdge
        )
    }

    private var showsFirstEdit: Bool {
        FirstEditPreference.showsTab(isOn: isFirstEditOn, isRunning: editor.firstEdit != nil)
    }

    // MARK: - Layout selection

    private func workspaceContent(for size: CGSize) -> some View {
        workLayout(for: size)
    }

    @ViewBuilder
    private func workLayout(for size: CGSize) -> some View {
        let plan = PadEditorLayoutPolicy.plan(for: size)
        ZStack(alignment: .topLeading) {
            switch plan.presentation {
            case .trailingDock:
                HStack(spacing: 0) {
                    PadToolRail(
                        selection: Binding(
                            get: { inspector.activeDomain.displayed(showsFirstEdit: showsFirstEdit) },
                            set: {
                                // The open page can also be chosen, to leave a search.
                                inspectorNavigation.clearSearch()
                                // Also the page to show after a turn to portrait.
                                inspector.selectPage(PadPanelPage(domain: $0, submode: inspector.adjustSubmode))
                            }
                        ),
                        showsFirstEdit: showsFirstEdit
                    )
                    .disabled(editor.firstEdit?.isReviewing == true)
                    Divider()
                    PadEditorCanvasView(
                        editor: editor,
                        library: library,
                        services: services,
                        canvasViewport: $workspaceState.canvasViewport,
                        size: size,
                        filmstripPhotos: filmstripPhotos,
                        filmstripCurrentPhotoID: batchCoordinator.sourcePhotoID,
                        showsFilmstrip: shouldShowFilmstrip(forWidth: size.width),
                        onSelectFilmstripPhoto: openFilmstripPhoto,
                        focusZoomTrigger: focusZoomTrigger
                    )
                    .overlay(alignment: .top) { editingTogetherBanner }
                    if !isInspectorMinimized {
                        Divider()
                        inspectorContainer(
                            presentation: .trailingDock,
                            dockWidth: plan.inspectorWidth ?? PadEditorLayoutPolicy.minimumInspectorWidth,
                            availableSize: size,
                            isRestoreTile: false
                        )
                    }
                }
            case .bottomDrawer:
                PadEditorCanvasView(
                    editor: editor,
                    library: library,
                    services: services,
                    canvasViewport: $workspaceState.canvasViewport,
                    size: size,
                    filmstripPhotos: filmstripPhotos,
                    filmstripCurrentPhotoID: batchCoordinator.sourcePhotoID,
                    showsFilmstrip: shouldShowFilmstrip(forWidth: size.width),
                    onSelectFilmstripPhoto: openFilmstripPhoto,
                    focusZoomTrigger: focusZoomTrigger
                )
                .overlay(alignment: .top) { editingTogetherBanner }
                .padding(.bottom, movablePanelCanvasInset(for: size))
                .background(Color.black, ignoresSafeAreaEdges: [])
                if !isInspectorMinimized {
                    inspectorContainer(
                        presentation: .bottomDrawer,
                        dockWidth: nil,
                        availableSize: size,
                        isRestoreTile: false
                    )
                }
            }

            if isInspectorMinimized {
                inspectorContainer(
                    presentation: plan.presentation,
                    dockWidth: plan.inspectorWidth,
                    availableSize: size,
                    isRestoreTile: true
                )
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
    }

    /// Shown the whole time the open photo's adjustments also change others.
    @ViewBuilder
    private var editingTogetherBanner: some View {
        let count = library.photosEditedTogether(with: batchCoordinator.sourcePhotoID).count
        if count > 1 {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(
                        String(format: L10n.t("Editing %d photos together"), count),
                        systemImage: "rectangle.stack"
                    )
                    .font(.callout.weight(.semibold))
                    Text(L10n.t("Crop, local adjustments, and presets change only this photo."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                Button {
                    library.clearPhotoSelection()
                } label: {
                    Text(L10n.t("Stop"))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityHint(Text(L10n.t("Clear Selection")))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(8)
        }
    }

    /// The photo ends above the movable panel, whatever page is open.
    private func movablePanelCanvasInset(for size: CGSize) -> CGFloat {
        guard !isInspectorMinimized else { return 0 }
        return PadEditorLayoutPolicy.movablePanelCanvasInset(
            for: size, panelSize: floatingPanelMeasuredSize, panelOffset: workspaceState.floatingPanelOffset
        )
    }

    /// Builds the one Inspector surface used by both adaptive presentations.
    /// The root only supplies shared state and event closures; movement,
    /// drag-dismiss, and panel chrome live in `PadEditorInspectorContainer`.
    private func inspectorContainer(
        presentation: PadInspectorPresentation,
        dockWidth: CGFloat?,
        availableSize: CGSize,
        isRestoreTile: Bool
    ) -> some View {
        PadEditorInspectorContainer(
            inspector: inspector,
            navigation: inspectorNavigation,
            editor: editor,
            presetLibrary: presetLibrary,
            library: library,
            batchCoordinator: batchCoordinator,
            isMinimized: $isInspectorMinimized,
            floatingPanelOffset: $workspaceState.floatingPanelOffset,
            availableSize: availableSize,
            floatingPanelMeasuredSize: floatingPanelMeasuredSize,
            presentation: presentation,
            dockWidth: dockWidth,
            onMeasurePanel: { measuredSize in
                floatingPanelMeasuredSize = measuredSize
                reclampFloatingPanelOffset(for: availableSize)
            },
            onCommitDrag: { translation, dragSize in
                commitMovableInspectorDrag(with: translation, in: dragSize)
            },
            onMinimize: minimizeInspector,
            onRestore: restoreInspector,
            isRestoreTile: isRestoreTile
        )
    }

    private func shouldShowFilmstrip(forWidth width: CGFloat) -> Bool {
        guard sceneWorkspaceState.isFilmstripVisible else { return false }
        return PadWorkspaceLayoutPolicy.layout(forWidth: width).showsFilmstrip
    }

    private var filmstripPhotos: [PhotoAsset] {
        guard let currentID = batchCoordinator.sourcePhotoID else { return [] }
        guard let index = library.photos.firstIndex(where: { $0.id == currentID }) else {
            return []
        }
        let start = max(0, index - 4)
        let end = min(library.photos.count, index + 5)
        return Array(library.photos[start..<end])
    }

    private var photoNeighbors: PadPhotoNeighbors? {
        let photos = library.photos
        guard let currentID = batchCoordinator.sourcePhotoID,
              let index = photos.firstIndex(where: { $0.id == currentID }) else { return nil }
        return PadPhotoNeighbors(
            previous: index > 0 ? photos[index - 1] : nil,
            next: index + 1 < photos.count ? photos[index + 1] : nil
        )
    }

    /// The library loads its list in pages while the grid scrolls. Stepping
    /// through the photos in the editor has to ask for the next one too.
    private func loadMorePhotosIfNeeded() {
        guard let currentID = batchCoordinator.sourcePhotoID,
              let index = library.photos.firstIndex(where: { $0.id == currentID }),
              index + 5 >= library.photos.count else { return }
        library.loadNextPage()
    }

    private func openFilmstripPhoto(_ photo: PhotoAsset) {
        guard photo.id != batchCoordinator.sourcePhotoID, !batchCoordinator.isSyncing else { return }
        Task {
            await batchCoordinator.waitForPendingAutomaticSync()
            guard let asset = await library.openAsset(for: photo) else { return }
            model.openLibraryAsset(asset)
        }
    }

    /// Re-clamps the stored panel offset whenever the available area or the
    /// measured content size changes, keeping the drag handle reachable after
    /// rotation, Split View, or dynamic type changes.
    private func reclampFloatingPanelOffset(for size: CGSize) {
        guard size != .zero else { return }
        workspaceState.floatingPanelOffset = PadFloatingPanelLayout.clampedOffset(
            proposedOffset: workspaceState.floatingPanelOffset,
            panelOrigin: PadEditorLayoutPolicy.movableInspectorOrigin(
                for: size,
                panelSize: floatingPanelMeasuredSize
            ),
            panelSize: floatingPanelMeasuredSize,
            availableSize: size,
            minimumVisibleEdge: Self.floatingPanelMinimumVisibleEdge
        )
    }

    // MARK: - Full-resolution export

    private func exportFullResolution() {
        guard let document = model.document, !isExporting else { return }
        let adjustments = editor.adjustments
        let chosenOptions = exportOptions
        let documentID = document.id
        let generation = UUID()
        exportGeneration = generation
        exportTask?.cancel()
        exportedURL = nil
        savedExport = []
        isSavingToPhotos = false
        isExporting = true

        exportTask = Task { [exporter, services] in
            do {
                if document.indexedPhotoID != nil {
                    _ = try await services.documentStore.loadEditState(documentID: document.id)
                }
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("LumaHarbor-Exports", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true
                )
                let request = chosenOptions.request(
                    sourceURL: document.workingURL,
                    adjustments: adjustments,
                    destinationDirectory: directory,
                    baseFilename: document.workingURL.deletingPathExtension().lastPathComponent
                )
                let outcome = try await exporter.export(request)
                guard generation == exportGeneration,
                      model.document?.id == documentID else { return }
                exportedURL = outcome.url
            } catch {
                guard generation == exportGeneration,
                      model.document?.id == documentID else { return }
                exportedURL = nil
                model.alert = SafeErrorPresentation.alert(title: L10n.t("Export failed"), for: error)
            }
            guard generation == exportGeneration else { return }
            isExporting = false
            exportTask = nil
        }
    }

    private var isExportStatusPresented: Bool {
        isExporting || exportedURL != nil
    }

    private func clearExportResult() {
        exportGeneration = UUID()
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        exportedURL = nil
        savedExport = []
        pendingExportExit = nil
        isSavingToPhotos = false
        isPresentingFileExporter = false
    }

    /// The exported file is only in a temporary folder until the user saves it.
    private func leaveExport(_ exit: PadExportExit) {
        if exportedURL != nil, savedExport.isEmpty {
            pendingExportExit = exit
        } else {
            finishExport(exit)
        }
    }

    private func finishExport(_ exit: PadExportExit) {
        clearExportResult()
        if exit == .editor { Task { await model.closeCurrentDocument() } }
    }

    private func closeEditor() {
        leaveExport(.editor)
    }

    private func saveToPhotos(_ url: URL) {
        guard !isSavingToPhotos,
              let documentID = model.document?.id,
              exportedURL == url else { return }
        let generation = exportGeneration
        isSavingToPhotos = true
        Task {
            let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard generation == exportGeneration,
                  model.document?.id == documentID,
                  exportedURL == url,
                  isSavingToPhotos else { return }
            guard authorization == .authorized || authorization == .limited else {
                model.alert = EditorAlert(
                    title: L10n.t("Photos access is needed"),
                    message: L10n.t("Allow LumaHarbor to add exported photos in Settings."),
                    nextStep: nil
                )
                isSavingToPhotos = false
                return
            }

            guard generation == exportGeneration,
                  model.document?.id == documentID,
                  exportedURL == url,
                  isSavingToPhotos else { return }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
                guard generation == exportGeneration,
                      model.document?.id == documentID,
                      exportedURL == url,
                      isSavingToPhotos else { return }
                savedExport.insert(.photos)
            } catch {
                guard generation == exportGeneration,
                      model.document?.id == documentID,
                      exportedURL == url,
                      isSavingToPhotos else { return }
                model.alert = EditorAlert(
                    title: L10n.t("Couldn't save to Photos"),
                    message: error.localizedDescription,
                    nextStep: L10n.t("Try again.")
                )
            }
            guard generation == exportGeneration,
                  model.document?.id == documentID,
                  exportedURL == url,
                  isSavingToPhotos else { return }
            isSavingToPhotos = false
        }
    }

    private func alertBody(_ alert: EditorAlert) -> String {
        [alert.message, alert.nextStep].compactMap { $0 }.joined(separator: "\n\n")
    }
}
