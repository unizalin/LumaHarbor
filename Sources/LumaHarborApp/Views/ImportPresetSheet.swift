import AdjustmentUI
import Localization
import PresetCore
import SwiftUI
import UniformTypeIdentifiers

/// Spec §9.3: pick one or more `.xmp` (or, since Task 3.2, LumaHarbor's own
/// `.lhpreset`) files, preview their fields, then confirm into a chosen
/// scope and review the saved presets.
struct ImportPresetSheet: View {
    @ObservedObject var presetLibrary: PresetLibraryViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var isShowingFilePicker = false
    @State private var scope: PresetScopeKind = .mine

    private var isShowingResults: Bool {
        if case .result = presetLibrary.importState { return true }
        return false
    }

    var body: some View {
        SheetWindow(
            isShowingResults ? L10n.t("Preset Import Results") : L10n.t("Import Develop Presets"),
            leave: SheetAction(
                isShowingResults ? L10n.t("Done") : L10n.t("Cancel"), isEnabled: presetLibrary.importState != .saving
            ) { dismiss() },
            main: isShowingResults ? nil : SheetAction(L10n.t("Import"), isEnabled: canImport) {
                Task { await presetLibrary.confirmImport(scope: scope) }
            }
        ) {
            SheetRow(L10n.t("Files"), showsControlLabel: true) {
                Button(L10n.t("Choose Files…")) { isShowingFilePicker = true }
                    .accessibilityLabel(L10n.t("Choose develop preset files to import"))
                    .disabled(presetLibrary.importState == .saving)
                if presetLibrary.importState == .idle {
                    Text(L10n.t("Choose one or more .xmp or .lhpreset files to see what LumaHarbor can import."))
                        .editorSupportingText()
                }
            }

            switch presetLibrary.importState {
            case .idle:
                EmptyView()
            case .loading:
                Divider()
                ProgressView(L10n.t("Reading files…"))
                    .frame(maxWidth: .infinity, minHeight: 120)
            case .preview:
                scopeRow
                Divider()
                summaryList
            case .saving:
                Divider()
                ProgressView(L10n.t("Saving…"))
                    .frame(maxWidth: .infinity, minHeight: 120)
            case .result(let result):
                Divider()
                PresetImportResultsView(result: result)
                    .frame(height: result.imported.isEmpty ? nil : 320)
            case .failed(let message):
                Divider()
                Text(message)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .onDisappear { presetLibrary.cancelImport() }
        .fileImporter(
            isPresented: $isShowingFilePicker,
            allowedContentTypes: [
                .xml, .init(filenameExtension: "xmp") ?? .xml,
                .init(filenameExtension: "lhpreset") ?? .data
            ],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task { await presetLibrary.previewImport(urls) }
            }
        }
        .onChange(of: presetLibrary.hasLibraryScope) { _, hasLibraryScope in
            // The library can close while this sheet is still open (e.g. the
            // user switches libraries mid-import) -- fall back to a scope
            // that's actually available rather than leaving `scope` pointed
            // at one that just disappeared.
            if !hasLibraryScope, scope == .library {
                scope = .mine
            }
        }
    }

    private var canImport: Bool {
        presetLibrary.importState == .preview && (scope != .library || presetLibrary.hasLibraryScope)
    }

    private var scopeRow: some View {
        SheetRow(L10n.t("Save to")) {
            // The "This Library" segment only exists when there's a library
            // scope to save into -- rather than disabling the whole picker
            // after the fact (which used to trap `scope` on `.library` with
            // no way back to `.mine` once `hasLibraryScope` was false), the
            // invalid option is simply never selectable in the first place.
            Picker(L10n.t("Save to"), selection: $scope) {
                Text(PresetScopeKind.mine.title).tag(PresetScopeKind.mine)
                if presetLibrary.hasLibraryScope {
                    Text(PresetScopeKind.library.title).tag(PresetScopeKind.library)
                }
            }
            .sheetChoices()
        }
    }

    private var summaryList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(presetLibrary.importItems) { item in
                    ImportItemSummaryRow(item: item, presetLibrary: presetLibrary)
                    Divider()
                }
            }
        }
        .frame(height: 250)
    }
}

private struct ImportItemSummaryRow: View {
    let item: PresetImportItem
    let presetLibrary: PresetLibraryViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PresetImportSummaryRow(summary: item.summary(for: item.preview.proposedPreset))

            if !item.preview.hasApplicableAdjustments {
                Text(L10n.t("This preset has no adjustments LumaHarbor can apply yet."))
                    .panelNoteFont()
                    .foregroundStyle(.secondary)
            }

            ForEach(item.preview.selectableApproximateFields, id: \.self) { field in
                Toggle(
                    field.displayName,
                    isOn: Binding(
                        get: { !item.deselectedApproximateFields.contains(field) },
                        set: { included in
                            presetLibrary.setApproximateField(field, included: included, for: item.id)
                        }
                    )
                )
                .toggleStyle(.checkbox)
            }
        }
    }
}
