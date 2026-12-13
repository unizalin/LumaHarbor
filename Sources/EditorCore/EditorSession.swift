import Combine
import CoreGraphics
import Foundation
import Localization
import PhotoLibraryCore
import PresetCore
import RawProcessingCore

/// Whether the current edit has reached the SSD.
public enum SaveState: Equatable, Sendable {
    case unchanged
    case pending
    case saving
    case saved(Date)
    /// Spec §8.2: a failed write must never read as "saved".
    case failed(String)

    public var isDirty: Bool {
        switch self {
        case .unchanged, .saved: return false
        case .pending, .saving, .failed: return true
        }
    }
}

/// The identity of a selected local editing object.  A UUID alone is not
/// sufficient because legacy local masks and adjustment brushes can legally
/// carry the same UUID while belonging to different collections.
public enum EditorSelectionIdentity: Equatable, Sendable {
    case localAdjustment(UUID)
    case brushMask(UUID)

    /// Compatibility spelling for callers that describe the old collection
    /// as a legacy brush selection.
    public static func legacyLocal(_ id: UUID) -> Self { .localAdjustment(id) }
}

public typealias BrushMaskSelection = EditorSelectionIdentity

/// Identity captured by an asynchronous iPad brush-coverage render. This is
/// UI-only state: it is never written to a sidecar or the edit history.
public struct BrushMaskPreviewRequest: Equatable, Sendable {
    public let id: UUID
    public let photoID: PhotoID
    public let maskID: UUID
    public let adjustmentRevision: UInt64
    public let brushDisplayRevision: UInt64
    public let frameWidth: Double
    public let frameHeight: Double

    public init(
        id: UUID = UUID(),
        photoID: PhotoID,
        maskID: UUID,
        adjustmentRevision: UInt64,
        brushDisplayRevision: UInt64,
        frameWidth: Double,
        frameHeight: Double
    ) {
        self.id = id
        self.photoID = photoID
        self.maskID = maskID
        self.adjustmentRevision = adjustmentRevision
        self.brushDisplayRevision = brushDisplayRevision
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
    }
}

/// Settings frozen at brush press time.  Every point in one gesture uses the
/// same settings; changing a control while the pointer is down cannot mutate
/// the pending stroke behind the editor's back.
public struct BrushMaskGestureSettings: Equatable, Sendable {
    public var mode: BrushMaskStrokeMode
    public var size: Double
    public var feather: Double
    public var flow: Double
    public var density: Double
    public var adjustments: BrushMaskPatch
    public var name: String

    public init(
        mode: BrushMaskStrokeMode = .paint,
        size: Double = 0.05,
        feather: Double = 0,
        flow: Double = 1,
        density: Double = 1,
        adjustments: BrushMaskPatch = .neutral,
        name: String = ""
    ) {
        self.mode = mode
        self.size = size
        self.feather = feather
        self.flow = flow
        self.density = density
        self.adjustments = adjustments
        self.name = name
    }

    internal func validated() -> Self? {
        let stroke = BrushMaskStroke(
            mode: mode, size: size, feather: feather, flow: flow, density: density
        )
        guard (try? stroke.validated()) != nil, (try? adjustments.validated()) != nil else {
            return nil
        }
        return self
    }
}

/// Frozen identity for one brush gesture.  The token is intentionally
/// value-typed and must be supplied by UI clients when they keep a gesture
/// alive across callbacks; stale tokens are rejected at release.
public struct BrushMaskGestureContext: Equatable, Sendable {
    public let photoID: PhotoID
    public let revision: UInt64
    public let mapping: BrushCoordinateMapping
    public let settings: BrushMaskGestureSettings
    internal let id: UUID

    internal init(
        photoID: PhotoID,
        revision: UInt64,
        mapping: BrushCoordinateMapping,
        settings: BrushMaskGestureSettings,
        id: UUID = UUID()
    ) {
        self.photoID = photoID
        self.revision = revision
        self.mapping = mapping
        self.settings = settings
        self.id = id
    }
}

public typealias BrushMaskGestureToken = BrushMaskGestureContext

/// Render-only editor state lives on its own observable boundary so a new
/// preview frame does not invalidate every adjustment control that observes
/// `EditorSession`.  The canvas and the two small preview-diagnostic surfaces
/// subscribe to this object directly.
@MainActor
public final class EditorRenderState: ObservableObject {
    @Published public internal(set) var previewImage: CGImage?
    @Published public internal(set) var previewQuality: PreviewQuality = .interactive
    @Published public internal(set) var isRendering = false
    @Published public internal(set) var latestRawRenderRecipe: ResolvedRawRenderRecipe?
    @Published public internal(set) var decodeFailed = false
    @Published public internal(set) var histogram: HistogramData?
    @Published public internal(set) var vectorscope: VectorscopeData?

    public init() {}
}

/// History and persistence affordances redraw the small toolbar/status
/// surfaces that show them. They do not invalidate adjustment controls or
/// the canvas when autosave moves through pending/saving/saved.
@MainActor
public final class EditorHistoryState: ObservableObject {
    @Published public internal(set) var saveState: SaveState = .unchanged
    @Published public internal(set) var canUndo = false
    @Published public internal(set) var canRedo = false

