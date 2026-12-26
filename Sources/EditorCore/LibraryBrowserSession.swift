import Combine
import Foundation
import Localization
import PhotoLibraryCore

/// What the sidebar currently has selected — the UI-facing counterpart to
/// Task 1's `LibraryScope`, which is the *query*-facing one. `.smart`
/// covers every scope that isn't tied to one specific source (`.all`,
/// `.appStorage`, `.recentlyEdited`); `.source`/`.folder` mirror
/// `LibraryScope` exactly, since those two already name a specific place.
public enum LibrarySelection: Sendable, Equatable {
    case smart(LibraryScope)
    case source(LibraryID)
    case folder(libraryID: LibraryID, relativePath: String)

    var scope: LibraryScope {
        switch self {
        case .smart(let scope): return scope
        case .source(let libraryID): return .source(libraryID)
        case .folder(let libraryID, let relativePath): return .folder(libraryID: libraryID, relativePath: relativePath)
        }
    }

    /// Inverse of `scope`: `.source`/`.folder` map back exactly; every other
    /// `LibraryScope` case (`.all`, `.appStorage`, `.recentlyEdited`) is a
    /// smart scope with no single source of its own. Used to reconstruct a
    /// selection from a `GridRestorationState`'s saved `LibraryQuery`.
    static func matching(_ scope: LibraryScope) -> LibrarySelection {
        switch scope {
        case .source(let libraryID): return .source(libraryID)
        case .folder(let libraryID, let relativePath): return .folder(libraryID: libraryID, relativePath: relativePath)
        case .all, .appStorage, .recentlyEdited: return .smart(scope)
        }
    }
}

/// Where a page-fetch cycle currently stands. `.failed` carries the
/// `EditorAlert` itself (never a bare `Bool`) so a view can show the exact
/// safe, actionable message without reaching into a separate property.
public enum LibraryBrowserLoadState: Sendable, Equatable {
    case idle
    case loadingFirstPage
    case loadingNextPage
    case loaded
    case failed(EditorAlert)
}

/// What the library browser's source lifecycle is currently doing, beyond
/// ordinary page fetching -- lets a view render precise add/scan/reconnect/
/// remove copy directly from session state instead of guessing from a
/// view-local flag plus `sourceProgress`/`loadState` combinations.
public enum LibraryBrowserOperationState: Sendable, Equatable {
    case idle
    case addingSource
    case scanningSource(LibraryID)
    case reconnectingSource(LibraryID)
    case removingSource(LibraryID)
}

public struct LibrarySourceAddConfirmation: Identifiable, Sendable {
    public let id = UUID()
    public let url: URL
    public let ambiguousLibraryID: LibraryID

    public init(url: URL, ambiguousLibraryID: LibraryID) {
        self.url = url
        self.ambiguousLibraryID = ambiguousLibraryID
    }

    public var message: String {
        let error = LibraryError.ambiguousSource(ambiguousLibraryID)
        return [SafeErrorPresentation.message(for: error), SafeErrorPresentation.nextStep(for: error)]
            .compactMap { $0 }
            .joined(separator: "\n\n")
    }
}

/// What the grid needs to restore its scroll position after a round trip
/// through the editor: the exact query that was showing, and which photo to
/// scroll back to. Carries only a `PhotoID`, matching `PhotoPageCursor`'s
/// own "never a URL or absolute path" contract.
public struct GridRestorationState: Sendable, Equatable {
    public var query: LibraryQuery
    public var anchorPhotoID: PhotoID?

    public init(query: LibraryQuery, anchorPhotoID: PhotoID?) {
        self.query = query
        self.anchorPhotoID = anchorPhotoID
    }
}

/// One source's most recently observed scan progress (Task 3's
/// `LibraryScanEvent`s, folded into a shape a sidebar row can render
/// directly without re-deriving it from raw events itself).
public struct LibrarySourceScanProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case scanning
        case finished
        case failed(EditorAlert)
    }

    public var phase: Phase
    public var indexedCount: Int
    public var failedCount: Int

    public init(phase: Phase, indexedCount: Int = 0, failedCount: Int = 0) {
        self.phase = phase
        self.indexedCount = indexedCount
        self.failedCount = failedCount
    }
}

