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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var ratingChoice = "any"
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

    private struct Choice: Identifiable {
        let id: String
        let title: String
    }

    private var ratingOptions: [Choice] {
        [Choice(id: "any", title: L10n.t("Any Rating")), Choice(id: "unrated", title: L10n.t("Unrated"))]
            + (1...5).map { Choice(id: "rating-\($0)", title: String($0)) }
    }

    private var flagOptions: [Choice] {
        [Choice(id: "any", title: L10n.t("Any Flag")), Choice(id: "pick", title: L10n.t("Pick")),
         Choice(id: "reject", title: L10n.t("Reject")), Choice(id: "none", title: L10n.t("No Flag"))]
    }

    var body: some View {
        NavigationStack {
            Form {
                if dynamicTypeSize.isAccessibilitySize {
                    Text(L10n.t("Advanced Filters"))
                        .font(.headline)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                        .listRowBackground(Color.clear)
                }

                Section(L10n.t("Rating")) {
                    filterPicker(L10n.t("Rating"), selection: $ratingChoice, options: ratingOptions)
                    PhotoColorLabelFilterPicker(selection: $colorLabel)
                        .frame(minHeight: 44)
                }

                Section(L10n.t("Flag")) {
                    filterPicker(L10n.t("Flag"), selection: $flagChoice, options: flagOptions)
                }

                Section(L10n.t("File facts")) {
                    Toggle(L10n.t("Edited"), isOn: $editedOnly)
                    EditorTextField(L10n.t("Format"), text: $format, showsLabel: true)
                    EditorTextField(L10n.t("Camera"), text: $camera, showsLabel: true)
                    EditorTextField(L10n.t("Lens"), text: $lens, showsLabel: true)
                }

                Section(L10n.t("Keywords")) {
                    EditorTextField(L10n.t("Keyword"), text: $keyword, showsLabel: true)
                    Text(L10n.t("Matches photos that contain this keyword."))
                        .editorSupportingText()
                }

                Section(L10n.t("Capture Date")) {
                    captureDateToggle
                    if limitsDateRange {
                        captureDatePicker(L10n.t("From"), selection: $startDate)
                        captureDatePicker(L10n.t("To"), selection: $endDate)
                    }
                }

                if dynamicTypeSize.isAccessibilitySize {
                    Section {
                        clearButton
                    }
                }
            }
            .textCase(nil)
            .navigationTitle(dynamicTypeSize.isAccessibilitySize ? "" : L10n.t("Advanced Filters"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(dynamicTypeSize.isAccessibilitySize ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !dynamicTypeSize.isAccessibilitySize {
                    ToolbarItem(placement: .cancellationAction) {
                        cancelButton
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if dynamicTypeSize.isAccessibilitySize {
                    cancelButton
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .background(.bar)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { filterActions }
            .onAppear(perform: loadCurrentValues)
        }
    }

    @ViewBuilder
    private func filterPicker(_ title: String, selection: Binding<String>, options: [Choice]) -> some View {
        let picker = Picker(title, selection: selection) {
            ForEach(options) { option in
                Text(option.title).tag(option.id)
            }
        }

        if dynamicTypeSize.isAccessibilitySize {
            let selectedTitle = options.first { $0.id == selection.wrappedValue }?.title ?? title
            Menu {
                picker.pickerStyle(.inline)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(selectedTitle)
                        .lineLimit(nil)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 17, weight: .semibold))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(selectedTitle))
        } else {
            picker
        }
    }

    private var captureDateToggle: some View {
        let title = L10n.t("Limit by capture date")
        return Toggle(isOn: $limitsDateRange) {
            Text(dynamicTypeSize.isAccessibilitySize ? L10n.t("Date range") : title)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder
    private func captureDatePicker(_ title: String, selection: Binding<Date>) -> some View {
        let picker = DatePicker(title, selection: selection, displayedComponents: [.date])
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.subheadline)
                    .accessibilityHidden(true)
                picker.labelsHidden()
                    .datePickerStyle(.compact)
                    // Keep the native compact control inside a narrow form.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        } else {
            picker
        }
    }

    private var filterActions: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                applyButton
                    .frame(maxWidth: .infinity)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        clearButton.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        applyButton.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(spacing: 8) {
                        applyButton
                        clearButton
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 8 : 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var clearButton: some View {
        Button {
            library.clearCatalogFilters()
            dismiss()
        } label: {
            actionLabel(L10n.t("Clear Filters"))
        }
    }

    private var cancelButton: some View {
        Button {
            dismiss()
        } label: {
            actionLabel(L10n.t("Cancel"))
        }
    }

    private var applyButton: some View {
        Button {
            apply()
            dismiss()
        } label: {
            actionLabel(L10n.t("Apply"))
        }
        .buttonStyle(.borderedProminent)
    }

    private func actionLabel(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .lineLimit(nil)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func loadCurrentValues() {
        switch library.ratingFilter {
        case .none: ratingChoice = "any"
        case .unrated: ratingChoice = "unrated"
        case .exact(let value): ratingChoice = "rating-\(value)"
        }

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
        let rating: PhotoRatingFilter?
        switch ratingChoice {
        case "unrated": rating = .unrated
        case let value where value.hasPrefix("rating-"):
            rating = Int(value.dropFirst("rating-".count)).map(PhotoRatingFilter.exact)
        default: rating = nil
        }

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
