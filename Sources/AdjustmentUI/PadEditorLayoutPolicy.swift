import CoreGraphics
import Foundation

/// Where the ten basic adjustments live relative to the canvas for a
/// given available size — see `PadEditorLayoutPolicy`.
public enum PadInspectorPresentation: String, Equatable, Sendable {
    /// A persistent responsive panel trailing the canvas, side by side.
    case trailingDock
    /// A bottom sheet the user can drag between a collapsed peek, medium,
    /// and large detent, over the canvas.
    case bottomDrawer
}

/// Which navigation surface the library can afford at a given window width.
/// The primary grid remains visible in every profile; only secondary columns
/// change presentation as the window narrows.
public enum PadLibrarySidebarPresentation: Equatable, Sendable {
    case overlay
    case persistent
}

/// Width-driven layout profiles shared by the iPad library and editor.
/// These are based on the view's available width, not the physical device or
/// orientation, so Stage Manager and Split View use the same deterministic
/// policy as full-screen layouts.
public enum PadWorkspaceWidthProfile: Equatable, Sendable {
    case compact
    case standard
    case expanded
    case wide
}

/// The complete adaptive workspace decision for one available width.
public struct PadWorkspaceLayout: Equatable, Sendable {
    public let profile: PadWorkspaceWidthProfile
    public let librarySidebar: PadLibrarySidebarPresentation
    public let editorInspector: PadInspectorPresentation
    public let showsFilmstrip: Bool

    public init(
        profile: PadWorkspaceWidthProfile,
        librarySidebar: PadLibrarySidebarPresentation,
        editorInspector: PadInspectorPresentation,
        showsFilmstrip: Bool
    ) {
        self.profile = profile
        self.librarySidebar = librarySidebar
        self.editorInspector = editorInspector
        self.showsFilmstrip = showsFilmstrip
    }
}

/// Scene-scoped iPad workspace preferences. None of these values belong in a
/// RAW sidecar or an `EditorSession` undo stack.
public struct PadWorkspaceState: Equatable, Sendable {
    public var isSidebarVisible: Bool
    public var isFilmstripVisible: Bool
    /// The height the user gave the panel in portrait. It stays the same for
    /// every page and photo. `nil` until the user changes it.
    public var panelHeight: PadPanelHeight?

    public init(
        isSidebarVisible: Bool,
        isFilmstripVisible: Bool,
        panelHeight: PadPanelHeight? = nil
    ) {
        self.isSidebarVisible = isSidebarVisible
        self.isFilmstripVisible = isFilmstripVisible
        self.panelHeight = panelHeight
    }

    public static let initial = PadWorkspaceState(
        isSidebarVisible: true,
        isFilmstripVisible: true
    )
}

/// Converts available width into a stable layout profile and its secondary
/// surfaces. Keeping this pure lets the iPad UI and tests share one contract.
public enum PadWorkspaceLayoutPolicy {
    public static let compactMaximumWidth: CGFloat = 700
    public static let expandedMinimumWidth: CGFloat = 1_100
    public static let wideMinimumWidth: CGFloat = 1_360

    public static func profile(forWidth width: CGFloat) -> PadWorkspaceWidthProfile {
        switch width {
        case ..<compactMaximumWidth:
            return .compact
        case ..<expandedMinimumWidth:
            return .standard
        case ..<wideMinimumWidth:
            return .expanded
        default:
            return .wide
        }
    }

    public static func layout(forWidth width: CGFloat) -> PadWorkspaceLayout {
        switch profile(forWidth: width) {
        case .compact:
            return PadWorkspaceLayout(
                profile: .compact,
                librarySidebar: .overlay,
                editorInspector: .bottomDrawer,
                showsFilmstrip: false
            )
        case .standard:
            return PadWorkspaceLayout(
                profile: .standard,
                librarySidebar: .overlay,
                editorInspector: .bottomDrawer,
                showsFilmstrip: false
            )
        case .expanded:
            return PadWorkspaceLayout(
                profile: .expanded,
                librarySidebar: .persistent,
                editorInspector: .trailingDock,
                showsFilmstrip: true
            )
        case .wide:
            return PadWorkspaceLayout(
                profile: .wide,
                librarySidebar: .persistent,
                editorInspector: .trailingDock,
                showsFilmstrip: true
            )
        }
    }
}