    public init() {}
}

/// A committed brush stroke changes canvas pixels without changing the brush
/// controls. Keeping this revision separate lets the overlay redraw once
/// without rebuilding the local-adjustment inspector.
@MainActor
public final class EditorBrushDisplayState: ObservableObject {
    @Published public internal(set) var revision: UInt64 = 0

    public init() {}

    internal func advance() {
        revision &+= 1
    }
}

/// Drives the editing surface for one photo.
@MainActor
public final class EditorSession: ObservableObject {
    /// How long the sliders must be still before the high-quality preview and
    /// the sidecar write are scheduled. Long enough that a drag doesn't queue
    /// dozens of full renders, short enough to feel automatic.
    static let settleDelay = Duration.milliseconds(120)
    internal static let interruptedGestureDelay = Duration.seconds(2)
    static let autosaveDelay = Duration.milliseconds(700)
    /// How many times `flushPendingEdits()` will re-save when the user keeps
    /// editing during the write. Generous enough never to be hit by a human,
    /// small enough that a stuck state can't spin forever.
    static let maximumFlushAttempts = 8

    @Published public internal(set) var photo: PhotoAsset?
    @Published public internal(set) var sourceURL: URL?
    public let renderState = EditorRenderState()
    public var previewImage: CGImage? { renderState.previewImage }
    @Published public internal(set) var originalImage: CGImage?
    /// The Sony AF position for the open photo, read once per file into an
    /// in-memory cache (D-019). `nil` while loading, for non-Sony files, and
    /// whenever the MakerNote is missing or invalid. Not persisted.
    @Published public internal(set) var focusLocation: SonyFocusLocation?
    internal var focusLocationTask: Task<Void, Never>?
    /// Counts focus-location loads that have run to the end, published or
    /// dropped. Tests wait on it instead of sleeping.
    internal var focusLocationLoadsSettled = 0
    /// Replaceable so tests can control when a read finishes.
    internal var focusLocationCache: SonyFocusLocationCache = .shared
    public var previewQuality: PreviewQuality { renderState.previewQuality }
    public var isRendering: Bool { renderState.isRendering }
    /// Provenance for the frame currently displayed. Cleared on photo changes
    /// and failures so diagnostics cannot leak from a previous RAW.
    public var latestRawRenderRecipe: ResolvedRawRenderRecipe? { renderState.latestRawRenderRecipe }
    /// Monotonic editing context used by native input and async frame guards.
    public internal(set) var adjustmentRevision: UInt64 = 0
    @Published public internal(set) var whiteBalanceCapability: WhiteBalancePresentation.Capability = .unavailable
    @Published public internal(set) var whiteBalanceDiagnostic: WhiteBalancePresentation.ResolutionDiagnostic = .none
    @Published public internal(set) var eyedropperIssue: WhiteBalanceEyedropper.SampleIssue?

    /// True once a decode has failed and nothing since -- a new photo
    /// opened, a fresh frame produced -- has superseded that outcome. Lets
    /// `EditorView` tell "still working" (`isRendering`) apart from "gave up
    /// for good"; without this, `previewImage == nil` alone can't
    /// distinguish the two, and the view fell back to showing an indefinite
    /// "Decoding RAW…" spinner after a decode failure even though nothing
    /// was actually running (round 3 smoke test: opening a corrupt RAW,
    /// dismissing the alert, and being stuck looking like it's still
    /// decoding forever).
    public var decodeFailed: Bool { renderState.decodeFailed }

    /// The RGB histogram of the currently displayed preview frame -- parity
    /// design spec §6.2: it must track `previewImage`, not the RAW file's
    /// own fixed metadata. `nil` before anything has rendered, after a
    /// decode failure, or once the photo closes; never a stale histogram
    /// left over from a previous photo or a superseded frame (see
    /// `scheduleHistogramComputation(for:generation:)`).
    public var histogram: HistogramData? { renderState.histogram }

    /// The Cb/Cr vectorscope of the same displayed preview frame. It follows
    /// the same lifecycle as `histogram`: `nil` before a render, after a
    /// decode failure, and once the photo closes.
    public var vectorscope: VectorscopeData? { renderState.vectorscope }

    public let historyState = EditorHistoryState()
    public var saveState: SaveState { historyState.saveState }
    public var canUndo: Bool { historyState.canUndo }
    public var canRedo: Bool { historyState.canRedo }
    public let brushDisplayState = EditorBrushDisplayState()
    /// Temporary iPad-only coverage preview state. The default is hidden so
    /// Mac and existing iPad callers retain their current brush appearance.
    @Published public internal(set) var isBrushMaskPreviewVisible = false
    @Published public internal(set) var brushMaskPreviewImage: CGImage?
    @Published public var isShowingOriginal = false {
        didSet {
            if isShowingOriginal { resetBrushMaskPreviewState() }
        }
    }
    @Published public var alert: EditorAlert?