/// iPad library adapter. The query engine retains the bounded grid window;
/// this session owns source lifecycle and the handoff to the editor.
@MainActor
public final class LibraryBrowserSession: ObservableObject {
    @Published public private(set) var sources: [LibraryFolder] = []
    @Published public private(set) var sourceProgress: [LibraryID: LibrarySourceScanProgress] = [:]
    @Published public private(set) var operationState: LibraryBrowserOperationState = .idle
    @Published public var alert: EditorAlert?
    @Published public var sourceAddConfirmation: LibrarySourceAddConfirmation?
    /// Saved when an indexed photo is successfully handed to the editor.
    @Published public private(set) var restorationAnchor: GridRestorationState?

    public var selection: LibrarySelection { LibrarySelection.matching(currentQuery.scope) }
    public var sort: PhotoSort { currentQuery.sort }
    public var searchText: String { query.searchText }
    public var ratingFilter: PhotoRatingFilter? { currentQuery.rating }
    public var colorLabelFilter: PhotoColorLabelFilter? { currentQuery.colorLabel }
    public var flagFilter: PhotoFlag? { currentQuery.flag }
    public var hasEditsFilter: Bool? { currentQuery.hasEdits }
    public var formatFilter: String? { currentQuery.format }
    public var cameraFilter: String? { currentQuery.camera }
    public var lensFilter: String? { currentQuery.lens }
    public var captureDateFilter: PhotoDateRange? { currentQuery.captureDate }
    public var keywordFilter: String? { currentQuery.keyword }
    public var photos: [PhotoAsset] { query.photos }
    public var photosPublisher: AnyPublisher<[PhotoAsset], Never> { query.$photos.eraseToAnyPublisher() }
    public var nextCursor: PhotoPageCursor? { query.nextCursor }
    public var holdsWholeResult: Bool { query.holdsWholeResult }
    public var loadState: LibraryBrowserLoadState { query.loadState }
    public var pendingScrollAnchor: PhotoID? { query.pendingScrollAnchor }
    public var selectedPhotoIDs: Set<PhotoID> { query.selectedPhotoIDs }
    public var currentQuery: LibraryQuery { query.currentQuery }

    public let saveCounts = PhotoSaveCounts()
    private let dependencies: LibraryBrowserDependencies
    private let query: LibraryQueryEngine
    private var queryForwarding: AnyCancellable?
    private var updaterForwarding: AnyCancellable?
    /// Finds photos that were added to a source while the app is open.
    public private(set) lazy var updater = LibraryUpdater(pollInterval: .seconds(10), dependencies: .init(
        change: { [dependencies] in await dependencies.folderChange($0) },
        scan: { [weak self] in await self?.scanQuietly($0) },
        existingPhotos: { [dependencies] in await dependencies.existingPhotos($0, $1) },
        didScan: { [weak self] in self?.showChanges($0) }
    ))
    private var startupTask: Task<Void, Never>?
    private var scanTasks: [LibraryID: Task<Void, Never>] = [:]

    public init(dependencies: LibraryBrowserDependencies) {
        self.dependencies = dependencies
        query = LibraryQueryEngine(paging: .windowed, fetchPage: dependencies.fetchPage)
        queryForwarding = query.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
        updaterForwarding = updater.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
    }

    deinit {
        startupTask?.cancel()
        for task in scanTasks.values { task.cancel() }
    }

    /// The known source for `libraryID`, or `nil` for a library ID that
    /// isn't currently in `sources` -- most notably the synthetic
    /// `.appStorage` library, which `restoreSources()` never returns (see
    /// `openAsset(for:)`'s own note on this). Task 7's grid/cell views use
    /// this to resolve a photo's source display name and connection state
    /// for its accessibility label, rather than duplicating this same
    /// `sources.first(where:)` lookup in more than one view.
    public func folder(for libraryID: LibraryID) -> LibraryFolder? {
        sources.first(where: { $0.id == libraryID })
    }

