import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import PresetCore
import RawProcessingCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Preset panel

/// The full Preset inspector: search, scope filter, apply-mode control, and
/// a scrollable list where a single tap previews and an explicit Apply button
/// commits via `editor.commitPreset(_:mode:)` — one undo step per apply.
///
/// Never holds a second copy of `PhotoAdjustments`. Preview is cancelled
/// automatically when the panel disappears so no stale preset render lingers.
struct PadPresetPanel: View {
    @ObservedObject var editor: EditorSession
    @ObservedObject var presetLibrary: PadPresetLibrary

    @State private var applicationMode: PresetApplicationMode = .merge
    @State private var previewingPresetID: UUID?
    @State private var isCreatingPreset = false
    @State private var editingPreset: PresetDocument?
    @State private var presetToDelete: PresetDocument?
    @State private var isImportingFiles = false
    @State private var importResult: PresetImportResult?
    @State private var isRestoringBackup = false
    @State private var isExportingFile = false
    @State private var exportDocument: PadPresetDataFileDocument?
    @State private var exportFilename = "preset.lhpreset"

    var body: some View {
        VStack(spacing: 0) {
            presetActionBar
            // Side by side in portrait, one above the other in the side panel.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) {
                    scopePicker.frame(minWidth: 300)
                    applyModePicker.frame(minWidth: 300)
                }
                VStack(spacing: 0) {
                    scopePicker
                    applyModePicker
                }
            }
            .padding(.horizontal, InspectorHierarchyMetrics.touchTitleInset)
            .padding(.bottom, 4)
            Divider()
            presetList
        }
        .task { await presetLibrary.load() }
        .onDisappear {
            if previewingPresetID != nil {
                editor.cancelPresetPreview()
                previewingPresetID = nil
            }
        }
        .sheet(isPresented: $isCreatingPreset) {
            PadPresetCreateSheet(adjustments: editor.adjustments, presetLibrary: presetLibrary) {
                isCreatingPreset = false
            }
        }
        .sheet(item: $editingPreset) { preset in
            PadPresetEditSheet(preset: preset, presetLibrary: presetLibrary) {
                editingPreset = nil
            }
        }
        .sheet(item: $importResult) { result in
            TouchWindow(
                L10n.t("Preset Import Results"), main: TouchWindowAction(L10n.t("Done")) { importResult = nil }
            ) {
                PresetImportResultsView(result: result)
            }
        }
        // Each file picker sits on its own background view. Pickers chained on
        // one view, or on a view and its ancestor, silently disable each other.
        .background {
            Color.clear
                .fileImporter(
                    isPresented: $isImportingFiles,
                    allowedContentTypes: [.data],
                    allowsMultipleSelection: true
                ) { result in
                    switch result {
                    case .success(let urls):
                        Task { importResult = await presetLibrary.importFiles(urls) }
                    case .failure(let error):
                        guard !isUserCancellation(error) else { return }
                        presetLibrary.message = L10n.t("No supported preset files were imported.")
                    }
                }
        }
        .background {
            Color.clear
                .fileImporter(
                    isPresented: $isRestoringBackup,
                    allowedContentTypes: [.data],
                    allowsMultipleSelection: false
                ) { result in
                    switch result {
                    case .success(let urls):
                        guard let url = urls.first else { return }
                        Task { await presetLibrary.restoreBackup(from: url) }
                    case .failure(let error):
                        guard !isUserCancellation(error) else { return }
                        presetLibrary.message = L10n.t("This backup could not be read.")
                    }
                }
        }
        .background {
            Color.clear
                .fileExporter(
                    isPresented: $isExportingFile,
                    document: exportDocument,
                    contentType: .data,
                    defaultFilename: exportFilename
                ) { result in
                    if case .failure(let error) = result, !isUserCancellation(error) {
                        presetLibrary.message = L10n.t("The preset file could not be saved.")
                    }
                    exportDocument = nil
                }
        }
        .alert(
            L10n.t("Preset"),
            isPresented: Binding(
                get: { presetLibrary.message != nil },
                set: { if !$0 { presetLibrary.message = nil } }
            )
        ) {
            Button(L10n.t("OK"), role: .cancel) { presetLibrary.message = nil }
        } message: {
            Text(presetLibrary.message ?? "")
        }
        .alert(
            L10n.t("Delete preset"),
            isPresented: Binding(
                get: { presetToDelete != nil },
                set: { if !$0 { presetToDelete = nil } }
            ),
            presenting: presetToDelete
        ) { preset in
            Button(L10n.t("Delete"), role: .destructive) {
                Task { await presetLibrary.delete(preset) }
            }
            Button(L10n.t("Cancel"), role: .cancel) { }
        } message: { preset in
            Text(String(
                format: L10n.t("Are you sure you want to delete preset \"%@\"? This action cannot be undone."),
                preset.name
            ))
        }
    }

    private func isUserCancellation(_ error: Error) -> Bool {
        (error as? CocoaError)?.code == .userCancelled
    }

    /// Keeps Preset actions attached to the page instead of relying on the
    /// editor's root NavigationStack toolbar, whose many document actions can
    /// collapse page-specific controls into an overflow menu on iPad.
    private var presetActionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                searchBar.frame(minWidth: 160, idealWidth: 160)
                pageButtons
            }
            VStack(alignment: .trailing, spacing: 4) {
                searchBar
                pageButtons
            }
        }
        .padding(.leading, InspectorHierarchyMetrics.touchTitleInset)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
    }

    private var pageButtons: some View {
        HStack(spacing: 0) {
            favoritesButton
            createPresetButton
            presetActionsMenu
        }
    }

    private var favoritesButton: some View {
        Button {
            presetLibrary.favoritesOnly.toggle()
        } label: {
            Image(systemName: presetLibrary.favoritesOnly ? "star.fill" : "star")
                .foregroundStyle(presetLibrary.favoritesOnly ? .yellow : .secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(L10n.t("Favorites only")))
        .accessibilityAddTraits(presetLibrary.favoritesOnly ? .isSelected : [])
    }

    private var createPresetButton: some View {
        Button {
            isCreatingPreset = true
        } label: {
            Image(systemName: "plus")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(L10n.t("Create preset")))
    }

    private var presetActionsMenu: some View {
        Menu {
            Button {
                isImportingFiles = true
            } label: {
                Label(L10n.t("Import preset files"), systemImage: "square.and.arrow.down")
            }
            .disabled(presetLibrary.isProcessingFiles)
            Button {
                isRestoringBackup = true
            } label: {
                Label(L10n.t("Restore backup"), systemImage: "arrow.counterclockwise")
            }
            .disabled(presetLibrary.isProcessingFiles)
            Button {
                exportBackup()
            } label: {
                Label(L10n.t("Export backup"), systemImage: "archivebox")
            }
        } label: {
            Group {
                if presetLibrary.isProcessingFiles {
                    ProgressView()
                } else {
                    Image(systemName: "ellipsis")
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(L10n.t("Preset actions")))
    }

    private var searchBar: some View {
        EditorTextField(L10n.t("Search Presets"), text: $presetLibrary.searchQuery, systemImage: "magnifyingglass")
            .autocorrectionDisabled()
            .frame(minHeight: 44)
    }

    private var scopePicker: some View {
        ViewThatFits(in: .horizontal) {
            Picker(L10n.t("Preset scope"), selection: $presetLibrary.scope) {
                ForEach(PadPresetScope.allCases) { scope in
                    Text(L10n.t(scope.rawValue)).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            .accessibilityLabel(Text(L10n.t("Preset scope")))

            Picker(L10n.t("Preset scope"), selection: $presetLibrary.scope) {
                ForEach(PadPresetScope.allCases) { scope in
                    Text(L10n.t(scope.rawValue)).tag(scope)
                }
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44, alignment: .leading)
        }
    }

    private var applyModePicker: some View {
        ViewThatFits(in: .horizontal) {
            Picker(L10n.t("Apply mode"), selection: $applicationMode) {
                Text(L10n.t("Merge")).tag(PresetApplicationMode.merge)
                Text(L10n.t("Replace")).tag(PresetApplicationMode.replace)
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            .accessibilityLabel(Text(L10n.t("Apply mode")))

            Picker(L10n.t("Apply mode"), selection: $applicationMode) {
                Text(L10n.t("Merge")).tag(PresetApplicationMode.merge)
                Text(L10n.t("Replace")).tag(PresetApplicationMode.replace)
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44, alignment: .leading)
        }
    }

    @ViewBuilder
    private var presetList: some View {
        if presetLibrary.isLoading {
            Spacer()
            ProgressView()
                .frame(maxWidth: .infinity)
            Spacer()
        } else if presetLibrary.filteredPresets.isEmpty {
            Spacer()
            Text(presetLibrary.searchQuery.isEmpty
                 ? L10n.t("No presets.")
                 : L10n.t("No results."))
                .panelNoteFont()
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            Spacer()
        } else {
            ScrollView {
                LazyVGrid(columns: Self.columns, spacing: 0) {
                    ForEach(presetLibrary.filteredPresets) { preset in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            presetRow(preset)
                            Spacer(minLength: 0)
                            Divider()
                        }
                    }
                }
                .panelContentInsets()
                .padding(.bottom, 16)
            }
        }
    }

    private static let columns = [GridItem(.adaptive(minimum: 320), spacing: 24)]

    /// One line for each preset. A tap on its name previews it, and the button
    /// applies it straight away.
    private func presetRow(_ preset: PresetDocument) -> some View {
        let isPreviewing = previewingPresetID == preset.id
        let displayText = presetLibrary.displayText(for: preset)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                presetPreviewButton(preset, displayText: displayText, isPreviewing: isPreviewing)
                    .frame(minWidth: 150)
                presetRowActions(preset, displayName: displayText.name, isPreviewing: isPreviewing)
            }
            VStack(alignment: .trailing, spacing: 0) {
                presetPreviewButton(preset, displayText: displayText, isPreviewing: isPreviewing)
                presetRowActions(preset, displayName: displayText.name, isPreviewing: isPreviewing)
            }
        }
        .frame(minHeight: 64)
        .padding(.horizontal, 8)
        .background(
            isPreviewing ? Color.accentColor.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.horizontal, -8)
    }

    private func presetPreviewButton(
        _ preset: PresetDocument, displayText: PresetDisplayText, isPreviewing: Bool
    ) -> some View {
        Button {
            if isPreviewing {
                // Second tap on the same row commits, identical to the Apply button.
                apply(preset)
            } else {
                if previewingPresetID != nil {
                    editor.cancelPresetPreview()
                }
                previewingPresetID = preset.id
                editor.previewPreset(preset, mode: applicationMode)
            }
        } label: {
            presetSummary(displayText, isBuiltIn: presetLibrary.isBuiltIn(preset))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(isPreviewing
            ? L10n.t("Previewing. Tap again or use Apply button to commit.")
            : L10n.t("Tap to preview this preset.")))
        .accessibilityAddTraits(isPreviewing ? .isSelected : [])
    }

    private func presetRowActions(_ preset: PresetDocument, displayName: String, isPreviewing: Bool) -> some View {
        HStack(spacing: 0) {
            presetApplyButton(preset, displayName: displayName, isPreviewing: isPreviewing)
                .padding(.trailing, 4)
            favoriteButton(for: preset)
            presetActionsMenu(for: preset)
                .padding(.trailing, -12)
        }
    }

    private func apply(_ preset: PresetDocument) {
        editor.commitPreset(preset, mode: applicationMode)
        previewingPresetID = nil
    }

    private func presetSummary(_ displayText: PresetDisplayText, isBuiltIn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(displayText.name)
                .panelSettingFont()
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            if !displayText.groupPath.isEmpty {
                Text(displayText.groupPath.joined(separator: " › "))
                    .panelNoteFont()
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isBuiltIn, !displayText.groupPath.contains(L10n.t("Built-In")) {
                Text(L10n.t("Built-In"))
                    .panelNoteFont()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func favoriteButton(for preset: PresetDocument) -> some View {
        Button {
            Task { await presetLibrary.toggleFavorite(preset) }
        } label: {
            Image(systemName: preset.isFavorite ? "star.fill" : "star")
                .foregroundStyle(preset.isFavorite ? .yellow : .secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(presetLibrary.isBuiltIn(preset))
        .accessibilityLabel(Text(preset.isFavorite ? L10n.t("Remove favorite") : L10n.t("Add favorite")))
    }

    private func presetApplyButton(_ preset: PresetDocument, displayName: String, isPreviewing: Bool) -> some View {
        Button {
            apply(preset)
        } label: {
            Text(L10n.t("Apply")).fixedSize()
        }
        .buttonStyle(PanelButtonStyle(isProminent: isPreviewing))
        .fixedSize()
        .accessibilityLabel(Text(L10n.t("Apply") + " " + displayName))
    }

    private func presetActionsMenu(for preset: PresetDocument) -> some View {
        Menu {
            if !presetLibrary.isBuiltIn(preset) {
                Button {
                    editingPreset = preset
                } label: {
                    Label(L10n.t("Edit preset"), systemImage: "pencil")
                }
                Button(role: .destructive) {
                    presetToDelete = preset
                } label: {
                    Label(L10n.t("Delete preset"), systemImage: "trash")
                }
            }
            Button {
                exportPreset(preset, as: .native)
            } label: {
                Label(L10n.t("Export .lhpreset"), systemImage: "square.and.arrow.up")
            }
            Button {
                exportPreset(preset, as: .xmp)
            } label: {
                Label(L10n.t("Export XMP"), systemImage: "doc.text")
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Text(L10n.t("Preset actions")))
    }

    private enum ExportKind { case native, xmp }

    private func exportPreset(_ preset: PresetDocument, as kind: ExportKind) {
        do {
            let data: Data
            switch kind {
            case .native:
                data = try presetLibrary.exportNative(preset)
                exportFilename = "\(preset.name).lhpreset"
            case .xmp:
                data = try presetLibrary.exportXMP(preset)
                exportFilename = "\(preset.name).xmp"
            }
            exportDocument = PadPresetDataFileDocument(data: data)
            isExportingFile = true
        } catch {
            presetLibrary.message = L10n.t("This preset could not be exported.")
        }
    }

    private func exportBackup() {
        Task {
            do {
                let data = try await presetLibrary.exportBackup()
                exportFilename = "LumaHarbor-Presets.lhpresetbackup"
                exportDocument = PadPresetDataFileDocument(data: data)
                isExportingFile = true
            } catch {
                presetLibrary.message = L10n.t("The preset backup could not be created.")
            }
        }
    }
}

/// Data-only FileDocument used by the iPad Files picker for native presets,
/// XMP and backup archives. The file extension is supplied by the caller; the
/// payload is never re-encoded by the picker.
struct PadPresetDataFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    static var writableContentTypes: [UTType] { [.data] }

    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The rows that the windows for a new and a saved preset share.
private struct PadPresetWindow<Fields: View>: View {
    let title: String
    @Binding var name: String
    @Binding var groupPath: String
    @Binding var isFavorite: Bool
    let isSaving: Bool
    let cancel: () -> Void
    let save: () -> Void
    @ViewBuilder let fields: () -> Fields

    var body: some View {
        TouchWindow(
            title, leading: TouchWindowAction(L10n.t("Cancel"), run: cancel),
            main: TouchWindowAction(
                L10n.t("Save"),
                isEnabled: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving, run: save
            )
        ) {
            TouchWindowField(L10n.t("Name"), text: $name)
            TouchWindowField(L10n.t("Group"), text: $groupPath, prompt: L10n.t("Optional"))
            Toggle(L10n.t("Favorite"), isOn: $isFavorite).touchWindowRow()
            fields()
        }
    }
}

struct PadPresetCreateSheet: View {
    let adjustments: PhotoAdjustments
    @ObservedObject var presetLibrary: PadPresetLibrary
    let onDismiss: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var groupPath = ""
    @State private var isFavorite = false
    @State private var selectedFields: Set<AdjustmentFieldID>
    @State private var isSaving = false

    init(adjustments: PhotoAdjustments, presetLibrary: PadPresetLibrary, onDismiss: @escaping () -> Void) {
        self.adjustments = adjustments
        self.presetLibrary = presetLibrary
        self.onDismiss = onDismiss
        _selectedFields = State(initialValue: AdjustmentPatch.modifiedFields(in: adjustments))
    }

    var body: some View {
        PadPresetWindow(
            title: L10n.t("Create preset"), name: $name, groupPath: $groupPath, isFavorite: $isFavorite, isSaving: isSaving,
            cancel: dismissSheet, save: save
        ) {
            PadPresetFieldSelection(selectedFields: $selectedFields)
        }
    }

    private func save() {
        isSaving = true
        Task {
            let saved = await presetLibrary.createPreset(
                name: name,
                groupPath: groupPath.isEmpty ? [] : [groupPath],
                isFavorite: isFavorite,
                selectedFields: selectedFields,
                from: adjustments
            )
            isSaving = false
            if saved { dismissSheet() }
        }
    }

    private func dismissSheet() {
        onDismiss()
        dismiss()
    }
}

struct PadPresetEditSheet: View {
    let preset: PresetDocument
    @ObservedObject var presetLibrary: PadPresetLibrary
    let onDismiss: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var groupPath: String
    @State private var isFavorite: Bool
    @State private var selectedFields: Set<AdjustmentFieldID>
    @State private var isSaving = false
    private let fieldsInPreset: Set<AdjustmentFieldID>

    init(preset: PresetDocument, presetLibrary: PadPresetLibrary, onDismiss: @escaping () -> Void) {
        self.preset = preset
        self.presetLibrary = presetLibrary
        self.onDismiss = onDismiss
        _name = State(initialValue: preset.name)
        _groupPath = State(initialValue: preset.groupPath.joined(separator: " / "))
        _isFavorite = State(initialValue: preset.isFavorite)
        fieldsInPreset = Set(AdjustmentFieldID.allCases.filter { preset.patch.contains($0) })
        _selectedFields = State(initialValue: fieldsInPreset)
    }

    var body: some View {
        PadPresetWindow(
            title: L10n.t("Edit preset"), name: $name, groupPath: $groupPath, isFavorite: $isFavorite, isSaving: isSaving,
            cancel: dismissSheet, save: save
        ) {
            PadPresetFieldSelection(selectedFields: $selectedFields, available: fieldsInPreset)
        }
    }

    private func save() {
        isSaving = true
        Task {
            let saved = await presetLibrary.updatePreset(
                preset,
                name: name,
                groupPath: groupPath.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) },
                isFavorite: isFavorite,
                keptFields: selectedFields
            )
            isSaving = false
            if saved { dismissSheet() }
        }
    }

    private func dismissSheet() {
        onDismiss()
        dismiss()
    }
}

struct PadPresetFieldSelection: View {
    @Binding var selectedFields: Set<AdjustmentFieldID>
    /// A saved preset holds values only for its own fields, so no other field
    /// can be added to it.
    var available = Set(AdjustmentFieldID.allCases)

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                title
                Spacer(minLength: 0)
                choices
            }
            VStack(alignment: .leading, spacing: 0) {
                title.padding(.top, 8)
                choices
            }
        }
        .padding(.top, 12)
        .touchWindowRow()
        ForEach(AdjustmentSyncGroup.allCases, id: \.self) { group in
            let fields = AdjustmentFieldID.allCases.filter { available.contains($0) && group.fields.contains($0) }
            if fields.count == 1, let field = fields.first {
                Toggle(field.displayName, isOn: binding(for: field)).touchWindowRow()
            } else if !fields.isEmpty {
                PadPresetFieldGroup(title: group.label, summary: count(of: fields)) {
                    ForEach(fields, id: \.self) { field in
                        Toggle(field.displayName, isOn: binding(for: field)).touchWindowRow()
                    }
                }
            }
        }
    }

    private var title: some View {
        Text(L10n.t("Included adjustments"))
            .panelTitle(.subgroup)
            .accessibilityAddTraits(.isHeader)
    }

    private var choices: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { choiceControls }
            VStack(alignment: .leading, spacing: 0) { choiceControls }
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var choiceControls: some View {
        Text(verbatim: count(of: Array(available))).monospacedDigit().foregroundStyle(.secondary)
        Button { selectedFields.formUnion(available) } label: { largeLabel(L10n.t("Check All")) }
            .disabled(available.isSubset(of: selectedFields))
        Button { selectedFields.subtract(available) } label: { largeLabel(L10n.t("Check None")) }
            .disabled(available.isDisjoint(with: selectedFields))
    }

    private func count(of fields: [AdjustmentFieldID]) -> String {
        "\(selectedFields.intersection(fields).count) / \(fields.count)"
    }

    private func largeLabel(_ title: String) -> some View {
        Text(title)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func binding(for field: AdjustmentFieldID) -> Binding<Bool> {
        Binding(
            get: { selectedFields.contains(field) },
            set: { included in
                if included { selectedFields.insert(field) }
                else { selectedFields.remove(field) }
            }
        )
    }
}

/// A group of adjustments, which starts closed. The arrow sits at the trailing
/// edge, as in the panels.
private struct PadPresetFieldGroup<Fields: View>: View {
    let title: String
    let summary: String
    @ViewBuilder let fields: () -> Fields
    @State private var isExpanded = false

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(title).panelTitle(.part).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(verbatim: summary).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            .touchWindowRow()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: "\(summary), \(L10n.t(isExpanded ? "Expanded" : "Collapsed"))"))
        if isExpanded { fields() }
    }
}