    /// Before/after comparison layout (spec §6.1). `.single` is the
    /// pre-existing hold-to-peek/click-to-pin behavior driven by
    /// `isShowingOriginal`; `.sideBySide` and `.verticalWipe` show both
    /// images at once. Purely UI/view state -- like `toolMode`, it never
    /// touches `history`, `saveState` or the sidecar.
    public enum CompareMode: Equatable, Sendable {
        case single
        case sideBySide
        case verticalWipe
    }

    @Published public internal(set) var compareMode: CompareMode = .single
    /// Fraction (0...1) of the canvas width where the vertical wipe divider
    /// sits, clamped away from the very edges so dragging it can never fully
    /// collapse the comparison down to showing only one image.
    @Published public internal(set) var wipePosition: Double = 0.5
    public static let minimumWipePosition: Double = 0.02
    public static let maximumWipePosition: Double = 0.98

    /// Which on-canvas tool is active right now (design spec §6.5). Reset to
    /// `.adjust` on every `open()`/`close()` so switching photos never
    /// leaves a crop overlay armed against a photo the user didn't ask to
    /// crop.
    @Published public internal(set) var toolMode: EditorToolMode = .adjust

    /// Which entry in `adjustments.localAdjustments` the linear gradient
    /// overlay/panel is currently showing full drag handles and mini-
    /// adjustment controls for (Task 4.3). Purely UI state -- like
    /// `toolMode`, it never touches `history`. Reset alongside `toolMode` on
    /// every `open()`/`close()` for the same reason: switching photos must
    /// never leave a selection pointed at an entry that belongs to the
    /// photo just left behind.
    @Published public var selectedLocalAdjustmentID: UUID? {
        didSet {
            guard selectedLocalAdjustmentID != oldValue else { return }
            selectedLocalMaskComponentID = nil
            if let id = selectedLocalAdjustmentID {
                selectedAdjustmentIdentity = .localAdjustment(id)
                selectedBrushMaskID = nil
            } else if case .localAdjustment = selectedAdjustmentIdentity {
                selectedAdjustmentIdentity = nil
            }
        }
    }

    @Published internal var selectedLocalMaskComponentID: UUID?

    /// Typed selection for the two independent local-edit collections.  The
    /// legacy UUID property above remains source-compatible with existing UI;
    /// new brush-mask clients should use this discriminator.
    @Published public internal(set) var selectedAdjustmentIdentity: EditorSelectionIdentity?
    @Published public internal(set) var selectedBrushMaskID: UUID? {
        didSet {
            guard selectedBrushMaskID != oldValue else { return }
            if let id = selectedBrushMaskID {
                selectedAdjustmentIdentity = .brushMask(id)
                selectedLocalAdjustmentID = nil
            } else if case .brushMask = selectedAdjustmentIdentity {
                selectedAdjustmentIdentity = nil
            }
            resetBrushMaskPreviewState()
        }
    }

    /// Presentation-only controls for the independent adjustment brush. The
    /// values are captured into a `BrushMaskGestureContext` at press time;
    /// changing them while a stroke is in flight cannot mutate that stroke.
    @Published public var brushMaskGestureSettings = BrushMaskGestureSettings()

    /// Snapshots saved on this photo (spec §6.6).
    @Published public internal(set) var snapshots: [EditSnapshot] = []

    /// Professional preview overlays and soft-proofing options (spec §7.4).
    @Published public var previewOptions: ProfessionalPreviewOptions = .standard

    /// Transient snapshot reference used for A/B comparison.
    /// Toggling comparison changes session state only; never mutates adjustments or writes sidecar.
    @Published public internal(set) var comparisonSnapshot: EditSnapshot? {
        didSet {
            if comparisonSnapshot != nil { resetBrushMaskPreviewState() }
        }
    }

    /// Longest edge the preview should cover, in backing-store pixels.
    @Published public var previewPixelDimension = 1_600

    /// Fires after a successful sidecar write so the grid's edit badge can
    /// follow along. Addendum §3.2: this is the *only* thing a save changes in
    /// the browser — the neutral thumbnail is deliberately left alone.
    public var onSaved: ((PhotoID, Bool) -> Void)?

    internal var history = EditHistory<PhotoAdjustments>(initial: .neutral)
    internal var batchUndoActions: [UInt64: (id: UUID, action: () -> Void)] = [:]
    /// What's actually on disk for this photo right now — set on `open()`, kept
    /// in step by a successful `save()`. `didChangeAdjustments()` compares
    /// `history.current` against this rather than just reacting to "an edit
    /// happened", so undoing or resetting back to the saved value clears
    /// dirtiness. Without that, a single touch on a read-only photo leaves
    /// `saveState` stuck at `.failed` forever — `flushPendingEdits()` refuses
    /// to write next-to-nothing, and since `resetAll()`/`undo()` re-mark
    /// `.pending` unconditionally, there was no way back to a clean state and
    /// therefore no way to navigate away at all (found manually 2026-08-18).
    internal var lastSavedAdjustments: PhotoAdjustments? = .neutral
    /// Monotonic token for in-flight sidecar writes.  Every edit, photo
    /// transition, and save submission advances it so an older completion
    /// cannot claim a newer document is saved.
    internal var saveOperationGeneration: UInt64 = 0
    internal var services: EditorDependencies?
    private var eventTask: Task<Void, Never>?
    internal var settleTask: Task<Void, Never>?
    internal var autosaveTask: Task<Void, Never>?
    private var histogramTask: Task<Void, Never>?
    private var originalRenderTask: Task<Void, Never>?
    internal var previewSubmissionTask: Task<Void, Never>?
    internal var isReadOnlyLibrary = false
    /// Generations increase globally, so this alone rejects any frame that is
    /// older than what's already on screen.
    internal var lastDisplayedGeneration: UInt64 = 0

