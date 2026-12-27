import AdjustmentUI
import PhotoLibraryCore
import Localization
import SwiftUI

/// Advanced catalog filters kept out of the main toolbar so the grid remains
/// useful at compact window widths. Values are staged locally and only become
/// query state when the user taps Apply.
struct LibraryFilterSheet: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var format = ""
    @State private var camera = ""
    @State private var lens = ""
    @State private var keyword = ""
    @State private var limitsDateRange = false
    @State private var startDate = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var endDate = Date()

    var body: some View {
        SheetWindow(
            L10n.t("Advanced Filters"),
            trailing: SheetAction(L10n.t("Clear Filters")) {
                model.clearCatalogFilters()
                dismiss()
            },
            leave: SheetAction(L10n.t("Cancel")) { dismiss() },
            main: SheetAction(L10n.t("Apply")) {
                apply()
                dismiss()
            }
        ) {
            SheetRow(L10n.t("Format")) { EditorTextField(L10n.t("Format"), text: $format, prompt: "") }
            SheetRow(L10n.t("Camera")) { EditorTextField(L10n.t("Camera"), text: $camera, prompt: "") }
            SheetRow(L10n.t("Lens")) { EditorTextField(L10n.t("Lens"), text: $lens, prompt: "") }
            SheetRow(L10n.t("Keyword")) {
                EditorTextField(L10n.t("Keyword"), text: $keyword, prompt: "")
                Text(L10n.t("Matches photos that contain this keyword."))
                    .editorSupportingText()
            }
            SheetRow(L10n.t("Capture Date"), showsControlLabel: true) {
                Toggle(L10n.t("Limit by capture date"), isOn: $limitsDateRange)
            }
            if limitsDateRange {
                SheetRow(L10n.t("From")) {
                    DatePicker(L10n.t("From"), selection: $startDate, displayedComponents: [.date])
                }
                SheetRow(L10n.t("To")) {
                    DatePicker(L10n.t("To"), selection: $endDate, displayedComponents: [.date])
                }
            }
        }
        .onAppear(perform: loadCurrentValues)
    }

    private func loadCurrentValues() {
        format = model.formatFilter ?? ""
        camera = model.cameraFilter ?? ""
        lens = model.lensFilter ?? ""
        keyword = model.keywordFilter ?? ""
        limitsDateRange = model.captureDateStartFilter != nil || model.captureDateEndFilter != nil
        startDate = model.captureDateStartFilter ?? startDate
        endDate = model.captureDateEndFilter ?? endDate
    }

    private func apply() {
        model.formatFilter = trimmedOrNil(format)
        model.cameraFilter = trimmedOrNil(camera)
        model.lensFilter = trimmedOrNil(lens)
        model.keywordFilter = trimmedOrNil(keyword)

        guard limitsDateRange else {
            model.captureDateStartFilter = nil
            model.captureDateEndFilter = nil
            return
        }

        let lower = min(startDate, endDate)
        let upper = max(startDate, endDate)
        model.captureDateStartFilter = Calendar.current.startOfDay(for: lower)
        model.captureDateEndFilter = Calendar.current.date(
            bySettingHour: 23,
            minute: 59,
            second: 59,
            of: upper
        ) ?? upper
    }

    private func trimmedOrNil(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Edits the complete keyword set for one photo. The index store remains the
/// single source of truth; this view only turns the compact text representation
/// into individual user inputs.
struct PhotoKeywordEditorSheet: View {
    let photo: PhotoAsset
    let onSave: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(photo: PhotoAsset, onSave: @escaping ([String]) -> Void) {
        self.photo = photo
        self.onSave = onSave
        _text = State(initialValue: photo.keywords.map(\.displayValue).joined(separator: ", "))
    }

    var body: some View {
        SheetWindow(
            L10n.t("Edit Keywords"),
            leave: SheetAction(L10n.t("Cancel")) { dismiss() },
            main: SheetAction(L10n.t("Save")) {
                onSave(parseKeywords(text))
                dismiss()
            }
        ) {
            SheetTextRow(L10n.t("Photo"), value: photo.variantName ?? photo.filename)
            SheetRow(L10n.t("Keywords")) {
                EditorTextBox(L10n.t("Keywords"), text: $text)
                    .frame(height: 72)
                Text(L10n.t("Separate keywords with commas or new lines."))
                    .editorSupportingText()
            }
        }
    }

    private func parseKeywords(_ value: String) -> [String] {
        value.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
