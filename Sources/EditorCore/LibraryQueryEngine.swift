import Combine
import Foundation
import Localization
import PhotoLibraryCore

/// Shared query and photo selection state. The paging policy controls which
/// rows are retained and which result set selection commands can operate on.
@MainActor
public final class LibraryQueryEngine: ObservableObject {
    public typealias FetchPage = @Sendable (LibraryQuery, PhotoPageCursor?, Int) async throws -> PhotoPage

    enum Paging {
        case progressive
        case windowed
    }

    private enum Request {
        case progressive
        case firstPage
        case nextPage(PhotoPageCursor)
        case restore(PhotoID)
        case refresh
    }

    static let windowPageSize = 100
    private static let windowPageCount = 3
    /// How many of its first rows the window has let go to stay small.
    private var droppedRowCount = 0
    private static let maximumRestorationPages = 20
    /// The photo that a running restore scrolls to.
    private var restoringAnchor: PhotoID?
    private var isRefreshingWindow = false
    /// How many rows a refresh expects between the ones it shows.
    private var expectedNewRows = 0
    /// The end of the list was reached while the rows were read again.
    private var needsNextPage = false

    @Published public private(set) var parameters = LibraryQuery(scope: .all, sort: .captureDateDescending)
    @Published public private(set) var photos: [PhotoAsset] = []
    /// The order of `photos`. A new `parameters.sort` applies from its first page on.
    public private(set) var photosSort = PhotoSort.captureDateDescending
    /// Whether `photos` is a whole progressive result and not only its first pages.
    public private(set) var holdsEveryPhoto = false
    @Published public private(set) var selectedPhotoIDs: Set<PhotoID> = []
    @Published public private(set) var isSelecting = false
    @Published public private(set) var selectionAnchor: PhotoID?
    @Published public private(set) var pendingScrollAnchor: PhotoID?

    @Published private(set) var nextCursor: PhotoPageCursor?
    @Published private(set) var loadState: LibraryBrowserLoadState = .idle

    private let paging: Paging
    private let prepareFetchPage: @MainActor () async -> FetchPage
    private(set) var generation: UInt64 = 0
    private var task: (id: UUID, handle: Task<Void, Never>)?

    private enum Publication {
        case awaitingFirstPage, publishingPages, complete
    }

    private var publication: Publication = .awaitingFirstPage
    private var sourceSnapshotID: LibraryID?
    private var gridReturnTarget: PhotoID?
    private var openedPhotoID: PhotoID?
    /// The source changed after the current run started reading.
    private var needsRefresh = false

    private enum SelectionCommand {
        case all
        case range(PhotoID, anchor: PhotoID? = nil)
        case toggle(PhotoID)
        case begin
        case finish
    }

    /// Commands waiting for the complete result, in the order they occurred.
    private var pendingSelections: [SelectionCommand] = []

    public convenience init(fetchPage: @escaping FetchPage) {
        self.init(paging: .progressive, fetchPage: fetchPage)
    }

    /// Prepares a fetcher once per query run so all of its pages can share a dependency.
    public convenience init(prepareFetchPage: @escaping @MainActor () async -> FetchPage) {
        self.init(paging: .progressive, prepareFetchPage: prepareFetchPage)
    }

    convenience init(paging: Paging, fetchPage: @escaping FetchPage) {
        self.init(paging: paging, prepareFetchPage: { fetchPage })
    }

    private init(paging: Paging, prepareFetchPage: @escaping @MainActor () async -> FetchPage) {
        self.paging = paging
        self.prepareFetchPage = prepareFetchPage
    }

    deinit {
        task?.handle.cancel()
    }

    public var searchText: String { parameters.filenameSearch ?? "" }

    public func updateSearchText(_ text: String) {
        guard searchText != text else { return }
        parameters.filenameSearch = text.isEmpty ? nil : text
        restart(after: .milliseconds(250))
    }

    public func updateParameters(_ update: (inout LibraryQuery) -> Void) {
        var updated = parameters
        update(&updated)
        if paging == .windowed {
            updated.keyword = updated.keyword.flatMap { PhotoKeyword.make(from: $0)?.displayValue }
        }
        guard updated != parameters else { return }
        parameters = updated
        restart()
    }

    /// Changes which photos a running filter for single photos lets through, and
    /// ends it when none are left. The rows stay until the next refresh.
    public func replacePhotoIDs(_ ids: Set<PhotoID>) {
        let ids = ids.isEmpty ? nil : ids
        guard parameters.photoIDs != nil, parameters.photoIDs != ids else { return }
        parameters.photoIDs = ids
    }