    /// The as-shot neutral for the currently open photo, captured from the
    /// first preview that reports one. Needed to turn a preset's absolute
    /// Kelvin/tint into LumaHarbor's relative offsets (spec §5.3); cleared on
    /// every `open()`/`close()` so a preset previewed for one photo can never
    /// be resolved against another's baseline.
    @Published public internal(set) var whiteBalanceBaseline: RawWhiteBalanceBaseline?
    internal var editRevision: UInt64 = 0
    internal var eyedropperCandidateRevision: UInt64?
    internal var eyedropperCandidatePhotoID: PhotoID?
    internal var eyedropperCandidateDiagnostic: WhiteBalancePresentation.ResolutionDiagnostic = .none
    internal var committedWhiteBalanceDiagnostic: WhiteBalancePresentation.ResolutionDiagnostic = .none

    public struct EyedropperSamplingContext: Equatable {
        public let photoID: PhotoID
        public let revision: UInt64
        public let generation: UInt64
        internal let id: UUID
        internal var request: PreviewRequest? = nil

        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }
    internal var activeEyedropperContext: EyedropperSamplingContext? {
        didSet {
            if activeEyedropperContext != oldValue {
                eyedropperRefinementTask?.cancel()
                eyedropperRefinementTask = nil
            }
        }
    }
    internal var eyedropperRefinementTask: Task<Void, Never>?
    internal var requiresFreshEyedropperGesture = false
    internal struct FrameContext: Sendable {
        let revision: UInt64
        let intent: UInt64
        let request: PreviewRequest
        let isPreview: Bool
        let eyedropperGestureID: UUID?
        let isEyedropperPreview: Bool
        let continuousGestureID: UUID?

        var recipe: PhotoAdjustments { request.adjustments }
    }
    internal var displayedFrameContext: FrameContext?

    internal struct ActiveBrushMaskGesture {
        let context: BrushMaskGestureContext
        let targetMaskID: UUID?
        var paths: [BrushMaskPath]
        var acceptsNextPoint: Bool
    }
    internal var activeBrushMaskGesture: ActiveBrushMaskGesture?
    internal var activeBrushMaskPreviewRequest: BrushMaskPreviewRequest?
    /// A committed stroke already redraws through the canvas and local-panel
    /// views that observe `EditorSession` directly.  The app-level model uses
    /// this synchronous scope to avoid forwarding the same burst of changes
    /// through the entire library/root hierarchy as well.
    public internal(set) var isCommittingBrushMaskGesture = false

    public var hasEyedropperPreview: Bool { previewedEyedropperAdjustments != nil }

    /// A preset applied via `previewPreset(_:mode:)`, not yet committed.
    /// Transient by construction: nothing here ever reaches `history`,
    /// `saveState` or autosave (spec §5.3/§9.1) -- only what's drawn changes.
    internal var previewedPresetAdjustments: PhotoAdjustments?

    /// A white balance eyedropper sample applied via `previewEyedropper
    /// (sample:)`, not yet committed. Same non-committing contract as
    /// `previewedPresetAdjustments` (spec §6.4: "使用者必須能取消滴管，不得在
    /// hover / preview 階段寫入 sidecar"), kept as its own field rather than
    /// reusing the preset one so an eyedropper drag and a preset-browser
    /// hover can never clobber each other's preview state.
    internal var previewedEyedropperAdjustments: PhotoAdjustments?

    /// A continuous-drag preview (slider tick, tone-curve control-point
    /// drag/insert/delete, ...) applied via `previewContinuousEdit(_:)`, not
    /// yet committed. Same non-committing contract as
    /// `previewedEyedropperAdjustments` -- a caller invokes this on every
    /// drag tick so the render stays live, but only `commitContinuousEdit()`
    /// pushes an Undo entry, so a whole gesture (however many ticks it
    /// reports) becomes exactly one Undo step (visual polish spec §5.1;
    /// generalized by the 2026-09-14 inspector hierarchy/preview spec §5.6
    /// from what was originally curve-only state under the name
    /// `previewedCurveAdjustments`).
    internal var continuousEdit: (id: UUID, adjustments: PhotoAdjustments)?

