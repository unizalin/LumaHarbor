import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI
import UniformTypeIdentifiers

/// The library's source/scope picker (Task 6): every smart scope (`.all`,
/// `.recentlyEdited`, `.appStorage`) plus every known source, bound
/// directly to `PadLibraryModel.selection`. Shown as a permanently visible
/// column at regular width and presented from a toolbar button at compact
/// width — see `PadLibraryView` for which.
///
/// Per-source scan progress display is deliberately not part of this task —
/// that belongs with Task 7's own grid work. Task 8 adds the other
/// per-source lifecycle commands (remove/reconnect/rescan), every one of
/// them calling straight into `library` (an `EditorCore.LibraryBrowserSession`)
/// rather than any filesystem API of this view's own: removal goes through
/// `LibraryBrowserSession.removeSource(_:)` → `PhotoLibraryService.removeLibrary(id:)`,
/// reconnecting re-verifies the folder's identity in the service
/// (`relinkSource(_:to:)` → `PhotoLibraryService.relink(libraryID:to:)`), and
/// rescanning reuses the exact same bounded scan (`scanSource(_:)`) the
/// "just added" sweep already used.
struct PadLibrarySidebar: View {
    @ObservedObject var library: PadLibraryModel
    let onAddSource: () -> Void
    let onBringOverLightroomEdits: (LibraryFolder) -> Void
    /// Whether this instance mounts its own operation-state overlay. Both
    /// call sites share `library.operationState` as their single data
    /// source (Codex review P1 fix) -- this flag only controls *where*
    /// that state gets rendered, never a second state source of its own.
    /// `PadLibraryView` passes `false` at regular width, where this view
    /// and the grid are mounted side by side under `PadLibraryView`'s own
    /// global overlay; it passes `true` for the compact-width `.sheet`
    /// presentation, which sits visually *above* that global overlay and
    /// would otherwise hide a remove in progress, or a reconnect if the user
    /// reopens the sheet while it runs (spec §5.2/§5.3).
    let showsOperationOverlay: Bool
    /// Runs work whose result may need the root view's alert. A sheet hides
    /// that alert, so the sheet presentation closes itself first.
    var onSelectLocation: () -> Void = {}
    let performAfterClosing: (@escaping @MainActor () -> Void) -> Void
    /// Closes the window around the sidebar. Nil for the fixed column.
    var closeWindow: (() -> Void)?
    /// The source a remove confirmation is currently pending for. Non-nil
    /// drives `.confirmationDialog` below; set back to `nil` on every path
    /// out (confirm, cancel, or the dialog's own dismiss).
    @State private var pendingRemoval: LibraryFolder?
    /// The source a folder picker was opened to reconnect. Kept apart from
    /// `isPickingRelinkFolder`: SwiftUI resets `isPresented` before it calls
    /// `onCompletion`, so a target tied to it would already be gone.
    @State private var relinkTarget: LibraryFolder?
    @State private var isPickingRelinkFolder = false