    public func clearCatalogFilters() {
        updateParameters {
            $0 = LibraryQuery(scope: $0.scope, filenameSearch: $0.filenameSearch, sort: $0.sort)
        }
    }

    var currentQuery: LibraryQuery {
        guard paging == .progressive else { return parameters }
        var query = parameters
        let search = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        query.filenameSearch = search.isEmpty ? nil : search
        return query
    }

    /// A new source cannot publish grid rows before the adapter has loaded
    /// the source's photo snapshot into which the editor can look up an ID.
    public func resetSource() {
        invalidate()
        resetPublication()
        sourceSnapshotID = nil
        holdsEveryPhoto = false
        photos = []
        selectionAnchor = nil
    }

    /// - Parameter keepingCurrentRun: Lets a running query of this source finish
    ///   and refreshes once more afterwards. Use it for changes that arrive in a
    ///   steady stream, which would otherwise cancel every query before its result.
    public func refreshSource(_ sourceID: LibraryID?, keepingCurrentRun: Bool = false) {
        if keepingCurrentRun, task != nil, sourceSnapshotID == sourceID,
           sourceID.map({ parameters.scope == .source($0) }) ?? true {
            needsRefresh = true
            return
        }
        invalidate()
        if sourceSnapshotID != sourceID {
            resetPublication()
            sourceSnapshotID = sourceID
        }
        if let sourceID, parameters.scope != .source(sourceID) {
            parameters.scope = .source(sourceID)
        }
        schedule(.progressive)
    }

    func reload() {
        restart()
    }

    private func restart(after delay: Duration? = nil) {
        invalidate()
        switch paging {
        case .progressive:
            resetPublication()
            schedule(.progressive, after: delay)
        case .windowed:
            startWindow(.firstPage, after: delay)
        }
    }

    private func invalidate() {
        generation += 1
        task?.handle.cancel()
        task = nil
        needsRefresh = false
        restoringAnchor = nil
        isRefreshingWindow = false
        needsNextPage = false
        if pendingScrollAnchor != nil { pendingScrollAnchor = nil }
    }

    private func resetPublication() {
        publication = .awaitingFirstPage
        gridReturnTarget = nil
        pendingSelections.removeAll()
    }

    private func schedule(_ request: Request, after delay: Duration? = nil) {
        let generation = generation
        let taskID = UUID()
        let handle = Task { [weak self] in
            if let delay {
                try? await Task.sleep(for: delay)
            }
            guard let self else { return }
            defer {
                // A synchronous subscriber can schedule another page in this generation.
                if task?.id == taskID { task = nil }
            }
            guard isCurrent(generation) else { return }
            let query = currentQuery
            let fetchPage = await prepareFetchPage()
            guard isCurrent(generation) else { return }
            switch request {
            case .progressive:
                needsRefresh = false
                await loadProgressively(query, using: fetchPage, generation: generation)
                if needsRefresh, isCurrent(generation) { schedule(.progressive) }
            case .firstPage:
                if delay != nil { photos = [] }
                await loadWindow(query, after: nil, using: fetchPage, generation: generation)
            case .nextPage(let cursor):
                await loadWindow(query, after: cursor, using: fetchPage, generation: generation)
            case .restore(let anchor):
                await restoreWindow(query, anchor: anchor, using: fetchPage, generation: generation)
            case .refresh:
                await rereadWindow(query, using: fetchPage, generation: generation)
            }
        }
        task = (taskID, handle)
    }

    private func isCurrent(_ generation: UInt64) -> Bool {
        self.generation == generation && !Task.isCancelled
    }

    private func page(matching query: LibraryQuery, after cursor: PhotoPageCursor?, limit: Int, using fetchPage: FetchPage, generation: UInt64) async throws -> PhotoPage {
        guard isCurrent(generation) else { throw CancellationError() }
        return try await fetchPage(query, cursor, limit)
    }

    // MARK: - Progressive result

