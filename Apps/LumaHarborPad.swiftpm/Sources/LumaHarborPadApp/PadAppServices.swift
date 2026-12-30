import Combine
import EditorCore
import Foundation
import PhotoLibraryCore
import PresetCore
import RawProcessingCore

/// Everything the iPad app needs, wired exactly once at launch (Task 6) —
/// the iPad counterpart to the Mac app's own `AppServices`.
///
/// Owns exactly one `PhotoLibraryService` and one `PhotoDocumentStore`, and
/// builds both `PadLibraryModel` (the multi-source browser, Task 5) and
/// `PadEditorModel` (the single-document editor, Task 4) from that same
/// pair — never two independent copies of either. This is what lets a
/// committed App copy, created through the single-photo `Open RAW…` flow,
/// actually show up through the library browser: both sides read and write
/// the same underlying index and document store.
///
/// Constructed once, synchronously, in `LumaHarborPadApp.init` — never from
/// a SwiftUI `body`, which would silently rebuild the whole service graph
/// (a second SQLite connection, a second `PhotoDocumentStore` root lock
/// contender) on every view re-evaluation.
@MainActor
final class PadAppServices {
    let locations: ApplicationSupportLocations
    let libraryService: PhotoLibraryService
    let documentStore: PhotoDocumentStore
    let thumbnailProvider: ThumbnailProvider
    private let previewRenderer: CoreImagePreviewRenderer
    let exporter: PhotoExporter
    let library: PadLibraryModel
    let editor: PadEditorModel
    let batchCoordinator: PadBatchAdjustmentCoordinator
    weak var nightSkyOwner: PadNightSkyCoordinator?
    let nightSkyOpening = NightSkyPhotoOpening()
    /// Lives here so that groups are still known when the editor closes. Off
    /// until the grid applies the user's setting.
    private(set) lazy var burstGrouping = PhotoBurstGrouping(isEnabled: false) { [weak self] photo in
        guard let self else { return nil }
        return await PhotoBurstGrouping.loadPrint(
            of: photo, url: await onlineURL(for: photo), thumbnails: thumbnailProvider
        )
    }
    private var burstGroupingUpdates: AnyCancellable?
    /// The single "My Presets" file-backed repository for this device.
    /// Shared by PadPresetLibrary; never re-created per view.
    let myPresetsRepository: FilePresetRepository
    /// Platform-neutral preset catalogue; wires built-in + My Presets.
    let presetLibrary: PadPresetLibrary
    /// Injected so `PadLibrarySettingsView` (Task 7 Step 5) can be handed
    /// the exact same store this instance used to resolve its initial
    /// cache budget, rather than each independently defaulting to
    /// `.standard` and risking the two silently diverging for a caller
    /// that injects a custom store.
    let userDefaults: UserDefaults

    /// iPad default cache budget (global constraint: 2 GiB default, 512 MiB
    /// through 10 GiB configurable range for Task 7's settings screen) —
    /// deliberately its own constant, never reusing the Mac's own
    /// `CacheBudget` values (global constraint: "Existing Mac defaults do
    /// not change").
    static let defaultThumbnailCacheByteBudget: Int64 = 2 * 1_024 * 1_024 * 1_024

