import AdjustmentUI
import AppKit
import EditorCore
import PhotoLibraryCore
import Localization
import RawProcessingCore
import SwiftUI

/// Right pane: the shared five-domain Inspector used by Mac and iPad.
struct InspectorView: View {
    @EnvironmentObject private var model: LibraryViewModel
    private let width: Double
    @State private var selectedTab: InspectorTab
    /// Inspector hierarchy/typography spec (2026-09-14) §5.1: "On first
    /// presentation, expand only Basic." User-driven expansion of any other
    /// group is preserved for the rest of this view's lifetime (switching
    /// tabs, resizing, or selecting an HSL band never resets this set).
    /// Keys are each group's host section
    /// (`InspectorSectionExpansionPolicy.hostSection(for:)`), the same
    /// vocabulary the iPad host uses.
    @State private var expandedSections = InspectorSectionExpansionPolicy.initialExpanded
    @StateObject private var navigation = InspectorNavigationModel()
    @State private var pendingScrollRequest: InspectorSelectionRequest?
    @AppStorage(FirstEditPreference.storageKey) private var isFirstEditOn = FirstEditPreference.defaultValue

    init(width: Double, initialTab: InspectorTab = .adjustments) {
        self.width = width
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if model.editor.firstEdit?.isReviewing != true {
                tabBar
                Divider()
            }

            if model.editor.photo == nil {
                ContentUnavailableMessage()
            } else if model.editor.firstEdit?.isReviewing == true {
                ScrollView {
                    FirstEditReviewPanel(editor: model.editor).padding(14)
                }
                Divider()
                FirstEditActionBar(editor: model.editor)
            } else {
                switch displayedTab {
                case .firstEdit:
                    ScrollView {
                        FirstEditStartPanel(editor: model.editor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                case .adjustments:
                    adjustmentContent
                case .presets:
                    PresetBrowserView()
                case .geometry:
                    ScrollView {
                        GeometryAdjustmentPanel(editor: model.editor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                case .local:
                    ScrollView {
                        LocalAdjustmentsPanel(editor: model.editor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                case .info:
                    infoContent
                }
            }
        }
        .environment(\.inspectorContentInset, InspectorHierarchyMetrics.contentInset(
            paneWidth: width, minimumPaneWidth: WorkspaceLayoutState.minimumInspectorWidth
        ))
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: showsFirstEdit) { _, isShown in
            // Without this, showing the tab again would switch back to it.
            if !isShown, selectedTab == .firstEdit { selectedTab = .adjustments }
        }
        .onChange(of: model.editor.toolMode) { _, newValue in
            navigation.follow(toolMode: newValue)
        }
        .onChange(of: navigation.activeSectionID) { _, newValue in
            selectedTab = macTab(for: newValue)
            expandedSections.insert(InspectorSectionExpansionPolicy.hostSection(for: newValue))
        }
    }

    private var showsFirstEdit: Bool {
        FirstEditPreference.showsTab(isOn: isFirstEditOn, isRunning: model.editor.firstEdit != nil)
    }

    /// Settings can hide the tab while it is open.
    private var displayedTab: InspectorTab {
        selectedTab == .firstEdit && !showsFirstEdit ? .adjustments : selectedTab
    }

    /// The tabs share the width equally, so every tab stays visible
    /// and keeps its shape while the pane is resized.
    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(InspectorTab.visible(showsFirstEdit: showsFirstEdit)) { tab in
                tabButton(tab)
            }
        }
        // A tab with a two-line title sets the height of the others too.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }

    private func tabButton(_ tab: InspectorTab) -> some View {
        Button {
            selectedTab = tab
        } label: {
            VStack(spacing: 2) {
                Image(systemName: tab.symbol)
                    .imageScale(.small)
                    .frame(height: 16)
                Text(tab.title)
                    .font(.system(size: 11, weight: displayedTab == tab ? .semibold : .regular))
                    // Two lines are for two words. A single long word
                    // shrinks instead of breaking in the middle.
                    .lineLimit(tab.title.contains(" ") ? 2 : 1)
                    .minimumScaleFactor(0.65)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .background(
            displayedTab == tab ? Color.accentColor.opacity(0.12) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay {
            if displayedTab == tab {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor)
            }
        }
        .help(tab.title)
        .accessibilityLabel(Text(tab.title))
        .accessibilityAddTraits(displayedTab == tab ? .isSelected : [])
    }

    /// Search hits on `.whiteBalance` or `.hsl` land in the single Mac
    /// "Color" group, which keeps White Balance and HSL together.
    private func macTab(for sectionID: InspectorSectionID) -> InspectorTab {
        switch sectionID {
        case .geometry:
            return .geometry
        case .local:
            return .local
        default:
            return .adjustments
        }
    }

    private var adjustmentContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    searchField
                    if !navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        searchResultsList
                    } else {
                        EditorRenderObservedContent(renderState: model.editor.renderState) {
                            HistogramPanel(histogram: model.editor.histogram, vectorscope: model.editor.vectorscope)
                        }
                        inspectorGroup(.basic, title: L10n.t("Basic")) {
                            if showsFirstEdit { FirstEditAngleNotice(editor: model.editor) }
                            RenderingProfilePanel(editor: model.editor)
                            BasicAdjustmentPanel(editor: model.editor, kinds: MacBasicAdjustmentPanel.toneKinds)
                        }
                        inspectorGroup(
                            .whiteBalance, title: L10n.t("Color"),
                            summarySections: [.whiteBalance, .hsl]
                        ) {
                            Level2Section(L10n.t("White Balance"), trailing: {
                                WhiteBalanceEyedropperButton(editor: model.editor)
                            }) {
                                BasicAdjustmentPanel(editor: model.editor, kinds: MacBasicAdjustmentPanel.whiteBalanceKinds)
                            }
                            .id(InspectorSectionID.whiteBalance)
                            ColorAdjustmentPanel(editor: model.editor)
                                .id(InspectorSectionID.hsl)
                        }
                        inspectorGroup(.curve, title: L10n.t("Curve")) {
                            CurveAdjustmentPanel(editor: model.editor)
                        }
                        inspectorGroup(.presence, title: L10n.t("Presence")) {
                            PresenceAdjustmentPanel(editor: model.editor)
                        }
                        inspectorGroup(.colorGrading, title: L10n.t("Color Grading")) {
                            ColorGradingAdjustmentPanel(editor: model.editor)
                        }
                        inspectorGroup(.detail, title: L10n.t("Detail")) {
                            DetailAdjustmentPanel(editor: model.editor)
                        }
                        inspectorGroup(.effects, title: L10n.t("Effects")) {
                            EffectsAdjustmentPanel(editor: model.editor)
                        }
                        inspectorGroup(.geometry, title: L10n.t("Geometry")) {
                            GeometryAdjustmentPanel(editor: model.editor)
                        }
                        inspectorGroup(.local, title: L10n.t("Local Adjustments")) {
                            LocalAdjustmentsPanel(editor: model.editor)
                        }
                    }
                }
                .padding(14)
            }
            .task(id: pendingScrollRequest?.id) {
                guard let request = pendingScrollRequest else { return }
                // Let the expanded sections mount after the search results disappear.
                await Task.yield()
                guard !Task.isCancelled, pendingScrollRequest == request else { return }
                let host = InspectorSectionExpansionPolicy.hostSection(for: request.sectionID)
                if host == .hsl {
                    // Color's White Balance and HSL panels carry their own ids.
                    proxy.scrollTo(request.sectionID, anchor: .top)
                } else {
                    proxy.scrollTo(GroupAnchor(host: host), anchor: .top)
                }
                pendingScrollRequest = nil
            }
        }
    }