    /// What `previewPreset(_:mode:)` reported about the *currently previewed*
    /// preset -- e.g. a contextual leaf skipped for lack of a white-balance
    /// baseline yet. Published (not thrown away like `applying(_:mode:)`
    /// used to with `try?`) so the preset browser can show something
    /// non-blocking while hovering, without a modal firing on every row.
    @Published public internal(set) var presetPreviewDiagnostics: [PresetDiagnostic] = []

    /// The exact, safe text `PresetBrowserView` shows for the current hover
    /// preview -- `nil` when there's nothing to say, so the caller can drop
    /// the row entirely rather than reserve space for an empty message
    /// (round 2, finding #3: this was published but never read by any
    /// View). Recomputed from `presetPreviewDiagnostics` rather than stored
    /// separately, so there is exactly one source of truth for "is there a
    /// diagnostic right now" and it can never drift out of sync with it.
    public var presetPreviewMessage: String? { Self.userMessage(for: presetPreviewDiagnostics) }

    /// Round 3 (Codex re-review): a hover/keyboard preset preview used to
    /// call `requestInteractivePreview()` unconditionally on every hover,
    /// even when the preset resolved to exactly the committed adjustments
    /// (nothing to render, only a diagnostic to show) or when the render it
    /// triggered failed -- against a photo whose decode fails outright, that
    /// meant every hover kicked off a fresh doomed decode and popped the
    /// modal `alert` used for "the photo itself can't be shown", burying the
    /// non-modal `presetPreviewMessage` underneath it and flooding the
    /// screen with alerts as the pointer moved. The intent identifies which
    /// interaction still owns a frame or failure, even if a newer intent
    /// deliberately skipped submitting a render. A continuous gesture
    /// shares one intent across its ticks.
    internal var previewIntentVersion: UInt64 = 0

    /// The exact, safe text for a preview-context render failure -- e.g. a
    /// preset that genuinely changes the picture, hovered over a photo whose
    /// decode fails. Never the modal `alert` (spec: a general/committed
    /// render failure keeps using that; only a *preview's* failure moves
    /// here), and never the underlying error's own detail (same rule as
    /// `userMessage(for:)` below). A single overwritable value, not a list,
    /// so repeated failures for the same or different hovered presets
    /// de-duplicate onto one line instead of accumulating.
    @Published public internal(set) var previewRenderFailureMessage: String?

    public var adjustments: PhotoAdjustments { history.current }

    /// What the preview pipeline should actually render: a live eyedropper
    /// preview if one is active, else a live preset preview, else the
    /// committed edit. Both preview kinds are gated on mutually exclusive
    /// `toolMode`s in practice, so precedence between them is not expected
    /// to matter in normal use.
    ///
    /// Independent-review P1 fix: while the crop tool is active, the crop
    /// itself is stripped from what's rendered (though never from what's
    /// committed -- `adjustments.geometry.crop` is untouched). `GeometryRenderer
    /// .apply(_:to:)` applies crop *last*, in the already-rotated/flipped/
    /// straightened frame, which is exactly the frame `CropOverlayView`
    /// draws and drags against -- so the crop tool's own preview must show
    /// that same pre-crop, post-rotate frame, not the already-cropped-and-
    /// filled result a committed crop would otherwise produce. Without
    /// this, re-editing an existing crop had no correct frame to reference
    /// at all.
    public var displayedAdjustments: PhotoAdjustments {
        if let comparisonSnapshot {
            return comparisonSnapshot.adjustments
        }
        var adjustments = previewedEyedropperAdjustments ?? continuousEdit?.adjustments ?? previewedPresetAdjustments ?? history.current
        if toolMode == .crop {
            adjustments.geometry.crop = nil
        }
        return adjustments
    }

    public var hasEdits: Bool { !history.current.isNeutral }

    /// What the main view should draw right now.
    public var displayedImage: CGImage? {
        if isShowingOriginal, let originalImage { return originalImage }
        return previewImage
    }

    public var canCompareWithOriginal: Bool { originalImage != nil && hasEdits }

    internal struct SnapshotWrite {
        let token: UUID
        let photo: PhotoAsset
        let snapshots: [EditSnapshot]
        let task: Task<Bool, Never>
    }

    internal let orderedSnapshotWrites: Bool
    internal var snapshotWrites: [PhotoID: SnapshotWrite] = [:]
    // The iPad document controller owns this transition. Library editors
    // leave it false and retain their existing snapshot behavior.
    var snapshotEditingSuspended = false

    public convenience init() {
        self.init(orderedSnapshotWrites: false)
    }

    init(orderedSnapshotWrites: Bool) {
        self.orderedSnapshotWrites = orderedSnapshotWrites
    }

    deinit {
        eventTask?.cancel()
        settleTask?.cancel()
        autosaveTask?.cancel()
        histogramTask?.cancel()
        originalRenderTask?.cancel()
        previewSubmissionTask?.cancel()
        eyedropperRefinementTask?.cancel()
    }

    public func attach(dependencies: EditorDependencies) {
        guard services == nil else { return }
        services = dependencies
        startObservingPreviews(scheduler: dependencies.previewScheduler)
    }