/// Chooses where the adjustment controls should live for a given
/// available size.
///
/// A pure function of width and height, with no SwiftUI (or even
/// Foundation) dependency beyond `CGFloat` — so every case, including the
/// exact width boundary and irregular Split View panes, can be checked
/// with a plain value comparison, without a live view hierarchy, a real
/// device, or simulating rotation. `PadEditorView` is the only thing that
/// turns this into an actual container.
public enum PadEditorLayoutPolicy {
    /// The fixed width occupied by the leading tool rail in work mode.
    /// This is a control budget, not a device-specific measurement. It must
    /// match the labelled five-item rail used by both iPad source paths;
    /// keeping the budget smaller than the rendered rail causes the canvas
    /// and trailing inspector to overlap at the landscape boundary.
    public static let toolRailWidth: CGFloat = 88

    /// The two separators around the canvas/dock boundary in work mode.
    public static let layoutSeparators: CGFloat = 2

    /// The smallest canvas width that keeps the image useful while a dock is
    /// visible. Narrower containers use the bottom drawer instead.
    public static let minimumCanvasWidth: CGFloat = 640

    /// The smallest inspector width that keeps the search bar, action icons,
    /// and numeric controls usable without truncation.
    public static let minimumInspectorWidth: CGFloat = 360

    /// The largest inspector width used by the persistent dock. Extra space
    /// belongs to the canvas rather than making every control row oversized.
    public static let maximumInspectorWidth: CGFloat = 440

    /// The lowest useful panel in portrait: the title, the page buttons, a
    /// group title and the first setting with its slider.
    public static let bottomPanelMinimumHeight: CGFloat = 300

    /// The gap between the photo and the panel, so that a finger can take the
    /// lower crop handles without taking the panel.
    public static let bottomPanelPhotoGap: CGFloat = 12

    /// How far below its lowest height the panel is pulled to close it.
    public static let bottomPanelCloseDistance: CGFloat = 60

    /// The height of the panel in portrait. It is attached to the bottom edge
    /// and the photo gets the rest. A short window, for example above the
    /// keyboard, keeps the panel useful first.
    public static func bottomPanelHeight(_ height: PadPanelHeight, for size: CGSize) -> CGFloat {
        let share: CGFloat
        switch height {
        case .low: share = 0.27
        case .medium: share = 0.44
        case .high: share = 0.64
        }
        return min(max(0, size.height - bottomPanelPhotoGap), max(bottomPanelMinimumHeight, size.height * share))
    }

    /// The height while a finger drags the panel's title. Down is positive.
    public static func bottomPanelHeight(
        _ height: PadPanelHeight, draggedBy translation: CGFloat, for size: CGSize
    ) -> CGFloat {
        min(max(0, bottomPanelHeight(height, for: size) - translation), bottomPanelHeight(.high, for: size))
    }

    /// The height the panel settles at after a drag, or `nil` if the drag
    /// closes it. A quick drag counts as going on to `predictedTranslation`;
    /// only the real distance closes the panel.
    public static func bottomPanelHeight(
        after height: PadPanelHeight, translation: CGFloat, predictedTranslation: CGFloat, for size: CGSize
    ) -> PadPanelHeight? {
        let start = bottomPanelHeight(height, for: size)
        guard start - translation >= bottomPanelHeight(.low, for: size) - bottomPanelCloseDistance else { return nil }
        func distance(_ other: PadPanelHeight) -> CGFloat {
            abs(bottomPanelHeight(other, for: size) - (start - predictedTranslation))
        }
        // In a short window some heights are the same; the current one wins.
        return PadPanelHeight.allCases.reduce(height) { distance($1) < distance($0) ? $1 : $0 }
    }

    /// The width, in points, at or above which the Expanded profile gets a
    /// persistent trailing dock instead of a bottom drawer.
    public static let trailingDockMinimumWidth = PadWorkspaceLayoutPolicy.expandedMinimumWidth

    /// A measured editor layout for one container size. The optional widths
    /// make the bottom-drawer decision explicit: there is no hidden dock
    /// width to accidentally apply while the inspector is presented as a
    /// sheet.
    public struct LayoutPlan: Equatable, Sendable {
        public let presentation: PadInspectorPresentation
        public let inspectorWidth: CGFloat?
        public let canvasWidth: CGFloat?

