import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PadRootView: View {
    let services: PadAppServices
    @ObservedObject var editor: PadEditorModel
    @ObservedObject var library: PadLibraryModel
    @StateObject private var nightSky: PadNightSkyCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var isImporting = false
    @State private var filePickerPurpose = FilePickerPurpose.open
    @State private var isShowingSettings = false
    @State private var showsReadOnlySaveNotice = false

    /// Scene-scoped presentation preferences (sidebar visibility and
    /// filmstrip) -- never an adjustment, undo entry, or
    /// sidecar write. Held here, at the top of the scene, rather than inside
    /// `PadLibraryView`/`PadEditorView` themselves, so it survives the route
    /// switch between library and editor: `content` below recreates whichever
    /// of those two views isn't currently showing every time the route
    /// changes, which would otherwise reset any `@State` scoped to the
    /// discarded view.
    @State private var workspaceState = PadWorkspaceState.initial

    /// Keep copied adjustments when this window returns to the library.
    @State private var adjustmentClipboard: PadAdjustmentClipboard?

    init(services: PadAppServices, editor: PadEditorModel, library: PadLibraryModel) {
        self.services = services
        self.editor = editor
        self.library = library
        _nightSky = StateObject(wrappedValue: PadNightSkyCoordinator(services: services))
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(navigationTitle)
                // The same small title on both routes, so the photos do not
                // jump when the editor closes. The library's one sits beside
                // the button for the sources.
                .navigationBarTitleDisplayMode(.inline)
                .toolbarRole(editor.document == nil ? .editor : .automatic)
                .toolbar {
                    if editor.document == nil {
                        ToolbarItem {
                            Button(L10n.t("Open RAW…")) {
                                presentFilePicker(for: .open)
                            }
                            // A selection or restore already in flight owns
                            // `document`/`editor` until it settles; starting a
                            // second one here would just be immediately
                            // pre-empted by the editor's own generation check,
                            // so disabling this is a UX nicety, not a
                            // correctness requirement.
                            .disabled(editor.isPreparingDocument)
                        }
                        ToolbarItem {
                            Button {
                                isShowingSettings = true
                            } label: {
                                CaptionedToolbarLabel(L10n.t("Settings"), systemImage: "gearshape")
                            }
                            .frame(minWidth: 44, minHeight: 44)
                        }
                    }
                }
                .sheet(isPresented: $isShowingSettings) {
                    PadLibrarySettingsView(services: services, userDefaults: services.userDefaults)
                }
                // One importer serves both opening and relinking: SwiftUI only
                // honours the last `fileImporter` attached to the same view,
                // so a second one here would silently disable the first. It
                // sits on a background view because a picker on an ancestor
                // also disables the pickers in the views below it.
                .background {
                    Color.clear
                        .fileImporter(
                            isPresented: $isImporting,
                            allowedContentTypes: [.image, .data],
                            allowsMultipleSelection: false
                        ) { result in
                            switch result {
                            case .success(let urls):
                                guard let url = urls.first else { return }
                                switch filePickerPurpose {
                                case .open:
                                    nightSky.navigationChanged()
                                    editor.beginSelecting(url)
                                case .relink:
                                    // Verifies the file against the existing
                                    // document's fingerprint before touching
                                    // anything, rather than starting a brand new
                                    // document under a new ID.
                                    editor.beginRelinkSelection(url)
                                }
                            case .failure(let error):
                                // A plain user cancellation must stay silent; any
                                // other provider failure needs a safe, actionable
                                // alert instead of being swallowed.
                                let nsError = error as NSError
                                guard nsError.domain == NSCocoaErrorDomain, nsError.code == NSUserCancelledError else {
                                    editor.reportFileImporterFailure(error)
                                    return
                                }
                            }
                        }
                }
                .confirmationDialog(
                    L10n.t("How should LumaHarbor use this photo?"),
                    isPresented: Binding(
                        get: { editor.hasPendingSelection },
                        set: { isPresented in
                            if !isPresented { editor.cancelPendingSelection() }
                        }
                    ),
                    titleVisibility: .visible
                ) {
                    // In-place is listed first: it is the default source
                    // mode (spec §5.1).
                    Button(L10n.t("Edit in Place")) {
                        editor.beginOpeningPendingSelection(mode: .inPlace)
                    }
                    Button(L10n.t("Copy to This iPad")) {
                        editor.beginOpeningPendingSelection(mode: .appCopy)
                    }
                    Button(L10n.t("Cancel"), role: .cancel) {
                        editor.cancelPendingSelection()
                    }
                } message: {
                    Text(L10n.t("The RAW original is never modified."))
                }
        }
        .fullScreenCover(isPresented: Binding(
            get: { nightSky.isPresented }, set: { if !$0 { nightSky.close() } }
        ), onDismiss: nightSky.windowDidClose) {
            nightSkyWindow
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            nightSky.discardPreviews()
        }
        // One of several windows of the app may be closed in the middle of the work.
        .onDisappear { nightSky.close() }
        .onChange(of: library.selection) { _, _ in nightSky.navigationChanged() }
        .onChange(of: library.selectedPhotoIDs) { _, _ in nightSky.navigationChanged() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let finished = nightSky.finishedStack, !nightSky.isPresented {
                PadFinishedStackBar(
                    filename: finished.url.lastPathComponent, canAdjustSky: nightSky.canPresent && !editor.isPreparingDocument,
                    adjustSky: nightSky.adjustFinishedStack, dismiss: nightSky.dismissFinishedStack
                )
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsReadOnlySaveNotice {
                Text(L10n.t("This source is read-only. Edits are saved on this iPad."))
                    .font(.footnote)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }
        .task {
            for await _ in services.documentStore.indexedReadOnlySaveNotices {
                showsReadOnlySaveNotice = true
                try? await Task.sleep(for: .seconds(6))
                showsReadOnlySaveNotice = false
            }
        }
        .alert(item: presentedAlert) { item in
            switch item {
            case .editor(let alert), .library(let alert):
                Alert(
                    title: Text(alert.title),
                    message: Text(alertBody(alert)),
                    dismissButton: .default(Text(L10n.t("OK")))
                )
            case .sourceConfirmation(let confirmation):
                Alert(
                    title: Text(L10n.t("Add Folder")),
                    message: Text(confirmation.message),
                    primaryButton: .default(Text(L10n.t("Add as New Source"))) {
                        Task {
                            await addSource(
                                at: confirmation.url,
                                confirmAmbiguousSource: confirmation.ambiguousLibraryID
                            )
                        }
                    },
                    secondaryButton: .cancel(Text(L10n.t("Cancel")))
                )
            }
        }
        .task {
            _ = try? await services.libraryService.restoreLibraries()
            editor.performStartupSequence()
            await services.refreshAppStorageProjection()
        }
        .onChange(of: editor.document?.id) { _, id in
            nightSky.documentChanged(isOpen: id != nil)
            Task { await services.refreshAppStorageProjection() }
        }
        .onChange(of: scenePhase, initial: true) { previous, phase in
            nightSky.sceneChanged(to: phase)
            if phase == .background { editor.editor.interruptFirstEditAnalysis() }
            Task { await library.setActive(phase == .active) }
            guard phase != .active else { return }
            // Going from inactive to background only needs a save for a new
            // edit. Retrying a failed save here would repeat its alert.
            guard previous == .active || editor.editor.saveState == .pending else { return }
            saveBeforeSuspension()
        }
    }

    private enum FilePickerPurpose {
        case open
        case relink
    }

    private func presentFilePicker(for purpose: FilePickerPurpose) {
        filePickerPurpose = purpose
        isImporting = true
    }

    private enum PresentedAlert: Identifiable {
        case editor(EditorAlert)
        case library(EditorAlert)
        case sourceConfirmation(LibrarySourceAddConfirmation)

        var id: UUID {
            switch self {
            case .editor(let alert), .library(let alert): alert.id
            case .sourceConfirmation(let confirmation): confirmation.id
            }
        }
    }

    // Keep one alert presenter across both routes so the editor's presenter
    // cannot obscure a library result after the folder picker closes.
    private var presentedAlert: Binding<PresentedAlert?> {
        let alert = library.sourceAddConfirmation.map(PresentedAlert.sourceConfirmation)
            ?? library.alert.map(PresentedAlert.library)
            ?? editor.alert.map(PresentedAlert.editor)

        return Binding(get: { alert }, set: { next in
            guard next == nil, let alert else { return }
            // Dismiss only the alert consumed by this presentation.
            switch alert {
            case .editor(let shown):
                if editor.alert?.id == shown.id { editor.alert = nil }
            case .library(let shown):
                if library.alert?.id == shown.id { library.alert = nil }
            case .sourceConfirmation(let shown):
                if library.sourceAddConfirmation?.id == shown.id { library.sourceAddConfirmation = nil }
            }
        })
    }

    private func addSource(at url: URL, confirmAmbiguousSource: LibraryID? = nil) async {
        let scope = ScopedFolderAccess(url: url, startAccessing: true)
        defer { scope.stop() }

        let idsBefore = Set(library.sources.map(\.id))
        await library.addSource(at: url, sourceKind: .externalFolder,
                                confirmAmbiguousSource: confirmAmbiguousSource)
        if let newSource = library.sources.first(where: { !idsBefore.contains($0.id) }) {
            library.scanSource(newSource.id)
        }
    }

    /// Asks for background time so the write can finish if the app is
    /// suspended straight away.
    private func saveBeforeSuspension() {
        guard editor.editor.hasPendingWrites else { return }
        let application = UIApplication.shared
        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        let endBackgroundTask = { @MainActor in
            guard backgroundTask != .invalid else { return }
            application.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        backgroundTask = application.beginBackgroundTask(withName: "Save edits") {
            MainActor.assumeIsolated { endBackgroundTask() }
        }
        Task { @MainActor in
            await editor.saveBeforeSuspension()
            endBackgroundTask()
        }
    }

    /// The name of the open photo, or of the place whose photos the library shows.
    private var navigationTitle: String {
        if let document = editor.document {
            return document.workingURL.deletingPathExtension().lastPathComponent
        }
        switch library.selection {
        case .smart(.recentlyEdited): return L10n.t("Recently Edited")
        case .smart(.appStorage): return L10n.t("App Copies")
        case .smart: return L10n.t("All Photos")
        case .source(let id), .folder(let id, _):
            return library.sources.first { $0.id == id }?.displayName ?? L10n.t("Library")
        }
    }

    @ViewBuilder
    private var content: some View {
        if editor.document != nil {
            PadEditorView(
                model: editor,
                exporter: services.exporter,
                presetLibrary: services.presetLibrary,
                library: library,
                services: services,
                nightSky: nightSky,
                sceneWorkspaceState: $workspaceState,
                adjustmentClipboard: $adjustmentClipboard
            )
            // Keep the old editor visible while flushing it, without allowing
            // a gesture or action to change it during the document handoff.
            .disabled(editor.isPreparingDocument)
            .allowsHitTesting(!editor.isPreparingDocument)
        } else if editor.pendingRelink != nil {
            // No "Cancel" here, deliberately: this prompt is the only way
            // back to this specific document, and dismissing the file
            // picker it opens (handled below) already leaves it exactly as
            // it was, ready to try again. Opening a different photo from
            // the toolbar above works too, and is what supersedes this
            // prompt if the user doesn't want to deal with it right now.
            ContentUnavailableView {
                Label(L10n.t("Couldn't reopen your last photo"), systemImage: "questionmark.folder")
            } description: {
                Text(L10n.t("LumaHarbor no longer has access to this file."))
            } actions: {
                Button(L10n.t("Choose the file again from Files.")) {
                    presentFilePicker(for: .relink)
                }
            }
        } else if editor.isPreparingDocument {
            ProgressView(L10n.t("Opening photo…"))
        } else {
            PadLibraryView(
                library: library,
                editor: editor,
                services: services,
                nightSky: nightSky,
                onAddSource: { await addSource(at: $0) },
                workspaceState: $workspaceState
            )
        }
    }

    @ViewBuilder
    private var nightSkyWindow: some View {
        switch nightSky.window {
        case .stack(let session):
            PadStarStackWindow(coordinator: nightSky, session: session, services: services).id(session.id)
        case .sky(let session):
            skyWindow(for: session).id(session.id)
        case nil: EmptyView()
        }
    }

    private func skyWindow(for session: SkyColorSession) -> TouchSkyColorWindow {
        let restore: (() -> Void)?
        if nightSky.previewsDiscarded, !nightSky.isWriting {
            restore = { nightSky.restorePreviews() }
        } else {
            restore = nil
        }
        return TouchSkyColorWindow(
            session: session, save: { nightSky.saveSky(session) }, close: { nightSky.close() },
            restorePreviews: restore, notice: nightSky.notice, isWriting: nightSky.isWriting
        )
    }

    private func alertBody(_ alert: EditorAlert) -> String {
        [alert.message, alert.nextStep].compactMap { $0 }.joined(separator: "\n\n")
    }
}
