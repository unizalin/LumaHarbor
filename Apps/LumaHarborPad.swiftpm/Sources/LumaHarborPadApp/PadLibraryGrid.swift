import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

/// The persisted grid-density preference (Task 7 Step 3): how wide each
/// thumbnail cell targets. A pure rendering choice with no state anything
/// outside this view needs to read or react to, so it's stored directly
/// via `@AppStorage` rather than threaded through `LibraryBrowserSession`
/// -- unlike `PadThumbnailCacheBudget`, which `PadAppServices` itself
/// needs at launch to size the disk cache.
enum PadLibraryGridDensity: String, CaseIterable, Identifiable {
    case small, medium, large

    var id: String { rawValue }

    /// Kept well above the 44 pt minimum hit-target constraint even at
    /// `.small`, since a cell's own tappable area is its thumbnail size.
    var minimumCellWidth: CGFloat {
        switch self {
        case .small: return 100
        case .medium: return 150
        case .large: return 220
        }
    }

    var displayName: String {
        switch self {
        case .small: return L10n.t("Small")
        case .medium: return L10n.t("Medium")
        case .large: return L10n.t("Large")
        }
    }
}

/// The paged thumbnail grid (Task 7): owns its own load-state switch (so
/// its toolbar and search field stay mounted across every `loadState`,
/// including the ~250 ms window between a keystroke and the debounced
/// fetch actually landing), search/sort/grid-density controls in the
/// toolbar, `LazyVGrid` content keyed by `PhotoAsset`'s own stable
/// `PhotoID`-backed `Identifiable` conformance, and a near-end prefetch
/// trigger over `LibraryBrowserSession.loadNextPage()` -- which already
/// deduplicates concurrent/duplicate calls on its own (see its doc
/// comment), so firing this from more than one cell's `onAppear` near the
/// end of the list is always safe.
struct PadLibraryGrid: View {
    @ObservedObject var library: PadLibraryModel
    let editor: PadEditorModel
    let services: PadAppServices
    let onAddSource: () -> Void
    @ObservedObject var batchCoordinator: PadBatchAdjustmentCoordinator
    @ObservedObject var nightSky: PadNightSkyCoordinator

    @AppStorage("PadLibraryGridDensity") private var densityRawValue = PadLibraryGridDensity.medium.rawValue
    @State private var openingPhotoID: PhotoID?
    @State private var isSelectMode = false
    @State private var isShowingFilters = false
    @State private var isShowingBatchKeywords = false
    @State private var isShowingSyncSettings = false
    @State private var batchExportSelection: PadBatchExportSelection?
    @State private var comparisonSelection: PhotoComparisonSelection?
    @State private var burstPicker: PhotoBurstPicker?
    @AppStorage("GroupBursts") private var groupsBursts = true
    @AppStorage(EditedThumbnails.settingKey) private var showsEditedThumbnails = true
    @State private var skyColorCandidate: (PhotoID, URL)?
    @State private var offWindowColorLabelPhotos: [PhotoID: PhotoAsset] = [:]
    @State private var batchKeywordsText = ""
    @State private var replacesBatchKeywords = false
    @State private var batchMessage: String?

    /// How close to the end of `library.photos` a visible cell must be
    /// before it triggers `loadNextPage()` -- the brief's "last 20 visible
    /// items" prefetch threshold, exactly.
    private static let prefetchThreshold = 20
    private static let minimumOpeningProgressDuration: Duration = .milliseconds(450)