    /// Whether the current selection ignores `sort` entirely. `.recentlyEdited`
    /// always sorts by most-recently-edited first at the SQL layer (see
    /// `PhotoIndexStore`'s `EffectiveSortKey`), so Task 7's toolbar sort
    /// control uses this to avoid offering a choice that would have no
    /// effect while that scope is selected.
    public var isSortFixedByScope: Bool {
        if case .smart(.recentlyEdited) = selection { return true }
        return false
    }

    // MARK: - Startup

    public func start() {
        guard startupTask == nil else { return }
        startupTask = Task { [weak self] in
            await self?.restoreSourcesAndLoadFirstPage()
        }
    }

    private func restoreSourcesAndLoadFirstPage() async {
        let startupGeneration = query.generation
        do {
            // The source list is independent of any intervening query change.
            sources = try await dependencies.restoreSources()
            lookForChanges()
        } catch {
            if startupGeneration == query.generation {
                query.failStartup(with: SafeErrorPresentation.alert(title: L10n.t("Couldn't load your library"), for: error))
            }
            return
        }
        guard startupGeneration == query.generation else { return }
        query.reload()
    }

    /// Call when the user returns to the app.
    public func reconnectReturnedSources() async {
        // The start opens every source itself. Its result must not replace a newer one.
        guard let startupTask else { return }
        await startupTask.value
        guard let returned = try? await dependencies.reconnectReturnedSources() else { return }
        for folder in returned {
            guard let index = sources.firstIndex(where: { $0.id == folder.id }) else { continue }
            sources[index] = folder
        }
    }

    // MARK: - New photos

    /// Call when the user returns to the app or leaves it.
    public func setActive(_ isActive: Bool) async {
        updater.setActive(isActive)
        guard isActive else { return }
        await reconnectReturnedSources()
        lookForChanges()
    }

    private func lookForChanges() {
        for source in sources { source.isOnline ? updater.check(source.id) : updater.leave(source.id) }
    }

    /// The new photos of the source, or the sources, on screen. None inside a
    /// subfolder or another list, because it can hold just some of them.
    public var newPhotoIDs: Set<PhotoID> {
        shownNewPhotos.reduce(into: []) { $0.formUnion($1) }
    }

    /// For views, which ask often.
    public var newPhotoCount: Int { shownNewPhotos.reduce(0) { $0 + $1.count } }

    private var shownNewPhotos: [Set<PhotoID>] {
        switch selection {
        case .source(let id): return updater.newPhotos[id].map { [$0] } ?? []
        case .smart(.all): return Array(updater.newPhotos.values)
        case .folder, .smart: return []
        }
    }

    public var showsOnlyNewPhotos: Bool { query.parameters.photoIDs != nil }

    public func setShowsOnlyNewPhotos(_ isOn: Bool) {
        let ids = newPhotoIDs
        query.updateParameters { $0.photoIDs = isOn && !ids.isEmpty ? ids : nil }
    }

    /// Removes the marks of the new photos on screen.
    public func dismissNewPhotos() {
        switch selection {
        case .source(let id): updater.clearNewPhotos(in: [id])
        case .smart(.all): updater.clearNewPhotos(in: Array(updater.newPhotos.keys))
        case .folder, .smart: break
        }
        setShowsOnlyNewPhotos(false)
    }

    private func scanQuietly(_ libraryID: LibraryID) async -> LibraryScanResult? {
        guard scanTasks[libraryID] == nil else { return nil }
        let result = ScanResultBox()
        await dependencies.runScan(libraryID) { event in
            if case .finished(let finished) = event { await result.set(finished) }
        }
        return await result.value
    }

