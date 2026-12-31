import AdjustmentUI
import AppKit
import Localization
import Combine
import EditorCore
import Foundation
import PhotoLibraryCore
import PresetCore
import RawProcessingCore
import SwiftUI

struct ScanProgress: Equatable {
    var libraryID: LibraryID
    var indexedCount: Int
    var failedCount: Int
    var isFinished: Bool

    var summary: String {
        let photosPart = indexedCount == 1
            ? L10n.t("1 photo")
            : "\(indexedCount) " + L10n.t("photos")
        if isFinished {
            return failedCount == 0
                ? photosPart
                : "\(photosPart), \(failedCount) " + L10n.t("skipped")
        }
        return "\(L10n.t("Scanning —")) \(indexedCount) " + L10n.t("found")
    }
}

struct ExportState: Equatable {
    var photoID: PhotoID
    var filename: String
    var isFinished: Bool
    var resultPath: String?
    /// Phase 5 Task 5.2: `true` when this export finished by being skipped
    /// under `.skip` collision policy -- nothing was written, and the sheet
    /// must say so plainly rather than reusing the "Exported" success copy
    /// (design spec §8.3: never disguise a skip as success).
    var wasSkipped: Bool = false
}

/// Every user-facing choice `ExportSheet` collects, bundled so
/// `LibraryViewModel.export(photo:to:options:)` takes one value instead of a
/// long positional-argument list. 1:1 with `RawProcessingCore.ExportRequest`'s
/// own new fields (design spec §6.11); `LibraryViewModel` maps this straight
/// across when it builds the request.
struct MacExportOptions: Equatable {
    var format: ExportFormat
    var quality: Double
    var bitDepth: ExportBitDepth
    var maximumWidth: Int?
    var maximumHeight: Int?
    var dpi: Double?
    var exifRetentionPolicy: ExifRetentionPolicy
    var namingTemplate: ExportNamingTemplate
    var collisionPolicy: ExportCollisionPolicy
    var watermark: Watermark?

    static let `default` = MacExportOptions(
        format: .jpeg,
        quality: 0.9,
        bitDepth: .eightBit,
        maximumWidth: nil,
        maximumHeight: nil,
        dpi: nil,
        exifRetentionPolicy: .preserveAll,
        namingTemplate: .default,
        collisionPolicy: .default,
        watermark: nil
    )
}

enum MacGridDensity: String, CaseIterable, Identifiable {
    case compact
    case standard
    case large

    var id: Self { self }

    var minimumWidth: CGFloat {
        switch self {
        case .compact: return 132
        case .standard: return 180
        case .large: return 260
        }
    }

    var maximumWidth: CGFloat {
        switch self {
        case .compact: return 190
        case .standard: return 260
        case .large: return 360
        }
    }
}

/// Owns library-level state: which folders exist, which photos are in them, and
/// which photo is open.
@MainActor
public final class LibraryViewModel: ObservableObject {
    @Published private(set) var libraries: [LibraryFolder] = [] {
        didSet {
            updateBurstGrouping(photos: visiblePhotos)
            watchFolders()
        }
    }
    @Published private(set) var photos: [PhotoAsset] = [] {
        didSet { libraryQuery.refreshSource(loadedPhotosLibraryID, keepingCurrentRun: isMergingScanPhotos) }
    }

    /// Selection is read-only from the outside.
    ///
    /// Addendum §3.1: moving away from a photo has to flush its edits first,
    /// and that is asynchronous — a plain `didSet` can't hold the UI back until
    /// the sidecar is actually written. Views go through
    /// `requestSelectPhoto(_:)` / `requestSelectLibrary(_:)` (or the bindings
    /// below) instead, and the selection only changes once the write lands.
    @Published private(set) var selectedLibraryID: LibraryID? {
        didSet {
            guard selectedLibraryID != oldValue else { return }
            loadedPhotosLibraryID = nil
            discardPendingScanPhotos()
            nextScanMerge = .now
            userChangedPhotoIDs.removeAll()
            showsOnlyNewPhotos = false
            libraryQuery.resetSource()
        }
    }
    @Published private(set) var selectedPhotoID: PhotoID?
    /// 1 after a step to the next photo, -1 after one to the previous photo.
    private var photoStep = 1
    var selectedPhotoIDs: Set<PhotoID> { libraryQuery.selectedPhotoIDs }
    var visiblePhotos: [PhotoAsset] { libraryQuery.photos }
    /// The photos of the grid, for the filmstrip and the next and previous photo.
    /// The open photo keeps its place when a change, such as a flag, hides it
    /// from the grid, so that moving on continues from there. It is missing while
    /// the grid is still being read and has not reached it.
    var filmstripPhotos: [PhotoAsset] {
        var result = visiblePhotos
        guard let selectedPhotoID, !result.contains(where: { $0.id == selectedPhotoID }),
              let selectedPhoto else { return result }
        let sort = libraryQuery.photosSort
        var place = result.startIndex, end = result.endIndex
        while place < end {
            let middle = (place + end) / 2
            if sort.places(result[middle], before: selectedPhoto) { place = middle + 1 } else { end = middle }
        }
        guard place < result.endIndex || libraryQuery.holdsEveryPhoto else { return result }
        result.insert(selectedPhoto, at: place)
        return result
    }
    var pendingScrollAnchor: PhotoID? { libraryQuery.pendingScrollAnchor }
    var isSelecting: Bool { libraryQuery.isSelecting }
    var selectionAnchor: PhotoID? { libraryQuery.selectionAnchor }

    var searchText: String {
        get { libraryQuery.searchText }
        set { libraryQuery.updateSearchText(newValue) }
    }
    var sort: PhotoSort {
        get { libraryQuery.parameters.sort }
        set { libraryQuery.updateParameters { $0.sort = newValue } }
    }
    var ratingFilter: PhotoRatingFilter? {
        get { libraryQuery.parameters.rating }
        set { libraryQuery.updateParameters { $0.rating = newValue } }
    }
    var colorLabelFilter: PhotoColorLabelFilter? {
        get { libraryQuery.parameters.colorLabel }
        set { libraryQuery.updateParameters { $0.colorLabel = newValue } }
    }
    var flagFilter: PhotoFlag? {
        get { libraryQuery.parameters.flag }
        set { libraryQuery.updateParameters { $0.flag = newValue } }
    }
    var hasEditsFilter: Bool? {
        get { libraryQuery.parameters.hasEdits }
        set { libraryQuery.updateParameters { $0.hasEdits = newValue } }
    }
    var formatFilter: String? {
        get { libraryQuery.parameters.format }
        set { libraryQuery.updateParameters { $0.format = newValue } }
    }
    var cameraFilter: String? {
        get { libraryQuery.parameters.camera }
        set { libraryQuery.updateParameters { $0.camera = newValue } }
    }
    var lensFilter: String? {
        get { libraryQuery.parameters.lens }
        set { libraryQuery.updateParameters { $0.lens = newValue } }
    }
    var keywordFilter: String? {
        get { libraryQuery.parameters.keyword }
        set { libraryQuery.updateParameters { $0.keyword = newValue } }
    }
    var captureDateStartFilter: Date? {
        get { libraryQuery.parameters.captureDate?.start }
        set {
            libraryQuery.updateParameters {
                var range = $0.captureDate ?? PhotoDateRange()
                range.start = newValue
                $0.captureDate = range.start == nil && range.end == nil ? nil : range
            }
        }
    }
    var captureDateEndFilter: Date? {
        get { libraryQuery.parameters.captureDate?.end }
        set {
            libraryQuery.updateParameters {
                var range = $0.captureDate ?? PhotoDateRange()
                range.end = newValue
                $0.captureDate = range.start == nil && range.end == nil ? nil : range
            }
        }
    }
    /// Rejects are excluded from batch export by default; the export sheet
    /// opts in explicitly for a deliberate reject-inclusive export.
    @Published var includeRejectedInBatchExport = false
    @Published var gridDensity: MacGridDensity = .standard
    let saveCounts = PhotoSaveCounts()
    /// Phase 3 Task 3.4: the most recent batch sync that actually changed
    /// something, kept around for exactly one "Undo Batch Sync" -- `nil`
    /// whenever there's nothing to undo (no batch sync has happened yet, a
    /// gesture's diff was empty, or the last one was already undone).
    @Published private(set) var lastBatchTransaction: BatchAdjustmentTransaction?
    /// Phase 2.2 (spec §6.2): the most recently copied adjustments, or
    /// `nil` if nothing has been copied yet this session. UI-only -- never
    /// written to any photo's sidecar.
    @Published private(set) var adjustmentClipboard: AdjustmentClipboard?
    @Published var adjustmentTransferAction: AdjustmentTransferAction?
    @Published private(set) var isSyncingSettings = false
    @Published private(set) var scanProgress: ScanProgress?
    @Published private(set) var exportState: ExportState?
    /// Phase 5 Task 5.1: live per-file status for the batch export currently
    /// running (or the most recently finished one, left visible until a new
    /// batch starts or the sheet is closed via `closeBatchExportSheet()`) --
    /// one entry per photo in `selectedPhotoIDs` at the moment the batch
    /// started. Populated and driven by `startBatchExport(to:options:)`.
    @Published private(set) var batchExportItems: [BatchExportItem] = []
    @Published private(set) var isBatchExporting = false
    @Published private(set) var startupFailure: String?
    @Published var alert: UserAlert?
    @Published var sourceAddConfirmation: LibrarySourceAddConfirmation?
    @Published var comparisonSelection: PhotoComparisonSelection?
    @Published var burstPicker: PhotoBurstPicker?
    /// A sheet that has its own keys for rating and flags is open.
    /// The dialog that shows Lightroom's edits.
    @Published var lightroomImport: LightroomImport?
    /// The last import, until its message is closed.
    @Published var finishedLightroomImport: LightroomImport?
    var isReviewingPhotos: Bool {
        comparisonSelection != nil || burstPicker != nil || lightroomImport != nil || isShowingStarStack || skyColor != nil
    }
    /// Goes on when its window is closed. The bar below the library shows it then.
    @Published private(set) var starStack: StarStackSession?
    @Published var isShowingStarStack = false
    var starStacker = StarStacker()
    /// The finished stack until the scan has found its file.
    /// Their windows are gone, but the last one may still take its file away.
    private var closingStarStacks: [StarStackSession] = []
    private var awaitedStack: AwaitedStack?
    private struct AwaitedStack {
        var libraryID: LibraryID
        var path: String
        /// What was selected when the work began.
        var selection: Set<PhotoID> = []
        var opens = false
    }
    /// New photos that the index does not know yet, and what they start with.
    /// There can be several, when the user is quick.
    private var newSkies: [NewSky] = []
    private struct NewSky {
        var libraryID: LibraryID
        var path: String
        var adjustments: PhotoAdjustments
    }
    /// The last one of them that was given its settings.
    private(set) var brightening: Task<Void, Never>?
    /// Opens a new photo when it has its settings. There is only one, and
    /// whatever the user chooses ends it.
    private(set) var newPhotoOpening: Task<Void, Never>?
    /// The window for the colours of a stack and the map of the stars.
    @Published private(set) var skyColor: SkyColorSession?
    private var closingSkyColors: [SkyColorSession] = []
    /// The next stack is often from the same journey.
    private var skyJourney: SkyColorSession.Journey?
    static let skyTasteKey = SkyColorSession.Taste.storageKey
    /// The map of the stars over the photo in the editor.
    let skyMap = SkyMapState()
    @Published var isShowingExportSheet = false
    @Published var isShowingBatchExportSheet = false
    /// UI-only trigger so menu commands can ask `EditorView` to center on the
    /// focus point without storing viewport state on `EditorSession`.
    @Published private(set) var focusZoomRequestCount: UInt64 = 0

