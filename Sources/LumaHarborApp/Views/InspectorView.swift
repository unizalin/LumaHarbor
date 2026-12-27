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
    @State private var infoSections = InfoSectionExpansion()
    @StateObject private var navigation = InspectorNavigationModel()
    @State private var pendingScrollRequest: InspectorSelectionRequest?
    @AppStorage(FirstEditPreference.storageKey) private var isFirstEditOn = FirstEditPreference.defaultValue
    @Environment(\.colorSchemeContrast) private var contrast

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
                page { FirstEditReviewPanel(editor: model.editor) }
                Divider()
                FirstEditActionBar(editor: model.editor)
            } else {
                switch displayedTab {
                case .firstEdit:
                    page { FirstEditStartPanel(editor: model.editor).padding(.vertical, 12).panelBox() }
                case .adjustments:
                    adjustmentContent
                case .presets:
                    PresetBrowserView()
                case .geometry:
                    page { GeometryAdjustmentPanel(editor: model.editor, opensSections: true) }
                case .local:
                    page { LocalAdjustmentsPanel(editor: model.editor) }
                case .info:
                    infoContent
                }
            }
        }
        .environment(\.panelInset, inset)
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

    /// The margin around the boxes, and between a box and what it holds.
    private var inset: CGFloat { InspectorHierarchyMetrics.panelInset(paneWidth: width) }

    /// Every tab is a column of boxes with the same margins.
    private func page<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: InspectorHierarchyMetrics.boxSpacing, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(inset)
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
        .padding(8)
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
            displayedTab == tab ? Color.accentColor.opacity(0.25) : Color.clear,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay {
            if displayedTab == tab, contrast == .increased {
                RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.accentColor)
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
            page {
                Group {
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
                            Level2Section(L10n.t("White Balance"), isFirst: true, trailing: {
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
        page {
            EditorRenderObservedContent(renderState: model.editor.renderState) {
                HistogramPanel(
                    histogram: model.editor.histogram, vectorscope: model.editor.vectorscope,
                    isExpanded: $infoSections.histogram
                )
            }
            if let photo = model.editor.photo {
                MetadataPanel(
                    snapshot: EditorMetadataSnapshot(photo: photo),
                    photo: model.selectedPhoto ?? photo,
                    model: model,
                    sections: $infoSections
                )
            }
            SnapshotsPanel(editor: model.editor, showsProfessionalPreview: $infoSections.professionalPreview)
            EditorRenderObservedContent(renderState: model.editor.renderState) {
                RawRenderDiagnosticsPanel(
                    recipe: model.editor.latestRawRenderRecipe, isExpanded: $infoSections.renderDiagnostics
                )
            }
        }
    }

    /// One group of the "Adjustments" tab, in its own box. `summarySections`
    /// lets one group (e.g. "Color", which bundles `.whiteBalance` and `.hsl`)
    /// report a combined modified count and reset every bundled section, while
    /// `sectionID` still targets the favorite action.
    private func inspectorGroup<Content: View>(
        _ sectionID: InspectorSectionID,
        title: String,
        summarySections: [InspectorSectionID]? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let sections = summarySections ?? [sectionID]
        let host = InspectorSectionExpansionPolicy.hostSection(for: sectionID)
        let summary = InspectorGroupSummary.combined(sections, in: model.editor.adjustments)
        return InspectorLevel1DisclosureGroup(
            title,
            summary: summary == .notAdjusted ? nil : summary.localizedText,
            isExpanded: $expandedSections.isExpanded(host),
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
    }

    /// Reset and favorite live in a trailing menu (spec §5.1).
    private func groupActionsMenu(
        _ sectionID: InspectorSectionID,
        actionSectionIDs: [InspectorSectionID],
        title: String
    ) -> some View {
        let isFavorite = navigation.isFavorite(sectionID)
        return PanelActionsMenu(title) {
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
        }
    }

    /// The selected tab names the page. In a narrow pane the words give way to
    /// their symbols before anything is cut off.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            header(showsStateText: true, showsActionsTitle: true)
            header(showsStateText: false, showsActionsTitle: true)
            header(showsStateText: false, showsActionsTitle: false)
        }
    }

    private func header(showsStateText: Bool, showsActionsTitle: Bool) -> some View {
        HStack(spacing: showsActionsTitle ? 8 : 4) {
            adjustmentActionsMenu(showsTitle: showsActionsTitle)
            if model.editor.photo != nil {
                EditorHistoryObservedContent(historyState: model.editor.historyState) {
                    SaveStateLabel(state: model.editor.saveState, showsText: showsStateText)
                }
            }
            Spacer(minLength: 0)
            pinButton
            Button(L10n.t("Reset All")) {
                model.editor.resetAll()
            }
            .fixedSize()
            .disabled(displayedTab != .adjustments || model.editor.photo == nil || !model.editor.hasEdits)
        }
        .padding(.horizontal, inset)
        .padding(.vertical, 8)
    }

    private var pinButton: some View {
        InspectorPinButton(navigation: navigation, metrics: .pointer)
            .buttonStyle(.borderless)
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
                Text(L10n.t("Actions"))
            } else {
                // Without words of its own the menu takes the name of its symbol.
                Image(systemName: "doc.on.doc").accessibilityLabel(Text(L10n.t("Adjustments Actions")))
            }
        }
        .fixedSize()
        .help(L10n.t("Adjustments Actions"))
        .accessibilityLabel(Text(L10n.t("Adjustments Actions")))
        // The Geometry and Local tabs have no other button that resets all of them.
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

/// Whether the edits of the open photo are saved. Only the symbol has a color,
/// as in the panel of the iPad.
private struct SaveStateLabel: View {
    let state: SaveState
    let showsText: Bool

    var body: some View {
        let (text, symbol, tint, detail): (String, String, Color, String?) = switch state {
        case .unchanged, .saved: (L10n.t("Saved"), "checkmark.circle.fill", .green, nil)
        case .pending: (L10n.t("Unsaved changes"), "clock", .secondary, nil)
        case .saving: (L10n.t("Saving…"), "arrow.clockwise", .secondary, nil)
        case .failed(let message): (L10n.t("Save failed"), "exclamationmark.triangle.fill", .orange, message)
        }
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint)
            if showsText { Text(text).foregroundStyle(.secondary).fixedSize() }
        }
        .panelNoteFont()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
        .accessibilityValue(Text(detail ?? ""))
        .help(detail ?? text)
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
    @Binding var sections: InfoSectionExpansion
    @State private var keywordText: String

    /// As wide as the longest single word in any language, so none is split.
    private static let labelWidth: CGFloat = 100

    init(
        snapshot: EditorMetadataSnapshot, photo: PhotoAsset, model: LibraryViewModel,
        sections: Binding<InfoSectionExpansion>
    ) {
        self.snapshot = snapshot
        self.photo = photo
        self.model = model
        _sections = sections
        _keywordText = State(initialValue: Self.text(of: photo.keywords))
    }

    var body: some View {
        InspectorLevel1DisclosureGroup(L10n.t("File Info"), isExpanded: $sections.fileInfo) {
            ForEach(fileInfo, id: \.label) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    rowLabel(item.label)
                    Text(item.value)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
        InspectorLevel1DisclosureGroup(L10n.t("Curation"), isExpanded: $sections.curation) {
            controlRow(L10n.t("Rating")) { ratingButtons }
            controlRow(L10n.t("Color Label")) {
                PhotoColorLabelMenu(current: photo.colorLabel, isNamedRow: true) {
                    model.setColorLabel($0, for: [photo])
                }
            }
            controlRow(L10n.t("Flag")) { flagMenu }
            controlRow(L10n.t("Keywords")) { keywordEditor }
        }
        .onChange(of: photo.id) { _, _ in
            keywordText = Self.text(of: photo.keywords)
        }
        .onChange(of: photo.keywords) { _, keywords in
            keywordText = Self.text(of: keywords)
        }
    }

    /// Fields that the file does not have are left out, as on iPad.
    private var fileInfo: [(label: String, value: String)] {
        let rows: [(label: String, value: String?)] = [
            (L10n.t("Filename"), snapshot.filename),
            (L10n.t("Format"), snapshot.formatDescription),
            (L10n.t("Dimensions"), snapshot.pixelDimensions),
            (L10n.t("File Size"), snapshot.fileSizeDescription),
            (L10n.t("Camera"), snapshot.cameraDescription),
            (L10n.t("Lens"), snapshot.lensDescription),
            (L10n.t("Focal Length"), snapshot.focalLengthDescription),
            (L10n.t("Aperture"), snapshot.apertureDescription),
            (L10n.t("Shutter Speed"), snapshot.shutterSpeedDescription),
            (L10n.t("ISO"), snapshot.isoDescription),
            (L10n.t("Capture Date"), snapshot.captureDateDescription),
            (L10n.t("Orientation"), snapshot.orientationDescription),
        ]
        return rows.compactMap { row in row.value.map { (row.label, $0) } }
    }

    private static func text(of keywords: [PhotoKeyword]) -> String {
        keywords.map(\.displayValue).joined(separator: ", ")
    }

    private func rowLabel(_ title: String) -> some View {
        Text(title)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: Self.labelWidth, alignment: .leading)
    }

    private func controlRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            rowLabel(title)
            control().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 24)
    }

    private var keywordEditor: some View {
        HStack(spacing: 6) {
            EditorTextField(L10n.t("Keyword"), text: $keywordText)
                .disableAutocorrection(true)
                .onSubmit(saveKeywords)
            if keywordText != Self.text(of: photo.keywords) {
                Button(action: saveKeywords) {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel(Text(L10n.t("Save Keywords")))
                .help(L10n.t("Save Keywords"))
            }
        }
    }

    private func saveKeywords() {
        let inputs = keywordText
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        model.setKeywordsForPhoto(photo.id, inputs: inputs)
        keywordText = inputs.joined(separator: ", ")
    }

    /// The star that shows the current rating takes the rating away.
    private var ratingButtons: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { value in
                // With several photos selected, a star first gives all of them
                // the same rating.
                let isCurrent = value == photo.rating && model.curationTargets.allSatisfy { $0.rating == value }
                Button {
                    model.setRatingForSelectedPhoto(isCurrent ? 0 : value)
                } label: {
                    Image(systemName: value > photo.rating ? "star" : "star.fill")
                        .foregroundStyle(value > photo.rating ? Color.secondary : Color.photoRating)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(L10n.t("Rating")) \(value)"))
                .accessibilityHint(Text(isCurrent ? L10n.t("Clears the rating.") : ""))
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        // The first star starts where the other controls start.
        .padding(.leading, -4)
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
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel(Text(L10n.t("Flag")))
        .accessibilityValue(Text(flagTitle(photo.flag)))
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
