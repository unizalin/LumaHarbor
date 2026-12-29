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

/// A photo that will probably be opened next, with its saved edits.
public struct UpcomingPhoto: Sendable {
    public let url: URL
    public let adjustments: PhotoAdjustments

    public init(url: URL, adjustments: PhotoAdjustments) {
        self.url = url
        self.adjustments = adjustments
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
    private var previewAvailabilityObservation: AnyCancellable?
    public var previewImage: CGImage? { renderState.previewImage }
    @Published public internal(set) var originalImage: CGImage?
    /// The untouched photo in the crop of the edited one, for the two split
    /// comparisons. `originalImage` always shows the whole photo.
    @Published internal var croppedOriginal: (geometry: GeometryAdjustments, image: CGImage)?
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
            if isShowingOriginal {
                resetBrushMaskPreviewState()
                if originalNeedsDecode { renderOriginalReference() }
            }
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
    /// The geometry when the crop tool was opened, for `cancelCrop()`.
    internal var geometryBeforeCrop: GeometryAdjustments?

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
    /// The history step of the current canvas drag.
    internal var canvasDragEditID: UInt64?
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
    /// Changes when a photo opens or closes, so a write that finishes later
    /// cannot change the save state of another photo.
    internal var saveSession: UInt64 = 0
    /// The adjustment write that is running, if any.
    internal var adjustmentWrite: (session: UInt64, task: Task<Void, Never>)?
    @Published public internal(set) var isPreparingSkyModel = false
    @Published public internal(set) var isFirstSkyModelPreparation = false
    @Published public internal(set) var skyMaskAvailability: SkyMaskAvailability?
    /// True while the selected sky layer is resolving its mask. The local
    /// adjustment panel uses this to make repeated taps idempotent without
    /// preventing another independent layer after the first one completes.
    @Published public internal(set) var isResolvingSkyMask = false
    internal var skyMaskDecodeOptions: SkyMaskDecodeOptions?
    internal var skyMaskDecodeVersion: String?
    internal var skyMaskRetryBlocked = false
    internal var skyMaskResolution: SkyMaskResolution?
    /// Retains one parsed A result only while a cross-decode comparison is
    /// active. The transient comparison result never replaces this entry.
    internal var skyMaskComparisonBackup: SkyMaskComparisonBackup?
    internal var skyMaskRestoreCandidate: SkyMaskComparisonBackup?
    internal var skyMaskDecodeIdentity: SkyMaskFileIdentity?
    /// True while a preview that requested a sky source is still decoding.
    /// A memory warning during this interval must reject its late frame.
    internal var skyMaskCaptureInFlight = false
    internal var skyMaskCaptureID: UUID?
    internal var skyMaskNeedsIdentityValidation = false
    internal var skyMaskStrength: Double = 0
    internal var skyMaskFadeTask: Task<Void, Never>?
    internal var skyMaskTask: Task<Void, Never>?
    internal var skyMaskAddInFlight = false
    internal var skyMaskInputPending = false

    /// The one-tap edit that the user is looking at; `nil` when there is none.
    @Published public internal(set) var firstEdit: FirstEditState?
    @Published internal var firstEditSummary: FirstEditSummary?
    internal var firstEditWork: FirstEditWork?
    /// Suggestions on top of the committed edit. Same non-committing contract
    /// as `previewedPresetAdjustments`.
    internal var previewedFirstEditAdjustments: PhotoAdjustments?
    /// Shown in its place while the user looks at the range of the emphasis.
    internal var markedFirstEditAdjustments: PhotoAdjustments?
    internal var cloudAnchors = FirstEditLayerAnchors()
    internal var cloudAngles: [UUID: Set<GeometryAdjustments>] = [:]
    internal var cloudAnalysisTask: Task<Void, Never>?
    /// Undo steps whose automatic clouds are off until they are measured.
    internal var cloudWaits: [UInt64: CloudWait] = [:]
    internal var measuredCloudToken: UUID?

    internal var services: EditorDependencies?
    internal var eventTask: Task<Void, Never>?
    internal var settleTask: Task<Void, Never>?
    internal var autosaveTask: Task<Void, Never>?
    internal var histogramTask: Task<Void, Never>?
    internal var originalRenderTask: Task<Void, Never>?
    internal var croppedOriginalTask: Task<Void, Never>?
    /// Names the photo to decode ahead while the open one is not being edited.
    /// Without it nothing is prepared.
    public var upcomingPhoto: (@MainActor () async -> UpcomingPhoto?)?
    internal var preparation: Task<Void, Never>?
    /// The photo that is being prepared or already is. An edit forgets it.
    internal var preparedURL: URL?
    @Published internal var originalNeedsDecode = false
    internal var originalPreviewPixelDimension = 1_600
    internal var previewSubmissionTask: Task<Void, Never>?
    internal var openingPreviewRequestID: UUID?
    /// The latest request, when it asked for a settled frame.
    internal var settledPreviewRequestID: UUID?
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
        var skyMaskCaptureID: UUID? = nil
        var skyMaskValidationIdentity: SkyMaskFileIdentity? = nil

        var recipe: PhotoAdjustments { request.adjustments }
    }
    internal var displayedFrameContext: FrameContext?
    /// What `previewImage` was made with. After a change it follows a moment
    /// later, together with the new picture.
    public var previewAdjustments: PhotoAdjustments? { displayedFrameContext?.recipe }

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
    /// The fields changed by the first tick of the latest continuous edit.
    internal var continuousEditFields: Set<AdjustmentFieldID> = []
    /// Whether `beginAdjustmentGesture()` still waits for its end.
    internal var isAdjustmentGestureOpen = false
    /// Set when the timeout, not the control, ended a gesture. The control may
    /// still be held, so the next tick on the same fields resumes the gesture.
    internal var timedOutGestureFields: Set<AdjustmentFieldID>?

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
        displayed(previewedEyedropperAdjustments ?? continuousEdit?.adjustments ?? previewedPresetAdjustments
            ?? markedFirstEditAdjustments ?? previewedFirstEditAdjustments ?? history.current)
    }

    /// What the preview shows when no live preview is active.
    internal var committedDisplayedAdjustments: PhotoAdjustments { displayed(history.current) }

    private func displayed(_ adjustments: PhotoAdjustments) -> PhotoAdjustments {
        if let comparisonSnapshot {
            return comparisonSnapshot.adjustments
        }
        var adjustments = adjustments
        if toolMode == .crop {
            if FirstEditLayer.contains(adjustments.localAdjustments) {
                // Their places are stored in the cropped frame.
                adjustments = cloudAnchors.uncropped(
                    adjustments, frameSize: uncroppedFrameSize, switchedOff: cloudWait?.switchedOff ?? []
                )
            }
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

    /// The untouched photo to put next to the edited one. Both show the same
    /// part of the photo. `nil` until it is ready.
    public var comparisonOriginalImage: CGImage? {
        guard let geometry = displayedFrameContext?.recipe.geometry, !geometry.isIdentity else {
            return originalImage
        }
        return croppedOriginal?.image
    }

    public var canCompareWithOriginal: Bool {
        hasEdits && (originalImage != nil || (originalNeedsDecode && previewImage != nil))
    }

    internal struct SnapshotWrite {
        let token: UUID
        let photo: PhotoAsset
        let snapshots: [EditSnapshot]
        let task: Task<Bool, Never>
    }

    internal let orderedSnapshotWrites: Bool
    internal var snapshotWrites: [PhotoID: SnapshotWrite] = [:]
    /// Snapshot writes still running when `orderedSnapshotWrites` is false.
    internal var unorderedSnapshotWrites: [UUID: Task<Void, Never>] = [:]
    internal var latestUnorderedSnapshotWrite: UUID?
    /// The flush shared by callers that overlap.
    internal var activeFlushTask: Task<Bool, Never>?
    // The iPad document controller owns this transition. Library editors
    // leave it false and retain their existing snapshot behavior.
    var snapshotEditingSuspended = false

    public convenience init() {
        self.init(orderedSnapshotWrites: false)
    }

    init(orderedSnapshotWrites: Bool) {
        self.orderedSnapshotWrites = orderedSnapshotWrites
        previewAvailabilityObservation = renderState.$previewImage
            .map { $0 != nil }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                // Only deferred comparison depends on whether a preview exists.
                guard let self, self.originalNeedsDecode, self.originalImage == nil, self.hasEdits else { return }
                self.objectWillChange.send()
            }
    }

    deinit {
        skyMaskTask?.cancel()
        skyMaskFadeTask?.cancel()
        eventTask?.cancel()
        settleTask?.cancel()
        autosaveTask?.cancel()
        histogramTask?.cancel()
        originalRenderTask?.cancel()
        croppedOriginalTask?.cancel()
        preparation?.cancel()
        previewSubmissionTask?.cancel()
        eyedropperRefinementTask?.cancel()
        cloudAnalysisTask?.cancel()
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
}
