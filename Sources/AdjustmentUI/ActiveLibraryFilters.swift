import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

/// One filter that is on, in the words the library shows for it.
public struct ActiveLibraryFilter: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case rating, colorLabel, flag, edited, format, camera, lens, keyword, captureDate
    }

    public let id: Kind
    public let title: String
}

@MainActor
public extension LibraryBrowserSession {
    var activeFilters: [ActiveLibraryFilter] {
        ActiveLibraryFilter.Kind.allCases.compactMap { kind in
            title(of: kind).map { ActiveLibraryFilter(id: kind, title: $0) }
        }
    }

    /// Turns one filter off and keeps the others.
    func clearFilter(_ kind: ActiveLibraryFilter.Kind) {
        setCatalogFilters(
            rating: kind == .rating ? nil : ratingFilter,
            colorLabel: kind == .colorLabel ? nil : colorLabelFilter,
            flag: kind == .flag ? nil : flagFilter,
            hasEdits: kind == .edited ? nil : hasEditsFilter,
            format: kind == .format ? nil : formatFilter,
            camera: kind == .camera ? nil : cameraFilter,
            lens: kind == .lens ? nil : lensFilter,
            captureDate: kind == .captureDate ? nil : captureDateFilter,
            keyword: kind == .keyword ? nil : keywordFilter
        )
    }

    private func title(of kind: ActiveLibraryFilter.Kind) -> String? {
        switch kind {
        case .rating: return ratingFilter?.localizedName
        case .colorLabel:
            switch colorLabelFilter {
            case nil: return nil
            case .unlabeled: return L10n.t("No Color Label")
            case .color(let color): return "\(L10n.t("Color Label")): \(color.localizedName)"
            }
        case .flag: return flagFilter.map(PhotoFlagMark.title)
        case .edited: return hasEditsFilter == true ? L10n.t("Edited") : nil
        case .format: return formatFilter
        case .camera: return cameraFilter
        case .lens: return lensFilter
        case .keyword: return keywordFilter.map { "\(L10n.t("Keyword")): \($0)" }
        case .captureDate:
            return captureDateFilter.map { range in
                [range.start, range.end]
                    .map { $0.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .none) } ?? "" }
                    .joined(separator: " – ")
            }
        }
    }
}

/// The filters that are on, above the photos they hide. A tap takes one away.
public struct ActiveLibraryFilterBar: View {
    @ObservedObject private var library: LibraryBrowserSession

    public init(library: LibraryBrowserSession) { self.library = library }

    public var body: some View {
        HStack(spacing: 12) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(library.activeFilters) { filter in
                        Button { library.clearFilter(filter.id) } label: { chip(filter) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(filter.title))
                            .accessibilityHint(Text(L10n.t("Removes this filter.")))
                    }
                }
            }
            .scrollIndicators(.hidden)
            Button { library.clearCatalogFilters() } label: {
                Text(L10n.t("Clear Filters"))
                    .font(.callout)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .background(.bar)
    }

    private func chip(_ filter: ActiveLibraryFilter) -> some View {
        HStack(spacing: 6) {
            if filter.id == .rating { Image(systemName: "star.fill").imageScale(.small) }
            Text(filter.title).lineLimit(1)
            Image(systemName: "xmark").imageScale(.small)
        }
        .font(.callout)
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(Color.accentColor.opacity(0.14), in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