    private func loadProgressively(_ query: LibraryQuery, using fetchPage: FetchPage, generation: UInt64) async {
        var completed = false
        defer {
            if isCurrent(generation) {
                // The next run can still find the photo or complete the result.
                if pendingScrollAnchor == nil, !needsRefresh { gridReturnTarget = nil }
                if completed || !needsRefresh {
                    let commands = pendingSelections
                    pendingSelections.removeAll()
                    if completed {
                        for command in commands { apply(command) }
                    }
                }
            }
        }
        guard sourceSnapshotID != nil else {
            publish([], of: query, isWhole: true)
            return
        }

        let pageSize = 200
        let isRefresh = publication == .complete
        var results: [PhotoAsset] = []
        var cursor: PhotoPageCursor?
        var nextPublicationCount = publication == .publishingPages ? photos.count * 2 : pageSize

        repeat {
            do {
                let page = try await page(matching: query, after: cursor, limit: pageSize, using: fetchPage, generation: generation)
                guard isCurrent(generation) else { return }
                results.append(contentsOf: page.photos)
                cursor = page.nextCursor
            } catch {
                if isCurrent(generation), !isRefresh,
                   publication == .awaitingFirstPage || results.count >= photos.count {
                    publish(results, of: query, isWhole: false)
                }
                return
            }

            // Publish the first page promptly and double subsequent thresholds.
            // A refresh swaps in the full result once it is available.
            if cursor == nil {
                publication = .complete
                publish(results, of: query, isWhole: true)
            } else if !isRefresh && results.count >= nextPublicationCount {
                publication = .publishingPages
                publish(results, of: query, isWhole: false)
                nextPublicationCount = results.count * 2
            }
        } while cursor != nil
        completed = true
    }

    private func publish(_ photos: [PhotoAsset], of query: LibraryQuery, isWhole: Bool) {
        photosSort = query.sort
        holdsEveryPhoto = isWhole
        self.photos = photos
        resolveGridReturnTarget()
    }

    private func resolveGridReturnTarget() {
        guard let target = gridReturnTarget else { return }
        let anchor = photos.contains { $0.id == target } ? target : nil
        if pendingScrollAnchor != anchor { pendingScrollAnchor = anchor }
    }

    public func returnToGrid(at photoID: PhotoID?) {
        acknowledgeScrollToAnchor()
        gridReturnTarget = photoID
        if task == nil {
            resolveGridReturnTarget()
            if pendingScrollAnchor == nil { gridReturnTarget = nil }
        }
    }

    // MARK: - Bounded window

    private func startWindow(_ request: Request, after delay: Duration? = nil) {
        // During debounce the old rows can still show, but the outgoing
        // cursor cannot be used with the incoming query.
        nextCursor = nil
        loadState = .loadingFirstPage
        if delay == nil { photos = [] }
        schedule(request, after: delay)
    }

    func failStartup(with alert: EditorAlert) {
        loadState = .failed(alert)
    }

    /// Reads the loaded rows again. They stay visible until the answer is
    /// there, so the scroll position does not move.
    ///
    /// - Parameter count: How many photos were added. The shown rows are found
    ///   again behind that many new ones.
    func refreshWindow(adding count: Int = 0) {
        expectedNewRows = (isRefreshingWindow ? expectedNewRows : 0) + count
        if let anchor = restoringAnchor ?? pendingScrollAnchor {
            invalidate()
            restoringAnchor = anchor
            startWindow(.restore(anchor))
            return
        }
        guard !photos.isEmpty, loadState != .loadingFirstPage else { return reload() }
        let needsNextPage = isRefreshingWindow ? needsNextPage : loadState == .loadingNextPage
        invalidate()
        self.needsNextPage = needsNextPage
        isRefreshingWindow = true
        loadState = .loadingNextPage
        schedule(.refresh)
    }

    func loadNextPage() {
        if isRefreshingWindow { needsNextPage = true }
        guard let nextCursor, loadState != .loadingFirstPage, loadState != .loadingNextPage else { return }
        loadState = .loadingNextPage
        schedule(.nextPage(nextCursor))
    }

    func removePhotos(where isHidden: (PhotoAsset) -> Bool) {
        guard photos.contains(where: isHidden) else { return }
        photos.removeAll(where: isHidden)
        // Few or no rows are left to ask for the next page while scrolling.
        if photos.count < Self.windowPageSize { loadNextPage() }
        if isRefreshingWindow { refreshWindow() }
    }

    func restoreGridPosition(_ state: GridRestorationState) {
        invalidate()
        // The next-page cursor must be used with this same saved query.
        parameters = state.query
        restoringAnchor = state.anchorPhotoID
        startWindow(state.anchorPhotoID.map(Request.restore) ?? .firstPage)
    }

    private func loadWindow(_ query: LibraryQuery, after cursor: PhotoPageCursor?, using fetchPage: FetchPage, generation: UInt64) async {
        do {
            let page = try await page(matching: query, after: cursor, limit: Self.windowPageSize, using: fetchPage, generation: generation)
            guard isCurrent(generation) else { return }
            if cursor == nil { droppedRowCount = 0 }
            let window = cursor == nil ? [] : photos
            publishWindow(window, appending: page)
        } catch {
            handleWindowError(error, generation: generation)
        }
    }

