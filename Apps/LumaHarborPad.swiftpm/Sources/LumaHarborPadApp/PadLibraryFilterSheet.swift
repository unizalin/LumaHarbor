import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

/// iPad's staged catalog filter editor. The sheet owns only temporary form
/// values; applying them calls LibraryBrowserSession.setCatalogFilters so the
/// same SQL-backed LibraryQuery contract powers every platform.
struct PadLibraryFilterSheet: View {
    @ObservedObject var library: PadLibraryModel
    @Environment(\.dismiss) private var dismiss

    @State private var rating: PhotoRatingFilter?
    @State private var colorLabel: PhotoColorLabelFilter?
    @State private var flagChoice = "any"
    @State private var editedOnly = false
    @State private var format = ""
    @State private var camera = ""
    @State private var lens = ""
    @State private var keyword = ""
    @State private var limitsDateRange = false
    @State private var startDate = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var endDate = Date()

    private var ratingOptions: [(value: PhotoRatingFilter?, title: String)] {
        [(nil, L10n.t("Any Rating"))]
            + (PhotoRatingFilter.minimums + [.unrated] + PhotoRatingFilter.exactRatings).map { ($0, $0.localizedName) }
    }

    private var colorLabelOptions: [(value: PhotoColorLabelFilter?, title: String)] {
        [(nil, L10n.t("Any Color Label")), (.unlabeled, L10n.t("No Color Label"))]
            + PhotoColorLabel.allCases.map { (.color($0), $0.localizedName) }
    }

    private var flagOptions: [(value: String, title: String)] {
        [("any", L10n.t("Any Flag")), ("pick", L10n.t("Pick")), ("reject", L10n.t("Reject")), ("none", L10n.t("No Flag"))]
    }

    var body: some View {
        TouchWindow(
            L10n.t("Advanced Filters"),
            leading: TouchWindowAction(L10n.t("Cancel")) { dismiss() },
            trailing: TouchWindowAction(L10n.t("Clear Filters")) {
                library.clearCatalogFilters()
                dismiss()
            },
            main: TouchWindowAction(L10n.t("Apply")) {
                apply()
                dismiss()
            }
        ) {
            TouchWindowPicker(L10n.t("Rating"), selection: $rating, options: ratingOptions)
            TouchWindowPicker(L10n.t("Color Label"), selection: $colorLabel, options: colorLabelOptions)
            TouchWindowPicker(L10n.t("Flag"), selection: $flagChoice, options: flagOptions)
            Toggle(L10n.t("Edited"), isOn: $editedOnly).touchWindowRow()
            TouchWindowField(L10n.t("Format"), text: $format)
            TouchWindowField(L10n.t("Camera"), text: $camera)
            TouchWindowField(L10n.t("Lens"), text: $lens)
            TouchWindowField(L10n.t("Keyword"), text: $keyword, prompt: L10n.t("Photos with this keyword"))
            Toggle(L10n.t("Limit by capture date"), isOn: $limitsDateRange).touchWindowRow()
            if limitsDateRange {
                captureDatePicker(L10n.t("From"), selection: $startDate)
                captureDatePicker(L10n.t("To"), selection: $endDate)
            }
        }
        .onAppear(perform: loadCurrentValues)
    }

    private func captureDatePicker(_ title: String, selection: Binding<Date>) -> some View {
        TouchWindowRow(title) {
            DatePicker(title, selection: selection, displayedComponents: [.date])
                .labelsHidden()
                .datePickerStyle(.compact)
                // Keep the native compact control inside a narrow window.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    private func loadCurrentValues() {
        rating = library.ratingFilter
        colorLabel = library.colorLabelFilter

        switch library.flagFilter {
        case nil: flagChoice = "any"
        case .some(.pick): flagChoice = "pick"
        case .some(.reject): flagChoice = "reject"
        case .some(.none): flagChoice = "none"
        }

        editedOnly = library.hasEditsFilter == true
        format = library.formatFilter ?? ""
        camera = library.cameraFilter ?? ""
        lens = library.lensFilter ?? ""
        keyword = library.keywordFilter ?? ""
        limitsDateRange = library.captureDateFilter != nil
        startDate = library.captureDateFilter?.start ?? startDate
        endDate = library.captureDateFilter?.end ?? endDate
    }

    private func apply() {
        let flag: PhotoFlag?
        switch flagChoice {
        case "pick": flag = .pick
        case "reject": flag = .reject
        case "none": flag = PhotoFlag.none
        default: flag = nil
        }

        let captureDate = limitsDateRange
            ? PhotoDateRange(start: min(startDate, endDate), end: max(startDate, endDate))
            : nil

        library.setCatalogFilters(
            rating: rating,
            colorLabel: colorLabel,
            flag: flag,
            hasEdits: editedOnly ? true : nil,
            format: trimmedOrNil(format),
            camera: trimmedOrNil(camera),
            lens: trimmedOrNil(lens),
            captureDate: captureDate,
            keyword: trimmedOrNil(keyword)
        )
    }

    private func trimmedOrNil(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
