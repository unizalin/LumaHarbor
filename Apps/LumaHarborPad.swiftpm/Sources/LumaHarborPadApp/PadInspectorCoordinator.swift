import AdjustmentUI
import Foundation

/// A concrete iPad inspector navigation event. The request ID is unique for
/// every selection so repeated taps on the same section still reach the host's
/// `ScrollViewReader`.
public struct PadInspectorSectionSelection: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sectionID: InspectorSectionID

    public init(id: UUID = UUID(), sectionID: InspectorSectionID) {
        self.id = id
        self.sectionID = sectionID
    }
}

/// Owns all inspector presentation state for the iPad Studio Rails editor.
///
/// This object is pure presentation — it holds which domain is selected,
/// which Adjust submode is active, and how the panel is currently hosted.
/// It must never hold a second copy of `PhotoAdjustments`, drive autosave,
/// or appear on the `EditorSession` undo stack. All mutations here are safe
/// to call at any time without side effects on the open document.
public final class PadInspectorCoordinator: ObservableObject {
    @Published public var activeDomain: PadInspectorDomain
    @Published public var adjustSubmode: PadAdjustSubmode
    @Published public var inspectorPresentation: PadInspectorPresentation
    @Published public var isInspectorVisible: Bool
    /// The portrait panel can show the list of all tools in place of a page.
    @Published public private(set) var isShowingTools = true
    /// Whether that list has only the tools that this photo uses.
    @Published public var showsOnlyAdjustedTools = false
    @Published public private(set) var sectionSelectionRequest: PadInspectorSectionSelection?

    public static let initial = PadInspectorCoordinator()

    public init(
        activeDomain: PadInspectorDomain = .adjust,
        adjustSubmode: PadAdjustSubmode = .light,
        inspectorPresentation: PadInspectorPresentation = .trailingDock,
        isInspectorVisible: Bool = true
    ) {
        self.activeDomain = activeDomain
        self.adjustSubmode = adjustSubmode
        self.inspectorPresentation = inspectorPresentation
        self.isInspectorVisible = isInspectorVisible
        self.sectionSelectionRequest = nil
    }

    /// Selects a domain. Presentation only — no undo, no save, no decode.
    public func selectDomain(_ domain: PadInspectorDomain) {
        activeDomain = domain
    }

    /// The page on screen. The landscape panel has no list of tools: its rail
    /// and tabs are always in view.
    public func page(isCompact: Bool, showsFirstEdit: Bool) -> PadPanelPage {
        isCompact && isShowingTools
            ? .tools
            : PadPanelPage(domain: activeDomain.displayed(showsFirstEdit: showsFirstEdit), submode: adjustSubmode)
    }

    /// Opens one entry of the portrait tool row.
    public func selectPage(_ page: PadPanelPage) {
        isShowingTools = page == .tools
        if let domain = page.domain { selectDomain(domain) }
        if let submode = page.submode { selectAdjustSubmode(submode) }
    }

    /// Selects the Adjust submode. Ignored if the active domain is not `.adjust`
    /// from the caller's perspective, but the value is always retained so
    /// switching back to `.adjust` later restores the last-used submode.
    public func selectAdjustSubmode(_ submode: PadAdjustSubmode) {
        adjustSubmode = submode
    }

    /// Routes every catalog entry through one domain/submode mapping and emits
    /// a fresh request for the host to reveal and scroll to the mounted group.
    public func selectSection(_ sectionID: InspectorSectionID) {
        synchronizeSection(sectionID)
        isShowingTools = false
        sectionSelectionRequest = PadInspectorSectionSelection(sectionID: sectionID)
    }

    /// Applies Smart Follow's presentation mapping without creating an
    /// explicit user-scroll request. Automatic tool changes must not replace
    /// an open Tools or search list.
    public func synchronizeSection(_ sectionID: InspectorSectionID) {
        let section = InspectorCatalog.section(sectionID)
        selectDomain(section.domain)
        if let submode = section.submode {
            selectAdjustSubmode(submode)
        }
    }

    /// Changes the inspector's hosting container. Presentation only.
    public func selectPresentation(_ presentation: PadInspectorPresentation) {
        inspectorPresentation = presentation
    }

    /// Shows or hides the inspector panel without affecting the open document.
    public func toggleInspector() {
        isInspectorVisible.toggle()
    }
}
