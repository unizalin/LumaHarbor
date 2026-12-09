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
        VStack(alignment: .leading, spacing: 16) {
            Text(isShowingResults ? L10n.t("Preset Import Results") : L10n.t("Import Develop Presets"))
                .font(.title3.weight(.semibold))

            switch presetLibrary.importState {
            case .idle:
                emptyState
            case .loading:
                ProgressView(L10n.t("Reading files…"))
                    .frame(maxWidth: .infinity, minHeight: 120)
            case .preview:
                summaryList
            case .saving:
                ProgressView(L10n.t("Saving…"))
                    .frame(maxWidth: .infinity, minHeight: 120)
            case .result(let result):
                PresetImportResultsView(result: result)
                    .frame(height: result.imported.isEmpty ? nil : 320)
            case .failed(let message):
                Text(message)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }

            Divider()

            HStack {
                Button(L10n.t("Choose Files…")) { isShowingFilePicker = true }
                    .accessibilityLabel(L10n.t("Choose develop preset files to import"))
                    .disabled(presetLibrary.importState == .saving)

                Spacer()

                if presetLibrary.importState == .preview {
                    // The "This Library" segment only exists when there's a
                    // library scope to save into -- rather than disabling
                    // the whole picker after the fact (which used to trap
                    // `scope` on `.library` with no way back to `.mine` once
                    // `hasLibraryScope` was false), the invalid option is
                    // simply never selectable in the first place.
                    Picker(L10n.t("Save to"), selection: $scope) {
                        Text(PresetScopeKind.mine.title).tag(PresetScopeKind.mine)
                        if presetLibrary.hasLibraryScope {
                            Text(PresetScopeKind.library.title).tag(PresetScopeKind.library)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }

                Button(isShowingResults ? L10n.t("Done") : L10n.t("Cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(presetLibrary.importState == .saving)

                if !isShowingResults {
                    Button(L10n.t("Import")) {
                        Task { await presetLibrary.confirmImport(scope: scope) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(presetLibrary.importState != .preview || (scope == .library && !presetLibrary.hasLibraryScope))
                }
            }
        }
        .padding(20)
        .frame(width: 520)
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

    private var emptyState: some View {
        Text(L10n.t("Choose one or more .xmp or .lhpreset files to see what LumaHarbor can import."))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 120)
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
        .frame(height: 320)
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
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(item.preview.selectableApproximateFields, id: \.self) { field in
                Toggle(
                    L10n.t(field.rawValue),
                    isOn: Binding(
                        get: { !item.deselectedApproximateFields.contains(field) },
                        set: { included in
                            presetLibrary.setApproximateField(field, included: included, for: item.id)
                        }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.caption)
            }
        }
    }
}
