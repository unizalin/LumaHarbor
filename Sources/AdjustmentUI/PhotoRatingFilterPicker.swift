import Localization
import PhotoLibraryCore
import SwiftUI

public extension PhotoRatingFilter {
    /// The choices that keep a rating and everything above it, best first.
    static let minimums: [PhotoRatingFilter] = (1...5).reversed().map(atLeast)
    static let exactRatings: [PhotoRatingFilter] = (1...5).map(exact)

    var localizedName: String {
        switch self {
        case .unrated, .exact(0): L10n.t("Unrated")
        case .exact(let value): String(format: L10n.t("Exactly %d"), value)
        case .atLeast(5): "\(L10n.t("Rating")) 5"
        case .atLeast(let value): String(format: L10n.t("Rating %d or Higher"), value)
        }
    }
}

/// The rating choices of a filter menu.
public struct PhotoRatingFilterPicker: View {
    @Binding private var selection: PhotoRatingFilter?

    public init(selection: Binding<PhotoRatingFilter?>) {
        self._selection = selection
    }

    public var body: some View {
        Picker(L10n.t("Rating"), selection: $selection) {
            Text(L10n.t("Any Rating")).tag(nil as PhotoRatingFilter?)
            choices(PhotoRatingFilter.minimums)
            choices([.unrated])
        }
        Picker(L10n.t("Exact Rating"), selection: $selection) {
            choices(PhotoRatingFilter.exactRatings)
        }
        .pickerStyle(.menu)
    }

    private func choices(_ filters: [PhotoRatingFilter]) -> some View {
        ForEach(filters, id: \.self) { Text($0.localizedName).tag(PhotoRatingFilter?.some($0)) }
    }
}