    private actor ScanResultBox {
        private(set) var value: LibraryScanResult?
        func set(_ value: LibraryScanResult) { self.value = value }
    }

    /// The rows, the selection and the scroll position stay.
    private func showChanges(_ result: LibraryScanResult) {
        query.replacePhotoIDs(newPhotoIDs)
        guard isSelectionAffected(byScanOf: result.libraryID) else { return }
        refreshLoadedPhotos(adding: result.addedPhotoIDs.count)
    }

    func refreshLoadedPhotos(adding count: Int = 0) {
        switch loadState {
        // The first load has not started yet and reads the new state itself.
        // A failure stays visible until the user tries again.
        case .idle, .failed: return
        case .loadingFirstPage, .loadingNextPage, .loaded: query.refreshWindow(adding: count)
        }
    }

    // MARK: - Grid controls

    public func select(_ selection: LibrarySelection) {
        query.updateParameters {
            if $0.scope != selection.scope { $0.photoIDs = nil }
            $0.scope = selection.scope
        }
    }

    public func setSort(_ sort: PhotoSort) {
        query.updateParameters { $0.sort = sort }
    }

    public func updateSearchText(_ text: String) {
        query.updateSearchText(text)
    }

    public func setCatalogFilters(
        rating: PhotoRatingFilter? = nil,
        colorLabel: PhotoColorLabelFilter? = nil,
        flag: PhotoFlag? = nil,
        hasEdits: Bool? = nil,
        format: String? = nil,
        camera: String? = nil,
        lens: String? = nil,
        captureDate: PhotoDateRange? = nil,
        keyword: String? = nil
    ) {
        query.updateParameters {
            $0.rating = rating
            $0.colorLabel = colorLabel
            $0.flag = flag
            $0.hasEdits = hasEdits
            $0.format = format
            $0.camera = camera
            $0.lens = lens
            $0.captureDate = captureDate
            $0.keyword = keyword
        }
    }

    public func clearCatalogFilters() {
        query.clearCatalogFilters()
    }

    public func setRatingFilter(_ rating: PhotoRatingFilter?) {
        query.updateParameters { $0.rating = rating }
    }

    public func setColorLabelFilter(_ filter: PhotoColorLabelFilter?) {
        query.updateParameters { $0.colorLabel = filter }
    }

    public func setFlagFilter(_ flag: PhotoFlag?) {
        query.updateParameters { $0.flag = flag }
    }

    public func setHasEditsFilter(_ hasEdits: Bool?) {
        query.updateParameters { $0.hasEdits = hasEdits }
    }

    public func togglePhotoSelection(_ photoID: PhotoID) {
        query.togglePhotoSelection(photoID)
    }

    public func selectAllVisiblePhotos() {
        query.selectAllPhotos()
    }

    public func clearPhotoSelection() {
        query.clearPhotoSelection()
    }

    /// The photos that change together with the open photo. Empty unless that
    /// photo is part of a selection of two or more: a selection left in the
    /// grid must not change while the user edits some other photo.
    public func photosEditedTogether(with openPhotoID: PhotoID?) -> Set<PhotoID> {
        guard let openPhotoID, selectedPhotoIDs.count > 1, selectedPhotoIDs.contains(openPhotoID) else { return [] }
        return selectedPhotoIDs
    }

    public func acknowledgeScrollToAnchor() {
        query.acknowledgeScrollToAnchor()
    }

    public func loadNextPage() {
        query.loadNextPage()
    }

    /// Refreshes after an external library mutation such as a virtual copy.
    public func refresh() {
        query.clearPhotoSelection()
        query.reload()
    }

    /// Call when photos stored in the app were added, removed or changed.
    public func appCopiesDidChange() {
        switch selection {
        case .source(let id), .folder(let id, _): guard id == .appStorage else { return }
        case .smart: break
        }
        refreshLoadedPhotos()
    }

    /// Call when many photos were edited at once. "Recently Edited" and the
    /// filters may show others now.
    public func editsDidChange() { refreshLoadedPhotos() }