    init(applicationSupportURL: URL, userDefaults: UserDefaults = .standard) throws {
        let locations = ApplicationSupportLocations(
            baseURL: applicationSupportURL.appendingPathComponent("LumaHarbor", isDirectory: true)
        )
        try locations.createDirectories()

        let decoder = CoreImageRawDecoder()
        let renderService = ImageRenderService()
        let pipeline = AdjustmentPipeline()
        let previewRenderer = CoreImagePreviewRenderer(
            decoder: decoder, pipeline: pipeline, renderService: renderService
        )

        let documentStore = PhotoDocumentStore(
            rootURL: applicationSupportURL.appendingPathComponent("PhotoDocuments", isDirectory: true)
        )
        let libraryService = try PhotoLibraryService(
            locations: locations, decoder: decoder, indexedEditStore: documentStore
        )

        // Honors a cache-budget preference persisted by an earlier launch
        // (Task 7's `PadLibrarySettingsView`) rather than always
        // re-constructing the disk cache at the hardcoded 2 GiB default —
        // `PadThumbnailCacheBudget.resolvingPersisted` already clamps an
        // absent or invalid value back to that same default.
        let thumbnailCache = try DiskCache(
            directoryURL: locations.thumbnailCacheURL,
            byteBudget: PadThumbnailCacheBudget.resolvingPersisted(userDefaults).rawValue
        )

        let libraryModel = PadLibraryModel(dependencies: .live(service: libraryService))
        let batchCoordinator = PadBatchAdjustmentCoordinator(
            library: libraryModel,
            libraryService: libraryService,
            documentStore: documentStore
        )
        let editorDependencies = PhotoDocumentEditorDependencies(
            store: documentStore,
            decoder: decoder,
            previewScheduler: PreviewScheduler(renderer: previewRenderer),
            previewRenderer: previewRenderer,
            makeScope: { url in ScopedFolderAccess(url: url, startAccessing: true) },
            resolveScope: { data in
                let access = try ScopedFolderAccess(resolving: data)
                return ResolvedSecurityScope(resource: access, isStale: access.isStale)
            },
            makeBookmark: { url in try SecurityScopedBookmark.makeBookmarkData(for: url) },
            resolveIndexedAsset: { url, id in try await libraryService.indexedAsset(at: url, boundTo: id) },
            projectEditState: { id, adjustments in
                await libraryService.projectDocumentEditState(adjustments, for: id)
                await libraryModel.markPhotoHasEdits(id, hasEdits: !adjustments.isNeutral)
            },
            onBeginAdjustmentGesture: { [weak batchCoordinator] baseline in
                batchCoordinator?.beginGesture(baseline: baseline)
            },
            onEndAdjustmentGesture: { [weak batchCoordinator] after, isReset in
                batchCoordinator?.endGesture(after: after, isReset: isReset)
            },
            onResumeAdjustmentGesture: { [weak batchCoordinator] baseline in
                batchCoordinator?.resumeGesture(baseline: baseline)
            }
        )

        let myPresetsRepository = FilePresetRepository(
            scope: .myPresets(rootURL: locations.presetsDirectoryURL)
        )
        let presetLibrary = PadPresetLibrary(
            builtInRepository: BuiltInPresetRepository(),
            myPresetsRepository: myPresetsRepository
        )

        self.locations = locations
        self.libraryService = libraryService
        self.documentStore = documentStore
        self.previewRenderer = previewRenderer
        // Its own Core Image context, so that editor frames never wait for tiles.
        let thumbnailRenderService = ImageRenderService()
        self.thumbnailProvider = ThumbnailProvider(
            cache: thumbnailCache, decoder: decoder, renderService: thumbnailRenderService,
            edits: EditedThumbnailSource(
                renderer: CoreImagePreviewRenderer(
                    decoder: decoder, pipeline: pipeline, renderService: thumbnailRenderService
                ),
                loadAdjustments: { [weak libraryModel] photo in
                    try await Self.loadAdjustments(
                        of: photo, sourceRoot: libraryModel?.folder(for: photo.libraryID)?.rootURL, from: documentStore
                    )
                }
            )
        )
        self.exporter = PhotoExporter(decoder: decoder, renderService: renderService)
        self.library = libraryModel
        self.editor = PadEditorModel(dependencies: editorDependencies)
        self.batchCoordinator = batchCoordinator
        self.batchCoordinator.attach(editor: self.editor)
        self.myPresetsRepository = myPresetsRepository
        self.presetLibrary = presetLibrary
        self.userDefaults = userDefaults
        // The connection state decides whether unreadable photos are tried again.
        burstGroupingUpdates = libraryModel.photosPublisher
            .combineLatest(libraryModel.$sources.map { $0.filter(\.isOnline).map(\.id) }.removeDuplicates())
            .sink { [weak self] photos, online in
                self?.burstGrouping.update(photos: photos, context: online)
            }
    }

    func loadThumbnailData(for photo: PhotoAsset) async -> Data? {
        await thumbnailProvider.bestThumbnailData(
            for: photo, showsEdits: EditedThumbnails.isOn, version: library.saveCounts.version(of: photo)
        ) {
            guard let url = await self.onlineURL(for: photo) else { throw ThumbnailError.unavailableOffline(photo.id) }
            return url
        }
    }

    func loadFaceCheck(for photo: PhotoAsset) async -> FaceCheck? {
        await FaceCheck.load(rawAt: onlineURL(for: photo))
    }

