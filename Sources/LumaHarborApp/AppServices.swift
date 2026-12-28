import EditorCore
import Foundation
import PhotoLibraryCore
import RawProcessingCore

/// Everything the UI layer needs, wired once at launch.
///
/// The app target owns composition but not behaviour: it never builds a
/// `CIRAWFilter`, never parses a sidecar and never touches SQLite directly
/// (spec §5.1).
struct AppServices {
    let locations: ApplicationSupportLocations
    let libraryService: PhotoLibraryService
    /// "My Presets" (spec §8.1): available regardless of which library is
    /// open, rooted at `locations.presetsDirectoryURL`.
    let myPresetsRepository: any PresetRepository
    let thumbnailProvider: ThumbnailProvider
    let previewScheduler: PreviewScheduler
    let exporter: PhotoExporter
    let decoder: any RawDecoding
    let renderService: ImageRenderService
    let previewRenderer: any PreviewRendering

    /// How the editor gets a photo's saved adjustments.
    ///
    /// A function rather than a direct call so a test can decide *when* the read
    /// completes — that ordering is the whole point of the stale-load rule in
    /// the addendum, and it can't be exercised by racing a real file read.
    /// Production wires this to `libraryService.readAdjustments(for:)`, which
    /// leaves a damaged file in place. Only the opening sets it aside, once the
    /// user is told.
    let loadAdjustments: @Sendable (PhotoAsset) async throws -> PhotoAdjustments

    /// The matching write. Same reasoning: the addendum requires that an edit
    /// made *during* a save is still the one that ends up on disk, and proving
    /// that needs control over when the write completes.
    let saveAdjustments: @Sendable (PhotoAdjustments, PhotoAsset) async throws -> Void

    /// Snapshot sidecar I/O uses the same injectable boundary as adjustments
    /// so the editor can persist snapshot changes and the selection flow can
    /// restore them when a photo is reopened.
    let loadSnapshots: @Sendable (PhotoAsset) async throws -> [EditSnapshot]
    let saveSnapshots: @Sendable ([EditSnapshot], PhotoAsset) async throws -> Void

    /// The white balance that the camera recorded. A test has no real RAW files.
    var cameraWhiteBalance = CameraWhiteBalanceReader()

    var editorDependencies: EditorDependencies {
        EditorDependencies(
            previewScheduler: previewScheduler,
            previewRenderer: previewRenderer,
            loadAdjustments: loadAdjustments,
            saveAdjustments: saveAdjustments,
            loadSnapshots: loadSnapshots,
            saveSnapshots: saveSnapshots
        )
    }

    static func makeDefault() throws -> AppServices {
        let locations = try ApplicationSupportLocations.standard()
        try locations.createDirectories()

        let decoder = CoreImageRawDecoder()
        let renderService = ImageRenderService()
        let pipeline = AdjustmentPipeline()

        let thumbnailCache = try DiskCache(
            directoryURL: locations.thumbnailCacheURL,
            byteBudget: CacheBudget.thumbnails
        )
        let previewRenderer = CoreImagePreviewRenderer(
            decoder: decoder,
            pipeline: pipeline,
            renderService: renderService,
            preparationService: ImageRenderService(yields: true)
        )

        let libraryService = try PhotoLibraryService(locations: locations, decoder: decoder)

        return AppServices(
            locations: locations,
            libraryService: libraryService,
            myPresetsRepository: FilePresetRepository(scope: .myPresets(rootURL: locations.presetsDirectoryURL)),
            thumbnailProvider: ThumbnailProvider(
                cache: thumbnailCache,
                decoder: decoder,
                // Its own Core Image context: in a shared one, every editor
                // frame has to wait behind the thumbnails being rendered.
                renderService: ImageRenderService(),
                edits: EditedThumbnailSource(
                    renderer: CoreImagePreviewRenderer(
                        decoder: decoder, pipeline: pipeline, renderService: ImageRenderService()
                    ),
                    loadAdjustments: { try await libraryService.readAdjustments(for: $0) }
                )
            ),
            previewScheduler: PreviewScheduler(renderer: previewRenderer),
            exporter: PhotoExporter(
                decoder: decoder,
                pipeline: pipeline,
                renderService: renderService
            ),
            decoder: decoder,
            renderService: renderService,
            previewRenderer: previewRenderer,
            loadAdjustments: { photo in
                try await libraryService.readAdjustments(for: photo)
            },
            saveAdjustments: { adjustments, photo in
                try await libraryService.saveAdjustments(adjustments, for: photo)
            },
            loadSnapshots: { photo in
                try await libraryService.snapshots(for: photo)
            },
            saveSnapshots: { snapshots, photo in
                try await libraryService.saveSnapshots(snapshots, for: photo)
            }
        )
    }
}

/// Spec §8.3 sets a 10 GiB default ceiling for the whole cache directory; this
/// is how it is divided.
enum CacheBudget {
    static let total = LRUEvictionPlanner.defaultByteBudget
    static let thumbnails = total / 4
    static let previews = total - thumbnails
}

/// An error shaped for presentation: what happened, and what to do next.
///
/// Spec §10 requires every user-actionable error to carry its next step, so the
/// UI can't display one without one.
struct UserAlert: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
    var nextStep: String?

    init(title: String, message: String, nextStep: String? = nil) {
        self.title = title
        self.message = message
        self.nextStep = nextStep
    }

    init(title: String, error: Error) {
        self.title = title
        if let localized = error as? LocalizedError {
            self.message = localized.errorDescription ?? String(describing: error)
            self.nextStep = localized.recoverySuggestion
        } else {
            self.message = (error as NSError).localizedDescription
            self.nextStep = nil
        }
    }
}