    func requestZoomToFocusPoint() {
        focusZoomRequestCount &+= 1
    }

    let editor = EditorSession()
    let presetLibrary = PresetLibraryViewModel()

    /// Views only ever hold `@EnvironmentObject var model: LibraryViewModel`
    /// and read `model.editor.*` through it — `editor` is never injected as its
    /// own environment object. Without this, `editor`'s own `@Published`
    /// mutations (a new photo opening, its preview arriving) never republish
    /// through `self`, so SwiftUI has nothing telling it to redraw: the
    /// inspector and preview pane show whatever editor state existed at the
    /// last unrelated `LibraryViewModel` publish, one selection behind.
    private var editorForwarding: AnyCancellable?
    /// Same reasoning as `editorForwarding`, for `presetLibrary`.
    private var presetLibraryForwarding: AnyCancellable?
    private var libraryQueryForwarding: AnyCancellable?
    private var burstGroupingUpdates: AnyCancellable?
    private var updaterForwarding: AnyCancellable?
    /// Finds photos that were added to a folder while the app is open.
    private(set) lazy var updater = LibraryUpdater(pollInterval: nil, dependencies: .init(
        change: { [weak self] in await self?.services?.libraryService.folderChange(libraryID: $0) ?? .unavailable },
        scan: { [weak self] in await self?.scanQuietly($0) },
        existingPhotos: { [weak self] ids, libraryID in
            await self?.services?.libraryService.existingPhotos(among: ids, inLibrary: libraryID) ?? ids
        },
        didScan: { [weak self] in await self?.showChanges($0) }
    ))
    private lazy var folderWatcher = FolderWatcher { [weak self] url in
        guard let self else { return }
        for library in libraries where library.rootURL == url { updater.check(library.id) }
    }
    /// Off until the grid applies the user's setting. The grid observes it
    /// directly, because it changes often while photos are compared.
    private(set) lazy var burstGrouping = PhotoBurstGrouping(isEnabled: false) { [weak self] photo in
        guard let source = await self?.thumbnailSource(for: photo) else { return nil }
        return await PhotoBurstGrouping.loadPrint(of: photo, url: source.url, thumbnails: source.thumbnails)
    }
    private(set) lazy var libraryQuery = LibraryQueryEngine(prepareFetchPage: { [weak self, fetchVisiblePage] in
        guard let self, loadedPhotosLibraryID != nil, let service = services?.libraryService else {
            return { _, _, _ in throw CancellationError() }
        }
        let indexStore = await service.indexStore
        return { query, cursor, limit in
            try Task.checkCancellation()
            return try await fetchVisiblePage(indexStore, query, cursor, limit)
        }
    })
    /// The grid publishes rows only after the editor's source snapshot is ready.
    private var loadedPhotosLibraryID: LibraryID?
    private let fetchVisiblePage: @Sendable (PhotoIndexStore, LibraryQuery, PhotoPageCursor?, Int) async throws -> PhotoPage

    private var services: AppServices?
    private var scanTask: Task<Void, Never>?

    /// Scanned photos not yet in `photos`. Each merge rebuilds and sorts the
    /// whole array on the main thread, so batches are collected between merges.
    private var pendingScanPhotos: [PhotoID: PhotoAsset] = [:]
    private var scanMergeTask: Task<Void, Never>?
    private var nextScanMerge = ContinuousClock.now
    private var isMergingScanPhotos = false
    private(set) var reloadsInFlight = 0
    /// Photos the user changed during a scan. A batch read before the change
    /// must not put the old values back; the reload after the scan is current.
    private var userChangedPhotoIDs: Set<PhotoID> = []
    /// Test seam: the wait between merges otherwise follows from their cost alone,
    /// so a small library still shows every batch as it arrives.
    var minimumScanMergeInterval: Duration = .zero
    /// Test seam: a test scans files that it has just written.
    var leavesArrivingFiles = true

    private var exportTask: Task<Void, Never>?
    private var batchExportTask: Task<Void, Never>?
    /// Rebuilt in `install(services:)` against `services.exporter` -- the
    /// same decoder/pipeline/render-service graph a single-photo export
    /// uses (and the one tests inject). The `BatchExportQueue()` default
    /// here only matters before `install(services:)` has run, which no
    /// action that reads it is reachable before.
    private var batchExportQueue = BatchExportQueue()
    private var hasBootstrapped = false
    @Published private(set) var hasRestoredLibraries = false

    /// Only ever holds the most recent request: clicking three thumbnails
    /// quickly should land on the third, not walk through all of them.
    private var pendingSelection: SelectionRequest?
    private var isApplyingSelection = false
    private(set) var applyingSelections: Task<Void, Never>?

    /// Reading a sidecar is asynchronous, so a fast A→B can land B's selection
    /// while A's read is still out. The token is what lets a late read tell
    /// that it is answering a question nobody is asking any more.
    private var openTask: Task<Void, Never>?
    private var selectionGeneration: UInt64 = 0

    private enum SelectionRequest: Equatable {
        /// With the folder it is in, because that may change before its turn.
        case photo(PhotoID?, in: LibraryID?)
        case library(LibraryID?)
    }

    /// Phase 3 Task 3.3: `BatchAdjustmentSyncService`'s load/save closures
    /// are keyed by `PhotoID` alone (it has no concept of "the currently
    /// open library"), so these map back to a `PhotoAsset` via `photos`
    /// before delegating to `services.libraryService` -- the same
    /// `PhotoAsset`-keyed API `loadAdjustments`/`saveAdjustments` already
    /// use for the open photo.
    private struct BatchSyncPhotoUnavailable: Error {}

    private lazy var batchSyncService = BatchAdjustmentSyncService(
        loadAdjustments: { [weak self] id in
            guard let self, let (services, asset) = await self.batchSyncTarget(for: id) else {
                throw BatchSyncPhotoUnavailable()
            }
            // Routes through `services.loadAdjustments`, not
            // `services.libraryService.adjustments(for:)` directly -- the
            // same seam the currently-open photo's own load/save already
            // goes through, generic over *any* `PhotoAsset`, not just the
            // open one. It also leaves a damaged file in place, so that
            // opening the photo tells the user. Tests override this seam
            // (`AppTestSupport.makeServices(loadAdjustments:saveAdjustments:)`)
            // to observe every write, target photos included.
            return try await services.loadAdjustments(asset)
        },
        saveAdjustments: { [weak self] adjustments, id in
            guard let self, let (services, asset) = await self.batchSyncTarget(for: id) else {
                throw BatchSyncPhotoUnavailable()
            }
            try await services.saveAdjustments(adjustments, asset)
        },
        cameraKelvin: { [weak self] id in
            guard let self, let (services, asset) = await self.batchSyncTarget(for: id),
                  let url = await services.libraryService.sourceURL(for: asset) else { return nil }
            return await services.cameraWhiteBalance.baseline(at: url)?.temperatureKelvin
        }
    )

    private func photo(for id: PhotoID) -> PhotoAsset? {
        photos.first { $0.id == id } ?? pendingScanPhotos[id]
    }

    /// The grid reads the index and can show a scanned photo before it is merged.
    private func sourcePhotos(withIDs ids: Set<PhotoID>) -> [PhotoAsset] {
        let merged = photos.filter { ids.contains($0.id) }
        guard merged.count < ids.count, !pendingScanPhotos.isEmpty else { return merged }
        let missing = ids.subtracting(merged.lazy.map(\.id)).compactMap { pendingScanPhotos[$0] }
        return missing.isEmpty ? merged : Self.orderedForDisplay(merged + missing)
    }

    private func batchSyncTarget(for id: PhotoID) async -> (AppServices, PhotoAsset)? {
        guard let services else { return nil }
        if let asset = photo(for: id) { return (services, asset) }
        let index = await services.libraryService.indexStore
        guard let asset = try? index.photo(id: id) else { return nil }
        return (services, asset)
    }

    public convenience init() {
        self.init { indexStore, query, cursor, limit in
            try indexStore.page(matching: query, after: cursor, limit: limit)
        }
    }

    init(fetchVisiblePage: @escaping @Sendable (PhotoIndexStore, LibraryQuery, PhotoPageCursor?, Int) async throws -> PhotoPage) {
        self.fetchVisiblePage = fetchVisiblePage
        editorForwarding = editor.objectWillChange.sink { [weak self] in
            guard self?.editor.isCommittingBrushMaskGesture != true else { return }
            self?.objectWillChange.send()
        }
        presetLibraryForwarding = presetLibrary.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }

