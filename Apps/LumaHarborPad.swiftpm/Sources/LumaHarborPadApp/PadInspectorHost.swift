import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import PresetCore
import RawProcessingCore
import SwiftUI
import UIKit

/// Routes the inspector panel to the correct content for the active domain.
/// The Adjust and Preset domains are fully wired. Never holds a second copy
/// of `PhotoAdjustments`.
///
/// `showsDomainBar`: pass `true` for the bottom panel in portrait, which has no
/// vertical `PadToolRail` beside it and shows a row of pages instead.
struct PadInspectorHost: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var inspector: PadInspectorCoordinator
    @ObservedObject var navigation: InspectorNavigationModel
    @ObservedObject var editor: EditorSession
    @ObservedObject var presetLibrary: PadPresetLibrary
    @ObservedObject var library: PadLibraryModel
    @ObservedObject var batchCoordinator: PadBatchAdjustmentCoordinator
    let showsDomainBar: Bool

    @AppStorage(FirstEditPreference.storageKey) private var isFirstEditOn = FirstEditPreference.defaultValue
    @State private var lastConsumedSelectionRequestID: UUID?
    @State private var maskSummarySelectionID: UUID?
    @State private var adjustedSummaryFocusRequestID: UUID?
    @AccessibilityFocusState(for: .voiceOver) private var isLocalHeaderFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var isAdjustedMaskSummaryFocused: Bool
    // Basic and White Balance open their pages. The other sections of a page
    // are one tap away.
    @State private var expandedSections = InspectorSectionExpansionPolicy.initialExpanded.union([.whiteBalance])
    @State private var infoSections = InfoSectionExpansion()

    var body: some View {
        if editor.firstEdit?.isReviewing == true {
            VStack(spacing: 0) {
                ScrollView { FirstEditReviewPanel(editor: editor).padding(.vertical, 12).panelContentInsets() }
                Divider()
                FirstEditActionBar(editor: editor)
            }
        } else {
            tools
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDomainBar {
                PadPanelToolRow(page: page, showsFirstEdit: showsFirstEdit, onSelect: selectPage)
                Divider()
            } else if showsCatalogNavigation, !isCropping {
                catalogToolbar
                // Search results come from every tab, so no tab is the open one.
                if activeDomain == .adjust, !isSearching { adjustSubmodePicker }
                Divider()
            }
            if page == .tools {
                toolsBrowser
            } else if !showsDomainBar, showsCatalogNavigation, isSearching {
                // In portrait only the Tools page has a search field.
                searchResultsList
            } else {
                activeDomainContent
            }
        }
        .onChange(of: editor.photo?.id) { _, _ in
            maskSummarySelectionID = nil
            adjustedSummaryFocusRequestID = nil
        }
        .onChange(of: page, initial: true) { _, page in
            // The crop frame belongs to the Geometry page. Another page would
            // leave it on the photo without a way to finish.
            if editor.toolMode == .crop, page != .geometry { editor.setToolMode(.adjust) }
        }
        .onChange(of: isCropping) { _, isCropping in
            // A crop that starts in landscape keeps its page in portrait.
            if isCropping { inspector.selectPage(.geometry) }
        }
        .onChange(of: isSearching) { _, isSearching in
            // A search that starts in the list of tools also needs a page with
            // a search field after a turn to landscape.
            if isSearching, page == .tools, !showsCatalogNavigation { inspector.selectDomain(.adjust) }
        }
        .onChange(of: showsDomainBar, initial: true) { _, showsDomainBar in
            // After a turn to portrait, only the Tools page has a search field.
            if showsDomainBar, isSearching { inspector.selectPage(.tools) }
        }
        .onChange(of: inspector.activeDomain) { _, domain in
            if domain != .local {
                maskSummarySelectionID = nil
                adjustedSummaryFocusRequestID = nil
            }
            // A domain switch is an explicit navigation action. Do not leave
            // an old catalog query intercepting the newly selected page; the
            // Preset page owns its own search field and Info has none.
            if page != .tools { navigation.clearSearch() }
        }
    }

    private var showsFirstEdit: Bool {
        FirstEditPreference.showsTab(isOn: isFirstEditOn, isRunning: editor.firstEdit != nil)
    }

    private var page: PadPanelPage {
        inspector.page(isCompact: showsDomainBar, showsFirstEdit: showsFirstEdit)
    }

    private var activeDomain: PadInspectorDomain {
        inspector.activeDomain.displayed(showsFirstEdit: showsFirstEdit)
    }

    private var isCropping: Bool { activeDomain == .geometry && editor.toolMode == .crop }

    private var isSearching: Bool {
        !navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private var activeDomainContent: some View {
        switch activeDomain {
        case .firstEdit:
            ScrollView {
                FirstEditStartPanel(editor: editor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .panelContentInsets()
            }
        case .adjust:
            adjustPanel
        case .preset:
            PadPresetPanel(editor: editor, presetLibrary: presetLibrary)
        case .geometry:
            geometryPanel
        case .local:
            localPanel
        case .info:
            infoPanel
        }
    }

    // The panel's own title already names these two pages.

    private var geometryPanel: some View {
        sectionScrollView {
            Group {
                if isCropping {
                    CropEditingPanel(editor: editor).padding(.top, 12)
                } else {
                    GeometryAdjustmentPanel(editor: editor)
                }
            }
            .id(InspectorSectionID.geometry)
        }
    }

    private var localPanel: some View {
        sectionScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // VoiceOver lands here when the Adjusted list opens the page.
                Color.clear
                    .frame(height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(Text(L10n.t("Local Adjustments")))
                    .accessibilityValue(Text(
                        InspectorGroupSummary.combined([.local], in: editor.adjustments).localizedText
                    ))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isLocalHeaderFocused)
                LocalAdjustmentsPanel(editor: editor, showsBrushMaskPreview: true)
            }
            .id(InspectorSectionID.local)
        }
    }

    /// The shared catalog only describes editable adjustment domains. Presets
    /// and Info have their own page-specific controls and must not inherit a
    /// misleading "Search Adjustments" field or catalog result list.
    private var showsCatalogNavigation: Bool {
        switch activeDomain {
        case .adjust, .geometry, .local:
            return true
        case .firstEdit, .preset, .info:
            return false
        }
    }

    /// One collapsible section of a page. A closed section says how many of
    /// its settings changed the photo, and nothing when none did.
    private func level1Section<Content: View>(
        _ sectionID: InspectorSectionID,
        titleKey: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let summary = InspectorGroupSummary.combined([sectionID], in: editor.adjustments)
        return InspectorLevel1DisclosureGroup(
            L10n.t(titleKey),
            summary: summary == .notAdjusted ? nil : summary.localizedText,
            isExpanded: $expandedSections.isExpanded(sectionID),
            content: content
        )
        .id(sectionID)
    }

    /// Keeps the scroll target tied to the mounted view tree. A selection
    /// request arrives after the coordinator has switched domain/submode, and
    /// this reader resolves the target by stable section ID rather than by a
    /// fixed delay.
    private func sectionScrollView<Content: View>(
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .panelContentInsets()
                    .padding(.bottom, 16)
            }
            .onChange(of: inspector.sectionSelectionRequest) { _, request in
                prepareSelection(request)
            }
            .task(id: inspector.sectionSelectionRequest?.id) {
                guard let request = inspector.sectionSelectionRequest,
                      request.id != lastConsumedSelectionRequestID else { return }
                prepareSelection(request)
                // Yield once so the state-driven disclosure expansion mounts
                // its target before resolving the scroll anchor.
                await Task.yield()
                guard !Task.isCancelled, inspector.sectionSelectionRequest?.id == request.id,
                      request.id != lastConsumedSelectionRequestID else { return }
                lastConsumedSelectionRequestID = request.id
                if request.id == maskSummarySelectionID, UIAccessibility.isVoiceOverRunning {
                    proxy.scrollTo(request.sectionID, anchor: .top)
                    // Allow VoiceOver to finish removing the focused browser row.
                    // Focusing during that transition can move to the adjacent app.
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled, inspector.sectionSelectionRequest?.id == request.id,
                          request.id == maskSummarySelectionID, page == .local, UIAccessibility.isVoiceOverRunning else { return }
                    isLocalHeaderFocused = true
                } else {
                    withAnimation {
                        proxy.scrollTo(request.sectionID, anchor: .top)
                    }
                }
            }
        }
    }

    private func prepareSelection(_ request: PadInspectorSectionSelection?) {
        guard let request else { return }
        expandedSections.insert(request.sectionID)
    }

    // MARK: - Shared catalog toolbar (search, favorite, pin, reset)

    /// Landscape only. The portrait panel has the search field on its Tools
    /// page and the three actions in its header.
    private var catalogToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                catalogSearchField.frame(minWidth: 160, idealWidth: 160)
                pageActions
            }
            VStack(alignment: .trailing, spacing: 4) {
                catalogSearchField
                pageActions
            }
        }
        .padding(.leading, InspectorHierarchyMetrics.touchTitleInset)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
    }

    private var pageActions: some View {
        PadPanelActions(page: page, inspector: inspector, navigation: navigation, editor: editor)
    }

    private var catalogSearchField: some View {
        InspectorSearchField(navigation: navigation, metrics: .touch,
                             accessibilityIdentifier: "ipad-inspector-search")
    }

    // MARK: Tools and Adjusted browsers

    private var toolsBrowser: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    catalogSearchField.frame(minWidth: 240, idealWidth: 240)
                    toolsFilter.frame(minWidth: 200).fixedSize(horizontal: true, vertical: false)
                }
                VStack(spacing: 4) {
                    catalogSearchField
                    toolsFilter
                }
            }
            .padding(.horizontal, InspectorHierarchyMetrics.touchTitleInset)
            .padding(.vertical, 4)
            if isSearching {
                searchResultsList
            } else if inspector.showsOnlyAdjustedTools {
                adjustedBrowser
            } else {
                allToolsList
            }
        }
    }

    private var toolsFilter: some View {
        Picker(L10n.t("Tools"), selection: Binding(
            // A search looks through all tools.
            get: { inspector.showsOnlyAdjustedTools && !isSearching },
            set: {
                inspector.showsOnlyAdjustedTools = $0
                navigation.clearSearch()
            }
        )) {
            Text(L10n.t("All")).tag(false)
            Text(L10n.t("Adjusted")).tag(true)
        }
        .pickerStyle(.segmented)
        .frame(minHeight: 44)
        .accessibilityIdentifier("ipad-inspector-tools-filter")
    }

    /// Geometry, masks, presets and the photo's information have one page
    /// each, straight above this list.
    private var allToolsList: some View {
        let favorites = InspectorCatalog.allSections.filter { navigation.isFavorite($0.id) }
        let first = Group {
            if !favorites.isEmpty { toolCategory(L10n.t("Favorites"), sections: favorites) }
            toolCategory(L10n.t("Tone"), sections: InspectorCatalog.sections(in: .light))
        }
        let second = Group {
            toolCategory(L10n.t("Color"), sections: InspectorCatalog.sections(in: .color))
            toolCategory(L10n.t("Detail"), sections: InspectorCatalog.sections(in: .detail))
        }
        return ScrollView {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 0) { first }.frame(minWidth: 280)
                    VStack(alignment: .leading, spacing: 0) { second }.frame(minWidth: 280)
                }
                VStack(alignment: .leading, spacing: 0) {
                    first
                    second
                }
            }
            .panelContentInsets()
            .padding(.bottom, 16)
        }
    }

    private static let toolColumns = [GridItem(.adaptive(minimum: 280), spacing: 24, alignment: .top)]

    private var adjustedBrowser: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Self.toolColumns, alignment: .leading, spacing: 0) {
                    let sections = navigation.adjustedSections(in: editor.adjustments)
                    if sections.isEmpty {
                        Text(L10n.t("Not Adjusted"))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    } else {
                        let usesMasks = InspectorGroupSummary.usesMasks(in: editor.adjustments)
                        ForEach(sections) { section in
                            toolRow(section, showsMaskSummary: section.id == .local && usesMasks)
                                .id(section.id)
                        }
                    }
                }
                .panelContentInsets()
                .padding(.bottom, 16)
            }
            .task(id: adjustedSummaryFocusRequestID) {
                guard let requestID = adjustedSummaryFocusRequestID else { return }
                defer {
                    if adjustedSummaryFocusRequestID == requestID {
                        adjustedSummaryFocusRequestID = nil
                    }
                }
                // Resolve the scroll anchor after the Adjusted list has mounted.
                await Task.yield()
                guard !Task.isCancelled, requestID == adjustedSummaryFocusRequestID,
                      InspectorGroupSummary.usesMasks(in: editor.adjustments) else { return }
                proxy.scrollTo(InspectorSectionID.local, anchor: .top)
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, requestID == adjustedSummaryFocusRequestID,
                      UIAccessibility.isVoiceOverRunning,
                      InspectorGroupSummary.usesMasks(in: editor.adjustments) else { return }
                isAdjustedMaskSummaryFocused = true
            }
        }
    }

    @ViewBuilder
    private func toolCategory(
        _ title: String,
        sections: [InspectorSectionDescriptor]
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .panelTitle(.group)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            toolResults(sections)
        }
        .padding(.bottom, InspectorHierarchyMetrics.touchGroupGap)
    }

    @ViewBuilder
    private func toolResults(_ sections: [InspectorSectionDescriptor]) -> some View {
        if sections.isEmpty {
            Text(L10n.t("No matching tools"))
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            ForEach(sections) { section in
                toolRow(section)
            }
        }
    }

    private func toolRow(
        _ section: InspectorSectionDescriptor,
        showsMaskSummary: Bool = false
    ) -> some View {
        let sectionButton = Button {
            selectSection(section.id, fromMaskSummary: showsMaskSummary)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t(section.titleKey))
                    .font(.callout)
                if showsMaskSummary {
                    Text(L10n.t("Uses Masks"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ipad-inspector-tool-\(section.id.rawValue)")

        return HStack(spacing: 8) {
            if showsMaskSummary {
                sectionButton.accessibilityFocused($isAdjustedMaskSummaryFocused)
            } else {
                sectionButton
            }

            PadFavoriteButton(sectionID: section.id, navigation: navigation)
                .buttonStyle(.plain)
                .padding(.trailing, -12)
        }
        .frame(minHeight: 44)
    }

    private func selectSection(_ sectionID: InspectorSectionID, fromMaskSummary: Bool = false) {
        if fromMaskSummary {
            isLocalHeaderFocused = false
        }
        adjustedSummaryFocusRequestID = nil
        expandedSections.insert(sectionID)
        navigation.select(sectionID)
        navigation.clearSearch()
        inspector.selectSection(sectionID)
        maskSummarySelectionID = fromMaskSummary ? inspector.sectionSelectionRequest?.id : nil
    }

    private var searchResultsList: some View {
        ScrollView {
            Group {
                if navigation.searchResults.isEmpty {
                    toolResults([]).frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: Self.toolColumns, alignment: .leading, spacing: 0) {
                        toolResults(navigation.searchResults)
                    }
                }
            }
            .panelContentInsets()
            .padding(.vertical, 8)
        }
    }

    private func selectPage(_ newPage: PadPanelPage) {
        if newPage == .tools, inspector.showsOnlyAdjustedTools, page == .local,
           let maskSummarySelectionID, maskSummarySelectionID == inspector.sectionSelectionRequest?.id,
           UIAccessibility.isVoiceOverRunning {
            isAdjustedMaskSummaryFocused = false
            adjustedSummaryFocusRequestID = maskSummarySelectionID
        } else {
            adjustedSummaryFocusRequestID = nil
        }
        maskSummarySelectionID = nil
        navigation.clearSearch()
        inspector.selectPage(newPage)
    }

    // MARK: Adjust domain

    private var adjustPanel: some View {
        sectionScrollView { adjustContent }
    }

    private var adjustSubmodePicker: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                submodeMenu
            } else {
                ViewThatFits(in: .horizontal) {
                    submodePicker
                    submodeMenu
                }
            }
        }
        .accessibilityLabel(Text(L10n.t("Adjust submode")))
        .padding(.horizontal, InspectorHierarchyMetrics.touchTitleInset)
        .padding(.bottom, 4)
    }

    private var submodePicker: some View {
        submodeChoices.pickerStyle(.segmented).frame(minHeight: 44)
    }

    private var submodeMenu: some View {
        submodeChoices.pickerStyle(.menu).frame(minHeight: 44, alignment: .leading)
    }

    private var submodeChoices: some View {
        Picker(L10n.t("Adjustments"), selection: Binding(
            get: { inspector.adjustSubmode },
            set: { selectPage(PadPanelPage(domain: .adjust, submode: $0)) }
        )) {
            ForEach(PadAdjustSubmode.allCases, id: \.self) { page in
                Text(L10n.t(PadPanelPage(domain: .adjust, submode: page).titleKey)).tag(page)
            }
        }
    }

    /// P2 (`2026-09-10-shared-professional-inspector-catalog.md` §2): field
    /// vocabulary for every submode comes from `InspectorCatalog`, the same
    /// declaration point Mac's `InspectorView` reads. The `.color` case now
    /// also mounts the White Balance panel -- previously
    /// `PadAdjustSubmodeKinds.color` declared `basic.temperature`/
    /// `basic.tint` in its vocabulary but no panel ever rendered them; this
    /// closes that gap and brings iPad to parity with Mac's `.color`
    /// `DisclosureGroup` (White Balance + HSL together).
    @ViewBuilder
    private var adjustContent: some View {
        switch inspector.adjustSubmode {
        case .light:
            level1Section(.basic, titleKey: "Basic") {
                if showsFirstEdit { FirstEditAngleNotice(editor: editor) }
                RenderingProfilePanel(editor: editor)
                BasicAdjustmentPanel(editor: editor, kinds: InspectorCatalog.section(.basic).adjustmentKinds)
            }
            level1Section(.presence, titleKey: "Presence") {
                PresenceAdjustmentPanel(editor: editor)
            }
            level1Section(.curve, titleKey: "Curve") {
                CurveAdjustmentPanel(editor: editor)
            }
        case .color:
            level1Section(.whiteBalance, titleKey: "White Balance") {
                eyedropperButton
                BasicAdjustmentPanel(editor: editor, kinds: InspectorCatalog.section(.whiteBalance).adjustmentKinds)
            }
            VStack(alignment: .leading, spacing: 0) { ColorAdjustmentPanel(editor: editor) }
                .id(InspectorSectionID.hsl)
            level1Section(.colorGrading, titleKey: "Color Grading") {
                ColorGradingAdjustmentPanel(editor: editor)
            }
        case .detail:
            VStack(alignment: .leading, spacing: 0) { DetailAdjustmentPanel(editor: editor) }
                .id(InspectorSectionID.detail)
            level1Section(.effects, titleKey: "Effects") {
                EffectsAdjustmentPanel(editor: editor)
            }
        }
    }

    private var eyedropperButton: some View {
        let isActive = editor.toolMode == .whiteBalance
        return Button {
            if isActive {
                editor.cancelEyedropperPreview()
                editor.setToolMode(.adjust)
            } else {
                editor.setToolMode(.whiteBalance)
            }
        } label: {
            Label(L10n.t(isActive ? "Cancel Eyedropper" : "White Balance Eyedropper"),
                  systemImage: isActive ? "xmark" : "eyedropper")
        }
        .buttonStyle(PanelButtonStyle(isProminent: isActive))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .disabled(editor.photo == nil || (!isActive && editor.whiteBalanceCapability != .valid))
    }

    // MARK: Info domain

    private static func details(of photo: PhotoAsset, named libraryPhoto: PhotoAsset?) -> PhotoAsset {
        guard var details = libraryPhoto, details.id == photo.id else { return photo }
        details.metadata = photo.metadata
        return details
    }

    @ViewBuilder
    private var infoPanel: some View {
        let libraryPhotoID = batchCoordinator.sourcePhotoID
        let libraryPhoto = batchCoordinator.libraryPhoto(libraryPhotoID)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                EditorRenderObservedContent(renderState: editor.renderState) {
                    PadHistogramBlock(
                        histogram: editor.histogram, vectorscope: editor.vectorscope, isExpanded: $infoSections.histogram
                    )
                }
                if let photo = editor.photo {
                    // The open file knows more about the photo, such as its
                    // focal length and its real size, than the library does.
                    let details = Self.details(of: photo, named: libraryPhoto)
                    PadMetadataBlock(
                        snapshot: EditorMetadataSnapshot(photo: details),
                        photo: libraryPhoto,
                        batchCoordinator: batchCoordinator,
                        sections: $infoSections
                    )
                    .id(libraryPhotoID ?? photo.id)
                    SnapshotsPanel(editor: editor, showsProfessionalPreview: $infoSections.professionalPreview)
                    EditorRenderObservedContent(renderState: editor.renderState) {
                        RawRenderDiagnosticsPanel(
                            recipe: editor.latestRawRenderRecipe, isExpanded: $infoSections.renderDiagnostics
                        )
                    }
                } else {
                    Text(L10n.t("Photo not yet loaded."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding()
                }
            }
            .panelContentInsets()
            .padding(.bottom, 16)
        }
        .task(id: library.photos.contains { $0.id == libraryPhotoID } ? nil : libraryPhotoID) {
            await batchCoordinator.loadUnlistedPhoto(libraryPhotoID)
        }
    }
}