    /// Updates badges in place so a metadata write preserves the page window.
    public func markPhotoHasEdits(_ photoID: PhotoID, hasEdits: Bool) {
        saveCounts.photoWasSaved(photoID)
        query.updatePhoto(photoID) { photo in
            guard photo.hasEdits != hasEdits else { return }
            photo.hasEdits = hasEdits
            photo.lastEditAt = hasEdits ? Date() : nil
        }
    }

    public func updatePhotoColorLabel(photoID: PhotoID, label: PhotoColorLabel?) {
        query.updatePhoto(photoID) { $0.colorLabel = label }
        if colorLabelFilter != nil { query.reload() }
    }

    public func updatePhotoCuration(
        photoID: PhotoID,
        rating: Int? = nil,
        flag: PhotoFlag? = nil,
        keywords: [PhotoKeyword]? = nil
    ) {
        query.updatePhoto(photoID) { photo in
            if let rating { photo.rating = min(max(rating, 0), 5) }
            if let flag { photo.flag = flag }
            if let keywords { photo.keywords = keywords }
        }
    }

    /// Removes photos whose new flag no longer matches the flag filter. The
    /// loaded pages and the scroll position stay.
    public func removePhotosHiddenByFlagFilter() {
        guard let flagFilter else { return }
        query.removePhotos { $0.flag != flagFilter }
    }

    // MARK: - Opening a photo

    /// Resolves `photo` into Task 4's `LibraryOpenAsset` for the caller to
    /// hand to `PhotoDocumentEditor.openLibraryAsset(_:)` -- this session
    /// never references `PhotoDocumentEditor` itself, keeping the browser
    /// and the editor composed by their caller (Task 6) rather than coupled
    /// to each other directly.
    ///
    /// Gated on the photo's source connection state, read from `sources`
    /// (never re-derived from `photo` itself): `.offline`/
    /// `.needsAuthorization` never even calls `resolveOpenAsset` -- there is
    /// nothing reachable to resolve -- and instead sets `alert` to a safe,
    /// actionable message. `.readOnly` is allowed through unchanged: Task 4's
    /// `LibraryOpenAsset` has no read-only case to carry that intent
    /// through, and this session does not invent one on its own -- see the
    /// Task 5 report's bounded-concern note on this.
    ///
    /// A photo whose `libraryID` isn't present in `sources` at all (the
    /// synthetic `.appStorage` library, which `restoreSources` -- a
    /// bookmark-backed lifecycle -- never returns) is never gated: an App
    /// copy is always locally reachable by construction.
    ///
    /// On success, also records `restorationAnchor` -- the current query
    /// plus `photo.id` -- so `restoreGridPosition()` can scroll back to it
    /// after the editor closes.
    @discardableResult
    public func openAsset(for photo: PhotoAsset) async -> LibraryOpenAsset? {
        if let folder = sources.first(where: { $0.id == photo.libraryID }) {
            switch folder.connectionState {
            case .offline, .needsAuthorization:
                alert = EditorAlert(
                    title: L10n.t("Can't open this photo"),
                    message: L10n.t("This source isn't currently reachable."),
                    nextStep: L10n.t("Reconnect the source, then try again.")
                )
                return nil
            case .ready, .readOnly:
                break
            }
        }

        do {
            let asset = try await dependencies.resolveOpenAsset(photo.id)
            restorationAnchor = GridRestorationState(query: currentQuery, anchorPhotoID: photo.id)
            return asset
        } catch {
            alert = SafeErrorPresentation.alert(title: L10n.t("Couldn't open this photo"), for: error)
            return nil
        }
    }

    // MARK: - Restoring the grid position after the editor closes

    public func restoreGridPosition() {
        guard let restorationAnchor else { return }
        query.restoreGridPosition(restorationAnchor)
    }

    // MARK: - Source lifecycle