    private func restoreWindow(_ query: LibraryQuery, anchor: PhotoID, using fetchPage: FetchPage, generation: UInt64) async {
        var cursor: PhotoPageCursor?
        var window: [PhotoAsset] = []
        droppedRowCount = 0

        do {
            for _ in 0..<Self.maximumRestorationPages {
                let page = try await page(matching: query, after: cursor, limit: Self.windowPageSize, using: fetchPage, generation: generation)
                guard isCurrent(generation) else { return }
                if page.photos.contains(where: { $0.id == anchor }) {
                    publishWindow(window, appending: page)
                    pendingScrollAnchor = anchor
                    return
                }
                appendToWindow(page.photos, in: &window)
                cursor = page.nextCursor
                if cursor == nil { break }
            }
        } catch {
            handleWindowError(error, generation: generation)
            return
        }

        // A missing anchor falls back to page one of the restored query.
        await loadWindow(query, after: nil, using: fetchPage, generation: generation)
    }

    /// Reads the list again as far as it is loaded, and replaces the window in
    /// one step with the rows around the ones it holds now.
    private func rereadWindow(_ query: LibraryQuery, using fetchPage: FetchPage, generation: UInt64) async {
        let shown = photos.map(\.id)
        let dropped = droppedRowCount
        let endsList = nextCursor == nil
        let added = expectedNewRows
        var rows: [PhotoAsset] = []
        var cursor: PhotoPageCursor?
        var pageStarts: [(row: Int, cursor: PhotoPageCursor?)] = []
        let window: Range<Int>

        do {
            // One page more than before finds the rows that new ones pushed on.
            repeat {
                pageStarts.append((rows.count, cursor))
                let page = try await page(matching: query, after: cursor, limit: Self.windowPageSize, using: fetchPage, generation: generation)
                rows += page.photos
                cursor = page.nextCursor
            } while cursor != nil && rows.count < dropped + shown.count + added + Self.windowPageSize

            window = Self.window(of: shown, after: dropped, adding: added, endsList: endsList, in: rows.map(\.id))
            // Only a read gives the cursor for a row, so read the last page
            // again up to the end of the window.
            if window.upperBound < rows.count, let start = pageStarts.last(where: { $0.row <= window.upperBound }) {
                rows.removeSubrange(start.row...)
                cursor = start.cursor
                if start.row < window.upperBound {
                    let page = try await page(matching: query, after: cursor, limit: window.upperBound - start.row, using: fetchPage, generation: generation)
                    rows += page.photos
                    cursor = page.nextCursor
                }
            }
            guard isCurrent(generation) else { return }
        } catch {
            handleWindowError(error, generation: generation)
            return
        }

        droppedRowCount = min(window.lowerBound, rows.count)
        publish(Array(rows.dropFirst(droppedRowCount)), nextCursor: cursor)
    }