    private func onlineURL(for photo: PhotoAsset) async -> URL? {
        if let folder = library.folder(for: photo.libraryID), !folder.isOnline { return nil }
        return await thumbnailSourceURL(for: photo)
    }

    /// Resolves the file URL a thumbnail should be decoded from for `photo`
    /// -- the read-only counterpart, for grid thumbnails, to
    /// `LibraryBrowserDependencies.live(service:)`'s own `resolveOpenAsset`
    /// split between an indexed external photo and a projected App copy.
    ///
    func makeLightroomImport(for source: LibraryFolder) -> LightroomImport {
        let service = libraryService, renderer = previewRenderer
        @Sendable func url(_ photo: PhotoAsset) -> URL { photo.url(inLibraryRootedAt: source.rootURL) }
        return LightroomImport(folderName: source.displayName, dependencies: LightroomImportDependencies(
            photos: { try await service.photos(inLibrary: source.id) },
            sourceURL: url,
            load: { try await service.adjustments(for: $0) },
            save: { try await service.saveAdjustments($0, for: $1) },
            render: { photo, adjustments, pixels in
                try await PhotoComparisonPreview.load(
                    photo: photo, url: url(photo), adjustments: adjustments, targetPixelDimension: pixels, renderer: renderer
                ).image.cgImage
            },
            didSave: { [weak library] photo, adjustments in
                library?.markPhotoHasEdits(photo.id, hasEdits: !adjustments.isNeutral)
            }
        ))
    }