    /// Sets `operationState` back to `.idle` only if it still holds the
    /// exact value this call set -- a second, newer source-lifecycle call
    /// (add/relink/remove/scan) may have already overwritten it with its own
    /// state, and that must not be clobbered by this one finishing later.
    /// Mirrors the scan-completion guard in `scanSource(_:)` below.
    private func clearOperationState(ifStill expected: LibraryBrowserOperationState) {
        if operationState == expected {
            operationState = .idle
        }
    }

    public func addSource(
        at url: URL,
        sourceKind: LibrarySourceKind,
        confirmAmbiguousSource: LibraryID? = nil
    ) async {
        operationState = .addingSource
        do {
            let folder = try await dependencies.addSource(url, sourceKind, confirmAmbiguousSource)
            sources.append(folder)
            sources.sort { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
        } catch LibraryError.ambiguousSource(let libraryID) {
            sourceAddConfirmation = .init(url: url, ambiguousLibraryID: libraryID)
        } catch {
            alert = SafeErrorPresentation.alert(title: L10n.t("Couldn't add this source"), for: error)
        }
        clearOperationState(ifStill: .addingSource)
    }

    public func relinkSource(_ libraryID: LibraryID, to url: URL) async {
        operationState = .reconnectingSource(libraryID)
        do {
            let folder = try await dependencies.relinkSource(libraryID, url)
            if let index = sources.firstIndex(where: { $0.id == libraryID }) {
                sources[index] = folder
            }
            updater.check(libraryID)
        } catch {
            alert = SafeErrorPresentation.alert(title: L10n.t("Couldn't reconnect this source"), for: error)
        }
        clearOperationState(ifStill: .reconnectingSource(libraryID))
    }

    public func removeSource(_ libraryID: LibraryID) async {
        operationState = .removingSource(libraryID)
        do {
            try await dependencies.removeSource(libraryID)
        } catch {
            alert = SafeErrorPresentation.alert(title: L10n.t("Couldn't remove this source"), for: error)
            clearOperationState(ifStill: .removingSource(libraryID))
            return
        }
        sources.removeAll { $0.id == libraryID }
        sourceProgress.removeValue(forKey: libraryID)
        updater.remove(libraryID)
        scanTasks.removeValue(forKey: libraryID)?.cancel()
        if isSelectionWithin(libraryID) {
            select(.smart(.all))
        } else if showsOnlyNewPhotos {
            query.replacePhotoIDs(newPhotoIDs)
            refreshLoadedPhotos()
        }
        clearOperationState(ifStill: .removingSource(libraryID))
    }

    private func isSelectionWithin(_ libraryID: LibraryID) -> Bool {
        switch selection {
        case .source(let id): return id == libraryID
        case .folder(let id, _): return id == libraryID
        case .smart: return false
        }
    }

    // MARK: - Folder tree

    public func childDirectories(libraryID: LibraryID, parent: String) async -> [LibraryDirectoryNode] {
        (try? await dependencies.childDirectories(libraryID, parent)) ?? []
    }

    // MARK: - Per-source scan progress

    /// Runs a bounded scan for `libraryID` (Task 3), folding its events
    /// into `sourceProgress[libraryID]`. A no-op if this source is already
    /// being scanned by this session. Not part of `select(_:)` -- selecting
    /// a source does not implicitly start scanning it; a caller (a sidebar
    /// "rescan" action, or an app-launch sweep) decides when to call this.
    ///
    /// Once the scan actually finishes, `handle(_:for:)` below also reloads
    /// the current query -- via the ordinary `query.reload()` generation
    /// bump -- if `selection` draws from `libraryID` (see
    /// `isSelectionAffected(byScanOf:)`), so a freshly added source's photos
    /// don't sit behind a stale, already-fetched empty page.
    public func scanSource(_ libraryID: LibraryID) {
        guard scanTasks[libraryID] == nil else { return }
        updater.resume(libraryID)
        sourceProgress[libraryID] = LibrarySourceScanProgress(phase: .scanning)
        operationState = .scanningSource(libraryID)
        scanTasks[libraryID] = Task { [weak self] in
            guard let self else { return }
            await self.dependencies.runScan(libraryID) { [weak self] event in
                await self?.handle(event, for: libraryID)
            }
            self.scanTasks.removeValue(forKey: libraryID)
            // From here on, or after the last files have been copied.
            if self.sources.contains(where: { $0.id == libraryID }) { self.updater.check(libraryID) }
            self.clearOperationState(ifStill: .scanningSource(libraryID))
        }
    }

    private func handle(_ event: LibraryScanEvent, for libraryID: LibraryID) async {
        if case .finished(let result) = event {
            await updater.record(result)
            // Removing the source meanwhile cancels its scan.
            guard !Task.isCancelled else { return }
        }
        var progress = sourceProgress[libraryID] ?? LibrarySourceScanProgress(phase: .scanning)
        switch event {
        case .started:
            progress.phase = .scanning
        case .photosIndexed(let batch):
            progress.indexedCount += batch.count
        case .photoFailed:
            progress.failedCount += 1
        case .finished:
            progress.phase = .finished
        case .failed(let error):
            progress.phase = .failed(SafeErrorPresentation.alert(title: L10n.t("This source couldn't finish scanning."), for: error))
        }
        sourceProgress[libraryID] = progress

        // Codex pre-landing review: a scan indexes photos into SQLite, but
        // nothing about that write itself invalidates whatever query this
        // session already has loaded. Without this, a source added and
        // scanned while `.all` (or that same source/folder) is showing
        // leaves the grid stuck on the empty/partial page it fetched before
        // the scan ever wrote anything -- "no RAW files found" forever,
        // until the user manually changes scope/sort/search. Only run this
        // once the scan has actually finished (not on every incremental
        // `.photosIndexed` batch): `query.reload()` fully resets `photos`
        // and re-fetches from page one, which would otherwise make the grid
        // visibly flicker/reset on every batch of a large scan.
        //
        // Codex re-review round 2: which scopes actually need this reload is
        // not just "does this scan touch that source's photos" -- see
        // `isSelectionAffected(byScanOf:)` for why `.recentlyEdited` also
        // qualifies, alongside `.all`/`.source`/`.folder`.
        if case .finished = event, isSelectionAffected(byScanOf: libraryID) {
            query.replacePhotoIDs(newPhotoIDs)
            query.reload()
        }
    }

    /// Whether `selection`'s current query draws from `libraryID` (directly,
    /// or transitively via a cross-source smart scope) and so must be
    /// reloaded once that source finishes scanning.
    ///
    /// `.all` and `.recentlyEdited` both qualify: a scan doesn't only index
    /// new photos, it also re-reads each photo's sidecar and rewrites
    /// `hasEdits`/`lastEditAt` on the indexed row from it (`PhotoLibraryService`'s
    /// own rescan path -- SQLite's edit-state columns are a rebuildable
    /// projection of the sidecar, not the source of truth), and
    /// `.recentlyEdited` is exactly the query that filters/sorts on those two
    /// columns. A source with pre-existing sidecar edits can therefore turn
    /// `.recentlyEdited` from empty to populated purely by finishing a scan,
    /// with no new photo ever appearing -- the same stale-UI failure mode
    /// `.all` has, just triggered by edit-state rebuild instead of indexing.
    ///
    /// `.appStorage` is the one cross-source smart scope that does *not*
    /// qualify: it's populated only by `refreshAppStorageProjection(reading:)`
    /// projecting App-copy commits out of `PhotoDocumentStore`, a path an
    /// external source's scan never touches -- so a scan completion must
    /// never force-reload it.
    private func isSelectionAffected(byScanOf libraryID: LibraryID) -> Bool {
        switch selection {
        case .smart(.all), .smart(.recentlyEdited): return true
        case .smart: return false
        case .source(let id): return id == libraryID
        case .folder(let id, _): return id == libraryID
        }
    }
}