    /// Where the shown rows are now. Some photos can move far away, for example
    /// to the top after an edit. The window stays where most of them are.
    private static func window(
        of shown: [PhotoID], after dropped: Int, adding added: Int, endsList: Bool, in rows: [PhotoID]
    ) -> Range<Int> {
        let places = Dictionary(rows.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let left = shown.compactMap { places[$0] }.sorted()
        var place = dropped
        var most = 0
        var next = 0
        for (index, candidate) in left.enumerated() {
            while next < left.count, left[next] < candidate + shown.count { next += 1 }
            if next - index > most {
                most = next - index
                place = candidate
            }
        }
        // It never gets shorter while there are enough rows. New rows between
        // the old ones make it longer, up to one page and the added photos more
        // than the limit. Photos that arrived before can have made it longer.
        let start = dropped == 0 ? 0 : min(place, max(0, rows.count - shown.count))
        let limit = min(rows.count, start + max(shown.count, windowPageSize * (windowPageCount + 1)) + added)
        let last = left.last { $0 < limit } ?? 0
        let end = endsList ? limit : max(start + shown.count, last + 1)
        return start..<min(end, limit)
    }

    private func publishWindow(_ window: [PhotoAsset], appending page: PhotoPage) {
        var window = window
        appendToWindow(page.photos, in: &window)
        publish(window, nextCursor: page.nextCursor)
    }

    private func publish(_ window: [PhotoAsset], nextCursor: PhotoPageCursor?) {
        photos = window
        self.nextCursor = nextCursor
        loadState = .loaded
        restoringAnchor = nil
        isRefreshingWindow = false
        if needsNextPage {
            needsNextPage = false
            loadNextPage()
        }
    }

    private func appendToWindow(_ page: [PhotoAsset], in window: inout [PhotoAsset]) {
        window.append(contentsOf: page)
        let overflow = window.count - Self.windowPageSize * Self.windowPageCount
        guard overflow > 0 else { return }
        window.removeFirst(overflow)
        droppedRowCount += overflow
    }

    /// Whether `photos` is every match and not a window of them.
    var holdsWholeResult: Bool {
        paging == .progressive || nextCursor == nil && droppedRowCount == 0
    }

    private func handleWindowError(_ error: Error, generation: UInt64) {
        guard isCurrent(generation) else { return }
        restoringAnchor = nil
        isRefreshingWindow = false
        needsNextPage = false
        loadState = .failed(SafeErrorPresentation.alert(title: L10n.t("Couldn't load photos"), for: error))
    }

    func updatePhoto(_ id: PhotoID, _ update: (inout PhotoAsset) -> Void) {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        var photo = photos[index]
        update(&photo)
        if photo != photos[index] { photos[index] = photo }
        // The running read may have started before this change was saved.
        if isRefreshingWindow { refreshWindow() }
    }

    // MARK: - Selection and scroll request

    public func acknowledgeScrollToAnchor() {
        gridReturnTarget = nil
        if pendingScrollAnchor != nil { pendingScrollAnchor = nil }
    }

    public func setOpenedPhoto(_ photoID: PhotoID?) {
        openedPhotoID = photoID
        if let photoID {
            if !selectedPhotoIDs.contains(photoID) { selectedPhotoIDs = [photoID] }
        } else {
            selectedPhotoIDs = []
        }
    }

    public func removePhotoFromSelection(_ id: PhotoID) {
        selectedPhotoIDs.remove(id)
        if openedPhotoID == id { openedPhotoID = nil }
    }

    public func togglePhotoSelection(_ id: PhotoID) {
        apply(.toggle(id))
    }

    public func beginSelection() {
        apply(.begin)
    }

    public func finishSelection() {
        apply(.finish)
    }

    public func clearPhotoSelection() {
        pendingSelections.removeAll()
        selectedPhotoIDs = []
        selectionAnchor = nil
    }

    public func selectAllPhotos() {
        apply(.all)
    }

    public func selectRange(to id: PhotoID) {
        apply(.range(id))
    }

    public var photoToEdit: PhotoID? {
        selectionAnchor ?? photos.first(where: { selectedPhotoIDs.contains($0.id) })?.id
    }

    private var isPagingFreshResult: Bool {
        paging == .progressive && task != nil && publication != .complete
    }

    private func apply(_ command: SelectionCommand) {
        if paging == .progressive {
            switch command {
            case .toggle, .begin, .all:
                isSelecting = true
            case .finish:
                isSelecting = false
                selectionAnchor = nil
            case .range:
                break
            }
        }

        if !pendingSelections.isEmpty {
            pendingSelections.append(command)
            return
        }

        switch command {
        case .toggle(let id):
            if selectedPhotoIDs.contains(id) {
                selectedPhotoIDs.remove(id)
            } else {
                selectedPhotoIDs.insert(id)
            }
            if paging == .progressive { selectionAnchor = id }
        case .begin:
            selectionAnchor = openedPhotoID ?? selectedPhotoIDs.first
        case .finish:
            break
        case .all:
            if isPagingFreshResult {
                pendingSelections.append(command)
                return
            }
            selectedPhotoIDs.formUnion(photos.lazy.map(\.id))
            if paging == .progressive { selectionAnchor = photos.first?.id }
        case .range(let id, let savedAnchor):
            selectRange(to: id, from: savedAnchor ?? selectionAnchor)
        }
    }

    private func selectRange(to id: PhotoID, from anchor: PhotoID?) {
        guard let anchor else {
            apply(.toggle(id))
            return
        }
        guard let start = photos.firstIndex(where: { $0.id == anchor }),
              let end = photos.firstIndex(where: { $0.id == id }) else {
            if isPagingFreshResult {
                pendingSelections.append(.range(id, anchor: anchor))
            } else {
                apply(.toggle(id))
            }
            return
        }
        isSelecting = true
        selectedPhotoIDs.formUnion(photos[min(start, end)...max(start, end)].lazy.map(\.id))
        selectionAnchor = id
    }
}