        libraryQueryForwarding = libraryQuery.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
        burstGroupingUpdates = libraryQuery.$photos.sink { [weak self] photos in
            self?.updateBurstGrouping(photos: photos)
        }
        updaterForwarding = updater.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
    }

    private func install(services: AppServices) {
        self.services = services
        batchExportQueue = BatchExportQueue(exporter: services.exporter)
        editor.attach(dependencies: services.editorDependencies.addingBatchGestureHooks(
            onBegin: { [weak self] baseline in
                self?.beginBatchGesture(baseline: baseline)
            },
            onEnd: { [weak self] after, isReset in
                self?.endBatchGesture(after: after, isReset: isReset)
            },
            onResume: { [weak self] baseline in
                self?.resumeBatchGesture(baseline: baseline)
            }
        ))
        editor.onSaved = { [weak self] photoID, hasEdits in
            self?.updateEditBadge(photoID: photoID, hasEdits: hasEdits)
        }
        editor.upcomingPhoto = { [weak self] in await self?.upcomingPhoto() }
        presetLibrary.attach(myRepository: services.myPresetsRepository)
    }

    /// Test seam: wires already-built services and reads current state from
    /// them, skipping the Application Support discovery `bootstrap()` does.
    ///
    /// Everything downstream — the flush-before-transition rule, the selection
    /// token, the edit badge — is the production code path; only where the
    /// services come from differs.
    func attachForTesting(services: AppServices) async {
        hasBootstrapped = true
        hasRestoredLibraries = true
        install(services: services)
        libraries = await services.libraryService.knownLibraries()
    }

    /// Test seam: loads the photo list for a library without going through a
    /// selection transition, so a test can set up state before exercising one.
    func selectForTesting(libraryID: LibraryID?) async {
        selectedLibraryID = libraryID
        presetLibrary.updateLibraryRepository(
            selectedLibrary.map { FilePresetRepository(scope: .libraryPresets(libraryRootURL: $0.rootURL)) }
        )
        selectedPhotoID = nil
        libraryQuery.setOpenedPhoto(nil)
        await reloadPhotos()
    }

    // MARK: - Selection

    /// Asks to open a photo. The change lands once the current photo's edits
    /// are safely on disk; if that write fails, the selection stays put.
    /// - Parameter libraryID: The folder of the photo, by default the one on screen.
    func requestSelectPhoto(_ photoID: PhotoID?, in libraryID: LibraryID? = nil) {
        guard photoID != selectedPhotoID else { return }
        // Reject late brush callbacks while the current photo's edits flush.
        editor.cancelBrushMaskGesture()
        enqueue(.photo(photoID, in: libraryID ?? selectedLibraryID))
    }

    func requestSelectLibrary(_ libraryID: LibraryID?) {
        guard libraryID != selectedLibraryID else { return }
        enqueue(.library(libraryID))
    }

    func toggleMultiSelect(_ photoID: PhotoID) {
        libraryQuery.togglePhotoSelection(photoID)
    }

    func beginSelection() {
        libraryQuery.beginSelection()
    }

    func finishSelection() {
        libraryQuery.finishSelection()
    }

    func clearSelection() {
        libraryQuery.clearPhotoSelection()
    }

    func selectAllVisible() {
        libraryQuery.selectAllPhotos()
    }

    func selectRange(to photoID: PhotoID) {
        libraryQuery.selectRange(to: photoID)
    }

    func compareSelectedPhotos() {
        guard selectedPhotoIDs.count == 2 else { return }
        comparisonSelection = PhotoComparisonSelection(
            selectedIDs: selectedPhotoIDs, photos: visiblePhotos
        ) ?? PhotoComparisonSelection(selectedIDs: selectedPhotoIDs, photos: sourcePhotos(withIDs: selectedPhotoIDs))
    }

    // MARK: - Bursts

    private struct BurstContext: Hashable {
        let libraryID: LibraryID?
        let isOnline: Bool
    }

    private func updateBurstGrouping(photos: [PhotoAsset]) {
        burstGrouping.update(photos: photos, context: BurstContext(
            libraryID: selectedLibraryID, isOnline: selectedLibrary?.isOnline ?? false
        ))
    }

    private func thumbnailSource(for photo: PhotoAsset) -> (url: URL?, thumbnails: ThumbnailProvider?) {
        let folder = libraries.first { $0.id == photo.libraryID }
        return (folder.flatMap { $0.isOnline ? photo.url(inLibraryRootedAt: $0.rootURL) : nil }, thumbnailProvider)
    }

    func loadThumbnailData(for photo: PhotoAsset) async -> Data? {
        let source = thumbnailSource(for: photo)
        return await source.thumbnails?.bestThumbnailData(
            for: photo, showsEdits: EditedThumbnails.isOn, version: saveCounts.version(of: photo)
        ) {
            guard let url = source.url else { throw ThumbnailError.unavailableOffline(photo.id) }
            return url
        }
    }

    func loadFaceCheck(for photo: PhotoAsset) async -> FaceCheck? {
        await FaceCheck.load(rawAt: thumbnailSource(for: photo).url)
    }

    func toggleMultiSelect(_ burst: PhotoBurst) {
        let ids = burst.photos.map(\.id)
        let selectsAll = !selectedPhotoIDs.isSuperset(of: ids)
        for id in ids where selectedPhotoIDs.contains(id) != selectsAll { toggleMultiSelect(id) }
    }

    func selectRange(to burst: PhotoBurst) {
        for photo in burst.photos { selectRange(to: photo.id) }
    }

    func pickFromBurst(_ burst: PhotoBurst, startingAt photoID: PhotoID? = nil) {
        burstPicker = PhotoBurstPicker(burst: burst, startingAt: photoID, bursts: burstGrouping.bursts) { [weak self] in
            await self?.saveBurstFlags($0) ?? []
        }
    }

    private func saveBurstFlags(_ changes: [PhotoBurstPicker.Change]) async -> Set<PhotoID> {
        guard let services else { return Set(changes.map(\.photo.id)) }
        var failed: Set<PhotoID> = []
        for change in changes {
            do {
                try await services.libraryService.setFlag(change.flag, for: change.photo)
            } catch {
                failed.insert(change.photo.id)
            }
        }
        await reloadPhotos(afterChanging: changes.map(\.photo.id))
        return failed
    }

    func loadComparisonPreview(for photo: PhotoAsset, targetPixelDimension: Int) async throws -> PhotoComparisonPreview {
        guard let services,
              let folder = await services.libraryService.library(id: photo.libraryID),
              folder.isOnline else { throw LibraryBrowserResolutionError.sourceUnavailable }
        let adjustments = try await services.libraryService.readAdjustments(for: photo)
        return try await .load(
            photo: photo, url: photo.url(inLibraryRootedAt: folder.rootURL),
            adjustments: adjustments, targetPixelDimension: targetPixelDimension, renderer: services.previewRenderer
        )
    }

    func setComparisonRating(_ rating: Int, for photo: PhotoAsset) async throws {
        guard let services else { throw LibraryBrowserResolutionError.sourceUnavailable }
        try await services.libraryService.setRating(rating, for: photo)
        await reloadPhotos(afterChanging: [photo.id])
    }

    func setComparisonColorLabel(_ label: PhotoColorLabel?, for photo: PhotoAsset) async throws {
        guard let services else { throw LibraryBrowserResolutionError.sourceUnavailable }
        try await services.libraryService.setColorLabel(label, for: photo)
        await reloadPhotos(afterChanging: [photo.id])
    }

    func editSelectedPhotos() {
        guard let photoID = libraryQuery.photoToEdit else { return }
        requestSelectPhoto(photoID)
    }

    func acknowledgeScrollToAnchor() {
        libraryQuery.acknowledgeScrollToAnchor()
    }

    // MARK: - Curation metadata

    func setRatingForSelectedPhoto(_ rating: Int, targets: [PhotoAsset]? = nil) {
        let targets = targets ?? curationTargets
        guard let services, !targets.isEmpty else { return }
        Task { [weak self] in
            var firstError: Error?
            for photo in targets {
                do {
                    try await services.libraryService.setRating(rating, for: photo)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            await self?.reloadPhotos(afterChanging: targets.map(\.id))
            if let firstError {
                self?.alert = UserAlert(title: L10n.t("Couldn't save rating"), error: firstError)
            }
        }
    }

    var curationTargets: [PhotoAsset] {
        if let selectedPhoto { return [selectedPhoto] }
        return sourcePhotos(withIDs: selectedPhotoIDs)
    }

    private var digitShortcutTargets: [PhotoAsset] {
        let current = selectedPhoto ?? (editor.photo?.id == selectedPhotoID ? editor.photo : nil)
        if let current, selectedPhotoIDs.count <= 1 || !selectedPhotoIDs.contains(current.id) {
            return [current]
        }

        // Resolve the retained selection against the editor's unfiltered
        // source list, since the shortcut can remove rows from the grid.
        var targets = sourcePhotos(withIDs: selectedPhotoIDs)
        if let current, !targets.contains(where: { $0.id == current.id }) {
            targets.append(current)
        }
        return targets
    }

    var canApplyPhotoDigitShortcut: Bool {
        !isReviewingPhotos && !digitShortcutTargets.isEmpty
    }

    func applyPhotoDigitShortcut(_ action: PhotoDigitShortcut) {
        let targets = digitShortcutTargets
        switch action {
        case .rating(let rating): setRatingForSelectedPhoto(rating, targets: targets)
        case .colorLabel(let label): setColorLabel(label, for: targets)
        }
    }

    func setColorLabel(_ label: PhotoColorLabel?, for photos: [PhotoAsset]) {
        guard let services, !photos.isEmpty else { return }
        Task {
            var firstError: Error?
            for photo in photos {
                do {
                    try await services.libraryService.setColorLabel(label, for: photo)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            await reloadPhotos(afterChanging: photos.map(\.id))
            if let firstError {
                alert = UserAlert(title: L10n.t("Couldn't save color label"), error: firstError)
            }
        }
    }

    func setFlagForSelectedPhoto(_ flag: PhotoFlag) {
        guard let photoID = selectedPhotoID, let services, let photo = photo(for: photoID) else { return }
        Task { [weak self] in
            do {
                try await services.libraryService.setFlag(flag, for: photo)
                await self?.reloadPhotos(afterChanging: [photoID])
            } catch {
                self?.alert = UserAlert(title: L10n.t("Couldn't save flag"), error: error)
            }
        }
    }

    func setKeywordsForPhoto(_ photoID: PhotoID, inputs: [String]) {
        guard let services, let photo = photo(for: photoID) else { return }
        Task { [weak self] in
            do {
                try await services.libraryService.setKeywords(inputs, for: photo)
                await self?.reloadPhotos(afterChanging: [photoID])
            } catch {
                self?.alert = UserAlert(title: L10n.t("Couldn't save keywords"), error: error)
            }
        }
    }

    func setKeywordsForSelectedPhoto(_ inputs: [String]) {
        guard let photoID = selectedPhotoID else { return }
        setKeywordsForPhoto(photoID, inputs: inputs)
    }

    var hasCatalogFilters: Bool { libraryQuery.parameters.hasFilters }

    func clearCatalogFilters() {
        libraryQuery.clearCatalogFilters()
    }

    private var batchGesture: BatchAdjustmentSyncService.Gesture?
    /// The open photo and selection the latest batch gesture started with.
    private var batchGestureOrigin: (source: PhotoID, selection: Set<PhotoID>)?
    private(set) var pendingBatchOperation: Task<Void, Never>?

    /// Batch steps that are still writing to other photos.
    private var batchWorkCount = 0 {
        didSet {
            guard batchWorkCount == 0 else { return }
            let waiting = batchWorkWaiters
            batchWorkWaiters = []
            waiting.forEach { $0.resume() }
        }
    }
    private var batchWorkWaiters: [CheckedContinuation<Void, Never>] = []
    var hasBatchWork: Bool { batchWorkCount > 0 }

    /// Quitting while a slider is held counts as releasing it. Returns whether
    /// a drag was open.
    @discardableResult
    func endOpenBatchDrag() -> Bool {
        guard batchGesture != nil else { return false }
        editor.commitContinuousEdit()
        editor.endAdjustmentGesture()
        // The editor ignores the end of a drag when its photo was closed.
        batchGesture = nil
        return true
    }

    /// Quitting before this returns would leave some photos without the change.
    func finishBatchWork() async {
        while hasBatchWork {
            await withCheckedContinuation { batchWorkWaiters.append($0) }
        }
    }

    private func beginBatchGesture(baseline: PhotoAdjustments) {
        batchGesture = nil
        batchGestureOrigin = nil
        guard !isSyncingSettings, let source = editor.photo?.id, selectedPhotoIDs.count > 1 else { return }
        batchGesture = .init(
            sourcePhotoID: source, targetPhotoIDs: selectedPhotoIDs, sourceBaseline: baseline
        )
        batchGestureOrigin = (source, selectedPhotoIDs)
    }

    /// A drag that goes on after a long pause is a new batch step, but only
    /// for the photos it started with.
    private func resumeBatchGesture(baseline: PhotoAdjustments) {
        guard let origin = batchGestureOrigin, origin.source == editor.photo?.id,
              origin.selection == selectedPhotoIDs else {
            batchGestureOrigin = nil
            return
        }
        beginBatchGesture(baseline: baseline)
    }

    private func endBatchGesture(after: PhotoAdjustments, isReset: Bool) {
        guard let gesture = batchGesture else { return }
        batchGesture = nil
        guard editor.photo?.id == gesture.sourcePhotoID, !gesture.targetPhotoIDs.isEmpty,
              !AdjustmentPatch.modifiedFields(in: after, comparedTo: gesture.sourceBaseline).isEmpty else { return }

        let id = UUID()
        let previous = pendingBatchOperation
        let commit = Task { [weak self] () -> BatchAdjustmentTransaction? in
            await previous?.value
            guard let self else { return nil }
            var transaction = await batchSyncService.commitGesture(gesture, sourceAfter: after, isReset: isReset)
            transaction.id = id
            lastBatchTransaction = transaction
            await refreshBatchEditBadges(for: transaction)
            return transaction
        }
        batchWorkCount += 1
        pendingBatchOperation = Task {
            _ = await commit.value
            batchWorkCount -= 1
        }
        editor.registerBatchUndo(id: id) { [weak self] in
            guard let self else { return }
            let previous = pendingBatchOperation
            batchWorkCount += 1
            pendingBatchOperation = Task { [weak self] in
                defer { self?.batchWorkCount -= 1 }
                await previous?.value
                guard let self, let transaction = await commit.value else { return }
                let summary = await revertBatch(transaction)
                if summary.failed > 0 || summary.skipped > 0 {
                    alert = UserAlert(
                        title: L10n.t("Undo Batch Sync"), message: Self.batchUndoSummaryMessage(summary)
                    )
                }
            }
        }
    }

    /// Guards `undoLastBatchTransaction()` against a second, concurrent
    /// call while the first is still running (e.g. a double-click on "Undo
    /// Batch Sync" before the menu has re-disabled itself) -- both calls
    /// would otherwise start reverting the *same* transaction, and while
    /// `BatchAdjustmentSyncService`'s own `targetsInFlight` guard (Task 3.4
    /// independent review, Finding 2) stops that from corrupting any
    /// target's data, it would still surface a confusing spurious "1
    /// failed" from the second call alone racing the first.
    private var isUndoingLastBatchTransaction = false

    /// Phase 3 Task 3.4: reverts `lastBatchTransaction` (`before[id]` merged
    /// back onto each target's *current* adjustments -- not a blind
    /// overwrite, so anything a target picked up since the sync survives),
    /// then refreshes the grid's edit badge for every target the original
    /// sync actually wrote to, from the ground truth left on disk rather
    /// than assuming the revert made it neutral.
    ///
    /// Independent review of Task 3.4, Finding 4: only consumes the
    /// transaction when every target it touched reverted cleanly
    /// (`summary.failed == 0`). A partial failure keeps `lastBatchTransaction`
    /// around so choosing "Undo Batch Sync" again retries -- safely, since
    /// `BatchAdjustmentSyncService.undo(_:)`'s own conflict check (Finding 1's
    /// fix) means a target already reverted by the first attempt no longer
    /// matches its recorded `after` value and is `skipped`, not re-reverted,
    /// on the retry.
    ///
    /// Independent review of the Task 3.4 follow-up round itself, Finding 1:
    /// a brand-new, unrelated batch sync landing in `endBatchGesture` while
    /// this `await` is in flight replaces `lastBatchTransaction` with its
    /// own transaction -- this function must only write back to
    /// `lastBatchTransaction` if it's still the exact transaction (by `id`)
    /// this call started with, or it would clear/leave-for-retry a
    /// completely different, newer transaction the user never asked to
    /// touch.
    @discardableResult
    func undoLastBatchTransaction() async -> BatchAdjustmentSyncService.BatchUndoSummary? {
        guard !isSyncingSettings, !isUndoingLastBatchTransaction, let transaction = lastBatchTransaction else { return nil }
        isUndoingLastBatchTransaction = true
        batchWorkCount += 1
        defer {
            isUndoingLastBatchTransaction = false
            batchWorkCount -= 1
        }

        let openTarget = (editor.photo?.id).flatMap { id in
            transaction.results[id] == .success ? id : nil
        }
        if openTarget != nil, !(await editor.flushPendingEdits()) { return nil }
        let previous = editor.adjustments
        editor.undoBatchSource(id: transaction.id)
        let summary = await revertBatch(transaction)
        if let openTarget, let (services, asset) = await batchSyncTarget(for: openTarget),
           let saved = try? await services.loadAdjustments(asset) {
            editor.receiveBatchRevert(saved, for: openTarget, replacing: previous)
        }
        return summary
    }

    private func revertBatch(_ transaction: BatchAdjustmentTransaction) async -> BatchAdjustmentSyncService.BatchUndoSummary {
        let summary = await batchSyncService.undo(transaction)
        if summary.failed == 0, lastBatchTransaction?.id == transaction.id {
            lastBatchTransaction = nil
        }
        await refreshBatchEditBadges(for: transaction)
        return summary
    }

    private func refreshBatchEditBadges(for transaction: BatchAdjustmentTransaction) async {
        for targetID in transaction.targetPhotoIDs where transaction.results[targetID] == .success {
            guard let (services, asset) = await batchSyncTarget(for: targetID),
                  let saved = try? await services.loadAdjustments(asset) else { continue }
            updateEditBadge(photoID: targetID, hasEdits: !saved.isNeutral)
        }
    }

    /// Phase 3 Task 3.4: "affected N, failed M, skipped K" report copy,
    /// following the same additive-parts convention (skip a count that's
    /// zero, join the rest with ", ") `PresetBrowserView.restoreSummaryMessage`
    /// already established for `PresetRestoreSummary`.
    nonisolated static func batchUndoSummaryMessage(_ summary: BatchAdjustmentSyncService.BatchUndoSummary) -> String {
        var parts: [String] = []
        if summary.affected > 0 { parts.append("\(summary.affected) \(L10n.t("reverted"))") }
        // A dedicated key, not the "failed" `PresetRestoreSummary` reuses --
        // that one reads fine on its own ("3 failed") but its zh-Hant
        // translation ("失敗") has no measure word, inconsistent with
        // "reverted"/"skipped" here (both "張…") once joined into one
        // photo-counting sentence.
        if summary.failed > 0 { parts.append("\(summary.failed) \(L10n.t("failed to revert"))") }
        if summary.skipped > 0 { parts.append("\(summary.skipped) \(L10n.t("skipped"))") }
        return parts.isEmpty ? L10n.t("Nothing to undo.") : parts.joined(separator: ", ")
    }

    // MARK: - Copy, paste and explicit sync

    var syncSettingsSources: [PhotoAsset] {
        if let source = editor.photo { return [source] }
        return sourcePhotos(withIDs: selectedPhotoIDs)
    }

    func copyAdjustments(groups: Set<AdjustmentSyncGroup> = AdjustmentSyncGroup.defaults) {
        guard editor.photo != nil, !groups.isEmpty else { return }
        adjustmentClipboard = .copying(from: editor.adjustments, groups: groups)
    }

    func pasteAdjustments(groups: Set<AdjustmentSyncGroup> = AdjustmentSyncGroup.all) {
        guard let clipboard = adjustmentClipboard?.restricted(to: groups),
              !clipboard.groups.isEmpty else { return }
        editor.pasteAdjustments(
            patch: clipboard.patch,
            geometry: clipboard.geometry,
            localAdjustments: clipboard.localAdjustments,
            brushMasks: clipboard.brushMasks
        )
    }

    @discardableResult
    func syncSettings(
        groups: Set<AdjustmentSyncGroup>,
        sourceID: PhotoID,
        targetIDs: Set<PhotoID>
    ) async -> BatchAdjustmentTransaction? {
        let targets = targetIDs.subtracting([sourceID])
        guard !groups.isEmpty, !targets.isEmpty, !isSyncingSettings else { return nil }
        isSyncingSettings = true
        batchWorkCount += 1
        defer {
            isSyncingSettings = false
            batchWorkCount -= 1
        }
        let editorValues = editor.photo?.id == sourceID ? editor.adjustments : nil
        await pendingBatchOperation?.value

        let adjustments: PhotoAdjustments
        if let editorValues {
            adjustments = editorValues
        } else {
            do {
                guard let (services, source) = await batchSyncTarget(for: sourceID) else {
                    throw BatchSyncPhotoUnavailable()
                }
                adjustments = try await services.loadAdjustments(source)
            } catch {
                alert = UserAlert(title: L10n.t("Sync Settings"), message: L10n.t("Couldn't open this photo"))
                return nil
            }
        }
        let clipboard = AdjustmentClipboard.copying(from: adjustments, groups: groups)
        let transaction = await batchSyncService.syncPatch(
            clipboard.patch,
            sourcePhotoID: sourceID,
            targetPhotoIDs: targets,
            brushMasks: clipboard.brushMasks,
            geometry: clipboard.geometry,
            localAdjustments: clipboard.localAdjustments
        )
        if transaction.results.values.contains(.success) { lastBatchTransaction = transaction }
        await refreshBatchEditBadges(for: transaction)

        let succeeded = transaction.results.values.filter { $0 == .success }.count
        let failed = transaction.results.count - succeeded
        alert = UserAlert(
            title: L10n.t("Sync Settings"),
            message: Self.batchSyncSummaryMessage(succeeded: succeeded, failed: failed)
        )
        return transaction
    }

    /// Summarizes the writes attempted on the selected sync targets.
    nonisolated static func batchSyncSummaryMessage(succeeded: Int, failed: Int) -> String {
        var parts: [String] = []
        if succeeded > 0 { parts.append("\(succeeded) \(L10n.t("synced"))") }
        if failed > 0 { parts.append("\(failed) \(L10n.t("failed to sync"))") }
        return parts.isEmpty ? L10n.t("Nothing to sync.") : parts.joined(separator: ", ")
    }

    /// For `List(selection:)` and anything else that needs a two-way binding.
    var photoSelection: Binding<PhotoID?> {
        Binding(
            get: { [weak self] in self?.selectedPhotoID ?? nil },
            set: { [weak self] in self?.requestSelectPhoto($0) }
        )
    }

    var librarySelection: Binding<LibraryID?> {
        Binding(
            get: { [weak self] in self?.selectedLibraryID ?? nil },
            set: { [weak self] in self?.requestSelectLibrary($0) }
        )
    }

    private func enqueue(_ request: SelectionRequest) {
        forgetNewPhoto()
        pendingSelection = request
        guard !isApplyingSelection else { return }
        isApplyingSelection = true
        applyingSelections = Task { [weak self] in
            await self?.applyPendingSelections()
        }
    }

    /// The user does something else, so nothing opens by itself any more.
    private func forgetNewPhoto() {
        if awaitedStack?.opens == true { awaitedStack = nil }
        newPhotoOpening?.cancel()
    }

    /// Serialised on purpose: two overlapping transitions could each flush the
    /// same dirty edit, or worse, commit out of order.
    private func applyPendingSelections() async {
        defer { isApplyingSelection = false }

        while let request = pendingSelection {
            pendingSelection = nil

            // Addendum §3.1: the edit reaches the sidecar before the UI moves on.
            guard await editor.flushPendingEdits() else {
                // The editor has already raised an actionable error. Stay
                // exactly where we are — including dropping queued requests,
                // since the user needs to deal with this before navigating.
                pendingSelection = nil
                forgetNewPhoto()
                return
            }

            switch request {
            case .photo(let photoID, let libraryID):
                if photoID == nil || libraryID == selectedLibraryID { commitPhotoSelection(photoID) }
            case .library(let libraryID):
                commitLibrarySelection(libraryID)
            }
        }
    }

    /// Keeps the grid badge in step with what was just written. Resetting a
    /// photo back to neutral clears it again, which is why this takes the flag
    /// rather than only ever setting it.
    private func updateEditBadge(photoID: PhotoID, hasEdits: Bool) {
        saveCounts.photoWasSaved(photoID)
        userChangedPhotoIDs.insert(photoID)
        pendingScanPhotos[photoID]?.hasEdits = hasEdits
        guard let index = photos.firstIndex(where: { $0.id == photoID }),
              photos[index].hasEdits != hasEdits else { return }
        photos[index].hasEdits = hasEdits
    }

    private func commitPhotoSelection(_ photoID: PhotoID?) {
        guard photoID != selectedPhotoID else { return }
        libraryQuery.returnToGrid(at: photoID == nil ? editor.photo?.id : nil)
        selectedPhotoID = photoID
        libraryQuery.setOpenedPhoto(photoID)
        handlePhotoSelectionChange()
    }

    private func commitLibrarySelection(_ libraryID: LibraryID?) {
        guard libraryID != selectedLibraryID else { return }
        newPhotoOpening?.cancel()
        if awaitedStack?.opens == true, awaitedStack?.libraryID != libraryID { awaitedStack = nil }
        selectedLibraryID = libraryID
        selectedPhotoID = nil
        libraryQuery.setOpenedPhoto(nil)
        handleLibrarySelectionChange()
    }

    var selectedLibrary: LibraryFolder? {
        guard let selectedLibraryID else { return nil }
        return libraries.first { $0.id == selectedLibraryID }
    }

    var selectedPhoto: PhotoAsset? {
        guard let selectedPhotoID else { return nil }
        return photo(for: selectedPhotoID)
    }

    var isExporting: Bool {
        guard let exportState else { return false }
        return !exportState.isFinished
    }

    var thumbnailProvider: ThumbnailProvider? { services?.thumbnailProvider }

    // MARK: - Startup

    func bootstrap() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        do {
            let services = try AppServices.makeDefault()
            install(services: services)
            // Spec §7: resolve every saved bookmark and re-take its scope.
            libraries = try await services.libraryService.restoreLibraries()
            hasRestoredLibraries = true
            lookForChanges()
            if selectedLibraryID == nil {
                // Nothing is open yet, so there is no edit to flush.
                commitLibrarySelection(
                    libraries.first(where: { $0.isOnline })?.id ?? libraries.first?.id
                )
            }
        } catch {
            startupFailure = (error as? LocalizedError)?.errorDescription
                ?? (error as NSError).localizedDescription
            alert = UserAlert(title: L10n.t("Rinascura couldn't start up"), error: error)
        }
    }

    // MARK: - Libraries

    func presentAddFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = L10n.t("Choose a photo folder")
        panel.message = L10n.t("Pick the folder on your drive that holds your RAW files.")
        panel.prompt = L10n.t("Add Folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await addLibrary(at: url) }
    }

    func addLibrary(at url: URL, confirmAmbiguousSource: LibraryID? = nil) async {
        guard let services else { return }
        do {
            let folder = try await services.libraryService.addLibrary(
                at: url, confirmAmbiguousSource: confirmAmbiguousSource
            )
            libraries = await services.libraryService.knownLibraries()
            requestSelectLibrary(folder.id)
            startScan(libraryID: folder.id)
        } catch LibraryError.ambiguousSource(let libraryID) {
            sourceAddConfirmation = .init(url: url, ambiguousLibraryID: libraryID)
        } catch {
            alert = UserAlert(title: L10n.t("Couldn't add that folder"), error: error)
        }
    }

    /// Spec §7: when a bookmark no longer resolves, the user re-picks the folder
    /// and the library keeps its identity — and therefore its edits.
    func presentRelinkPanel(for libraryID: LibraryID) {
        guard let library = libraries.first(where: { $0.id == libraryID }) else { return }
        let panel = NSOpenPanel()
        panel.title = "\(L10n.t("Reconnect")) \(library.displayName)"
        panel.message = L10n.t("Choose the folder again to restore access to your photos.")
        panel.prompt = L10n.t("Reconnect")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await relink(libraryID: libraryID, to: url) }
    }

    func relink(libraryID: LibraryID, to url: URL) async {
        guard let services else { return }
        do {
            _ = try await services.libraryService.relink(libraryID: libraryID, to: url)
            libraries = await services.libraryService.knownLibraries()
            await reloadPhotos()
            startScan(libraryID: libraryID)
            editor.retrySaveAfterReconnect(
                isReadOnly: !(libraries.first { $0.id == libraryID }?.isWritable ?? false)
            )
        } catch {
            alert = UserAlert(title: L10n.t("Couldn't reconnect that folder"), error: error)
        }
    }

    func removeLibrary(_ libraryID: LibraryID) async {
        guard let services else { return }
        if selectedLibraryID == libraryID { newPhotoOpening?.cancel() }
        if awaitedStack?.libraryID == libraryID { awaitedStack = nil }

        // Removing the folder the user is editing in takes the sidecar's
        // destination with it, so a pending edit has to land first. A failed
        // flush cancels the removal outright: losing the edit is far worse than
        // leaving the folder in the list, and the editor has already put an
        // actionable error on screen.
        if selectedLibraryID == libraryID {
            guard await editor.flushPendingEdits() else { return }
        }

        do {
            try await services.libraryService.removeLibrary(id: libraryID)
            updater.remove(libraryID)
            newSkies.removeAll { $0.libraryID == libraryID }
            libraries = await services.libraryService.knownLibraries()
            if selectedLibraryID == libraryID {
                // Safe to drop history now — it is already on disk.
                editor.close()
                commitLibrarySelection(libraries.first?.id)
            }
        } catch {
            alert = UserAlert(title: L10n.t("Couldn't remove that folder"), error: error)
        }
    }

    // MARK: - Virtual copies

    /// Phase 3 Task 3.5: creates an independently-editable "virtual copy" of
    /// `photo`, sharing its own RAW file on disk (never duplicated) but
    /// starting its own independent adjustments (an exact duplicate of
    /// `photo`'s own current edit, from this moment on). Reloads the grid
    /// so the new copy appears immediately, grouped next to its original.
    func duplicateAsVirtualCopy(_ photo: PhotoAsset, named name: String? = nil) async {
        guard let services else { return }
        do {
            try await services.libraryService.createVirtualCopy(of: photo, named: name)
        } catch {
            alert = UserAlert(title: L10n.t("Couldn't create a virtual copy"), error: error)
            return
        }
        await reloadPhotos()
    }

    /// Deletes `copy` -- its own sidecar and index row only, never the
    /// shared RAW file or any other photo (Phase 3 Task 3.5). The delete
    /// itself is attempted before touching any editor/selection state, so a
    /// failure (e.g. the drive went offline) never tears down an
    /// in-progress edit for nothing. If `copy` was the photo open in the
    /// editor, closes it once the delete has actually succeeded -- there's
    /// nothing left to flush once its sidecar is gone.
    func deleteVirtualCopy(_ copy: PhotoAsset) async {
        guard let services else { return }
        do {
            try await services.libraryService.deleteVirtualCopy(copy)
        } catch {
            alert = UserAlert(title: L10n.t("Couldn't delete this virtual copy"), error: error)
            return
        }
        libraryQuery.removePhotoFromSelection(copy.id)
        if selectedPhotoID == copy.id {
            invalidateOpenTask()
            editor.close()
            selectedPhotoID = nil
        }
        await reloadPhotos(afterChanging: [copy.id])
    }

    /// Re-checks whether the drive is still mounted. Called on window focus and
    /// after a failed operation, which is how "SSD unplugged" surfaces.
    /// A drive that was connected after launch is opened here, too.
    func refreshAvailability() async {
        guard let services else { return }
        // The launch opens every library itself, and its result must not replace a newer one.
        let returned = hasRestoredLibraries
            ? (try? await services.libraryService.reconnectReturnedLibraries()) ?? [] : []
        if !returned.isEmpty {
            // Only these: another call may have connected others meanwhile.
            for folder in returned {
                if let index = libraries.firstIndex(where: { $0.id == folder.id }) { libraries[index] = folder }
            }
            if let folder = returned.first(where: { $0.id == selectedLibraryID }) {
                presetLibrary.updateLibraryRepository(
                    FilePresetRepository(scope: .libraryPresets(libraryRootURL: folder.rootURL))
                )
                await reloadPhotos()
                if folder.id == selectedLibraryID, folder.lastScanAt == nil { startScan(libraryID: folder.id) }
            }
        }
        // Every folder, whatever happens to the selected one.
        defer { lookForChanges() }
        guard let selectedLibraryID else { return }
        guard let updated = try? await services.libraryService
            .refreshAvailability(libraryID: selectedLibraryID) else { return }
        if let index = libraries.firstIndex(where: { $0.id == updated.id }) {
            libraries[index] = updated
        }
        editor.retrySaveAfterReconnect(isReadOnly: !updated.isWritable)
    }

    // MARK: - Lightroom

    func presentLightroomImport(for libraryID: LibraryID) async {
        // Checked after the wait, because the folder can be gone by then.
        guard await finishEditing(), canShowLightroomDialog, let services,
              let folder = libraries.first(where: { $0.id == libraryID }), folder.isWritable else { return }
        let renderer = services.previewRenderer, service = services.libraryService
        @Sendable func url(_ photo: PhotoAsset) -> URL { photo.url(inLibraryRootedAt: folder.rootURL) }
        lightroomImport = LightroomImport(folderName: folder.displayName, dependencies: LightroomImportDependencies(
            photos: { try await service.photos(inLibrary: libraryID) },
            sourceURL: url,
            load: services.loadAdjustments,
            save: services.saveAdjustments,
            render: { photo, adjustments, pixels in
                try await PhotoComparisonPreview.load(
                    photo: photo, url: url(photo), adjustments: adjustments, targetPixelDimension: pixels, renderer: renderer
                ).image.cgImage
            },
            didSave: { [weak self] photo, adjustments in
                self?.updateEditBadge(photoID: photo.id, hasEdits: !adjustments.isNeutral)
            }
        ))
    }

    /// It cannot open over another dialog, or one that is about to open.
    private var canShowLightroomDialog: Bool {
        !isReviewingPhotos && !isShowingExportSheet && !isShowingBatchExportSheet
            && adjustmentTransferAction == nil && alert == nil && sourceAddConfirmation == nil
            && NSApplication.shared.windows.allSatisfy { $0.attachedSheet == nil }
    }

    func runLightroomImport(_ model: LightroomImport) async {
        // The dialog can be closed before this starts.
        guard lightroomImport === model else { return }
        batchWorkCount += 1
        defer { batchWorkCount -= 1 }
        // Nil for the second click of a double click.
        guard let changed = await model.start() else { return }
        await showLightroomChanges(changed)
        lightroomImport = nil
        finishedLightroomImport = model
    }

    func undoLightroomImport() async {
        batchWorkCount += 1
        defer { batchWorkCount -= 1 }
        guard await finishEditing(), canShowLightroomDialog,
              let model = finishedLightroomImport, model.phase == .finished else { return }
        // The dialog shows the progress and keeps every photo closed.
        lightroomImport = model
        await showLightroomChanges(await model.undo())
        lightroomImport = nil
    }

    // MARK: - Star stacking

    var canStackStars: Bool {
        selectedPhotoID == nil && selectedPhotoIDs.count >= StarStackPlan.minimumCount && selectedLibrary?.isOnline == true
    }

    func presentStarStack() {
        // One at a time, because each needs a lot of memory.
        if starStack?.phase == .stacking { return isShowingStarStack = true }
        guard canStackStars, !isReviewingPhotos, let library = selectedLibrary else { return }
        starStack?.close()
        let selection = selectedPhotoIDs
        let session = StarStackSession(
            photos: sourcePhotos(withIDs: selection).map { ($0, $0.url(inLibraryRootedAt: library.rootURL)) }, stacker: starStacker
        )
        session.didFinish = { [weak self] in self?.starStackFinished($0, in: library, selection: selection) }
        starStack = session
        isShowingStarStack = true
    }

    func endStarStack() {
        isShowingStarStack = false
        guard let session = starStack else { return }
        starStack = nil
        session.close()
        closingStarStacks.append(session)
        Task {
            await session.closeAndWait()
            closingStarStacks.removeAll { $0 === session }
        }
    }

    /// Whether quitting now could leave a file behind half written.
    var isStackingStars: Bool { starStack?.phase == .stacking || !closingStarStacks.isEmpty || skyColor != nil || !closingSkyColors.isEmpty }

    func stopStarStacks() async {
        for session in closingStarStacks + [starStack].compactMap({ $0 }) { await session.closeAndWait() }
        for session in closingSkyColors + [skyColor].compactMap({ $0 }) { await session.closeAndWait() }
    }

    func chooseStarStackFolder() {
        let panel = NSOpenPanel()
        panel.prompt = L10n.t("Choose Folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        starStack?.useFolder(url)
    }

    private func starStackFinished(_ outcome: StarStackOutcome, in library: LibraryFolder, selection: Set<PhotoID>) {
        isShowingStarStack = false
        if let path = Self.path(of: outcome.url, in: library) {
            // A photo that is about to open stays the one that is shown.
            if awaitedStack?.opens != true { awaitedStack = AwaitedStack(libraryID: library.id, path: path, selection: selection) }
            updater.check(library.id)
        } else if let place = starStackPlace {
            // The user chose a folder of another library.
            updater.check(place.library.id)
        }
    }

    /// `nil` when the file is not in this folder.
    private static func path(of url: URL, in library: LibraryFolder) -> String? {
        let root = library.rootURL.resolvingSymlinksInPath().pathComponents, file = url.resolvingSymlinksInPath().pathComponents
        guard file.count > root.count, file.starts(with: root) else { return nil }
        return file.dropFirst(root.count).joined(separator: "/")
    }

    /// Selects a new stack in the grid, unless the user chose something else meanwhile.
    private func showAwaitedStack() {
        for new in newSkies where new.libraryID == selectedLibraryID {
            if let photo = photos.first(where: { $0.relativePath == new.path }) { brighten(photo, as: new) }
        }
        guard let awaited = awaitedStack, awaited.libraryID == selectedLibraryID,
              let photo = photos.first(where: { $0.relativePath == awaited.path }) else { return }
        awaitedStack = nil
        if awaited.opens {
            guard let brightening else { return requestSelectPhoto(photo.id) }
            newPhotoOpening = Task {
                // The settings have to be there before the editor reads them.
                await brightening.value
                if !Task.isCancelled { requestSelectPhoto(photo.id, in: photo.libraryID) }
            }
            return
        }
        guard selectedPhotoID == nil, selectedPhotoIDs == awaited.selection else { return }
        libraryQuery.clearPhotoSelection()
        libraryQuery.togglePhotoSelection(photo.id)
        // The next click opens a photo again.
        libraryQuery.finishSelection()
        libraryQuery.returnToGrid(at: photo.id)
    }

    /// Opens a new photo as soon as its folder has it. The last one counts.
    private func open(_ path: String, in libraryID: LibraryID) {
        // This clears what waited before, so it comes first.
        if selectedLibraryID != libraryID { requestSelectLibrary(libraryID) }
        newPhotoOpening?.cancel()
        awaitedStack = AwaitedStack(libraryID: libraryID, path: path, opens: true)
    }

    /// Whether the finished file is in a folder of the library.
    var isStarStackInLibrary: Bool { starStackPlace != nil }

    private var starStackPlace: (library: LibraryFolder, path: String)? {
        guard case .finished(let outcome) = starStack?.phase else { return nil }
        // The bar asks again whenever something on screen changes, and a drive
        // that fell asleep takes long to answer.
        let folders = libraries.map(\.rootURL)
        if knownStackPlace?.url != outcome.url || knownStackPlace?.folders != folders {
            knownStackPlace = (outcome.url, folders, libraries.lazy.compactMap { library in Self.path(of: outcome.url, in: library).map { (library.id, $0) } }.first)
        }
        guard let place = knownStackPlace?.place, let library = libraries.first(where: { $0.id == place.library }) else { return nil }
        return (library, place.path)
    }
    private var knownStackPlace: (url: URL, folders: [URL], place: (library: LibraryID, path: String)?)?

    func openStarStack() {
        guard case .finished(let outcome) = starStack?.phase else { return }
        guard let place = starStackPlace else { return NSWorkspace.shared.activateFileViewerSelecting([outcome.url]) }
        starStack = nil
        open(place.path, in: place.library.id)
        if selectedLibraryID == place.library.id { showAwaitedStack() }
    }

    // MARK: - Sky colours

    /// The stack in the editor, or the only selected one.
    private var skyColorPhoto: PhotoAsset? {
        let id = selectedPhotoID ?? (selectedPhotoIDs.count == 1 ? selectedPhotoIDs.first : nil)
        guard let id, let photo = photos.first(where: { $0.id == id }), photo.metadata.stackedPhotoCount != nil else { return nil }
        return photo
    }

    var canAdjustSkyColors: Bool { skyColorPhoto != nil && selectedLibrary?.isOnline == true && !isReviewingPhotos }

    func presentSkyColors() {
        guard canAdjustSkyColors, let photo = skyColorPhoto, let library = selectedLibrary else { return }
        presentSkyColors(photo.url(inLibraryRootedAt: library.rootURL), in: library, hasEdits: photo.hasEdits)
    }

    /// Whether the finished stack has stars that can be recognised.
    var canAdjustFinishedStack: Bool {
        guard case .finished(let outcome) = starStack?.phase, starStack?.product == .milkyWay else { return false }
        return starStackPlace?.library.isOnline == true && !isReviewingPhotos && outcome.frameCount > 0
    }

    func presentSkyColorsOfFinishedStack() {
        guard canAdjustFinishedStack, case .finished(let outcome) = starStack?.phase, let library = starStackPlace?.library else { return }
        starStack = nil
        presentSkyColors(outcome.url, in: library)
    }

    private func presentSkyColors(_ url: URL, in library: LibraryFolder, hasEdits: Bool = false) {
        guard let services else { return }
        let taste = UserDefaults.standard.data(forKey: Self.skyTasteKey).flatMap { try? JSONDecoder().decode(SkyColorSession.Taste.self, from: $0) }
        let session = SkyColorSession(url: url, renderer: services.previewRenderer, taste: taste ?? .init(), journey: skyJourney)
        session.hasEdits = hasEdits
        session.didFinish = { [weak self, weak session] in
            if let session { UserDefaults.standard.set(try? JSONEncoder().encode(session.taste), forKey: Self.skyTasteKey) }
            self?.skyColorsFinished($0, $1, in: library)
        }
        skyColor = session
    }

    func endSkyColors() {
        guard let session = skyColor else { return }
        skyColor = nil
        if session.sky != nil || session.journey.place != .unknown { skyJourney = session.journey }
        session.close()
        closingSkyColors.append(session)
        Task {
            await session.closeAndWait()
            closingSkyColors.removeAll { $0 === session }
        }
    }

    private func skyColorsFinished(_ url: URL, _ adjustments: PhotoAdjustments, in library: LibraryFolder) {
        endSkyColors()
        guard let path = Self.path(of: url, in: library) else { return }
        newSkies.append(NewSky(libraryID: library.id, path: path, adjustments: adjustments))
        open(path, in: library.id)
        updater.check(library.id)
    }

    /// The new photos of a folder that is not on screen get their brightness
    /// all the same.
    private func brightenNewSkies(in libraryID: LibraryID) async {
        guard newSkies.contains(where: { $0.libraryID == libraryID }),
              let photos = try? await services?.libraryService.photos(inLibrary: libraryID) else { return }
        for new in newSkies where new.libraryID == libraryID {
            if let photo = photos.first(where: { $0.relativePath == new.path }) { brighten(photo, as: new) }
        }
        await brightening?.value
    }

    private func brighten(_ photo: PhotoAsset, as new: NewSky) {
        newSkies.removeAll { $0.libraryID == new.libraryID && $0.path == new.path }
        let last = brightening
        brightening = Task {
            await last?.value
            await brighten(photo, new.adjustments)
        }
    }

    private func brighten(_ photo: PhotoAsset, _ adjustments: PhotoAdjustments) async {
        do {
            try await services?.saveAdjustments(adjustments, photo)
            // The grid may already have a dark picture of it.
            saveCounts.photoWasSaved(photo.id)
            if selectedLibraryID == photo.libraryID { await reloadPhotos(afterChanging: [photo.id]) }
        } catch {
            // Nobody asks for a photo of a folder that was removed.
            guard await services?.libraryService.knownLibraries().contains(where: { $0.id == photo.libraryID }) == true else { return }
            alert = UserAlert(title: L10n.t("The brightness and curve of the new photo could not be saved. The photo itself is there."), error: error)
        }
    }

    /// Edits that are not saved yet would otherwise replace the result.
    private func finishEditing() async -> Bool {
        await pendingBatchOperation?.value
        return await editor.flushPendingEdits()
    }

    /// The dialog stays open until this is done: the editor still has the
    /// edits from before, and a change to them would replace the result.
    private func showLightroomChanges(_ changed: Set<PhotoID>) async {
        await reloadPhotos()
        guard let photoID = editor.photo?.id, changed.contains(photoID) else { return }
        handlePhotoSelectionChange()
        await openTask?.value
    }

    /// Runs after `commitLibrarySelection` has already cleared the photo
    /// selection — by this point any dirty edit has been flushed.
    private func handleLibrarySelectionChange() {
        // A pending open belongs to the folder we just left.
        invalidateOpenTask()
        editor.close()
        scanTask?.cancel()
        scanProgress = nil
        presetLibrary.updateLibraryRepository(
            selectedLibrary.map { FilePresetRepository(scope: .libraryPresets(libraryRootURL: $0.rootURL)) }
        )
        Task {
            await reloadPhotos()
            if let selectedLibraryID,
               let library = libraries.first(where: { $0.id == selectedLibraryID }),
               library.isOnline,
               library.lastScanAt == nil {
                startScan(libraryID: selectedLibraryID)
            }
        }
    }

    // MARK: - New photos

    private func watchFolders() {
        guard hasRestoredLibraries, services != nil else { return }
        folderWatcher.watch(libraries.filter(\.isOnline).map(\.rootURL))
    }

    /// Looks at every folder that is there, without opening a photo.
    private func lookForChanges() {
        watchFolders()
        for library in libraries { library.isOnline ? updater.check(library.id) : updater.leave(library.id) }
    }

    var newPhotoIDs: Set<PhotoID> { selectedLibraryID.flatMap { updater.newPhotos[$0] } ?? [] }

    var showsOnlyNewPhotos: Bool {
        get { libraryQuery.parameters.photoIDs != nil }
        set {
            let ids = newPhotoIDs
            libraryQuery.updateParameters { $0.photoIDs = newValue && !ids.isEmpty ? ids : nil }
        }
    }

    func dismissNewPhotos() {
        if let selectedLibraryID { updater.clearNewPhotos(in: [selectedLibraryID]) }
        showsOnlyNewPhotos = false
    }

    private func scanQuietly(_ libraryID: LibraryID) async -> LibraryScanResult? {
        guard let services, scanProgress.map({ $0.isFinished || $0.libraryID != libraryID }) ?? true else { return nil }
        for await event in services.libraryService.scan(libraryID: libraryID, leavesArrivingFiles: true) {
            if case .finished(let result) = event { return result }
        }
        return nil
    }

    /// Shows what a complete scan found. The open photo, the selection and the
    /// scroll position stay.
    private func showChanges(_ result: LibraryScanResult) async {
        // A task of its own, because the scan's task can be cancelled now, and
        // the new photos and the list on screen must still agree.
        await Task {
            // Only this folder: the user may have added or removed others meanwhile.
            if let updated = await services?.libraryService.library(id: result.libraryID),
               let index = libraries.firstIndex(where: { $0.id == updated.id }) {
                libraries[index] = updated
            }
            guard result.libraryID == selectedLibraryID else { return await brightenNewSkies(in: result.libraryID) }
            libraryQuery.replacePhotoIDs(newPhotoIDs)
            await reloadPhotos()
        }.value
    }

    // MARK: - Scanning

    func startScan(libraryID: LibraryID? = nil) {
        guard let services else { return }
        guard let target = libraryID ?? selectedLibraryID else { return }

        scanTask?.cancel()
        updater.resume(target)
        mergePendingScanPhotos()
        nextScanMerge = .now
        if pendingScanPhotos.isEmpty { userChangedPhotoIDs.removeAll() }
        scanProgress = ScanProgress(
            libraryID: target, indexedCount: 0, failedCount: 0, isFinished: false
        )

        scanTask = Task { [weak self] in
            for await event in services.libraryService.scan(
                libraryID: target, leavesArrivingFiles: self?.leavesArrivingFiles ?? true
            ) {
                guard let self else { return }
                guard !Task.isCancelled else {
                    // The library will not report these new photos again.
                    if case .finished(let result) = event {
                        await self.updater.record(result)
                        await self.showChanges(result)
                    }
                    return
                }

                switch event {
                case .started:
                    continue

                case .photosIndexed(let batch):
                    // Spec §6.1: grow the grid as results arrive rather than
                    // blocking on the whole folder.
                    self.receiveScanBatch(batch)
                    self.scanProgress?.indexedCount += batch.count

                case .photoFailed:
                    self.scanProgress?.failedCount += 1

                case .finished(let result):
                    self.mergePendingScanPhotos()
                    self.scanProgress?.indexedCount = result.indexedCount
                    self.scanProgress?.failedCount = result.failedCount
                    self.scanProgress?.isFinished = true
                    await self.updater.record(result)
                    await self.showChanges(result)
                    guard !Task.isCancelled else { return }
                    if let failure = result.manifestWriteFailure {
                        // The specific reason (read-only vs. out of space vs.
                        // ...) determines the right next step -- "unlock the
                        // drive" is correct advice for the first and actively
                        // wrong for the second, so this must come from the
                        // failing error's own recoverySuggestion rather than
                        // one hardcoded string for every cause (found by hand
                        // 2026-08-19 testing a disk-full drive: the message
                        // correctly said "insufficient space" but the next
                        // step still said to unlock the drive).
                        let nextStep = result.manifestWriteRecoverySuggestion
                            ?? L10n.t("Unlock the drive to save changes back to it.")
                        self.alert = UserAlert(
                            title: L10n.t("Scanned, but couldn't update the library file"),
                            message: failure,
                            nextStep: L10n.t("Your photos are still browsable.") + " " + nextStep
                        )
                    }

                case .failed(let error):
                    self.mergePendingScanPhotos()
                    self.alert = UserAlert(title: L10n.t("Scan problem"), error: error)
                }
            }
            // A scan that stops on `.failed` sends no `.finished`.
            guard !Task.isCancelled, let self else { return }
            self.scanProgress?.isFinished = true
            // From here on, or after the last files have been copied.
            if self.libraries.contains(where: { $0.id == target }) { self.updater.check(target) }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        if let progress = scanProgress, !progress.isFinished { updater.pause(progress.libraryID) }
        mergePendingScanPhotos()
        scanProgress?.isFinished = true
    }

    func receiveScanBatch(_ batch: [PhotoAsset]) {
        for photo in batch where photo.libraryID == selectedLibraryID && !userChangedPhotoIDs.contains(photo.id) {
            pendingScanPhotos[photo.id] = photo
        }
        guard !pendingScanPhotos.isEmpty, scanMergeTask == nil else { return }
        let nextScanMerge = nextScanMerge
        guard ContinuousClock.now < nextScanMerge else {
            mergePendingScanPhotos()
            return
        }
        scanMergeTask = Task { [weak self] in
            try? await Task.sleep(until: nextScanMerge, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.mergePendingScanPhotos()
        }
    }

    private func mergePendingScanPhotos() {
        scanMergeTask?.cancel()
        scanMergeTask = nil
        guard !pendingScanPhotos.isEmpty else { return }
        let start = ContinuousClock.now
        isMergingScanPhotos = true
        photos = Self.merging(pendingScanPhotos, into: photos)
        isMergingScanPhotos = false
        // Keeps merges near a tenth of the main thread's time at any library size.
        nextScanMerge = .now + max(minimumScanMergeInterval, start.duration(to: .now) * 10)
        // A reload that is already reading the index can miss these photos.
        if reloadsInFlight == 0 { pendingScanPhotos.removeAll() }
    }

    private func discardPendingScanPhotos() {
        scanMergeTask?.cancel()
        scanMergeTask = nil
        pendingScanPhotos.removeAll()
    }

    private static func merging(_ scanned: [PhotoID: PhotoAsset], into photos: [PhotoAsset]) -> [PhotoAsset] {
        guard !scanned.isEmpty else { return orderedForDisplay(photos) }
        var byID = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
        byID.merge(scanned) { $1 }
        return orderedForDisplay(Array(byID.values))
    }

    private func reloadPhotos(afterChanging changedIDs: [PhotoID] = []) async {
        userChangedPhotoIDs.formUnion(changedIDs)
        for id in changedIDs { pendingScanPhotos[id] = nil }
        guard let services, let selectedLibraryID else {
            photos = []
            return
        }
        reloadsInFlight += 1
        let result: Result<[PhotoAsset], Error>
        do {
            result = .success(try await services.libraryService.photos(inLibrary: selectedLibraryID))
        } catch {
            result = .failure(error)
        }
        reloadsInFlight -= 1
        guard self.selectedLibraryID == selectedLibraryID else {
            // Photos kept for this reload belong to the source that is open now.
            if reloadsInFlight == 0 { mergePendingScanPhotos() }
            return
        }
        switch result {
        case .success(let loaded):
            loadedPhotosLibraryID = selectedLibraryID
            photos = Self.merging(pendingScanPhotos, into: loaded)
        case .failure(let error):
            loadedPhotosLibraryID = selectedLibraryID
            photos = []
            alert = UserAlert(title: L10n.t("Couldn't read the local index"), error: error)
        }
        if reloadsInFlight == 0 { discardPendingScanPhotos() }
        showAwaitedStack()
    }

    /// Capture time when known, filename otherwise, so a folder of files with no
    /// EXIF still has a stable order.
    private static func displayOrder(_ lhs: PhotoAsset, _ rhs: PhotoAsset) -> Bool {
        switch (lhs.metadata.captureDate, rhs.metadata.captureDate) {
        case let (left?, right?) where left != right:
            return left < right
        default:
            return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
        }
    }

    /// Phase 3 Task 3.5: every virtual copy is pulled out of its own natural
    /// `displayOrder` position and reinserted immediately after its
    /// original, in whichever relative order `displayOrder`'s own stable
    /// sort already gave same-original copies.
    ///
    /// A copy shares its original's `relativePath`/`captureDate` at the
    /// moment it's created, so in the common case `displayOrder` alone
    /// already ties them together and this function changes nothing
    /// visible. It stops being a no-op when the original's file was replaced
    /// and then renamed: the copy keeps the path and content it was made
    /// from. Grouping by `variantOf`'s `PhotoID` instead of by relativePath
    /// keeps them together regardless. A copy whose original isn't present in this
    /// same list (shouldn't happen in practice -- originals are never
    /// deleted through this app -- but never silently dropped if it does)
    /// falls back to its own natural sort position among the originals
    /// instead of vanishing.
    private static func orderedForDisplay(_ photos: [PhotoAsset]) -> [PhotoAsset] {
        let sorted = photos.sorted(by: displayOrder)
        var copiesByOriginal: [PhotoID: [PhotoAsset]] = [:]
        var originalsAndOrphanedCopies: [PhotoAsset] = []
        originalsAndOrphanedCopies.reserveCapacity(sorted.count)
        let knownIDs = Set(sorted.map(\.id))
        for photo in sorted {
            if let originalID = photo.variantOf, knownIDs.contains(originalID) {
                copiesByOriginal[originalID, default: []].append(photo)
            } else {
                originalsAndOrphanedCopies.append(photo)
            }
        }

        // `createVirtualCopy(of:)` explicitly allows a copy of a copy (its
        // own doc comment: "works whether `photo` is itself an original or
        // another virtual copy"), so a group's own members can themselves
        // have further copies grouped under *their* id. Appending each
        // group member's own group recursively -- rather than only the one
        // level `copiesByOriginal[photo.id]` gives directly -- is what
        // keeps every generation of a copy chain in `result` instead of
        // silently dropping anything past the first generation.
        func append(_ photo: PhotoAsset, into result: inout [PhotoAsset]) {
            result.append(photo)
            guard let copies = copiesByOriginal.removeValue(forKey: photo.id) else { return }
            for copy in copies {
                append(copy, into: &result)
            }
        }

        var result: [PhotoAsset] = []
        result.reserveCapacity(sorted.count)
        for photo in originalsAndOrphanedCopies {
            append(photo, into: &result)
        }
        return result
    }

    // MARK: - Photo selection

    /// Invalidates any in-flight photo open and hands back the token the next
    /// one should carry.
    @discardableResult
    private func invalidateOpenTask() -> UInt64 {
        openTask?.cancel()
        openTask = nil
        selectionGeneration += 1
        return selectionGeneration
    }

    private func handlePhotoSelectionChange() {
        let generation = invalidateOpenTask()

        guard let selectedPhotoID else {
            editor.close()
            return
        }
        guard let photo = photo(for: selectedPhotoID),
              let library = selectedLibrary else { return }

        guard library.isOnline else {
            // Spec §10: offline libraries stay browsable, but the editor needs
            // the original file.
            editor.close()
            alert = UserAlert(
                title: L10n.t("This drive isn't connected"),
                message: L10n.t("Rinascura can show cached thumbnails, but editing needs the original file."),
                nextStep: L10n.t("Reconnect the drive, then try again.")
            )
            return
        }

        openTask = Task { [weak self] in
            guard let self, let services else { return }
            let url = photo.url(inLibraryRootedAt: library.rootURL)

            // The editor still shows the previous photo, and accepts edits to
            // it, until `open` below. Those edits, or a batch sync they start,
            // can also change the file read here, so read again after either.
            while true {
                let batch = pendingBatchOperation
                await batch?.value
                guard isOpening(photo, in: library, generation) else { return }
                while editor.hasPendingWrites {
                    let flushed = await editor.flushPendingEdits()
                    guard isOpening(photo, in: library, generation) else { return }
                    guard flushed else {
                        returnToEditedPhoto()
                        return
                    }
                }
                let editorState = (editor.adjustments, editor.snapshots)

                // Spec §10: a damaged sidecar is reported, never silently
                // replaced. Open at neutral so the photo is still viewable.
                var adjustments = PhotoAdjustments.neutral
                var snapshots: [EditSnapshot] = []
                var loadFailure: Error?
                do {
                    let loaded = try await services.loadAdjustments(photo)
                    snapshots = try await services.loadSnapshots(photo)
                    adjustments = loaded
                } catch {
                    loadFailure = error
                }

                // The user may have moved on while the sidecar was being read.
                // A late read must not open the photo they left, and must not
                // drop its error on top of the one they're looking at now. The
                // damaged file is still there for the next opening.
                guard isOpening(photo, in: library, generation) else { return }
                @MainActor func isUnchanged() -> Bool {
                    !editor.hasPendingWrites && pendingBatchOperation == batch
                        && editorState == (editor.adjustments, editor.snapshots)
                }
                guard isUnchanged() else { continue }

                if var failure = loadFailure {
                    // Before `open`, so that no save meets the damaged file.
                    do {
                        _ = try await services.libraryService.adjustments(for: photo)
                    } catch is CancellationError {
                        return // The user moved on, and the file is still there.
                    } catch {
                        failure = error
                    }
                    // Even if the user has just moved on: the next opening has
                    // nothing to report.
                    alert = UserAlert(title: L10n.t("Couldn't read saved edits"), error: failure)
                    guard isOpening(photo, in: library, generation) else { return }
                    guard isUnchanged() else { continue }
                }

                editor.open(
                    photo: photo,
                    sourceURL: url,
                    adjustments: adjustments,
                    isReadOnly: !library.isWritable,
                    snapshots: snapshots
                )
                return
            }
        }
    }

    /// Whether this open is still the latest selection. Both the token and the
    /// selection are checked.
    private func isOpening(_ photo: PhotoAsset, in library: LibraryFolder, _ generation: UInt64) -> Bool {
        !Task.isCancelled && selectionGeneration == generation
            && selectedPhotoID == photo.id && selectedLibraryID == library.id
    }

    /// The edit made while the next photo loaded could not be saved. Its photo
    /// stays open, like after a failed save before a switch; the editor has
    /// already raised the error.
    private func returnToEditedPhoto() {
        guard let photoID = editor.photo?.id else { return }
        selectedPhotoID = photoID
        libraryQuery.setOpenedPhoto(photoID)
    }

    func selectNextPhoto() {
        movePhotoSelection(by: 1)
    }

    func selectPreviousPhoto() {
        movePhotoSelection(by: -1)
    }

    private func movePhotoSelection(by offset: Int) {
        let photos = filmstripPhotos
        guard let index = photos.firstIndex(where: { $0.id == selectedPhotoID }) else {
            if selectedPhoto == nil, let first = photos.first { requestSelectPhoto(first.id) }
            return
        }
        let next = index + offset
        guard photos.indices.contains(next) else { return }
        photoStep = offset
        requestSelectPhoto(photos[next].id)
    }

    /// The photo after the open one, in the direction of the last step.
    private func upcomingPhoto() async -> UpcomingPhoto? {
        guard let services, let library = selectedLibrary, library.isOnline else { return nil }
        let photos = filmstripPhotos
        guard let index = photos.firstIndex(where: { $0.id == selectedPhotoID }),
              photos.indices.contains(index + photoStep) else { return nil }
        let photo = photos[index + photoStep]
        guard let adjustments = await services.libraryService.undamagedAdjustments(for: photo) else { return nil }
        return UpcomingPhoto(url: photo.url(inLibraryRootedAt: library.rootURL), adjustments: adjustments)
    }

    // MARK: - Export

    func presentExportPanel(options: MacExportOptions) {
        guard let photo = selectedPhoto else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.t("Export Photo")
        panel.message = L10n.t("Choose where to save the exported photo.")
        panel.prompt = L10n.t("Export Here")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let directory = panel.url else { return }
        export(photo: photo, to: directory, options: options)
    }

    func export(photo: PhotoAsset, to directory: URL, options: MacExportOptions) {
        guard let services, let library = selectedLibrary else { return }

        exportTask?.cancel()
        let liveAdjustments = editor.photo?.id == photo.id ? editor.adjustments : nil
        let request = exportRequest(photo, sequence: 1, library: library, directory: directory, options: options,
                                    adjustments: liveAdjustments ?? .neutral)
        let baseFilename = request.baseFilename
        exportState = ExportState(
            photoID: photo.id,
            filename: baseFilename,
            isFinished: false,
            resultPath: nil
        )

        exportTask = Task { [weak self] in
            do {
                let saved = try await services.loadAdjustments(photo)
                var request = request
                request.adjustments = liveAdjustments ?? saved
                request.cameraProfileRequest = self?.rawCameraProfileRequest(for: request.adjustments)
                let outcome = try await services.exporter.export(request)
                guard !Task.isCancelled else { return }
                self?.exportState = ExportState(
                    photoID: photo.id,
                    filename: outcome.url.lastPathComponent,
                    isFinished: true,
                    resultPath: outcome.url.path
                )
            } catch is CancellationError {
                self?.exportState = nil
            } catch ExportError.skippedExistingFile {
                guard !Task.isCancelled else { return }
                self?.exportState = ExportState(
                    photoID: photo.id,
                    filename: baseFilename,
                    isFinished: true,
                    resultPath: nil,
                    wasSkipped: true
                )
            } catch {
                guard !Task.isCancelled else { return }
                self?.exportState = nil
                self?.alert = UserAlert(title: L10n.t("Export failed"), error: error)
            }
        }
    }

    /// Spec §6.3: a cancelled export removes its partial output.
    func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        exportState = nil
    }

    func revealExportInFinder() {
        guard let path = exportState?.resultPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // MARK: - Batch export (Phase 5 Task 5.1)

    func presentBatchExportPanel(options: MacExportOptions) {
        guard !selectedPhotoIDs.isEmpty, selectedLibrary != nil else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.t("Export Photos")
        panel.message = L10n.t("Choose where to save the exported photos.")
        panel.prompt = L10n.t("Export Here")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let directory = panel.url else { return }
        startBatchExport(
            to: directory,
            options: options,
            includeRejected: includeRejectedInBatchExport
        )
    }

    /// Exports every photo in `selectedPhotoIDs` through `batchExportQueue`,
    /// reusing the same `PhotoExporter` guarantees (full-resolution re-decode,
    /// no silent overwrite, no partial output on cancel) a single-photo
    /// export already relies on.
    ///
    /// Each target uses its own adjustments: the currently open photo's live
    /// in-editor state if it's part of the selection (matching what a
    /// single-photo export of that same photo would use), its saved sidecar
    /// otherwise -- every other selected photo is, by definition, not open
    /// in the editor.
    func startBatchExport(
        to directory: URL,
        options: MacExportOptions,
        includeRejected: Bool? = nil
    ) {
        guard let services, let library = selectedLibrary else { return }
        let includeRejected = includeRejected ?? includeRejectedInBatchExport
        let targets = sourcePhotos(withIDs: selectedPhotoIDs).filter {
            includeRejected || $0.flag != .reject
        }
        guard !targets.isEmpty else { return }

        batchExportTask?.cancel()
        isBatchExporting = true
        // Seeded with `.neutral` placeholders so the sheet has something to
        // show (filenames, pending status) the instant the batch starts,
        // before any per-photo adjustments have actually loaded.
        let pendingItems = targets.enumerated().map { index, target in
            BatchExportItem(request: exportRequest(
                target, sequence: index + 1, library: library, directory: directory, options: options, adjustments: .neutral
            ))
        }
        batchExportItems = pendingItems

        let openPhotoID = editor.photo?.id
        let liveAdjustments = editor.adjustments
        let loadAdjustments = services.loadAdjustments

        batchExportTask = Task { [weak self] in
            guard let self else { return }
            var items = pendingItems
            for (index, target) in targets.enumerated() {
                if Task.isCancelled { break }
                do {
                    let saved = try await loadAdjustments(target)
                    let adjustments = target.id == openPhotoID ? liveAdjustments : saved
                    items[index].request = self.exportRequest(
                        target, sequence: index + 1, library: library, directory: directory, options: options,
                        adjustments: adjustments
                    )
                } catch {
                    if Task.isCancelled { break }
                    items[index].status = .failed(SafeErrorPresentation.message(for: error))
                }
            }

            _ = await self.batchExportQueue.run(items: items) { [weak self] items in
                guard let self else { return }
                await MainActor.run { self.batchExportItems = items }
            }
            self.isBatchExporting = false
        }
    }

    /// Cancellation is cooperative, the same pattern `cancelExport()` above
    /// uses: cancel the `Task`, and let `BatchExportQueue.run` (and
    /// `PhotoExporter` underneath it) notice and unwind on their own.
    func cancelBatchExport() {
        batchExportTask?.cancel()
    }

    /// Closes the batch export sheet. A finished (or cancelled) report is
    /// cleared so reopening the sheet starts clean; a still-running batch's
    /// live progress is preserved so reopening the sheet shows where it
    /// actually is, rather than discarding an in-flight export's status.
    func closeBatchExportSheet() {
        isShowingBatchExportSheet = false
        if !isBatchExporting {
            batchExportItems = []
        }
    }

    private func exportRequest(
        _ photo: PhotoAsset,
        sequence: Int,
        library: LibraryFolder,
        directory: URL,
        options: MacExportOptions,
        adjustments: PhotoAdjustments
    ) -> ExportRequest {
        let baseFilename = options.namingTemplate.render(ExportNamingTemplate.Context(
            originalFilename: photo.baseFilename,
            sequence: sequence,
            date: photo.metadata.captureDate,
            // The editor does not track an applied preset name per photo.
            presetName: nil,
            virtualCopyName: photo.variantName
        ))
        return ExportRequest(
            sourceURL: photo.url(inLibraryRootedAt: library.rootURL),
            adjustments: adjustments,
            destinationDirectory: directory,
            baseFilename: baseFilename,
            format: options.format,
            quality: options.quality,
            bitDepth: options.bitDepth,
            maximumWidth: options.maximumWidth,
            maximumHeight: options.maximumHeight,
            dpi: options.dpi,
            exifRetentionPolicy: options.exifRetentionPolicy,
            collisionPolicy: options.collisionPolicy,
            watermark: options.watermark,
            cameraProfileRequest: rawCameraProfileRequest(for: adjustments)
        )
    }

    private func rawCameraProfileRequest(
        for adjustments: PhotoAdjustments
    ) -> RawCameraProfileRequest? {
        adjustments.rawCameraProfile.normalizedName.map {
            RawCameraProfileRequest(sourceName: $0)
        }
    }
}