    private var density: PadLibraryGridDensity {
        PadLibraryGridDensity(rawValue: densityRawValue) ?? .medium
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: density.minimumCellWidth, maximum: density.minimumCellWidth + 80), spacing: 16)]
    }

    private var searchBinding: Binding<String> {
        Binding(get: { library.searchText }, set: { library.updateSearchText($0) })
    }

    var body: some View {
        let missingIDs = library.selectedPhotoIDs.subtracting(library.photos.lazy.map(\.id))
        innerContent
            .safeAreaInset(edge: .top, spacing: 0) {
                // The page without photos names the filters itself.
                if library.currentQuery.hasFilters, !isShowingEmptyState {
                    ActiveLibraryFilterBar(library: library)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                let count = library.newPhotoCount
                if count > 0 {
                    NewPhotosBanner(
                        count: count,
                        showsOnlyNew: Binding(
                            get: { library.showsOnlyNewPhotos }, set: { library.setShowsOnlyNewPhotos($0) }
                        ),
                        dismiss: library.dismissNewPhotos
                    )
                }
            }
            .searchable(text: searchBinding, prompt: Text(L10n.t("Search by filename")))
            // The selection survives a visit to the editor. Show it again.
            .onAppear { if !library.selectedPhotoIDs.isEmpty { isSelectMode = true } }
            .task(id: missingIDs) {
                await loadOffWindowColorLabels(for: missingIDs)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if isSelectMode { library.clearPhotoSelection() }
                        isSelectMode.toggle()
                    } label: {
                        CaptionedToolbarLabel(
                            L10n.t(isSelectMode ? "Done" : "Select"),
                            systemImage: isSelectMode ? "checkmark" : "checkmark.circle"
                        )
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityHint(Text(L10n.t("Select photos for batch actions")))
                }
                ToolbarItem(placement: .primaryAction) { filterMenu }
                ToolbarItem(placement: .primaryAction) { burstToggle }
                ToolbarItem(placement: .primaryAction) { sortMenu }
                ToolbarItem(placement: .primaryAction) { densityMenu }
            }
            .overlay {
                if openingPhotoID != nil {
                    PadLibraryProgressOverlay(
                        title: L10n.t("Preparing photo…"),
                        message: L10n.t("Checking file access before opening the editor.")
                    )
                }
            }
            .animation(.easeInOut(duration: 0.2), value: openingPhotoID)
            .fullScreenCover(item: $comparisonSelection) { selection in
                PhotoComparisonView(
                    selection: selection, load: services.loadComparisonPreview(for:targetPixelDimension:),
                    setRating: batchCoordinator.ratePhoto(_:for:),
                    setLabel: saveColorLabel(_:for:)
                )
                .interactiveDismissDisabled()
            }
            .fullScreenCover(item: $burstPicker) { picker in
                PhotoBurstPickView(
                    picker: picker, grouping: services.burstGrouping, knowsAllPhotos: library.holdsWholeResult,
                    load: services.loadComparisonPreview(for:targetPixelDimension:),
                    loadThumbnail: services.loadThumbnailData(for:),
                    loadFaceCheck: services.loadFaceCheck(for:),
                    edit: { photo in Task { await open(photo) } }
                )
                .interactiveDismissDisabled()
            }
            // Not earlier, so that a photo is still there when its flag is undone.
            .onChange(of: burstPicker == nil) { _, isClosed in
                if isClosed { library.removePhotosHiddenByFlagFilter() }
            }
            .task(id: selectedStackCheck) {
                skyColorCandidate = nil
                guard let photo = singleSelectedStack, cellContext(for: photo).isOnline,
                      let url = await services.thumbnailSourceURL(for: photo),
                      await services.canAdjustSky(photo.metadata.stackedPhotoCount, at: url),
                      !Task.isCancelled, library.selectedPhotoIDs == [photo.id] else { return }
                skyColorCandidate = (photo.id, url)
            }
            .onChange(of: groupsBursts, initial: true) { _, isOn in services.burstGrouping.isEnabled = isOn }
            .sheet(isPresented: $isShowingFilters) {
                PadLibraryFilterSheet(library: library)
            }
            .sheet(isPresented: $isShowingSyncSettings) {
                syncSettingsSheet
            }
            .sheet(item: $batchExportSelection) { selection in
                PadBatchExportSheet(
                    photoIDs: selection.photoIDs,
                    exporter: PadBatchExporter(
                        exporter: services.exporter, library: services.libraryService, documents: services.documentStore
                    ),
                    batchCoordinator: batchCoordinator
                )
            }
            .sheet(isPresented: $isShowingBatchKeywords) {
                batchKeywordsWindow
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !library.selectedPhotoIDs.isEmpty {
                    selectionBar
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
    }

    private var isShowingEmptyState: Bool { library.loadState == .loaded && library.photos.isEmpty }

    @ViewBuilder
    private var innerContent: some View {
        switch library.loadState {
        case .idle, .loadingFirstPage:
            ProgressView(L10n.t("Reading files…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let alert):
            ContentUnavailableView {
                Label(alert.title, systemImage: "exclamationmark.triangle")
            } description: {
                Text(alertBody(alert))
            }
        case .loaded, .loadingNextPage:
            if !library.photos.isEmpty {
                gridScrollView
            } else if isShowingEmptyState {
                if isFirstRun { firstRun } else { emptyState }
            } else {
                // The flag filter hid every loaded photo; more are on their way.
                ProgressView(L10n.t("Loading more photos…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// Which empty-grid copy to show, chosen from `library.selection`'s own
    /// source first -- after the search text and the filters, a specific
    /// source's `offline`/`needsAuthorization` state wins over every other
    /// reason the grid could be empty.
    /// `.smart` (`.all`/`.recentlyEdited`/`.appStorage`) never resolves to a
    /// source here, so an aggregate scope spanning sources in different
    /// states never gets misattributed to just one of them; it falls
    /// through to the generic "no supported RAW" copy instead.
    private var emptyStateContent: (title: String, description: String, systemImage: String) {
        if !library.searchText.isEmpty {
            return (
                L10n.t("No photos match this search"),
                library.currentQuery.hasFilters
                    ? L10n.t("Try a different filename, or clear the search or the filters.")
                    : L10n.t("Try a different filename, or clear the search to see all photos."),
                "magnifyingglass"
            )
        }
        if library.currentQuery.hasFilters {
            return (
                L10n.t("No photos match these filters"),
                String(
                    format: L10n.t("Current filters: %@"),
                    library.activeFilters.map(\.title).joined(separator: L10n.t(", "))
                ),
                "line.3.horizontal.decrease.circle"
            )
        }
        if let folder = selectedFolder {
            switch folder.connectionState {
            case .offline:
                return (
                    L10n.t("This source is offline"),
                    L10n.t("Connect the drive again, or make the Files location available, then reconnect the source."),
                    "externaldrive.badge.xmark"
                )
            case .needsAuthorization:
                return (
                    L10n.t("This source needs access"),
                    L10n.t("Choose the original folder again so Rinascura can verify it is the same source."),
                    "lock"
                )
            case .ready, .readOnly:
                return (
                    L10n.t("No supported RAW files found"),
                    L10n.t("This source doesn't contain any RAW files Rinascura can open yet."),
                    "photo.on.rectangle.angled"
                )
            }
        }
        return (
            L10n.t("No supported RAW files found"),
            L10n.t("None of your sources currently contain RAW files Rinascura can open."),
            "photo.on.rectangle.angled"
        )
    }

    /// The source `library.selection` currently points at -- `.source` and
    /// `.folder` both resolve to their owning source; every `.smart` scope
    /// is `nil` here, since it draws from more than one source at once.
    private var selectedFolder: LibraryFolder? {
        switch library.selection {
        case .source(let id): return library.folder(for: id)
        case .folder(let id, _): return library.folder(for: id)
        case .smart: return nil
        }
    }

    /// No source was added yet, and nothing else explains the empty grid.
    private var isFirstRun: Bool {
        library.sources.isEmpty && library.searchText.isEmpty && !library.currentQuery.hasFilters
    }

    private var firstRun: some View {
        BrandFirstRun(message: [
            L10n.t("Add a folder to start browsing RAW files"),
            L10n.t("Rinascura only reads RAW files in that folder — it never moves, overwrites, or deletes them."),
        ].joined(separator: "\n")) {
            Button(action: onAddSource) {
                Text(L10n.t("Add Source")).frame(minWidth: 120, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var emptyState: some View {
        let content = emptyStateContent
        return ContentUnavailableView {
            Label(content.title, systemImage: content.systemImage)
        } description: {
            Text(content.description)
        } actions: {
            if library.currentQuery.hasFilters {
                Button(L10n.t("Clear Filters")) { library.clearCatalogFilters() }
                    .buttonStyle(PanelButtonStyle())
                    .frame(maxWidth: 200)
            }
        }
    }

    /// Editor-return restoration (Task 7 Step 1's "editor return restores
    /// by `PhotoID`"): `ScrollViewReader` lets `scrollToAnchorIfNeeded(_:proxy:)`
    /// actually land the grid on `library.pendingScrollAnchor` once
    /// `library.restoreGridPosition()` has loaded the page containing it --
    /// `ForEach`'s own `PhotoID`-based `Identifiable` conformance is what
    /// `proxy.scrollTo` resolves against, so no extra `.id()` modifier is
    /// needed on each cell (Codex pre-landing review, Task 7 round: the
    /// session-side restoration query was already correct, but nothing
    /// here ever consumed it to actually scroll the view).
    private var gridScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if library.holdsWholeResult {
                    PhotoBurstSummary(grouping: services.burstGrouping, photoCount: library.photos.count)
                        .padding([.horizontal, .top], 16)
                }
                LazyVGrid(columns: columns, spacing: 16) {
                    PadLibraryTiles(grouping: services.burstGrouping, cell: cell(for:))
                }
                .padding(16)

                if library.loadState == .loadingNextPage {
                    ProgressView(L10n.t("Loading more photos…"))
                        .padding()
                }
            }
            .onAppear {
                scrollToAnchorIfNeeded(photos: library.photos, proxy: proxy)
            }
            .onChange(of: library.photos) { _, photos in
                scrollToAnchorIfNeeded(photos: photos, proxy: proxy)
            }
        }
    }

    /// Scrolls to `library.pendingScrollAnchor` only once it's actually
    /// present in `photos` -- never a blind/empty scroll while the anchor's
    /// page is still loading -- and immediately acknowledges it so a later,
    /// unrelated `photos` change (paging further) never re-triggers the
    /// same scroll.
    private func scrollToAnchorIfNeeded(photos: [PhotoAsset], proxy: ScrollViewProxy) {
        guard let anchor = library.pendingScrollAnchor,
              photos.contains(where: { $0.id == anchor }) else { return }
        proxy.scrollTo(services.burstGrouping.tileID(showing: anchor) ?? anchor, anchor: .center)
        library.acknowledgeScrollToAnchor()
    }

    @ViewBuilder
    private func cell(for tile: PhotoGridTile) -> some View {
        Group {
            switch tile {
            case .photo(let photo, let burst): cell(for: photo, in: burst)
            case .burst(let burst): cell(for: burst)
            }
        }
        .onAppear {
            services.burstGrouping.rowAppeared(tile.id)
            loadMoreIfNeeded(for: tile)
        }
        // Later pages can join the last burst without adding a cell.
        .onChange(of: tile.photos.count) { loadMoreIfNeeded(for: tile) }
    }

    private func loadMoreIfNeeded(for tile: PhotoGridTile) {
        let ids = Set(tile.photos.map(\.id))
        if library.photos.suffix(Self.prefetchThreshold).contains(where: { ids.contains($0.id) }) {
            library.loadNextPage()
        }
    }

    private func cell(for burst: PhotoBurst) -> some View {
        let context = cellContext(for: burst.cover)
        return PadThumbnailCell(
            photo: burst.cover,
            isBatchSelected: library.selectedPhotoIDs.isSuperset(of: burst.photos.map(\.id)),
            isSelectionMode: isSelectMode,
            isOnline: context.isOnline,
            sourceDisplayName: context.displayName,
            sourceStatusMessage: context.statusMessage,
            provider: services.thumbnailProvider,
            saves: library.saveCounts,
            closedBurst: burst,
            showsBurstButton: true,
            isNew: burst.photos.contains(where: library.updater.isNew),
            resolveSourceURL: { photo in await services.thumbnailSourceURL(for: photo) }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelectMode {
                toggleSelection(of: burst)
            } else {
                pickFromBurst(burst)
            }
        }
        .overlay(alignment: .topTrailing) { burstButton(burst, isOpen: false) }
    }

    private func burstButton(_ burst: PhotoBurst, isOpen: Bool) -> some View {
        PhotoBurstCountButton(burst: burst, isOpen: isOpen) { services.burstGrouping.setExpanded(!isOpen, burst) }
            .padding(4)
    }

    private func toggleSelection(of burst: PhotoBurst) {
        let ids = burst.photos.map(\.id)
        let selectsAll = !library.selectedPhotoIDs.isSuperset(of: ids)
        for id in ids where library.selectedPhotoIDs.contains(id) != selectsAll { library.togglePhotoSelection(id) }
    }

    private func pickFromBurst(_ burst: PhotoBurst, startingAt photoID: PhotoID? = nil) {
        burstPicker = PhotoBurstPicker(
            burst: burst, startingAt: photoID, bursts: services.burstGrouping.bursts, save: saveFlags
        )
    }

    private func saveFlags(_ changes: [PhotoBurstPicker.Change]) async -> Set<PhotoID> {
        var failed: Set<PhotoID> = []
        for change in changes {
            do {
                try await services.libraryService.setFlag(change.flag, for: change.photo)
                library.updatePhotoCuration(photoID: change.photo.id, flag: change.flag)
            } catch {
                failed.insert(change.photo.id)
            }
        }
        if burstPicker == nil { library.removePhotosHiddenByFlagFilter() }
        return failed
    }

    @ViewBuilder
    private func cell(for photo: PhotoAsset, in burst: PhotoBurst?) -> some View {
        let context = cellContext(for: photo)
        let isBatchSelected = library.selectedPhotoIDs.contains(photo.id)
        PadThumbnailCell(
            photo: photo,
            isBatchSelected: isBatchSelected,
            isSelectionMode: isSelectMode,
            isOnline: context.isOnline,
            sourceDisplayName: context.displayName,
            sourceStatusMessage: context.statusMessage,
            provider: services.thumbnailProvider,
            saves: library.saveCounts,
            isInOpenBurst: burst != nil,
            showsBurstButton: burst?.id == photo.id,
            isNew: library.updater.isNew(photo),
            resolveSourceURL: { photo in await services.thumbnailSourceURL(for: photo) }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelectMode {
                nightSky.navigationChanged()
                library.togglePhotoSelection(photo.id)
            } else if let burst {
                pickFromBurst(burst, startingAt: photo.id)
            } else {
                Task { await open(photo) }
            }
        }
        .contextMenu {
            PhotoColorLabelMenu(current: photo.colorLabel) { label in
                applyColorLabel(label, to: [photo.id])
            }
        }
        .overlay(alignment: .topTrailing) {
            if let burst, burst.id == photo.id { burstButton(burst, isOpen: true) }
        }
    }

    /// Resolves `photo` through `library` (Task 5's gating for offline /
    /// needs-authorization sources) and, only once that succeeds, hands the
    /// result to `editor` -- this is what actually drives `PadRootView`'s
    /// route switch to `PadEditorView`.
    private func open(_ photo: PhotoAsset) async {
        guard !batchCoordinator.isSyncing else { return }
        nightSky.navigationChanged()
        openingPhotoID = photo.id
        await batchCoordinator.waitForPendingAutomaticSync()
        async let minimumVisibleDelay: Void = sleepForMinimumOpeningProgressDuration()
        let asset = await library.openAsset(for: photo)
        await minimumVisibleDelay
        openingPhotoID = nil
        guard let asset else { return }
        editor.openLibraryAsset(asset)
    }

    private func sleepForMinimumOpeningProgressDuration() async {
        try? await Task.sleep(for: Self.minimumOpeningProgressDuration)
    }

    /// A photo's cell needs its *source's* connection state, not just its
    /// own `PhotoStatus` -- an App-copy photo has no entry in `sources` at
    /// all (see `LibraryBrowserSession.folder(for:)`'s own note on this)
    /// and is always locally reachable by construction.
    private func cellContext(for photo: PhotoAsset) -> (isOnline: Bool, displayName: String, statusMessage: String?) {
        guard let folder = library.folder(for: photo.libraryID) else {
            return (true, L10n.t("App Copies"), nil)
        }
        return (folder.isOnline, folder.displayName, sourceStatusMessage(for: folder))
    }

    private func sourceStatusMessage(for folder: LibraryFolder) -> String? {
        switch folder.connectionState {
        case .ready: return nil
        case .readOnly: return L10n.t("Read-only")
        case .offline: return L10n.t("Offline")
        case .needsAuthorization: return L10n.t("Needs Access")
        }
    }

    private var burstToggle: some View {
        Button {
            groupsBursts.toggle()
        } label: {
            CaptionedToolbarLabel(
                L10n.t("Group Bursts"), caption: L10n.t("Bursts"),
                systemImage: groupsBursts ? "square.stack.fill" : "square.stack"
            )
        }
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityAddTraits(groupsBursts ? .isSelected : [])
        .accessibilityHint(Text(L10n.t("Show similar photos taken right after each other as one group")))
    }

    private var sortMenu: some View {
        Menu {
            sortButton(.captureDateDescending, title: L10n.t("Newest First"))
            sortButton(.captureDateAscending, title: L10n.t("Oldest First"))
            sortButton(.filenameAscending, title: L10n.t("Filename (A–Z)"))
            sortButton(.filenameDescending, title: L10n.t("Filename (Z–A)"))
        } label: {
            CaptionedToolbarLabel(L10n.t("Sort"), systemImage: "arrow.up.arrow.down")
        }
        .frame(minWidth: 44, minHeight: 44)
        .disabled(library.isSortFixedByScope)
        .accessibilityHint(
            Text(library.isSortFixedByScope ? L10n.t("Recently Edited is always sorted by most recently edited.") : "")
        )
    }

    private func sortButton(_ sort: PhotoSort, title: String) -> some View {
        Button {
            library.setSort(sort)
        } label: {
            if library.sort == sort {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Button {
                isShowingFilters = true
            } label: {
                Label(L10n.t("Advanced Filters"), systemImage: "slider.horizontal.3")
            }

            Divider()

            PhotoRatingFilterPicker(selection: Binding(
                get: { library.ratingFilter },
                set: { library.setRatingFilter($0) }
            ))

            PhotoColorLabelFilterPicker(selection: Binding(
                get: { library.colorLabelFilter },
                set: { library.setColorLabelFilter($0) }
            ))
            Divider()
            Button {
                library.setFlagFilter(nil)
            } label: {
                Label(L10n.t("Any Flag"), systemImage: library.flagFilter == nil ? "checkmark" : "")
            }
            Button {
                library.setFlagFilter(.pick)
            } label: {
                Label(L10n.t("Pick"), systemImage: library.flagFilter == .pick ? "checkmark" : "")
            }
            Button {
                library.setFlagFilter(.reject)
            } label: {
                Label(L10n.t("Reject"), systemImage: library.flagFilter == .reject ? "checkmark" : "")
            }
            Button {
                library.setFlagFilter(PhotoFlag.none)
            } label: {
                Label(L10n.t("No Flag"), systemImage: library.flagFilter == PhotoFlag.none ? "checkmark" : "")
            }

            Divider()
            Button {
                library.setHasEditsFilter(library.hasEditsFilter == true ? nil : true)
            } label: {
                Label(L10n.t("Edited"), systemImage: library.hasEditsFilter == true ? "checkmark" : "")
            }
            Button {
                library.clearCatalogFilters()
            } label: {
                Label(L10n.t("Clear"), systemImage: "xmark.circle")
            }
        } label: {
            CaptionedToolbarLabel(
                L10n.t("Filter"),
                caption: L10n.t(library.currentQuery.hasFilters ? "Filtered" : "Filter"),
                systemImage: library.currentQuery.hasFilters
                    ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
            )
            .foregroundStyle(library.currentQuery.hasFilters ? Color.accentColor : Color.primary)
        }
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityAddTraits(library.currentQuery.hasFilters ? .isSelected : [])
        .accessibilityHint(Text(L10n.t("Filter photos by curation state")))
    }

    private var selectionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                selectionSummary
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                selectionActionRow
            }

            VStack(alignment: .leading, spacing: 4) {
                selectionSummary
                ViewThatFits(in: .horizontal) {
                    selectionActionRow
                    VStack(alignment: .trailing, spacing: 4) {
                        selectionActions
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(.bar)
        .accessibilityElement(children: .contain)
    }

    private var selectionSummary: some View {
        Label {
            Text(String(format: L10n.t("%d selected"), library.selectedPhotoIDs.count))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
        }
    }

    private var selectionActionRow: some View {
        HStack(spacing: 4) {
            selectionActions
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var selectionActions: some View {
        Button {
            library.selectAllVisiblePhotos()
        } label: {
            Text(L10n.t("Select All"))
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }

        Button {
            library.clearPhotoSelection()
            isSelectMode = false
        } label: {
            Text(L10n.t("Clear Selection"))
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }

        if library.selectedPhotoIDs.count == 2 {
            Button {
                Task { await presentComparison() }
            } label: {
                Image(systemName: "rectangle.split.2x1")
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel(Text(L10n.t("Compare Photos")))
            }
            .disabled(batchCoordinator.isSyncing)
        }
        batchActionsMenu
    }

    private func presentComparison() async {
        let ids = library.selectedPhotoIDs
        guard ids.count == 2 else { return }
        await batchCoordinator.waitForPendingAutomaticSync()
        guard ids == library.selectedPhotoIDs else { return }
        do {
            let photos = try await resolveSelection(ids)
            guard ids == library.selectedPhotoIDs else { return }
            comparisonSelection = PhotoComparisonSelection(selectedIDs: ids, photos: photos)
        } catch {
            guard ids == library.selectedPhotoIDs else { return }
            batchMessage = L10n.t("Couldn't load comparison photo")
        }
    }

    private func resolveSelection(_ ids: Set<PhotoID>) async throws -> [PhotoAsset] {
        let visible = library.photos.filter { ids.contains($0.id) }
        let remaining = ids.subtracting(visible.lazy.map(\.id))
        return visible + (try await indexedPhotos(with: remaining))
    }

    private func indexedPhotos(with ids: Set<PhotoID>) async throws -> [PhotoAsset] {
        guard !ids.isEmpty else { return [] }
        let index = await services.libraryService.indexStore
        return try ids.map { id in
            try Task.checkCancellation()
            guard let photo = try index.photo(id: id) else { throw LibraryBrowserResolutionError.photoNotFound }
            return photo
        }
    }

    private func loadOffWindowColorLabels(for ids: Set<PhotoID>) async {
        do {
            let photos = try await indexedPhotos(with: ids)
            guard !Task.isCancelled else { return }
            offWindowColorLabelPhotos = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
        } catch {
            if !Task.isCancelled { offWindowColorLabelPhotos = [:] }
        }
    }

    private var batchColorLabelSelection: PhotoColorLabelMenu.Selection {
        let ids = library.selectedPhotoIDs
        let visible = library.photos.filter { ids.contains($0.id) }
        let remaining = ids.subtracting(visible.lazy.map(\.id))
        let photos = visible + remaining.compactMap { offWindowColorLabelPhotos[$0] }
        guard photos.count == ids.count, let first = photos.first else { return .unavailable }
        return photos.allSatisfy { $0.colorLabel == first.colorLabel } ? .uniform(first.colorLabel) : .mixed
    }

    private var singleSelectedStack: PhotoAsset? {
        guard library.selectedPhotoIDs.count == 1, let id = library.selectedPhotoIDs.first,
              let photo = library.photos.first(where: { $0.id == id }) ?? offWindowColorLabelPhotos[id],
              photo.metadata.stackedPhotoCount != nil else { return nil }
        return photo
    }

    private var selectedStackCheck: StackCheck? {
        singleSelectedStack.map { StackCheck(id: $0.id, isOnline: cellContext(for: $0).isOnline) }
    }

    private struct StackCheck: Equatable {
        let id: PhotoID
        let isOnline: Bool
    }

    private func presentStarStack() async {
        let position = nightSky.position
        do {
            let photos = try await resolveSelection(position.selection)
            guard !Task.isCancelled else { return }
            nightSky.presentStack(photos, from: position)
        } catch {
            if position == nightSky.position { nightSky.showUnavailableSource() }
        }
    }

    private var batchActionsMenu: some View {
        Menu {
            Button(action: presentBatchExport) {
                Label(L10n.t("Export…"), systemImage: "square.and.arrow.up")
            }
            .disabled(library.selectedPhotoIDs.isEmpty)

            Button {
                Task { await presentStarStack() }
            } label: {
                Label(L10n.t("Stack Night Sky…"), systemImage: "square.stack")
            }
            .disabled(!NightSkyPhotoOpening.canStack(selectionCount: library.selectedPhotoIDs.count)
                      || !nightSky.canPresent || batchCoordinator.isSyncing)

            if let photo = singleSelectedStack {
                Button {
                    guard let (id, url) = skyColorCandidate, id == photo.id else { return }
                    nightSky.presentSky(for: photo, url: url, from: nightSky.position)
                } label: {
                    Label(L10n.t("Adjust Sky Colors…"), systemImage: "sparkles")
                }
                .disabled(skyColorCandidate?.0 != photo.id || !nightSky.canPresent || batchCoordinator.isSyncing)
            }

            if library.selectedPhotoIDs.count > 1 {
                Button(action: editSelected) {
                    Label(L10n.t("Edit Selected"), systemImage: "slider.horizontal.3")
                }
                .disabled(batchCoordinator.isSyncing)

                Button {
                    isShowingSyncSettings = true
                } label: {
                    Label(L10n.t("Sync Settings…"), systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(batchCoordinator.isSyncing)
            }

            Button {
                Task {
                    guard let summary = await batchCoordinator.undoLastTransaction() else { return }
                    batchMessage = PadBatchAdjustmentCoordinator.undoSummaryMessage(summary)
                }
            } label: {
                Label(L10n.t("Undo Batch Sync"), systemImage: "arrow.uturn.backward")
            }
            .disabled(batchCoordinator.isSyncing || batchCoordinator.lastTransaction == nil)

            Menu {
                ForEach(0...5, id: \.self) { rating in
                    Button {
                        applyRatingToSelected(rating)
                    } label: {
                        Label(
                            rating == 0 ? L10n.t("None") : "\(rating)",
                            systemImage: rating == 0 ? "xmark.circle" : "star.fill"
                        )
                    }
                }
            } label: {
                Label(L10n.t("Rating"), systemImage: "star")
            }

            PhotoColorLabelMenu(selection: batchColorLabelSelection) { label in
                applyColorLabel(label, to: library.selectedPhotoIDs)
            }
            .disabled(batchCoordinator.isSyncing)

            Menu {
                ForEach(PhotoFlag.allCases, id: \.self) { flag in
                    Button {
                        applyFlagToSelected(flag)
                    } label: {
                        Label(flagTitle(flag), systemImage: flagSymbol(flag))
                    }
                }
            } label: {
                Label(L10n.t("Flag"), systemImage: "flag")
            }

            Button {
                batchKeywordsText = ""
                replacesBatchKeywords = false
                isShowingBatchKeywords = true
            } label: {
                Label(L10n.t("Keywords"), systemImage: "tag")
            }

            Divider()
            Button {
                createVirtualCopies()
            } label: {
                Label(L10n.t("Create virtual copies"), systemImage: "plus.square.on.square")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 22))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(L10n.t("Batch actions")))
    }

    /// Opens the first selected photo and keeps the selection, so that its
    /// adjustments also reach the other photos.
    private func editSelected() {
        guard let first = library.photos.first(where: { library.selectedPhotoIDs.contains($0.id) }) else { return }
        Task { await open(first) }
    }

    private func presentBatchExport() {
        batchExportSelection = PadBatchExportSelection(
            selectedIDs: library.selectedPhotoIDs,
            visibleIDs: library.photos.map(\.id)
        )
    }

    private var syncSettingsSheet: some View {
        let targets = library.selectedPhotoIDs
        let sources = library.photos.filter { targets.contains($0.id) }
        return AdjustmentSettingsSheet(
            action: .sync, sources: sources, targetIDs: targets, defaults: services.userDefaults,
            loadThumbnail: services.loadThumbnailData(for:)
        ) { groups, source in
            guard let source else { return }
            Task {
                if let transaction = await batchCoordinator.syncSettings(
                    groups: groups, sourceID: source, targetIDs: targets
                ) {
                    batchMessage = PadBatchAdjustmentCoordinator.summaryMessage(transaction)
                }
            }
        }
    }

    private func createVirtualCopies() {
        let selected = library.photos.filter { library.selectedPhotoIDs.contains($0.id) }
        guard !selected.isEmpty else { return }
        Task {
            var created = 0
            for photo in selected {
                do {
                    _ = try await services.libraryService.createVirtualCopy(of: photo)
                    created += 1
                } catch {
                    // Keep the batch best-effort: one offline/read-only item
                    // must not hide copies that were already created.
                }
            }
            library.clearPhotoSelection()
            isSelectMode = false
            library.refresh()
            batchMessage = created == selected.count
                ? String(format: L10n.t("Created %d virtual copies."), created)
                : String(format: L10n.t("Created %d of %d virtual copies."), created, selected.count)
        }
    }

    private func applyColorLabel(_ label: PhotoColorLabel?, to ids: Set<PhotoID>) {
        Task {
            let photos: [PhotoAsset]
            do {
                photos = try await resolveSelection(ids)
            } catch {
                batchMessage = L10n.t("Couldn't load selected photos")
                return
            }
            var failed = false
            for photo in photos {
                do {
                    try await saveColorLabel(label, for: photo)
                } catch {
                    failed = true
                }
            }
            if failed { batchMessage = L10n.t("Couldn't save color label") }
        }
    }

    private func saveColorLabel(_ label: PhotoColorLabel?, for photo: PhotoAsset) async throws {
        try await batchCoordinator.setColorLabel(label, for: photo)
        offWindowColorLabelPhotos[photo.id]?.colorLabel = label
    }

    private func applyRatingToSelected(_ rating: Int) {
        applyToSelected { photoID in
            await services.batchCoordinator.setRating(rating, for: photoID)
        }
    }

    private func applyFlagToSelected(_ flag: PhotoFlag) {
        applyToSelected { photoID in
            await services.batchCoordinator.setFlag(flag, for: photoID)
        }
    }

    private var batchKeywordsWindow: some View {
        let count = library.selectedPhotoIDs.count
        return TouchWindow(
            L10n.t("Keywords"),
            leading: TouchWindowAction(L10n.t("Cancel")) { isShowingBatchKeywords = false },
            main: TouchWindowAction(
                count == 1 ? L10n.t("Apply to 1 Photo") : String(format: L10n.t("Apply to %d Photos"), count),
                isEnabled: !batchKeywordInputs.isEmpty
            ) {
                isShowingBatchKeywords = false
                applyKeywordsToSelected()
            },
            fitsContent: true
        ) {
            TouchWindowField(L10n.t("Keywords"), text: $batchKeywordsText, prompt: L10n.t("Separate with commas"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TouchWindowRow(L10n.t("Existing Keywords"), controlWidth: 260) {
                Picker(L10n.t("Existing Keywords"), selection: $replacesBatchKeywords) {
                    Text(L10n.t("Keep")).tag(false)
                    Text(L10n.t("Replace")).tag(true)
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(L10n.t("Existing Keywords")))
            }
        }
    }

    private var batchKeywordInputs: [String] {
        batchKeywordsText
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func applyKeywordsToSelected() {
        let inputs = batchKeywordInputs
        guard !inputs.isEmpty else { return }
        let replaces = replacesBatchKeywords
        applyToSelected { photoID in
            replaces
                ? await services.batchCoordinator.setKeywords(inputs, for: photoID)
                : await services.batchCoordinator.addKeywords(inputs, for: photoID)
        }
    }

    private func applyToSelected(
        _ operation: @escaping (PhotoID) async -> Bool
    ) {
        let selected = library.selectedPhotoIDs
        guard !selected.isEmpty else { return }
        Task {
            var succeeded = 0
            for photoID in selected {
                if await operation(photoID) {
                    succeeded += 1
                }
            }
            let key = succeeded == selected.count
                ? "Updated %d photos."
                : "Updated %d of %d photos."
            batchMessage = succeeded == selected.count
                ? String(format: L10n.t(key), succeeded)
                : String(format: L10n.t(key), succeeded, selected.count)
        }
    }

    private func flagTitle(_ flag: PhotoFlag) -> String {
        switch flag {
        case .none: return L10n.t("None")
        case .pick: return L10n.t("Pick")
        case .reject: return L10n.t("Reject")
        }
    }

    private func flagSymbol(_ flag: PhotoFlag) -> String {
        switch flag {
        case .none: return "flag"
        case .pick: return "flag.fill"
        case .reject: return "flag.slash"
        }
    }

    private var densityMenu: some View {
        Menu {
            ForEach(PadLibraryGridDensity.allCases) { option in
                Button {
                    densityRawValue = option.rawValue
                } label: {
                    if density == option {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                }
            }
            Divider()
            Toggle(L10n.t("Show Photos as Edited"), isOn: $showsEditedThumbnails)
        } label: {
            CaptionedToolbarLabel(L10n.t("Thumbnail Size"), caption: L10n.t("Thumbnails"), systemImage: "square.grid.2x2")
        }
        .frame(minWidth: 44, minHeight: 44)
    }

    private func alertBody(_ alert: EditorAlert) -> String {
        [alert.message, alert.nextStep].compactMap { $0 }.joined(separator: "\n\n")
    }
}

/// Its own view, so that a new group redraws the cells and not the toolbar.
private struct PadLibraryTiles<Cell: View>: View {
    @ObservedObject var grouping: PhotoBurstGrouping
    let cell: (PhotoGridTile) -> Cell

    var body: some View {
        ForEach(grouping.tiles) { cell($0) }
    }
}