    var body: some View {
        List {
            Section {
                smartScopeRow(L10n.t("All Photos"), scope: .all, systemImage: "photo.on.rectangle")
                smartScopeRow(L10n.t("Recently Edited"), scope: .recentlyEdited, systemImage: "clock")
                smartScopeRow(L10n.t("App Copies"), scope: .appStorage, systemImage: "square.and.arrow.down.on.square")
            } header: {
                // The window has this name as its title.
                if closeWindow == nil { sectionTitle(L10n.t("Library")) }
            }

            Section {
                if library.sources.isEmpty {
                    Text(L10n.t("No sources yet"))
                        .foregroundStyle(.secondary)
                        .sidebarRow(isSelected: false)
                } else {
                    ForEach(library.sources) { source in
                        HStack(spacing: 0) {
                            sourceRow(source)
                            Menu { sourceContextMenuItems(for: source) } label: {
                                Image(systemName: "ellipsis")
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Text(L10n.t("More Actions for This Folder")))
                        }
                            .sidebarRow(isSelected: library.selection == .source(source.id))
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    pendingRemoval = source
                                } label: {
                                    Label(L10n.t("Remove from LumaHarbor"), systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                sourceContextMenuItems(for: source)
                            }
                    }
                }
            } header: {
                sectionTitle(L10n.t("Sources"))
            } footer: {
                LibraryUpdateLabel(updateStatus)
            }
        }
        .listStyle(.sidebar)
        .contentMargins(.top, closeWindow == nil ? nil : 8, for: .scrollContent)
        .overlay {
            if showsOperationOverlay, let overlay = operationOverlayContent {
                PadLibraryProgressOverlay(
                    title: overlay.title,
                    message: overlay.message
                )
            }
        }
        .toolbar {
            if closeWindow == nil {
                ToolbarItem {
                    Button(action: onAddSource) {
                        CaptionedToolbarLabel(L10n.t("Add Source"), caption: L10n.t("Add"), systemImage: "plus")
                    }
                    .frame(minWidth: 44, minHeight: 44)
                }
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onAddSource) {
                        // A bar shows only the icon of a label.
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                            Text(L10n.t("Add"))
                        }
                    }
                    .accessibilityLabel(Text(L10n.t("Add Source")))
                }
            }
        }
        .fileImporter(
            isPresented: $isPickingRelinkFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            guard let target = relinkTarget else { return }
            relinkTarget = nil
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                // Take access before the sheet closes and hold it until the
                // service has checked the folder and stored its own grant.
                let scope = ScopedFolderAccess(url: url, startAccessing: true)
                performAfterClosing {
                    Task {
                        defer { scope.stop() }
                        await library.relinkSource(target.id, to: url)
                    }
                }
            case .failure(let error):
                let nsError = error as NSError
                guard nsError.domain == NSCocoaErrorDomain, nsError.code == NSUserCancelledError else {
                    performAfterClosing {
                        library.alert = EditorAlert(
                            title: L10n.t("Couldn't reconnect this source"),
                            message: L10n.t("Couldn't read the file."),
                            nextStep: nil
                        )
                    }
                    return
                }
            }
        }
        .confirmationDialog(
            L10n.t("Remove this source?"),
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { isPresented in if !isPresented { pendingRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { source in
            Button(L10n.t("Remove from LumaHarbor"), role: .destructive) {
                pendingRemoval = nil
                Task {
                    await library.removeSource(source.id)
                }
            }
            Button(L10n.t("Cancel"), role: .cancel) {
                pendingRemoval = nil
            }
        } message: { _ in
            Text(L10n.t("RAW files and sidecars stay exactly where they are."))
        }
    }

    /// Mirrors `PadLibraryView.activeLibraryOverlay`'s non-idle cases,
    /// driven by the same `library.operationState` -- this view only needs
    /// its own copy of *where* to render that state while presented as a
    /// compact-width sheet (see `showsOperationOverlay` above), not a
    /// second idea of what it means. `.idle` always returns `nil` here: the
    /// `sourceProgress`-driven scanning fallback for an operationState-less
    /// scan stays `PadLibraryView`'s own responsibility, since every
    /// production path that starts a scan (`scanSource(_:)`) already sets
    /// `operationState` to `.scanningSource` itself.
    private var operationOverlayContent: (title: String, message: String)? {
        switch library.operationState {
        case .addingSource:
            return (
                L10n.t("Adding source…"),
                L10n.t("LumaHarbor is registering this folder without moving or changing your RAW files.")
            )
        case .scanningSource:
            return (
                L10n.t("Scanning source…"),
                L10n.t("Refreshing the library index without changing your RAW files.")
            )
        case .reconnectingSource:
            return (
                L10n.t("Reconnecting source…"),
                L10n.t("Checking this folder matches the original source.")
            )
        case .removingSource:
            return (
                L10n.t("Removing source…"),
                L10n.t("RAW files and sidecars stay exactly where they are.")
            )
        case .idle:
            return nil
        }
    }

    @ViewBuilder
    private func sourceContextMenuItems(for source: LibraryFolder) -> some View {
        Button {
            library.scanSource(source.id)
        } label: {
            Label(L10n.t("Rescan"), systemImage: "arrow.clockwise")
        }
        if source.isWritable {
            Button {
                performAfterClosing { onBringOverLightroomEdits(source) }
            } label: {
                Label(L10n.t("Bring Over Lightroom Edits…"), systemImage: "square.and.arrow.down")
            }
        }
        if needsReconnection(source) {
            Button {
                relinkTarget = source
                isPickingRelinkFolder = true
            } label: {
                Label(L10n.t("Reconnect…"), systemImage: "arrow.triangle.2.circlepath")
            }
        }
        Button(role: .destructive) {
            pendingRemoval = source
        } label: {
            Label(L10n.t("Remove from LumaHarbor"), systemImage: "trash")
        }
    }

    private func needsReconnection(_ source: LibraryFolder) -> Bool {
        switch source.connectionState {
        case .offline, .needsAuthorization: return true
        case .ready, .readOnly: return false
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        // One long word, as in German, would break in the middle.
        Text(title).panelTitle(.subgroup).textCase(nil).lineLimit(1).minimumScaleFactor(0.6)
    }

    /// Shows the photos of a place. The window is in their way, so it closes.
    private func show(_ selection: LibrarySelection) {
        onSelectLocation()
        library.select(selection)
        closeWindow?()
    }

    private func smartScopeRow(_ title: String, scope: LibraryScope, systemImage: String) -> some View {
        let selection = LibrarySelection.smart(scope)
        return Button {
            show(selection)
        } label: {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(library.selection == selection ? .isSelected : [])
        .sidebarRow(isSelected: library.selection == selection)
    }

    private func sourceRow(_ source: LibraryFolder) -> some View {
        let selection = LibrarySelection.source(source.id)
        return Button {
            show(selection)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    sourceNameLabel(source)
                    Spacer(minLength: 8)
                    sourceStatusLabel(source)
                    NewPhotoCount(newCount(of: source))
                }

                VStack(alignment: .leading, spacing: 2) {
                    sourceNameLabel(source)
                    HStack {
                        sourceStatusLabel(source)
                        NewPhotoCount(newCount(of: source))
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityLabel(for: source)))
        .accessibilityAddTraits(library.selection == selection ? .isSelected : [])
    }

    private func newCount(of source: LibraryFolder) -> Int { library.updater.newPhotos[source.id]?.count ?? 0 }

    /// Of the source on screen, or of all of them.
    private var updateStatus: LibraryUpdater.Status? {
        switch library.selection {
        case .source(let id), .folder(let id, _): return library.updater.status[id]
        case .smart:
            let all = library.sources.compactMap { library.updater.status[$0.id] }
            return [.updating, .updated, .upToDate].first(where: all.contains)
        }
    }

    private func sourceNameLabel(_ source: LibraryFolder) -> some View {
        Label(source.displayName, systemImage: sourceIcon(for: source))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
    }

    @ViewBuilder
    private func sourceStatusLabel(_ source: LibraryFolder) -> some View {
        if let message = statusMessage(for: source) {
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func sourceIcon(for source: LibraryFolder) -> String {
        switch source.connectionState {
        case .ready, .readOnly: return "externaldrive"
        case .offline: return "externaldrive.badge.xmark"
        case .needsAuthorization: return "lock"
        }
    }

    private func statusMessage(for source: LibraryFolder) -> String? {
        if let progress = library.sourceProgress[source.id] {
            switch progress.phase {
            case .scanning: return L10n.t("Scanning…")
            case .failed:
                // A scan that already indexed or individually failed some
                // photos left usable, partial results behind -- distinct
                // from a scan that never got anywhere, which the sidebar
                // must not soften into the same "partial" wording.
                return progress.indexedCount > 0 || progress.failedCount > 0
                    ? L10n.t("Partial issue")
                    : L10n.t("Scan problem")
            case .finished: break
            }
        }
        switch source.connectionState {
        case .ready: return nil
        case .readOnly: return L10n.t("Read-only")
        case .offline: return L10n.t("Offline")
        case .needsAuthorization: return L10n.t("Needs Access")
        }
    }

    private func newCountMessage(for source: LibraryFolder) -> String? {
        let count = newCount(of: source)
        return count > 0 ? NewPhotosBanner.title(count) : nil
    }

    private func accessibilityLabel(for source: LibraryFolder) -> String {
        [source.displayName, statusMessage(for: source), newCountMessage(for: source)].compactMap { $0 }.joined(separator: ", ")
    }
}

private extension View {
    /// A row is 52 points high, as in the windows, and all its corners are round.
    func sidebarRow(isSelected: Bool) -> some View {
        panelSettingFont()
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
            )
    }
}