    func documentEdits(for photoID: PhotoID) -> (adjustments: PhotoAdjustments, snapshots: [EditSnapshot])? {
        guard photo?.id == photoID else { return nil }
        return (adjustments, snapshots)
    }

    /// Test support for editor-only interaction tests that do not run a real
    /// preview renderer. Production paths always obtain this value from the
    /// rendered frame, so a missing baseline remains fail-closed.
    internal func setWhiteBalanceBaselineForTesting(_ baseline: RawWhiteBalanceBaseline) {
        whiteBalanceBaseline = baseline
        whiteBalanceCapability = WhiteBalancePresentation.capability(
            baseline: baseline.temperatureKelvin
        )
    }

    internal func advanceEyedropperGenerationForTesting() {
        lastDisplayedGeneration &+= 1
    }

    internal func enableComparisonForTesting() {
        var pixel: [UInt8] = [0, 0, 0, 255]
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        originalImage = context?.makeImage()
    }

    @discardableResult
    internal func beginEyedropperForTesting() -> EyedropperSamplingContext? {
        guard let photo, whiteBalanceCapability == .valid else { return nil }
        let context = EyedropperSamplingContext(
            photoID: photo.id, revision: editRevision,
            generation: lastDisplayedGeneration, id: UUID()
        )
        activeEyedropperContext = context
        requiresFreshEyedropperGesture = false
        return context
    }

    // MARK: - Preview

    private func requestPreview(quality: PreviewQuality, dragTick: PreviewLatencyInterval? = nil) {
        guard let photo, let sourceURL, let services else { return }
        if !renderState.isRendering { renderState.isRendering = true }
        // Capture the recipe and preview scope before crossing to the scheduler.
        let eyedropperPreview = previewedEyedropperAdjustments != nil
        let isPreviewContext = previewedPresetAdjustments != nil || eyedropperPreview || continuousEdit != nil
        let adjustments = displayedAdjustments
        var request = PreviewRequest(
            subject: PreviewSubject(photo.id.rawValue),
            url: sourceURL,
            adjustments: adjustments,
            targetPixelDimension: previewPixelDimension,
            quality: quality,
            previewOptions: previewOptions,
            cameraProfileRequest: adjustments.rawCameraProfile.requestedName.map {
                RawCameraProfileRequest(sourceName: $0)
            }
        )
        request.isContinuousGesture = quality == .interactive && !eyedropperPreview && continuousEdit != nil
        if request.isContinuousGesture, comparisonSnapshot == nil,
           adjustments.temperature != history.current.temperature || adjustments.tint != history.current.tint {
            request.dragWhiteBalanceAnchor = AdjustmentMapping.renderParameters(for: PhotoAdjustments(
                temperature: history.current.temperature, tint: history.current.tint
            )).whiteBalance
        }
        let frame = FrameContext(revision: editRevision, intent: previewIntentVersion,
            request: request, isPreview: isPreviewContext,
            eyedropperGestureID: activeEyedropperContext?.id, isEyedropperPreview: eyedropperPreview,
            continuousGestureID: eyedropperPreview ? nil : continuousEdit?.id)
        // Coalesce calls made in the same main-actor turn. Once submitted,
        // the scheduler owns pacing and can finish the current render.
        previewSubmissionTask?.cancel()
        previewSubmissionTask = Task { [weak self] in
            guard !Task.isCancelled, self?.isRelevant(frame) == true else { return }
            await services.previewScheduler.submit(request, dragTick: dragTick, context: frame)
        }
    }

    internal func requestInteractivePreview(dragTick: PreviewLatencyInterval? = nil) {
        requestPreview(quality: .interactive, dragTick: dragTick)
    }

    internal func refreshPreview(settleImmediately: Bool) {
        // A completed gesture can replace any queued drag tick with a single
        // exact frame. Discrete changes still use the two-stage preview.
        if !settleImmediately { requestInteractivePreview() }
        scheduleSettledPreview(immediately: settleImmediately)
    }

