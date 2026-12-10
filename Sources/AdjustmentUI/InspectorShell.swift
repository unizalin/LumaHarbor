import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// Pointer and touch sizing for the inspector shell controls shared by the
/// Mac `InspectorView` and the iPad `PadInspectorHost`. Platform differences
/// are passed in as values instead of compiled behind `#if os` branches.
public struct InspectorShellMetrics: Equatable, Sendable {
    /// Side of the search field's clear button hit area.
    public let clearButtonSide: CGFloat
    /// `true` pins the clear button to exactly `clearButtonSide`; `false`
    /// uses it as a minimum so a larger Dynamic Type glyph can grow.
    public let fixesClearButtonSize: Bool
    /// Minimum height of the search row and pin button, or `nil` to keep the
    /// platform's own compact control size.
    public let minimumControlSide: CGFloat?
    public let searchSpacing: CGFloat
    /// `true` removes the platform button chrome from the clear button.
    public let usesPlainButtons: Bool

    public init(
        clearButtonSide: CGFloat,
        fixesClearButtonSize: Bool,
        minimumControlSide: CGFloat?,
        searchSpacing: CGFloat,
        usesPlainButtons: Bool
    ) {
        self.clearButtonSide = clearButtonSide
        self.fixesClearButtonSize = fixesClearButtonSize
        self.minimumControlSide = minimumControlSide
        self.searchSpacing = searchSpacing
        self.usesPlainButtons = usesPlainButtons
    }

    /// Mac sidebar: compact 28pt clear button and small system controls.
    public static let pointer = InspectorShellMetrics(
        clearButtonSide: 28,
        fixesClearButtonSize: true,
        minimumControlSide: nil,
        searchSpacing: 6,
        usesPlainButtons: true
    )

    /// iPad: every shell control keeps a 44x44pt touch target.
    public static let touch = InspectorShellMetrics(
        clearButtonSide: 44,
        fixesClearButtonSize: false,
        minimumControlSide: 44,
        searchSpacing: 8,
        usesPlainButtons: false
    )
}

/// The catalog search field with its clear button.
public struct InspectorSearchField: View {
    @ObservedObject private var navigation: InspectorNavigationModel
    private let metrics: InspectorShellMetrics
    private let accessibilityIdentifier: String?

    public init(
        navigation: InspectorNavigationModel,
        metrics: InspectorShellMetrics,
        accessibilityIdentifier: String? = nil
    ) {
        self.navigation = navigation
        self.metrics = metrics
        self.accessibilityIdentifier = accessibilityIdentifier
    }

    public var body: some View {
        HStack(spacing: metrics.searchSpacing) {
            field
            if !navigation.searchQuery.isEmpty {
                clearButton
            }
        }
        .frame(minHeight: metrics.minimumControlSide)
    }

    @ViewBuilder
    private var field: some View {
        let field = EditorTextField(L10n.t("Search Adjustments"), text: $navigation.searchQuery,
                                    systemImage: "magnifyingglass")
        if let accessibilityIdentifier {
            field.accessibilityIdentifier(accessibilityIdentifier)
        } else {
            field
        }
    }

    @ViewBuilder
    private var clearButton: some View {
        let button = Button {
            navigation.clearSearch()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .frame(
                    width: metrics.fixesClearButtonSize ? metrics.clearButtonSide : nil,
                    height: metrics.fixesClearButtonSize ? metrics.clearButtonSide : nil
                )
                .frame(
                    minWidth: metrics.fixesClearButtonSize ? nil : metrics.clearButtonSide,
                    minHeight: metrics.fixesClearButtonSize ? nil : metrics.clearButtonSide
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(L10n.t("Clear Search")))
        if metrics.usesPlainButtons {
            button.buttonStyle(.plain)
        } else {
            button
        }
    }
}

/// Pinning suspends Smart Follow (`InspectorNavigationModel.follow`) so the
/// user can keep one section open while trying different canvas tools.
public struct InspectorPinButton: View {
    @ObservedObject private var navigation: InspectorNavigationModel
    private let metrics: InspectorShellMetrics

    public init(navigation: InspectorNavigationModel, metrics: InspectorShellMetrics) {
        self.navigation = navigation
        self.metrics = metrics
    }

    public var body: some View {
        Button {
            navigation.togglePin()
        } label: {
            Image(systemName: navigation.isPinned ? "pin.fill" : "pin")
                .frame(minWidth: metrics.minimumControlSide, minHeight: metrics.minimumControlSide)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(navigation.isPinned ? L10n.t("Unpin Section") : L10n.t("Pin Section")))
        .accessibilityAddTraits(navigation.isPinned ? .isSelected : [])
    }
}

/// Localized wording for the favorite toggle, shared by Mac's group actions
/// menu and iPad's star buttons.
public enum InspectorFavoriteAction {
    public static func title(isFavorite: Bool) -> String {
        isFavorite ? L10n.t("Remove from Favorites") : L10n.t("Add to Favorites")
    }
}

public extension InspectorSectionExpansionPolicy {
    /// The section whose expansion state hosts `section`. Both platforms
    /// render White Balance inside the HSL-keyed "Color" group, so a White
    /// Balance target expands that group.
    static func hostSection(for section: InspectorSectionID) -> InspectorSectionID {
        section == .whiteBalance ? .hsl : section
    }
}

public extension Binding where Value == Set<InspectorSectionID> {
    /// A disclosure binding for one section of an expansion set.
    func isExpanded(_ section: InspectorSectionID) -> Binding<Bool> {
        Binding<Bool>(
            get: { wrappedValue.contains(section) },
            set: { isExpanded in
                wrappedValue = isExpanded
                    ? wrappedValue.union([section])
                    : wrappedValue.subtracting([section])
            }
        )
    }
}

public extension InspectorGroupSummary {
    /// One summary for a visual group that bundles several catalog sections,
    /// such as "Color" (White Balance plus HSL).
    static func combined(_ sections: [InspectorSectionID], in adjustments: PhotoAdjustments) -> InspectorGroupSummary {
        let count = sections.reduce(0) { partial, id in
            switch summary(for: id, in: adjustments) {
            case .notAdjusted: return partial
            case .adjusted(let count): return partial + count
            }
        }
        return count == 0 ? .notAdjusted : .adjusted(count: count)
    }
}

/// Section and domain resets shared by both inspector hosts. Each reset is
/// one `updateAdjustments` call, so it is one undoable edit.
@MainActor
public extension EditorSession {
    func resetInspectorSections(_ sections: [InspectorSectionID]) {
        updateAdjustments { adjustments in
            adjustments = InspectorCatalog.resetting(sections, in: adjustments)
        }
    }

    func resetInspectorDomain(_ domain: PadInspectorDomain) {
        updateAdjustments { adjustments in
            adjustments = InspectorCatalog.resetting(domain: domain, in: adjustments)
        }
    }

    func canResetInspectorDomain(_ domain: PadInspectorDomain) -> Bool {
        photo != nil && !InspectorCatalog.isNeutral(domain: domain, in: adjustments)
    }
}
