import Combine
import EditorCore
import Foundation
import RawProcessingCore

/// A user-initiated selection event. The UUID deliberately changes for every
/// tap, including repeated taps on the same section, so a host can scroll to
/// the mounted control without relying on an Equatable section ID transition.
public struct InspectorSelectionRequest: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sectionID: InspectorSectionID

    public init(id: UUID = UUID(), sectionID: InspectorSectionID) {
        self.id = id
        self.sectionID = sectionID
    }
}

/// Shared navigation state for the Inspector, owned once per open editor and
/// attached by both Mac's `InspectorView` and iPad's `PadInspectorHost`
/// (design spec §7.1: search, favorites, smart follow, pin). Neither platform
/// keeps its own copy of this state machine.
@MainActor
public final class InspectorNavigationModel: ObservableObject {
    @Published public var searchQuery: String = ""
    @Published public private(set) var isPinned: Bool = false
    @Published public private(set) var activeSectionID: InspectorSectionID
    @Published public private(set) var selectionRequest: InspectorSelectionRequest?

    private let favorites: InspectorFavoritesModel
    private var favoritesSubscription: AnyCancellable?

    public init(
        initialSection: InspectorSectionID = .basic,
        favorites: InspectorFavoritesModel? = nil
    ) {
        self.activeSectionID = initialSection
        self.selectionRequest = nil
        let favorites = favorites ?? InspectorFavoritesModel()
        self.favorites = favorites
        // `favorites` is a nested ObservableObject -- its own `@Published`
        // changes don't automatically republish through this object's
        // `objectWillChange`, so a view observing only `InspectorNavigationModel`
        // would silently miss favorite toggles without this forwarding.
        self.favoritesSubscription = favorites.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    /// Sections matching `searchQuery`. Empty query -> empty results (the
    /// caller shows favorites/browse UI instead of a "type to search" list),
    /// matching `InspectorCatalog.search`'s own contract.
    public var searchResults: [InspectorSectionDescriptor] {
        InspectorCatalog.search(searchQuery)
    }

    /// Sections with at least one non-neutral value in the current photo.
    /// This is intentionally derived from the same catalog used by search and
    /// favorites, so the Tools and Adjusted entry points cannot drift apart.
    public func adjustedSections(in adjustments: PhotoAdjustments) -> [InspectorSectionDescriptor] {
        InspectorCatalog.adjustedSections(in: adjustments)
    }

    public func clearSearch() {
        searchQuery = ""
    }

    public func togglePin() {
        isPinned.toggle()
    }

    /// Explicit navigation -- a search-result tap or a favorite tap. Always
    /// takes effect, even while pinned: pin only suppresses *automatic*
    /// smart-follow moves, never something the user just tapped.
    public func select(_ section: InspectorSectionID) {
        activeSectionID = section
        selectionRequest = InspectorSelectionRequest(sectionID: section)
    }

    /// Called on every `EditorSession.toolMode` change. No-op while pinned or
    /// when `toolMode` has no section mapping.
    public func follow(toolMode: EditorToolMode) {
        guard !isPinned, let section = InspectorSmartFollow.section(for: toolMode) else { return }
        activeSectionID = section
    }

    public func isFavorite(_ section: InspectorSectionID) -> Bool {
        favorites.isFavorite(section)
    }

    public func toggleFavorite(_ section: InspectorSectionID) {
        favorites.toggleFavorite(section)
    }
}