    internal func scheduleSettledPreview(immediately: Bool = false) {
        guard continuousEdit == nil else { return }
        settleTask?.cancel()
        if immediately {
            settleTask = nil
            requestPreview(quality: .high)
            return
        }
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            self?.requestPreview(quality: .high)
        }
    }

    /// Renders the untouched photo once per open, so holding the compare key is
    /// instant instead of queueing a decode behind the edited preview.
    internal func renderOriginalReference() {
        guard let photo, let sourceURL, let services else { return }
        originalRenderTask?.cancel()
        let request = PreviewRequest(
            subject: PreviewSubject(photo.id.rawValue),
            url: sourceURL,
            adjustments: .neutral,
            targetPixelDimension: previewPixelDimension,
            quality: .interactive
        )
        let renderer = services.previewRenderer
        let openedPhotoID = photo.id
        originalRenderTask = Task { [weak self] in
            guard let image = try? await renderer.render(request) else { return }
            guard !Task.isCancelled else { return }
            // The user may have moved on while this was decoding.
            guard let self, self.photo?.id == openedPhotoID else { return }
            self.originalImage = image.cgImage
        }
    }

    private func startObservingPreviews(scheduler: PreviewScheduler) {
        eventTask?.cancel()
        // `Task {}` here inherits `@MainActor`, so the handler runs on the main
        // actor while the stream itself suspends off it.
        eventTask = Task { [weak self] in
            for await event in scheduler.events {
                guard !Task.isCancelled else { return }
                self?.handle(event)
            }
        }
    }

    /// A drag holds one intent through its ticks. Other preview interactions
    /// and edit revisions still invalidate all older intents.
    private func isRelevant(_ frame: FrameContext) -> Bool {
        guard frame.revision == editRevision, frame.intent == previewIntentVersion else { return false }
        if let gesture = frame.continuousGestureID, gesture != continuousEdit?.id { return false }
        return !frame.isEyedropperPreview || frame.eyedropperGestureID == activeEyedropperContext?.id
    }

    private func relevantFrame(for token: PreviewToken) -> FrameContext? {
        guard token.subject.rawValue == photo?.id.rawValue,
              token.generation > lastDisplayedGeneration,
              let frame = token.context as? FrameContext, isRelevant(frame) else { return nil }
        return frame
    }

    private func handle(_ event: PreviewEvent) {
        switch event {
        case .produced(let result):
            defer { result.displayInterval?.end("discarded") }
            guard let frame = relevantFrame(for: result.token) else { return }
            lastDisplayedGeneration = result.token.generation
            displayedFrameContext = frame
            renderState.previewImage = result.image.cgImage
            result.displayInterval?.end("displayed")
            renderState.latestRawRenderRecipe = result.image.rawRenderRecipe
            renderState.decodeFailed = false
            scheduleHistogramComputation(for: result.image.cgImage, generation: result.token.generation)
            renderState.previewQuality = result.quality
            let baseline = result.image.whiteBalanceBaseline
            if whiteBalanceBaseline?.temperatureKelvin.bitPattern != baseline?.temperatureKelvin.bitPattern
                || whiteBalanceBaseline?.tint.bitPattern != baseline?.tint.bitPattern {
                advanceAdjustmentRevision()
                activeEyedropperContext = nil
                requiresFreshEyedropperGesture = true
                previewedEyedropperAdjustments = nil
            }
            whiteBalanceBaseline = baseline
            whiteBalanceCapability = WhiteBalancePresentation.capability(
                baseline: baseline?.temperatureKelvin
            )
            refreshWhiteBalanceDiagnostic()
            // An interactive frame means the settled render is still to come.
            renderState.isRendering = result.quality == .interactive

        case .failed(let token, let error):
            guard let frame = relevantFrame(for: token) else { return }
            renderState.isRendering = false
            renderState.latestRawRenderRecipe = nil
            if frame.isPreview {
                previewRenderFailureMessage = Self.previewFailureMessage(for: error)
                return
            }
            // A failed decode must not leave the previous photo's frame on
            // screen looking like a successful one (Gate E: no fake success).
            // This is the *general* path -- opening a photo, an actual edit,
            // or restoring the committed render after a preview -- so it
            // keeps the modal alert: spec requires a real error stay visible
            // here, not just the preview-only path above.
            renderState.previewImage = nil
            displayedFrameContext = nil
            renderState.decodeFailed = true
            histogramTask?.cancel()
            renderState.histogram = nil
            renderState.vectorscope = nil
            alert = SafeErrorPresentation.alert(title: L10n.t("Couldn't show this photo"), for: error)
        }
    }

    /// Safe, fixed text for a preview-context render failure -- never the
    /// underlying error's own detail (same rule `userMessage(for:)` follows
    /// for preset-application diagnostics).
    private static func previewFailureMessage(for error: Error) -> String {
        L10n.t("This preset's preview couldn't be rendered right now.")
    }

    // MARK: - Histogram

    /// Kicks off the histogram and vectorscope computation for a just-accepted preview frame
    /// off the main actor (`EditorDependencies.computeHistogram`'s own
    /// default already hops off it). Cancelling the previous
    /// `histogramTask` here is best-effort only -- `HistogramComputer`'s
    /// tight per-pixel loop has no cancellation checkpoints of its own, so
    /// the real staleness guard is the `generation` comparison below, the
    /// same pattern `relevantFrame` already establishes for
    /// preset previews: an already-in-flight computation for a frame the
    /// user has since moved on from must never overwrite what's actually
    /// displayed now, regardless of which one happens to finish last.
    internal func scheduleHistogramComputation(for image: CGImage, generation: UInt64) {
        guard let services else { return }
        histogramTask?.cancel()
        let compute = services.computeHistogram
        let computeScope = services.computeVectorscope
        let revision = editRevision
        let intent = previewIntentVersion
        histogramTask = Task { [weak self] in
            // Both scopes read the same frame and run side by side. Each one
            // publishes as soon as it is ready, behind the same guards, so a
            // slower vectorscope never delays the histogram.
            enum Scope: Sendable {
                case histogram(HistogramData?)
                case vectorscope(VectorscopeData?)
            }
            await withTaskGroup(of: Scope.self) { group in
                group.addTask { .histogram(await compute(image)) }
                group.addTask { .vectorscope(await computeScope(image)) }
                for await scope in group {
                    guard let self, !Task.isCancelled else { return }
                    guard generation == self.lastDisplayedGeneration else { return }
                    guard revision == self.editRevision, intent == self.previewIntentVersion else { return }
                    switch scope {
                    case .histogram(let computed): self.renderState.histogram = computed
                    case .vectorscope(let computed): self.renderState.vectorscope = computed
                    }
                }
            }
        }
    }

    // MARK: - Saving

    internal func scheduleAutosave() {
        guard !isReadOnlyLibrary else {
            historyState.saveState = .failed(L10n.t("This drive is read-only, so edits can't be saved."))
            return
        }
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.autosaveDelay)
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }

    /// Writes the sidecar now. Also used by ⌘S and by "close photo".
    public func save() async {
        guard let photo, let services, saveState.isDirty else { return }
        guard !isReadOnlyLibrary else {
            historyState.saveState = .failed(L10n.t("This drive is read-only, so edits can't be saved."))
            return
        }
        let adjustments = history.current
        saveOperationGeneration &+= 1
        let operationGeneration = saveOperationGeneration
        let photoID = photo.id
        historyState.saveState = .saving
        do {
            try await services.saveAdjustments(adjustments, photo)
            guard operationGeneration == saveOperationGeneration,
                  self.photo?.id == photoID,
                  history.current == adjustments else { return }
            lastSavedAdjustments = adjustments
            // Only report success once the atomic write actually returned.
            if history.current == adjustments {
                historyState.saveState = .saved(Date())
            }
            onSaved?(photo.id, !adjustments.isNeutral)
        } catch {
            guard operationGeneration == saveOperationGeneration, self.photo?.id == photoID else { return }
            if orderedSnapshotWrites, case .corruptSidecar(_, .some, _)? = error as? SidecarError {
                lastSavedAdjustments = nil
                if history.current != adjustments {
                    historyState.saveState = .pending
                    scheduleAutosave()
                    alert = saveErrorAlert(for: error)
                    return
                }
            }
            guard history.current == adjustments else { return }
            historyState.saveState = .failed(SafeErrorPresentation.message(for: error))
            alert = saveErrorAlert(for: error)
        }
    }

    /// Writes everything the user has typed, and keeps writing until the sidecar
    /// matches what is actually on screen.
    ///
    /// Addendum §3.1: leaving a photo must not race the autosave debounce. The
    /// loop exists because the user can keep dragging while a write is in
    /// flight — reporting the first snapshot as "all saved" would lose whatever
    /// they did during it.
    ///
    /// Returns `false` when the edit is still unsaved, in which case the caller
    /// must stay exactly where it is.
    @discardableResult
    public func flushPendingEdits() async -> Bool {
        guard orderedSnapshotWrites, let photoID = photo?.id else {
            return await flushPendingAdjustments()
        }
        guard await flushPendingAdjustments() else { return false }
        return await flushSnapshotWrites(for: photoID)
    }

    private func flushPendingAdjustments() async -> Bool {
        // The debounce is about to be redundant either way.
        autosaveTask?.cancel()
        autosaveTask = nil

        guard photo != nil, saveState.isDirty else { return true }

        if isReadOnlyLibrary {
            // Nothing can be written. Saying so here is what stops the caller
            // navigating away and dropping the edit on the floor.
            historyState.saveState = .failed(L10n.t("This drive is read-only, so edits can't be saved."))
            alert = EditorAlert(
                title: L10n.t("Couldn't save your edits"),
                message: L10n.t("This drive is read-only, so LumaHarbor can't write next to your photos."),
                nextStep: L10n.t("Unlock the drive, or copy the library somewhere writable, then try again.")
            )
            return false
        }

        // Bounded so a user who never stops dragging can't wedge the transition.
        for _ in 0..<Self.maximumFlushAttempts {
            guard saveState.isDirty else { return true }
            await save()
            switch saveState {
            case .failed:
                return false
            case .saved, .unchanged:
                return true
            case .pending, .saving:
                // `save()` only reports success when the snapshot it wrote is
                // still current; anything else means the edit moved under us.
                continue
            }
        }
        return !saveState.isDirty
    }

    /// Called when the drive comes back after being unplugged mid-edit.
    /// Spec §10: in-memory adjustments are kept and the save is retried.
    public func retrySaveAfterReconnect(isReadOnly: Bool) {
        isReadOnlyLibrary = isReadOnly
        guard !isReadOnly, saveState.isDirty else { return }
        Task { await save() }
    }

    internal func cancelPendingWork() {
        settleTask?.cancel()
        autosaveTask?.cancel()
        histogramTask?.cancel()
        originalRenderTask?.cancel()
        previewSubmissionTask?.cancel()
        focusLocationTask?.cancel()
        focusLocationTask = nil
        settleTask = nil
        autosaveTask = nil
        histogramTask = nil
        originalRenderTask = nil
        previewSubmissionTask = nil
    }
}