        public init(
            presentation: PadInspectorPresentation,
            inspectorWidth: CGFloat?,
            canvasWidth: CGFloat?
        ) {
            self.presentation = presentation
            self.inspectorWidth = inspectorWidth
            self.canvasWidth = canvasWidth
        }
    }

    /// Calculates the complete work-mode geometry from the actual container
    /// size reported by `GeometryReader`. Keeping this pure makes rotation,
    /// Split View, Stage Manager and window resizing deterministic and
    /// directly testable without a live view hierarchy.
    public static func plan(for size: CGSize) -> LayoutPlan {
        let presentation = self.presentation(forWidth: size.width, height: size.height)
        guard presentation == .trailingDock else {
            return LayoutPlan(presentation: presentation, inspectorWidth: nil, canvasWidth: nil)
        }

        let inspectorWidth = min(
            maximumInspectorWidth,
            max(
                minimumInspectorWidth,
                size.width - toolRailWidth - layoutSeparators - minimumCanvasWidth
            )
        )
        let canvasWidth = max(
            minimumCanvasWidth,
            size.width - toolRailWidth - layoutSeparators - inspectorWidth
        )
        return LayoutPlan(
            presentation: presentation,
            inspectorWidth: inspectorWidth,
            canvasWidth: canvasWidth
        )
    }

    /// - Parameters:
    ///   - width: The available width, in points, of the space the
    ///     canvas and its controls together have to fill.
    ///   - height: The available height, in points, of that same space.
    public static func presentation(forWidth width: CGFloat, height: CGFloat) -> PadInspectorPresentation {
        PadWorkspaceLayoutPolicy.layout(forWidth: width).editorInspector
    }
}

/// Visual constants for the iPad bottom drawer. Keeping these values outside
/// the view makes the portrait presentation easy to verify without a live
/// sheet and prevents the surface treatment from drifting between hosts.
public enum PadBottomDrawerMetrics {
    /// A slightly softened corner keeps the drawer distinct from the canvas
    /// without turning it into a floating card.
    public static let cornerRadius: CGFloat = 22
}

// MARK: - Document-scoped workspace state

/// The subset of `PadEditorView`'s view-local state that belongs to one
/// specific open document — everything else about the document
/// (adjustments, undo/redo, autosave) lives in `EditorSession` and is
/// untouched by anything here.
public struct PadDocumentScopedWorkspaceState: Equatable, Sendable {
    public var canvasViewport: PadCanvasViewport

    public init(canvasViewport: PadCanvasViewport) {
        self.canvasViewport = canvasViewport
    }

    public static let initial = PadDocumentScopedWorkspaceState(canvasViewport: .fit)
}

/// Decides whether `PadDocumentScopedWorkspaceState` must reset to
/// `.initial` for a document-identity transition, without ever assuming
/// the view holding that state gets recreated by SwiftUI when the open
/// document changes — it does not: `PadEditorView` is the same view
/// instance across a restore, a relink, or opening a second document
/// while the first was already showing, so its `@State` survives unless
/// something explicitly resets it.
public enum PadDocumentScopedWorkspacePolicy {
    /// - Parameters:
    ///   - state: The state as it currently stands.
    ///   - previousDocumentID: The document id this state was last known
    ///     to belong to (`nil` if none was open yet).
    ///   - currentDocumentID: The document id now open (`nil` if none is).
    ///
    /// Resets only on an actual document-to-document change — both ids
    /// present and different. The very first open (`nil` → an id) has
    /// nothing to reset *from* (a freshly created view already starts at
    /// `.initial`), and a close (an id → `nil`) has no new document to
    /// reset *for* — `PadEditorView` itself is torn down in that case,
    /// which discards this state on its own.
    public static func resettingIfNeeded(
        _ state: PadDocumentScopedWorkspaceState,
        previousDocumentID: UUID?,
        currentDocumentID: UUID?
    ) -> PadDocumentScopedWorkspaceState {
        guard let previousDocumentID, let currentDocumentID, previousDocumentID != currentDocumentID else {
            return state
        }
        return .initial
    }
}
