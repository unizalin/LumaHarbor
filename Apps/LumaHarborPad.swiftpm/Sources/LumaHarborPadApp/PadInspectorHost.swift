import AdjustmentUI
import EditorCore
import Localization
import PresetCore
import RawProcessingCore
import SwiftUI
import UIKit

/// Routes the inspector panel to the correct content for the active domain.
/// The Adjust and Preset domains are fully wired. Never holds a second copy
/// of `PhotoAdjustments`.
///
/// `showsDomainBar`: pass `true` for bottom-drawer / floating-panel
/// presentations where the vertical `PadToolRail` is absent.
struct PadInspectorHost: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var inspector: PadInspectorCoordinator
    @ObservedObject var navigation: InspectorNavigationModel
    @ObservedObject var editor: EditorSession
    @ObservedObject var presetLibrary: PadPresetLibrary
    @ObservedObject var library: PadLibraryModel
    @ObservedObject var batchCoordinator: PadBatchAdjustmentCoordinator
    let showsDomainBar: Bool
    private enum CompactEntry: Hashable {
        case tools
        case adjusted
        case domain(PadInspectorDomain)
    }

    private struct CompactEntryItem: Identifiable {
        let id: CompactEntry
        let labelKey: String
    }

    @State private var selectedEntry: CompactEntry = .tools
    @State private var lastConsumedSelectionRequestID: UUID?
    @State private var maskSummarySelectionID: UUID?
    @State private var adjustedSummaryFocusRequestID: UUID?
    @AccessibilityFocusState(for: .voiceOver) private var isLocalHeaderFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var isAdjustedMaskSummaryFocused: Bool
    // Adjustments starts with only Basic open. Dedicated Geometry and Local
    // pages are already inside their own first-level host, so they open with
    // their page content available on first visit rather than showing a
    // seemingly empty inspector until the user taps the title.
    @State private var expandedSections = InspectorSectionExpansionPolicy.initialExpanded
        .union([.geometry, .local])

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDomainBar {
                compactDomainBar
                Divider()
            }
            if displaysTools {
                toolsBrowser
            } else if displaysAdjusted {
                adjustedBrowser
            } else if showsCatalogNavigation {
                catalogToolbar
                Divider()
            } else {
                EmptyView()
            }
            if !displaysTools, !displaysAdjusted {
                if showsCatalogNavigation,
                   !navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    searchResultsList
                } else {
                    activeDomainContent
                }
            }
        }
        .onChange(of: editor.photo?.id) { _, _ in
            maskSummarySelectionID = nil
            adjustedSummaryFocusRequestID = nil
        }
        .onChange(of: inspector.activeDomain) { _, domain in
            if domain != .local {
                maskSummarySelectionID = nil
                adjustedSummaryFocusRequestID = nil
            }
            // A domain switch is an explicit navigation action. Do not leave
            // an old catalog query intercepting the newly selected page; the
            // Preset page owns its own search field and Info has none.
            if !displaysTools { navigation.clearSearch() }
        }
    }

    private var displayedEntry: CompactEntry {
        showsDomainBar ? selectedEntry : .domain(inspector.activeDomain)
    }

    private var displaysTools: Bool { displayedEntry == .tools }
    private var displaysAdjusted: Bool { displayedEntry == .adjusted }

    @ViewBuilder
    private var activeDomainContent: some View {
        switch inspector.activeDomain {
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

    private var geometryPanel: some View {
        sectionScrollView {
            domainSection(.geometry, titleKey: "Geometry") {
                GeometryAdjustmentPanel(editor: editor)
            }
            .padding()
        }
    }

    private var localPanel: some View {
        sectionScrollView {
            domainSection(.local, titleKey: "Local Adjustments") {
                LocalAdjustmentsPanel(editor: editor, showsBrushMaskPreview: true)
            }
            .padding()
        }
    }

    /// The shared catalog only describes editable adjustment domains. Presets
    /// and Info have their own page-specific controls and must not inherit a
    /// misleading "Search Adjustments" field or catalog result list.
    private var showsCatalogNavigation: Bool {
        switch inspector.activeDomain {
        case .adjust, .geometry, .local:
            return true
        case .preset, .info:
            return false
        }
    }

    /// Geometry and Local are dedicated domains on iPad, but their content
    /// still needs the same Level 1 hierarchy as an Adjustments page. Without
    /// this host the panels' Level 2 groups render at the page root, so their
    /// chevrons, titles, and 16pt inset lose the cross-platform relationship.
    @ViewBuilder
    private func domainSection<Content: View>(
        _ sectionID: InspectorSectionID,
        titleKey: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let summary = InspectorGroupSummary.summary(for: sectionID, in: editor.adjustments)
        InspectorLevel1DisclosureGroup(
            L10n.t(titleKey),
            summary: summary.localizedText,
            isExpanded: Binding(
                get: { expandedSections.contains(sectionID) },
                set: { isExpanded in
                    expandedSections = isExpanded
                        ? expandedSections.union([sectionID])
                        : expandedSections.subtracting([sectionID])
                }
            ),
            headerAccessibilityFocus: sectionID == .local ? $isLocalHeaderFocused : nil,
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
                content()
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
                          request.id == maskSummarySelectionID, selectedEntry == .domain(.local),
                          inspector.activeDomain == .local, UIAccessibility.isVoiceOverRunning else { return }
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
        if request.sectionID == .whiteBalance {
            expandedSections.insert(.hsl)
        } else {
            expandedSections.insert(request.sectionID)
        }
    }

    // MARK: - Shared catalog toolbar (search, favorite, pin, reset)

    /// P2: the same search/favorite/pin/reset affordances Mac's
    /// `InspectorView` exposes, all driven by the shared `InspectorCatalog`/
    /// `InspectorNavigationModel` -- no iPad-only reimplementation.
    /// `currentSectionID`/`currentResetDomain` are `nil` for the Preset and
    /// Info domains, which are not part of the field catalog: favorite/reset
    /// simply hide rather than show a control with nothing to act on.
    private var catalogToolbar: some View {
        Group {
            if showsDomainBar {
                HStack {
                    Spacer(minLength: 0)
                    catalogToolbarActions
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        catalogSearchField
                        Spacer(minLength: 4)
                        catalogToolbarActions
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        catalogSearchField
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack {
                            Spacer(minLength: 0)
                            catalogToolbarActions
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private var catalogSearchField: some View {
        HStack(spacing: 8) {
            EditorTextField(L10n.t("Search Adjustments"), text: $navigation.searchQuery,
                            systemImage: "magnifyingglass")
                .accessibilityIdentifier("ipad-inspector-search")
            if !navigation.searchQuery.isEmpty {
                Button {
                    navigation.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(L10n.t("Clear Search")))
            }
        }
        .frame(minHeight: 44)
    }

    // MARK: Tools and Adjusted browsers

    private var toolsBrowser: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                catalogSearchField
                if navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let favorites = InspectorCatalog.allSections.filter { navigation.isFavorite($0.id) }
                    if !favorites.isEmpty {
                        toolCategory(L10n.t("Favorites"), sections: favorites)
                    }
                    toolCategory(L10n.t("Tone"), sections: InspectorCatalog.sections(in: .light))
                    toolCategory(L10n.t("Color"), sections: InspectorCatalog.sections(in: .color))
                    toolCategory(L10n.t("Detail"), sections: InspectorCatalog.sections(in: .detail))
                    toolCategory(
                        L10n.t("Geometry"),
                        sections: InspectorCatalog.sections(in: .geometry)
                    )
                    toolCategory(L10n.t("Local Adjustments"), sections: InspectorCatalog.sections(in: .local))
                    compactToolEntry("Presets", symbol: "sparkles", entry: .domain(.preset))
                    compactToolEntry("Info", symbol: "info.circle", entry: .domain(.info))
                } else {
                    toolResults(navigation.searchResults)
                }
            }
            .padding()
        }
    }

    private var adjustedBrowser: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    let sections = navigation.adjustedSections(in: editor.adjustments)
                    if sections.isEmpty {
                        Text(L10n.t("Not Adjusted"))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                    } else {
                        let usesMasks = InspectorGroupSummary.usesMasks(in: editor.adjustments)
                        ForEach(sections) { section in
                            toolRow(section, showsMaskSummary: section.id == .local && usesMasks)
                                .id(section.id)
                        }
                    }
                }
                .padding()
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
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            toolResults(sections)
        }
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
            HStack(spacing: 10) {
                Image(systemName: section.symbol)
                    .font(.system(size: 19))
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t(section.titleKey))
                    if showsMaskSummary {
                        Text(L10n.t("Uses Masks"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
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

            Button {
                navigation.toggleFavorite(section.id)
            } label: {
                Image(systemName: navigation.isFavorite(section.id) ? "star.fill" : "star")
                    .foregroundStyle(navigation.isFavorite(section.id) ? .yellow : .secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(navigation.isFavorite(section.id)
                ? L10n.t("Remove from Favorites")
                : L10n.t("Add to Favorites")))
            .accessibilityIdentifier("ipad-inspector-favorite-\(section.id.rawValue)")
        }
        .frame(minHeight: 44)
    }

    private func compactToolEntry(
        _ titleKey: String,
        symbol: String,
        entry: CompactEntry
    ) -> some View {
        Button {
            selectEntry(entry)
        } label: {
            Label(L10n.t(titleKey), systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ipad-inspector-tool-\(titleKey.lowercased())")
    }

    private func selectSection(_ sectionID: InspectorSectionID, fromMaskSummary: Bool = false) {
        if fromMaskSummary {
            isLocalHeaderFocused = false
        }
        adjustedSummaryFocusRequestID = nil
        expandedSections.insert(sectionID == .whiteBalance ? .hsl : sectionID)
        selectedEntry = .domain(InspectorCatalog.section(sectionID).domain)
        navigation.select(sectionID)
        navigation.clearSearch()
        inspector.selectSection(sectionID)
        maskSummarySelectionID = fromMaskSummary ? inspector.sectionSelectionRequest?.id : nil
    }

    @ViewBuilder
    private var catalogToolbarActions: some View {
        if let sectionID = currentSectionID {
            Button {
                navigation.toggleFavorite(sectionID)
            } label: {
                Image(systemName: navigation.isFavorite(sectionID) ? "star.fill" : "star")
                    .foregroundStyle(navigation.isFavorite(sectionID) ? .yellow : .secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(navigation.isFavorite(sectionID) ? L10n.t("Remove from Favorites") : L10n.t("Add to Favorites")))
            .accessibilityIdentifier("ipad-inspector-favorite-\(sectionID.rawValue)")
        }
        Button {
            navigation.togglePin()
        } label: {
            Image(systemName: navigation.isPinned ? "pin.fill" : "pin")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(navigation.isPinned ? L10n.t("Unpin Section") : L10n.t("Pin Section")))
        .accessibilityAddTraits(navigation.isPinned ? .isSelected : [])
        if let domain = currentResetDomain {
            Button {
                editor.updateAdjustments { adjustments in
                    adjustments = InspectorCatalog.resetting(domain: domain, in: adjustments)
                }
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(editor.photo == nil || InspectorCatalog.isNeutral(domain: domain, in: editor.adjustments))
            .accessibilityLabel(Text(L10n.t("Reset")))
        }
    }

    /// A representative catalog section for the currently active
    /// domain/submode, used only for the favorite star (reset uses the whole
    /// domain, not one section). `nil` for Preset/Info, which the shared
    /// catalog does not cover.
    private var currentSectionID: InspectorSectionID? {
        let active = navigation.activeSectionID
        let activeDescriptor = InspectorCatalog.section(active)
        switch inspector.activeDomain {
        case .adjust:
            switch inspector.adjustSubmode {
            case .light:
                return activeDescriptor.domain == .adjust && activeDescriptor.submode == .light
                    ? active
                    : .basic
            case .color:
                return activeDescriptor.domain == .adjust && activeDescriptor.submode == .color
                    ? active
                    : .whiteBalance
            case .detail:
                return activeDescriptor.domain == .adjust && activeDescriptor.submode == .detail
                    ? active
                    : .detail
            }
        case .geometry: return active == .geometry ? active : .geometry
        case .local: return active == .local ? active : .local
        case .preset, .info: return nil
        }
    }

    private var currentResetDomain: PadInspectorDomain? {
        switch inspector.activeDomain {
        case .adjust, .geometry, .local: return inspector.activeDomain
        case .preset, .info: return nil
        }
    }

    private var searchResultsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                toolResults(navigation.searchResults)
            }
            .padding()
        }
    }

    // MARK: Compact domain bar

    private static let compactEntryItems: [CompactEntryItem] = [
        CompactEntryItem(id: .tools, labelKey: "Tools"),
        CompactEntryItem(id: .adjusted, labelKey: "Adjusted"),
    ]

    private var compactDomainBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                ForEach(Self.compactEntryItems) { item in
                    compactEntryButton(item)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            VStack(spacing: 4) {
                ForEach(Self.compactEntryItems) { item in
                    compactEntryButton(item)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func compactEntryButton(_ item: CompactEntryItem) -> some View {
        let isSelected = item.id == .tools ? displayedEntry != .adjusted : displayedEntry == item.id
        return Button {
            selectEntry(item.id)
        } label: {
            Text(L10n.t(item.labelKey))
                .font(.footnote.weight(isSelected ? .semibold : .regular))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .background(
            isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityIdentifier("ipad-inspector-entry-\(accessibilityID(for: item.id))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selectEntry(_ entry: CompactEntry) {
        if entry == .adjusted, displayedEntry == .domain(.local), inspector.activeDomain == .local,
           let maskSummarySelectionID, maskSummarySelectionID == inspector.sectionSelectionRequest?.id,
           UIAccessibility.isVoiceOverRunning {
            isAdjustedMaskSummaryFocused = false
            adjustedSummaryFocusRequestID = maskSummarySelectionID
        } else {
            adjustedSummaryFocusRequestID = nil
        }
        maskSummarySelectionID = nil
        selectedEntry = entry
        switch entry {
        case .tools, .adjusted:
            navigation.clearSearch()
        case .domain(let domain):
            inspector.selectDomain(domain)
            navigation.clearSearch()
        }
    }

    private func accessibilityID(for entry: CompactEntry) -> String {
        switch entry {
        case .tools: return "tools"
        case .adjusted: return "adjusted"
        case .domain(let domain): return "domain-\(domain.rawValue)"
        }
    }

    // MARK: Adjust domain

    @ViewBuilder
    private var adjustPanel: some View {
        if !showsDomainBar {
            adjustSubmodePicker
                .padding(.horizontal)
                .padding(.vertical, 8)
            Divider()
        }
        sectionScrollView {
            VStack(alignment: .leading, spacing: 16) {
                adjustContent
            }
            .padding()
        }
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
    }

    private var submodePicker: some View {
        Picker(L10n.t("Adjustments"), selection: Binding(
            get: { inspector.adjustSubmode },
            set: { inspector.selectAdjustSubmode($0) }
        )) {
            Text(L10n.t("Light")).tag(PadAdjustSubmode.light)
            Text(L10n.t("Color")).tag(PadAdjustSubmode.color)
            Text(L10n.t("Detail")).tag(PadAdjustSubmode.detail)
        }
        .pickerStyle(.segmented)
        .frame(minHeight: 44)
    }

    private var submodeMenu: some View {
        Picker(L10n.t("Adjustments"), selection: Binding(
            get: { inspector.adjustSubmode },
            set: { inspector.selectAdjustSubmode($0) }
        )) {
            Text(L10n.t("Light")).tag(PadAdjustSubmode.light)
            Text(L10n.t("Color")).tag(PadAdjustSubmode.color)
            Text(L10n.t("Detail")).tag(PadAdjustSubmode.detail)
        }
        .pickerStyle(.menu)
        .frame(minHeight: 44, alignment: .leading)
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
            adjustmentSection(.basic, titleKey: "Basic") {
                RenderingProfilePanel(editor: editor)
                BasicAdjustmentPanel(editor: editor, kinds: InspectorCatalog.section(.basic).adjustmentKinds)
            }
            adjustmentSection(.presence, titleKey: "Presence") {
                PresenceAdjustmentPanel(editor: editor)
            }
            adjustmentSection(.curve, titleKey: "Curve") {
                CurveAdjustmentPanel(editor: editor)
            }
        case .color:
            adjustmentSection(.hsl, titleKey: "Color", summarySections: [.whiteBalance, .hsl]) {
                Level2Section(L10n.t("White Balance")) {
                    let isEyedropperActive = editor.toolMode == .whiteBalance
                    let eyedropperTitle = L10n.t(isEyedropperActive
                        ? "Cancel Eyedropper" : "White Balance Eyedropper")
                    Button {
                        if isEyedropperActive {
                            editor.cancelEyedropperPreview()
                            editor.setToolMode(.adjust)
                        } else {
                            editor.setToolMode(.whiteBalance)
                        }
                    } label: {
                        if showsDomainBar && dynamicTypeSize.isAccessibilitySize {
                            Image(systemName: isEyedropperActive ? "xmark" : "eyedropper")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        } else {
                            Label(eyedropperTitle, systemImage: "eyedropper")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                    .accessibilityLabel(Text(eyedropperTitle))
                    .buttonStyle(.bordered)
                    .background(isEyedropperActive ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityAddTraits(isEyedropperActive ? .isSelected : [])
                    .disabled(editor.photo == nil || (!isEyedropperActive && editor.whiteBalanceCapability != .valid))
                    BasicAdjustmentPanel(editor: editor, kinds: InspectorCatalog.section(.whiteBalance).adjustmentKinds)
                }
                .id(InspectorSectionID.whiteBalance)
                ColorAdjustmentPanel(editor: editor)
            }
            adjustmentSection(.colorGrading, titleKey: "Color Grading") {
                ColorGradingAdjustmentPanel(editor: editor)
            }
        case .detail:
            adjustmentSection(.detail, titleKey: "Detail") {
                DetailAdjustmentPanel(editor: editor)
            }
            adjustmentSection(.effects, titleKey: "Effects") {
                EffectsAdjustmentPanel(editor: editor)
            }
        }
    }

    @ViewBuilder
    private func adjustmentSection<Content: View>(
        _ sectionID: InspectorSectionID,
        titleKey: String,
        summarySections: [InspectorSectionID]? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let ids = summarySections ?? [sectionID]
        let adjustedCount = ids.reduce(0) { partial, id in
            switch InspectorGroupSummary.summary(for: id, in: editor.adjustments) {
            case .notAdjusted:
                return partial
            case .adjusted(let count):
                return partial + count
            }
        }
        let summary: InspectorGroupSummary = adjustedCount == 0 ? .notAdjusted : .adjusted(count: adjustedCount)
        InspectorLevel1DisclosureGroup(
            L10n.t(titleKey),
            summary: summary.localizedText,
            isExpanded: Binding(
                get: { expandedSections.contains(sectionID) },
                set: { isExpanded in
                    expandedSections = isExpanded
                        ? expandedSections.union([sectionID])
                        : expandedSections.subtracting([sectionID])
                }
            ),
            content: content
        )
        .id(sectionID)
    }

    // MARK: Info domain

    @ViewBuilder
    private var infoPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PadEditorRenderObservedContent(renderState: editor.renderState) {
                    PadHistogramBlock(histogram: editor.histogram)
                }
                Divider()
                if let photo = editor.photo {
                    let curationPhoto = library.photos.first(where: { $0.id == photo.id }) ?? photo
                    PadEditorRenderObservedContent(renderState: editor.renderState) {
                        PadMetadataBlock(
                            snapshot: EditorMetadataSnapshot(photo: curationPhoto),
                            photo: curationPhoto,
                            batchCoordinator: batchCoordinator,
                            recipe: editor.latestRawRenderRecipe
                        )
                    }
                } else {
                    Text(L10n.t("Photo not yet loaded."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding()
                }
                Divider()
                PadEditorHistoryObservedContent(historyState: editor.historyState) {
                    PadSaveStateBlock(saveState: editor.saveState)
                }
                Divider()
                if editor.photo != nil {
                    SnapshotsPanel(editor: editor)
                }
            }
            .padding()
        }
    }

    // MARK: Unavailable placeholder

    private func unavailablePlaceholder(domain: String, symbol: String, note: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: symbol)
                .imageScale(.large)
                .foregroundStyle(.secondary)
            Text(domain)
                .font(.headline)
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(domain): \(note)"))
    }
}