    func canAdjustSky(_ count: Int?, at url: URL) async -> Bool {
        guard count != nil else { return false }
        let kind = await Task.detached(priority: .utility) { StackKind(url) }.value
        return NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: count, kind: kind)
    }

    /// The registered source that has a file. A sleeping drive may take its time.
    func source(of url: URL) async -> LibraryFolder? {
        let folders = await libraryService.knownLibraries()
        return await Task.detached {
            folders.first { $0.id != .appStorage && NightSkyPhotoOpening.relativePath(of: url, in: $0.rootURL) != nil }
        }.value
    }

    func makeSkyColorSession(url: URL, taste: SkyColorSession.Taste, journey: SkyColorSession.Journey?) -> SkyColorSession {
        SkyColorSession(url: url, renderer: previewRenderer, taste: taste, journey: journey)
    }

    /// Makes the new file available through the normal document handoff.
    /// Initial adjustments are committed before the coordinator can open it.
    func prepareNightSkyPhoto(
        _ url: URL, destination: PadNightSkyCoordinator.Destination, adjustments: PhotoAdjustments? = nil
    ) async throws -> (asset: LibraryOpenAsset, url: URL) {
        switch destination {
        case .appStorage:
            let document = try await NightSkyPhotoOpening.moveIntoApp(url, adjustments: adjustments, store: documentStore)
            await refreshAppStorageProjection()
            return (.appCopy(documentID: document.id), document.workingURL)
        case .external(let scope):
            if let folder = await source(of: url) {
                guard folder.isOnline else { throw LibraryError.offline(path: folder.lastKnownPath) }
                // From here on with the path of the source, which the index knows.
                let url = await Task.detached {
                    NightSkyPhotoOpening.relativePath(of: url, in: folder.rootURL)
                        .map { folder.rootURL.appendingPathComponent($0) } ?? url
                }.value
                if try await libraryService.indexedAsset(at: url, boundTo: nil) == nil {
                    for await event in libraryService.scan(libraryID: folder.id) {
                        if case .failed(let error) = event { throw error }
                    }
                }
                if case .external(_, _, _, let photo?) = try await libraryService.indexedAsset(at: url, boundTo: nil) {
                    if let adjustments {
                        guard !photo.hasEdits, try await libraryService.snapshots(for: photo).isEmpty else {
                            throw CocoaError(.fileWriteFileExists)
                        }
                        try await libraryService.saveAdjustments(adjustments, for: photo)
                        library.markPhotoHasEdits(photo.id, hasEdits: !adjustments.isNeutral)
                    }
                    library.editsDidChange()
                    return (.external(url: url, scopeURL: folder.rootURL, sourceKind: folder.sourceKind, photo: photo), url)
                }
                throw LibraryBrowserResolutionError.photoNotFound
            }

            // A folder picked in Files need not be a registered source. Keep
            // the DNG there and use the existing in-place document sidecar.
            if let adjustments {
                let bookmark = await Task.detached { try? SecurityScopedBookmark.makeBookmarkData(for: url) }.value
                let creation = try await documentStore.openInPlace(url, bookmarkData: bookmark)
                try await NightSkyPhotoOpening.keep(creation, adjustments: adjustments, in: documentStore)
            }
            return (.external(url: url, scopeURL: scope, sourceKind: .externalFolder), url)
        }
    }

    func loadComparisonPreview(for photo: PhotoAsset, targetPixelDimension: Int) async throws -> PhotoComparisonPreview {
        let url: URL
        var sourceRoot: URL?
        if photo.libraryID == .appStorage {
            url = try await documentStore.loadDocument(id: photo.id.rawValue).workingURL
        } else {
            guard let source = library.folder(for: photo.libraryID), source.isOnline else {
                throw LibraryBrowserResolutionError.sourceUnavailable
            }
            url = photo.url(inLibraryRootedAt: source.rootURL)
            sourceRoot = source.rootURL
        }
        let adjustments = try await Self.loadAdjustments(of: photo, sourceRoot: sourceRoot, from: documentStore)
        return try await .load(
            photo: photo, url: url, adjustments: adjustments,
            targetPixelDimension: targetPixelDimension, renderer: previewRenderer
        )
    }

    /// For thumbnails and comparisons: a damaged file stays for the opening,
    /// which tells the user.
    private nonisolated static func loadAdjustments(
        of photo: PhotoAsset, sourceRoot: URL?, from documentStore: PhotoDocumentStore
    ) async throws -> PhotoAdjustments {
        if photo.libraryID == .appStorage {
            return try await documentStore.readAppCopyAdjustments(documentID: photo.id.rawValue)
        }
        guard let sourceRoot else { throw LibraryBrowserResolutionError.sourceUnavailable }
        return try await documentStore.readIndexedAdjustments(for: photo, libraryRoot: sourceRoot)
    }

    /// Deliberately does **not** use `PhotoLibraryService.sourceURL(for:)`
    /// for an `.appStorage` photo -- that method documents itself as unsafe
    /// to rely on for a projected App copy (its `rootURL` is a synthetic
    /// placeholder, not a real, decodable location; see
    /// `PhotoLibraryService.refreshAppStorageProjection(reading:)`'s own doc
    /// comment). An App-copy `PhotoID` is always that document's UUID (same
    /// invariant `resolveOpenAsset`'s `.appCopy(documentID:)` branch
    /// relies on), so this resolves it through `documentStore.loadDocument`
    /// instead, to the document's own local `workingURL` -- always
    /// reachable, since it lives in this app's own storage.
    func thumbnailSourceURL(for photo: PhotoAsset) async -> URL? {
        if photo.libraryID == .appStorage {
            return try? await documentStore.loadDocument(id: photo.id.rawValue).workingURL
        }
        guard let folder = library.folder(for: photo.libraryID) else { return nil }
        return photo.url(inLibraryRootedAt: folder.rootURL)
    }

    /// Projects every currently-committed App copy (Task 4's
    /// `PhotoDocumentStore.committedDocuments()`) into the synthetic
    /// `.appStorage` library (Task 4's `PhotoLibraryService
    /// .refreshAppStorageProjection(reading:)`) so it is actually browsable
    /// through `library` (Task 5) — the "no production caller yet" gap both
    /// tasks' own reports flagged as deferred to this one.
    ///
    /// Idempotent and cheap (Task 4's own documentation on
    /// `refreshAppStorageProjection`): safe to call repeatedly. Called once
    /// at launch alongside `library.start()`, and again whenever the
    /// editor's open document changes — see `PadRootView` — so a photo
    /// copied to this iPad during the current session shows up in the
    /// library without requiring a relaunch. Best-effort: a failure here
    /// never blocks browsing already-indexed external sources, and the
    /// projection simply stays whatever it last successfully was until the
    /// next call succeeds.
    func refreshAppStorageProjection() async {
        do {
            let isOutOfDate = try await libraryService.refreshAppStorageProjection { [documentStore] in
                try await documentStore.committedDocuments().documents
            }
            if isOutOfDate { library.appCopiesDidChange() }
        } catch {
            // Best-effort by design -- see the doc comment above.
        }
    }
}