    /// P2: the search field lives at the top of the Adjustments tab (not the
    /// shared header) since it only makes sense to search tools while that
    /// tab is showing -- Presets and Metadata already have their own
    /// search/browse affordances.
    private var searchField: some View {
        InspectorSearchField(navigation: navigation, metrics: .pointer)
    }

    private var searchResultsList: some View {
        VStack(alignment: .leading, spacing: 4) {
            let results = navigation.searchResults
            if results.isEmpty {
                Text(L10n.t("No matching tools"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(results) { section in
                    Button {
                        showSearchResult(section.id)
                    } label: {
                        HStack {
                            Image(systemName: section.symbol)
                            Text(L10n.t(section.titleKey))
                            Spacer()
                            if navigation.isFavorite(section.id) {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(.yellow)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private func showSearchResult(_ sectionID: InspectorSectionID) {
        let tab = macTab(for: sectionID)
        expandedSections.insert(InspectorSectionExpansionPolicy.hostSection(for: sectionID))
        // Let the field editor finish before clearing its bound text.
        NSApp.keyWindow?.endFieldEditing()
        navigation.clearSearch()
        navigation.select(sectionID)
        selectedTab = tab
        pendingScrollRequest = tab == .adjustments ? navigation.selectionRequest : nil
    }

    private var infoContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                EditorRenderObservedContent(renderState: model.editor.renderState) {
                    HistogramPanel(histogram: model.editor.histogram, vectorscope: model.editor.vectorscope)
                }
                Divider()
                if let photo = model.editor.photo {
                    EditorRenderObservedContent(renderState: model.editor.renderState) {
                        MetadataPanel(
                            snapshot: EditorMetadataSnapshot(photo: photo),
                            photo: model.selectedPhoto ?? photo,
                            model: model,
                            recipe: model.editor.latestRawRenderRecipe
                        )
                    }
                }
                Divider()
                EditorHistoryObservedContent(historyState: model.editor.historyState) {
                    SaveStatePanel(state: model.editor.saveState)
                }
                Divider()
                SnapshotsPanel(editor: model.editor)
            }
            .padding(14)
        }
    }

    /// Level 1 feature group (inspector hierarchy/typography spec §5.1),
    /// rendered by the shared `InspectorLevel1DisclosureGroup` in its Mac
    /// `.sidebar` style. `summarySections` lets one visual group (e.g.
    /// "Color", which bundles `.whiteBalance` and `.hsl`) report a combined
    /// modified count and reset every bundled section, while `sectionID`
    /// still targets the favorite action.
    ///
    /// The `Divider()` is a sibling of the group, so `adjustmentContent`'s
    /// 12pt stack spacing sits on both sides of it in either disclosure
    /// state instead of gluing it to the last content row.
    @ViewBuilder
    private func inspectorGroup<Content: View>(
        _ sectionID: InspectorSectionID,
        title: String,
        summarySections: [InspectorSectionID]? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let sections = summarySections ?? [sectionID]
        let host = InspectorSectionExpansionPolicy.hostSection(for: sectionID)
        InspectorLevel1DisclosureGroup(
            title,
            summary: InspectorGroupSummary.combined(sections, in: model.editor.adjustments).localizedText,
            isExpanded: $expandedSections.isExpanded(host),
            style: .sidebar,
            content: content
        ) {
            if navigation.isFavorite(sectionID) {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
            }
            groupActionsMenu(sectionID, actionSectionIDs: sections, title: title)
        }
        .id(GroupAnchor(host: host))
        Divider()
    }

    /// Reset and favorite live in a trailing menu (spec §5.1).
    /// `.menuIndicator(.hidden)` suppresses the automatic caret that read as
    /// a second disclosure chevron. The square frame keeps the menu's own
    /// independent 44x44 hit target beside the disclosure button.
    private func groupActionsMenu(
        _ sectionID: InspectorSectionID,
        actionSectionIDs: [InspectorSectionID],
        title: String
    ) -> some View {
        let isFavorite = navigation.isFavorite(sectionID)
        return Menu {
            Button {
                navigation.toggleFavorite(sectionID)
            } label: {
                Label(InspectorFavoriteAction.title(isFavorite: isFavorite),
                      systemImage: isFavorite ? "star.slash" : "star")
            }
            Button {
                model.editor.resetInspectorSections(actionSectionIDs)
            } label: {
                Label(L10n.t("Reset"), systemImage: "arrow.counterclockwise")
            }
            .disabled(InspectorCatalog.isNeutral(actionSectionIDs, in: model.editor.adjustments))
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.secondary)
                .frame(
                    width: InspectorHierarchyMetrics.level1MinRowHeight,
                    height: InspectorHierarchyMetrics.level1MinRowHeight
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(String(format: L10n.t("%@ Actions"), title)))
        .help(String(format: L10n.t("%@ Actions"), title))
    }

    private var header: some View {
        // The actions menu gives up its title before anything is cut off.
        ViewThatFits(in: .horizontal) {
            header(showsActionsTitle: true)
            header(showsActionsTitle: false)
        }
    }

    private func header(showsActionsTitle: Bool) -> some View {
        HStack(spacing: 6) {
            Text(displayedTab.title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 6)
            pinButton
            adjustmentActionsMenu(showsTitle: showsActionsTitle)
            Button(L10n.t("Reset All")) {
                model.editor.resetAll()
            }
            .controlSize(.small)
            .disabled(displayedTab != .adjustments || model.editor.photo == nil || !model.editor.hasEdits)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var pinButton: some View {
        InspectorPinButton(navigation: navigation, metrics: .pointer)
            .controlSize(.small)
            .disabled(displayedTab != .adjustments)
    }

    private func adjustmentActionsMenu(showsTitle: Bool) -> some View {
        Menu {
            Button(L10n.t("Copy Adjustments")) { model.adjustmentTransferAction = .copy }
                .disabled(model.editor.photo == nil)
            Button(L10n.t("Paste Adjustments")) { model.adjustmentTransferAction = .paste }
                .disabled(model.editor.photo == nil || model.adjustmentClipboard == nil)
            if model.selectedPhotoIDs.count > 1 {
                Button(L10n.t("Sync Settings…")) { model.adjustmentTransferAction = .sync }
                    .disabled(model.isSyncingSettings || model.editor.photo == nil)
            }
            Divider()
            domainResetButton(.adjust, title: L10n.t("Reset Adjust"))
            domainResetButton(.geometry, title: L10n.t("Reset Geometry"))
            domainResetButton(.local, title: L10n.t("Reset Local Adjustments"))
        } label: {
            if showsTitle {
                Label(L10n.t("Adjustments Actions"), systemImage: "doc.on.doc")
            } else {
                Image(systemName: "doc.on.doc")
            }
        }
        .controlSize(.small)
        .fixedSize()
        .help(L10n.t("Adjustments Actions"))
        .accessibilityLabel(Text(L10n.t("Adjustments Actions")))
        // Geometry and Local have no group menu of their own to reset them.
        .disabled([.firstEdit, .presets, .info].contains(displayedTab))
    }

    /// P2: domain-wide reset (design spec §7.1 "domain reset"), distinct from
    /// both a single section's reset and "Reset All" -- resets every section
    /// in `domain` (`InspectorCatalog.resetting(domain:in:)`) and leaves the
    /// other two domains alone.
    private func domainResetButton(_ domain: PadInspectorDomain, title: String) -> some View {
        Button(title) {
            model.editor.resetInspectorDomain(domain)
        }
        .disabled(!model.editor.canResetInspectorDomain(domain))
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case firstEdit
    case adjustments
    case presets
    case geometry
    case local
    case info

    var id: String { rawValue }

    static func visible(showsFirstEdit: Bool) -> [InspectorTab] {
        allCases.filter { $0 != .firstEdit || showsFirstEdit }
    }

    var title: String {
        switch self {
        case .firstEdit: return L10n.t("One-Tap Edit")
        case .adjustments: return L10n.t("Adjustments")
        case .presets: return L10n.t("Presets")
        case .geometry: return L10n.t("Geometry")
        case .local: return L10n.t("Local Adjustments")
        case .info: return L10n.t("Info")
        }
    }

    var symbol: String {
        switch self {
        case .firstEdit: return FirstEditPreference.symbol
        case .adjustments: return "slider.horizontal.3"
        case .presets: return "sparkles"
        case .geometry: return "crop.rotate"
        case .local: return "paintbrush.pointed"
        case .info: return "info.circle"
        }
    }
}

/// Scroll anchor for a whole Level 1 group. A distinct type keeps it from
/// colliding with the White Balance and HSL panel ids inside "Color".
private struct GroupAnchor: Hashable {
    let host: InspectorSectionID
}

/// P2 (`2026-09-10-shared-professional-inspector-catalog.md`): both arrays are
/// derived from `InspectorCatalog`, the single declaration point shared with
/// iPad's `PadAdjustSubmodeKinds` -- neither platform hand-duplicates this
/// vocabulary anymore.
private enum MacBasicAdjustmentPanel {
    static var toneKinds: [AdjustmentKind] { InspectorCatalog.section(.basic).adjustmentKinds }
    static var whiteBalanceKinds: [AdjustmentKind] { InspectorCatalog.section(.whiteBalance).adjustmentKinds }
}

private struct SaveStatePanel: View {
    let state: SaveState

    var body: some View {
        switch state {
        case .unchanged, .saved:
            Label(L10n.t("Saved"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .pending:
            Label(L10n.t("Unsaved changes"), systemImage: "clock")
                .foregroundStyle(.secondary)
                .font(.caption)
        case .saving:
            Label(L10n.t("Saving…"), systemImage: "arrow.clockwise")
                .foregroundStyle(.secondary)
                .font(.caption)
        case .failed(let message):
            Label(L10n.t("Save failed"), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
                .help(message)
        }
    }
}

/// AwayPhotoRawEditor parity Phase 1 Task 1: the metadata/EXIF block (design
/// spec §6.2, §8.1). Every value comes from `EditorMetadataSnapshot`, which
/// already formats or nils out each field -- this view only lays the rows
/// out and labels them, so a missing EXIF field never crashes the panel and
/// nothing here ever reads a raw source URL.
private struct MetadataPanel: View {
    let snapshot: EditorMetadataSnapshot
    let photo: PhotoAsset
    @ObservedObject var model: LibraryViewModel
    let recipe: ResolvedRawRenderRecipe?
    @State private var keywordText: String

    init(
        snapshot: EditorMetadataSnapshot,
        photo: PhotoAsset,
        model: LibraryViewModel,
        recipe: ResolvedRawRenderRecipe?
    ) {
        self.snapshot = snapshot
        self.photo = photo
        self.model = model
        self.recipe = recipe
        _keywordText = State(initialValue: photo.keywords.map(\.displayValue).joined(separator: ", "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("File Info"))
                .font(.subheadline.weight(.semibold))
            row(L10n.t("Filename"), snapshot.filename)
            row(L10n.t("Format"), snapshot.formatDescription)
            row(L10n.t("Dimensions"), snapshot.pixelDimensions)
            row(L10n.t("File Size"), snapshot.fileSizeDescription)
            row(L10n.t("Camera"), snapshot.cameraDescription)
            row(L10n.t("Lens"), snapshot.lensDescription)
            row(L10n.t("Focal Length"), snapshot.focalLengthDescription)
            row(L10n.t("Aperture"), snapshot.apertureDescription)
            row(L10n.t("Shutter Speed"), snapshot.shutterSpeedDescription)
            row(L10n.t("ISO"), snapshot.isoDescription)
            row(L10n.t("Capture Date"), snapshot.captureDateDescription)
            row(L10n.t("Orientation"), snapshot.orientationDescription)

            RawRenderDiagnosticsPanel(recipe: recipe)

            Divider()
            Text(L10n.t("Curation"))
                .font(.subheadline.weight(.semibold))
            ratingControls
            PhotoColorLabelMenu(current: photo.colorLabel) {
                model.setColorLabel($0, for: [photo])
            }
            flagControl
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("Keywords"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                keywordEditor
            }
        }
        .onChange(of: photo.id) { _, _ in
            keywordText = photo.keywords.map(\.displayValue).joined(separator: ", ")
        }
    }

    private func row(_ label: String, _ value: String?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 8) {
                Text(label)
                    .foregroundStyle(.secondary)
                    .frame(width: 96, alignment: .leading)
                Text(value ?? "—")
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .foregroundStyle(.secondary)
                Text(value ?? "—")
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption)
    }

    private var keywordEditor: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                keywordField
                saveKeywordsButton
            }

            VStack(alignment: .leading, spacing: 6) {
                keywordField
                HStack {
                    Spacer(minLength: 0)
                    saveKeywordsButton
                }
            }
        }
    }

    private var keywordField: some View {
        TextField(L10n.t("Keyword"), text: $keywordText)
            .textFieldStyle(.roundedBorder)
            .disableAutocorrection(true)
    }

    private var saveKeywordsButton: some View {
        Button {
            let inputs = keywordText
                .split(separator: ",", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            model.setKeywordsForPhoto(photo.id, inputs: inputs)
            keywordText = inputs.joined(separator: ", ")
        } label: {
            Image(systemName: "checkmark")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .accessibilityLabel(Text(L10n.t("Save Keywords")))
    }

    private var ratingControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Text(L10n.t("Rating"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 96, alignment: .leading)
                ratingButtons
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("Rating"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ratingButtons
            }
        }
    }

    private var ratingButtons: some View {
        HStack(spacing: 0) {
            ForEach(0...5, id: \.self) { value in
                Button {
                    model.setRatingForSelectedPhoto(value)
                } label: {
                    Image(systemName: value == 0 ? "xmark.circle" : "star.fill")
                        .foregroundStyle(value > photo.rating ? Color.secondary : Color.yellow)
                }
                .buttonStyle(.plain)
                .frame(minWidth: 30, minHeight: 30)
                .accessibilityLabel(Text("\(L10n.t("Rating")) \(value)"))
            }
        }
    }

    private var flagControl: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Text(L10n.t("Flag"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 96, alignment: .leading)
                flagMenu
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("Flag"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                flagMenu
            }
        }
    }

    private var flagMenu: some View {
        Menu {
            ForEach(PhotoFlag.allCases, id: \.self) { flag in
                Button {
                    model.setFlagForSelectedPhoto(flag)
                } label: {
                    Label(flagTitle(flag), systemImage: photo.flag == flag ? "checkmark" : "")
                }
            }
        } label: {
            Label(flagTitle(photo.flag), systemImage: flagSymbol(photo.flag))
        }
        .controlSize(.small)
    }

    private func flagTitle(_ flag: PhotoFlag) -> String {
        switch flag {
        case .none: return L10n.t("None")
        case .pick: return L10n.t("Pick")
        case .reject: return L10n.t("Reject")
        }
    }

    private func flagSymbol(_ flag: PhotoFlag) -> String {
        switch flag {
        case .none: return "flag"
        case .pick: return "flag.fill"
        case .reject: return "flag.slash"
        }
    }
}

private struct ContentUnavailableMessage: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(L10n.t("Select a photo to start editing"))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