// MARK: - Page actions

/// Favorite, pin and reset for the page on screen: in the search row of the
/// landscape panel, and in the header of the portrait panel. All three are
/// driven by the shared `InspectorCatalog`/`InspectorNavigationModel`.
struct PadPanelActions: View {
    let page: PadPanelPage
    @ObservedObject var inspector: PadInspectorCoordinator
    @ObservedObject var navigation: InspectorNavigationModel
    @ObservedObject var editor: EditorSession

    /// Presets and Info are not part of the shared catalog, so there is
    /// nothing to favorite, pin or reset on their pages.
    static func isAvailable(on page: PadPanelPage) -> Bool {
        switch page {
        case .light, .color, .detail, .geometry, .local: return true
        case .tools, .firstEdit, .preset, .info: return false
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if let sectionID = currentSectionID {
                PadFavoriteButton(sectionID: sectionID, navigation: navigation)
            }
            InspectorPinButton(navigation: navigation, metrics: .touch)
            if let domain = page.domain { resetMenu(for: domain) }
        }
    }

    // A menu, so that the button names what it clears before it does.
    private func resetMenu(for domain: PadInspectorDomain) -> some View {
        Menu {
            Button(role: .destructive) {
                if domain == .adjust {
                    editor.resetInspectorPage(inspector.adjustSubmode)
                } else {
                    editor.resetInspectorDomain(domain)
                }
            } label: {
                Label(resetTitle(for: domain), systemImage: "arrow.counterclockwise")
            }
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(
            domain == .adjust
                ? !editor.canResetInspectorPage(inspector.adjustSubmode)
                : !editor.canResetInspectorDomain(domain)
        )
        .accessibilityLabel(Text(resetTitle(for: domain)))
    }

    private func resetTitle(for domain: PadInspectorDomain) -> String {
        switch domain {
        case .geometry: return L10n.t("Reset Geometry")
        case .local: return L10n.t("Reset Local Adjustments")
        default: return String(format: L10n.t("Reset the “%@” Page"), L10n.t(page.titleKey))
        }
    }

    /// The section that the star stands for: the one last opened on this page,
    /// or else its first one.
    private var currentSectionID: InspectorSectionID? {
        guard let domain = page.domain else { return nil }
        guard let submode = page.submode else { return InspectorCatalog.sections(in: domain).first?.id }
        let active = InspectorCatalog.section(navigation.activeSectionID)
        return active.domain == domain && active.submode == submode
            ? active.id
            : InspectorCatalog.sections(in: submode).first?.id
    }
}

struct PadFavoriteButton: View {
    let sectionID: InspectorSectionID
    @ObservedObject var navigation: InspectorNavigationModel

    var body: some View {
        let isFavorite = navigation.isFavorite(sectionID)
        Button {
            navigation.toggleFavorite(sectionID)
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? .yellow : .secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(InspectorFavoriteAction.title(isFavorite: isFavorite)))
        .accessibilityIdentifier("ipad-inspector-favorite-\(sectionID.rawValue)")
    }
}
