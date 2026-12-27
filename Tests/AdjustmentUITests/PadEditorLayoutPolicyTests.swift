import CoreGraphics
import EditorCore
import Foundation
import PhotoLibraryCore
import XCTest
@testable import AdjustmentUI

/// `PadEditorLayoutPolicy` is a pure function of width/height with no
/// SwiftUI dependency, so every case here is a plain value comparison —
/// no view hierarchy, no live device, no rotation simulation needed.
///
/// EditorSession undo invariants remain covered by the dedicated
/// `EditorSessionEditingTests` suite; this class owns only layout policy.
@MainActor
final class PadEditorLayoutPolicyTests: XCTestCase {
    // MARK: - The panel in portrait

    func testThePanelHasThreeHeightsAndLeavesRoomForThePhoto() {
        // 8.3, 11 and 13-inch iPads in portrait, below the toolbar.
        for size in [CGSize(width: 744, height: 1_040), CGSize(width: 834, height: 1_120), CGSize(width: 1_032, height: 1_290)] {
            let heights = PadPanelHeight.allCases.map { PadEditorLayoutPolicy.bottomPanelHeight($0, for: size) }
            XCTAssertEqual(heights, heights.sorted())
            XCTAssertEqual(Set(heights).count, 3)
            XCTAssertGreaterThanOrEqual(heights[0], PadEditorLayoutPolicy.bottomPanelMinimumHeight)
            XCTAssertLessThanOrEqual(heights[2], size.height * 0.64 + 0.001, "a third of the height stays with the photo")
        }
    }

    func testThePanelStaysUsefulAndInsideAShortWindow() {
        let gap = PadEditorLayoutPolicy.bottomPanelPhotoGap
        for height in [CGFloat(12), 220, 300, 312, 350, 500, 700] {
            let size = CGSize(width: 320, height: height)
            for step in PadPanelHeight.allCases {
                let panel = PadEditorLayoutPolicy.bottomPanelHeight(step, for: size)
                XCTAssertLessThanOrEqual(panel + gap, height, "the panel and the gap above it must fit above the keyboard")
                XCTAssertGreaterThanOrEqual(panel, min(height - gap, PadEditorLayoutPolicy.bottomPanelMinimumHeight))
            }
        }
        XCTAssertEqual(PadEditorLayoutPolicy.bottomPanelHeight(.low, for: .zero), 0)
    }

    func testThePanelFollowsTheFingerButNotPastItsHighestPoint() {
        let size = CGSize(width: 834, height: 1_120)
        func height(_ step: PadPanelHeight, _ translation: CGFloat) -> CGFloat {
            PadEditorLayoutPolicy.bottomPanelHeight(step, draggedBy: translation, for: size)
        }
        let medium = PadEditorLayoutPolicy.bottomPanelHeight(.medium, for: size)
        XCTAssertEqual(height(.medium, 0), medium)
        XCTAssertEqual(height(.medium, -50), medium + 50, accuracy: 0.001)
        XCTAssertEqual(height(.medium, 50), medium - 50, accuracy: 0.001)
        XCTAssertEqual(height(.medium, -2_000), PadEditorLayoutPolicy.bottomPanelHeight(.high, for: size))
        XCTAssertEqual(height(.low, 2_000), 0)
    }

    func testADragSettlesAtTheNearestHeight() {
        let size = CGSize(width: 834, height: 1_120)
        func settled(_ step: PadPanelHeight, _ translation: CGFloat, predicted: CGFloat? = nil) -> PadPanelHeight? {
            PadEditorLayoutPolicy.bottomPanelHeight(
                after: step, translation: translation, predictedTranslation: predicted ?? translation, for: size
            )
        }
        XCTAssertEqual(settled(.medium, 30), .medium)
        XCTAssertEqual(settled(.medium, -30), .medium)
        XCTAssertEqual(settled(.medium, -200), .high)
        XCTAssertEqual(settled(.medium, 200), .low)
        XCTAssertEqual(settled(.high, 440), .low)
        XCTAssertEqual(settled(.low, -2_000), .high)
        // A short, quick drag goes one step on.
        XCTAssertEqual(settled(.medium, -40, predicted: -240), .high)
        XCTAssertEqual(settled(.medium, 40, predicted: 240), .low)
    }

    func testOnlyADragBelowTheLowestHeightClosesThePanel() {
        let size = CGSize(width: 834, height: 1_120)
        func settled(_ step: PadPanelHeight, _ translation: CGFloat, predicted: CGFloat) -> PadPanelHeight? {
            PadEditorLayoutPolicy.bottomPanelHeight(
                after: step, translation: translation, predictedTranslation: predicted, for: size
            )
        }
        XCTAssertEqual(settled(.low, 59, predicted: 59), .low)
        XCTAssertNil(settled(.low, 61, predicted: 61))
        XCTAssertEqual(settled(.high, 150, predicted: 2_000), .low, "a quick drag alone must not close it")
        let highToLow = PadEditorLayoutPolicy.bottomPanelHeight(.high, for: size)
            - PadEditorLayoutPolicy.bottomPanelHeight(.low, for: size)
        XCTAssertNil(settled(.high, highToLow + 61, predicted: highToLow + 61))
    }

    func testADragKeepsTheChosenHeightWhereAShortWindowMakesThemEqual() {
        let short = CGSize(width: 834, height: 380)
        for step in PadPanelHeight.allCases {
            XCTAssertEqual(
                PadEditorLayoutPolicy.bottomPanelHeight(after: step, translation: 10, predictedTranslation: 10, for: short),
                step
            )
        }
    }

    func testTheHeightsCanBeChangedStepByStep() {
        XCTAssertEqual(PadPanelHeight.allCases.map(\.higher), [.medium, .high, .high])
        XCTAssertEqual(PadPanelHeight.allCases.map(\.lower), [.low, .low, .medium])
        XCTAssertEqual(Set(PadPanelHeight.allCases.map(\.titleKey)).count, 3)
    }

    func testThePanelIsAttachedToTheBottomAndTheHeightOutlastsPagesAndPhotos() throws {
        let source = try Self.padEditorViewSource()
        XCTAssertNil(PadWorkspaceState.initial.panelHeight)
        XCTAssertTrue(source.contains("chosenPanelHeight: $sceneWorkspaceState.panelHeight"))
        XCTAssertTrue(source.contains("VStack(spacing: 0) {\n                    PadEditorCanvasView("), "the panel must not cover the photo")
        XCTAssertTrue(source.contains("isInspectorMinimized ? 0 : PadEditorLayoutPolicy.bottomPanelPhotoGap"), "the lower crop handles need room")
        XCTAssertTrue(source.contains(".ignoresSafeArea(edges: .bottom)"), "no gap below the panel")
        XCTAssertFalse(source.contains("floatingPanelOffset"), "the panel must not be moved away from the bottom")
        XCTAssertTrue(source.contains("coordinateSpace: .global"), "the title moves with the finger")
        XCTAssertTrue(source.contains("private var panelHeight: PadPanelHeight { heightRule.shown }"))
        XCTAssertTrue(source.contains("chosenPanelHeight = heightRule.chosen(asking: height)"))
        XCTAssertEqual(source.components(separatedBy: "chosenPanelHeight = ").count - 1, 1, "only the rule may change the chosen height")
        XCTAssertTrue(source.contains("isCropping: isCropping,\n            isReviewingSuggestions: isReviewingFirstEdit,\n            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize"))
        XCTAssertTrue(source.contains("UIAccessibility.isReduceMotionEnabled ? nil : .snappy"), "no animation with Reduce Motion")
    }

    // MARK: - Landscape / portrait (spec examples)

    func testLandscapeUsesDock() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 1180, height: 820), .trailingDock)
    }

    func testPortraitUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 820, height: 1180), .bottomDrawer)
    }

    func testCompactInspectorUsesOneCustomScrollableSurfaceInsteadOfASystemSheet() throws {
        let source = try Self.padEditorViewSource()
        XCTAssertFalse(source.contains(".sheet(isPresented: $isDrawerPresented"))
        XCTAssertFalse(source.contains(".presentationDetents"))
        XCTAssertTrue(source.contains("PadEditorInspectorContainer"))
        XCTAssertTrue(source.contains("PadEditorLayoutPolicy.bottomPanelHeight(panelHeight, draggedBy: dragTranslation, for: availableSize)"))
        XCTAssertTrue(source.contains("ScrollView"), "the compact Inspector must scroll inside its bounded panel")
    }

    func testDockAndBottomPanelShareOneContentComposition() throws {
        let source = try Self.padEditorViewSource()
        XCTAssertTrue(source.contains("private var inspectorPanelHeader: some View"))
        XCTAssertTrue(source.contains("private func inspectorPanelContent(showsDomainBar: Bool)"))
        XCTAssertTrue(source.contains("presentation: .trailingDock") && source.contains("presentation: .bottomDrawer"))
        XCTAssertGreaterThanOrEqual(
            source.components(separatedBy: "inspectorPanelContent").count - 1,
            2,
            "the trailing dock and the bottom panel must render one shared Inspector surface"
        )
        XCTAssertEqual(
            source.components(separatedBy: "PadInspectorHost(").count - 1,
            1,
            "the host should be composed once, inside inspectorPanelContent"
        )
    }

    func testCompactInspectorIsResizedByItsHeader() throws {
        let source = try Self.padEditorViewSource()
        XCTAssertFalse(source.contains("isDrawerDismissedByUser"))
        XCTAssertFalse(source.contains("moveDrawerToFocus(with:"))
        XCTAssertTrue(source.contains(".gesture(panelDrag, including: presentation == .bottomDrawer ? .all : .subviews)"))
        XCTAssertTrue(source.contains("DragGesture(minimumDistance: 8, coordinateSpace: .global)"))
        XCTAssertTrue(source.contains(#"L10n.t("Panel Size")"#), "the height must have a name for VoiceOver")
        XCTAssertTrue(source.contains(".accessibilityAdjustableAction"), "the height must not need a drag")
        XCTAssertEqual(source.components(separatedBy: "headerGap\n                    pageActions").count + source.components(separatedBy: "headerGap\n            pageActions").count - 2, 2, "VoiceOver changes the height beside the buttons, not on top of them")
        XCTAssertTrue(source.contains(".padding(.top, presentation == .bottomDrawer && dynamicTypeSize.isAccessibilitySize ? 10 : 0)"), "the largest texts must not run into the grabber")
        XCTAssertTrue(source.contains(".frame(height: 44)\n                .contentShape(.accessibility, Rectangle())"), "VoiceOver must find it by touch")
        XCTAssertFalse(source.contains(".interactiveDismissDisabled(true)"))
    }

    func testCompactDomainBarKeepsInactiveLabelsReadable() throws {
        let source = try Self.padToolRailSource()

        XCTAssertTrue(source.contains("Text(L10n.t(item.labelKey))"))
        XCTAssertTrue(source.contains(".foregroundStyle(.primary)"))
        XCTAssertTrue(source.contains(".strokeBorder(Color.accentColor)"))
        XCTAssertTrue(source.contains("isSelected ? .semibold : .regular"))
        XCTAssertTrue(
            source.contains(".fixedSize(horizontal: true, vertical: false)\n            .frame(maxWidth: .infinity)"),
            "large names must not run into each other"
        )
    }

    func testInspectorHeaderOffersAnExplicitMinimizeAction() throws {
        let source = try Self.padEditorViewSource()

        XCTAssertTrue(source.contains("inspectorMinimizeButton"))
        XCTAssertTrue(source.contains("xmark.circle.fill"))
        XCTAssertTrue(source.contains("Hide Inspector"))
    }

    func testPortraitInspectorCanBeDismissedWithADownwardHeaderSwipe() throws {
        let source = try Self.padEditorViewSource()

        XCTAssertTrue(source.contains("if let height { choosePanelHeight(height) } else { onMinimize() }"))
    }

    func testInspectorHasOneMinimizableSurfaceWithAVisibleRestoreTile() throws {
        let source = try Self.padEditorViewSource()

        XCTAssertTrue(source.contains("isInspectorMinimized"))
        XCTAssertTrue(source.contains("minimizeInspector()"))
        XCTAssertTrue(source.contains("restoreInspector()"))
        XCTAssertTrue(source.contains("private var restoreTile: some View"))
        XCTAssertTrue(source.contains(#"L10n.t("Minimize Inspector")"#))
        XCTAssertTrue(source.contains(#"L10n.t("Show Inspector")"#))
        XCTAssertTrue(
            source.contains(".frame(minWidth: 44, minHeight: 44)"),
            "the minimized Inspector entry must remain a reachable 44pt control"
        )
        XCTAssertFalse(source.contains("inspectorVisibilityToggle"), "minimize should live on the panel; do not add a second toolbar switch")
    }

    func testAdjustmentToolbarEntryReopensTheSingleInspectorPopup() throws {
        let source = try Self.padEditorViewSource()

        XCTAssertTrue(source.contains("private func presentInspectorFromToolbar()"))
        XCTAssertFalse(source.contains("presentBottomDrawer()"))
        XCTAssertTrue(source.contains(#"Label(L10n.t("Adjustments"), systemImage: "slider.horizontal.3")"#))
        XCTAssertTrue(source.contains(#".accessibilityHint(Text(L10n.t("Show Inspector")))"#))
        let toolbarStart = try XCTUnwrap(source.range(of: "private func presentInspectorFromToolbar()"))
        let toolbarEnd = try XCTUnwrap(source.range(of: "private var showsFirstEdit"))
        let toolbarBody = source[toolbarStart.lowerBound..<toolbarEnd.lowerBound]
        XCTAssertFalse(toolbarBody.contains("panelHeight"), "the entry point must not resize a visible Inspector")
    }

    func testAdjustmentEntryDoesNotExposeACompetingFocusToggle() throws {
        let source = try Self.padEditorViewSource()

        XCTAssertFalse(source.contains("workspaceModeToggle"), "there is no separate Focus mode")
        XCTAssertTrue(source.contains(".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)"), "the minimized restore tile must remain reachable")
        XCTAssertFalse(source.contains("focusLayout(for:"), "the compact Inspector must not have a separate Focus-mode rendering path")
    }

    // MARK: - Adaptive workspace width profiles

    func testWidthProfilesUseAvailableWidthNotDeviceOrientation() {
        XCTAssertEqual(PadWorkspaceLayoutPolicy.profile(forWidth: 699.5), .compact)
        XCTAssertEqual(PadWorkspaceLayoutPolicy.profile(forWidth: 700), .standard)
        XCTAssertEqual(PadWorkspaceLayoutPolicy.profile(forWidth: 1_099.5), .standard)
        XCTAssertEqual(PadWorkspaceLayoutPolicy.profile(forWidth: 1_100), .expanded)
        XCTAssertEqual(PadWorkspaceLayoutPolicy.profile(forWidth: 1_359.5), .expanded)
        XCTAssertEqual(PadWorkspaceLayoutPolicy.profile(forWidth: 1_360), .wide)
    }

    func testAdaptiveWorkspaceLayoutKeepsPrimaryContentAsWidthShrinks() {
        let compact = PadWorkspaceLayoutPolicy.layout(forWidth: 600)
        XCTAssertEqual(compact.librarySidebar, .overlay)
        XCTAssertEqual(compact.editorInspector, .bottomDrawer)
        XCTAssertFalse(compact.showsFilmstrip)

        let standard = PadWorkspaceLayoutPolicy.layout(forWidth: 900)
        XCTAssertEqual(standard.librarySidebar, .overlay)
        XCTAssertEqual(standard.editorInspector, .bottomDrawer)
        XCTAssertFalse(standard.showsFilmstrip)

        let expanded = PadWorkspaceLayoutPolicy.layout(forWidth: 1_180)
        XCTAssertEqual(expanded.librarySidebar, .persistent)
        XCTAssertEqual(expanded.editorInspector, .trailingDock)
        XCTAssertTrue(expanded.showsFilmstrip)

        let wide = PadWorkspaceLayoutPolicy.layout(forWidth: 1_400)
        XCTAssertEqual(wide.librarySidebar, .persistent)
        XCTAssertTrue(wide.showsFilmstrip)
    }

    func testNegativeAndZeroWidthsStayCompact() {
        XCTAssertEqual(PadWorkspaceLayoutPolicy.profile(forWidth: -1), .compact)
        XCTAssertEqual(PadWorkspaceLayoutPolicy.profile(forWidth: 0), .compact)
    }

    func testWorkspaceStateContainsOnlyPresentationPreferences() {
        let state = PadWorkspaceState(
            isSidebarVisible: false,
            isFilmstripVisible: true
        )

        XCTAssertFalse(state.isSidebarVisible)
        XCTAssertTrue(state.isFilmstripVisible)
        XCTAssertTrue(PadWorkspaceState.initial.isSidebarVisible)
    }

    // MARK: - The 1,100pt width boundary, in landscape

    func testWidthExactly1100InLandscapeUsesDock() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 1_100, height: 700), .trailingDock)
    }

    func testWidthOf1099InLandscapeUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 1_099, height: 700), .bottomDrawer)
    }

    /// Same boundary, expressed as fractional points around 1,100 — `>=`
    /// must not be silently rounding or truncating.
    func testWidthJustBelow1100InLandscapeUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 1_099.5, height: 700), .bottomDrawer)
    }

    func testWidthJustAbove1100InLandscapeUsesDock() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 1_100.5, height: 700), .trailingDock)
    }

    // MARK: - Responsive trailing-dock sizing

    func testLandscapeDockUsesRemainingWidthWithoutStarvingTheCanvas() {
        let plan = PadEditorLayoutPolicy.plan(for: CGSize(width: 1_100, height: 700))

        XCTAssertEqual(plan.presentation, .trailingDock)
        let expectedInspectorWidth = 1_100
            - PadEditorLayoutPolicy.toolRailWidth
            - PadEditorLayoutPolicy.layoutSeparators
            - PadEditorLayoutPolicy.minimumCanvasWidth
        XCTAssertEqual(plan.inspectorWidth ?? .nan, expectedInspectorWidth, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(plan.inspectorWidth ?? 0, PadEditorLayoutPolicy.minimumInspectorWidth)
        XCTAssertEqual(
            (plan.inspectorWidth ?? 0) + PadEditorLayoutPolicy.toolRailWidth + PadEditorLayoutPolicy.minimumCanvasWidth + PadEditorLayoutPolicy.layoutSeparators,
            1_100,
            accuracy: 0.01
        )
    }

    func testWideLandscapeDockCapsInspectorAndLeavesCanvasRoom() {
        let plan = PadEditorLayoutPolicy.plan(for: CGSize(width: 1_180, height: 820))

        XCTAssertEqual(plan.presentation, .trailingDock)
        XCTAssertEqual(plan.inspectorWidth ?? .nan, PadEditorLayoutPolicy.maximumInspectorWidth, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(plan.canvasWidth ?? 0, PadEditorLayoutPolicy.minimumCanvasWidth)
    }

    func testNarrowLandscapeFallsBackBeforeDockWouldClipCanvas() {
        let plan = PadEditorLayoutPolicy.plan(for: CGSize(width: 1_099, height: 700))

        XCTAssertEqual(plan.presentation, .bottomDrawer)
        XCTAssertNil(plan.inspectorWidth)
        XCTAssertNil(plan.canvasWidth)
    }

    // MARK: - Square

    func testSquareBelowTheExpandedWidthThresholdUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 1_024, height: 1_024), .bottomDrawer)
    }

    func testSquareBelowTheWidthThresholdUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 800, height: 800), .bottomDrawer)
    }

    // MARK: - iPad Split View sizes
    //
    // Split View gives an app a slice of the full screen width while the
    // full screen height is untouched -- these are the realistic sizes
    // `PadEditorView` actually has to cope with, not just idealized full-
    // screen landscape/portrait.

    /// A 1/3-width Split View pane on an 11" iPad in landscape: narrow
    /// and taller than it is wide, even though the *device* is in
    /// landscape orientation -- the policy only ever sees the view's own
    /// available size, never device orientation directly.
    func testNarrowSplitViewPaneUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 320, height: 834), .bottomDrawer)
    }

    /// A 2/3-width Split View pane, wide enough to be landscape-shaped
    /// but still under the 1,100pt dock threshold.
    func testModeratelyWideSplitViewPaneBelowThresholdUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 750, height: 700), .bottomDrawer)
    }

    /// A 2/3-width Split View pane on a 13" iPad, still under the expanded
    /// width threshold while sharing the screen with another app.
    func testWideSplitViewPaneBelowExpandedThresholdUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 950, height: 700), .bottomDrawer)
    }

    // MARK: - Degenerate sizes

    func testZeroSizeDoesNotCrashAndUsesBottomDrawer() {
        XCTAssertEqual(PadEditorLayoutPolicy.presentation(forWidth: 0, height: 0), .bottomDrawer)
    }

    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // PadEditorLayoutPolicyTests.swift
            .deletingLastPathComponent() // AdjustmentUITests
            .deletingLastPathComponent() // Tests
    }()

    private static func padEditorViewSource() throws -> String {
        let directory = repositoryRootURL
            .appendingPathComponent("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp", isDirectory: true)
        return try [
            "PadEditorView.swift",
            "PadEditorToolbar.swift",
            "PadEditorCanvasView.swift",
            "PadEditorInspectorContainer.swift",
            "PadInspectorHost.swift"
        ].map { filename in
            try String(contentsOf: directory.appendingPathComponent(filename), encoding: .utf8)
        }.joined(separator: "\n")
    }

    private static func padToolRailSource() throws -> String {
        try String(
            contentsOf: repositoryRootURL
                .appendingPathComponent("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadToolRail.swift"),
            encoding: .utf8
        )
    }

    // MARK: - PadDocumentScopedWorkspacePolicy (Codex round-2 review)

    func testStateResetsToInitialWhenTheOpenDocumentChanges() {
        let dirty = PadDocumentScopedWorkspaceState(
            canvasViewport: PadCanvasViewport(scale: 3.5, offset: CGSize(width: 80, height: -25))
        )
        let idA = UUID()
        let idB = UUID()
        let result = PadDocumentScopedWorkspacePolicy.resettingIfNeeded(dirty, previousDocumentID: idA, currentDocumentID: idB)
        XCTAssertEqual(result, .initial)
    }

    func testStateIsUntouchedOnTheVeryFirstOpen() {
        let alreadyInitial = PadDocumentScopedWorkspaceState.initial
        let id = UUID()
        let result = PadDocumentScopedWorkspacePolicy.resettingIfNeeded(alreadyInitial, previousDocumentID: nil, currentDocumentID: id)
        XCTAssertEqual(result, alreadyInitial)
    }

    func testStateIsUntouchedWhenClosingToNoDocument() {
        let dirty = PadDocumentScopedWorkspaceState(
            canvasViewport: PadCanvasViewport(scale: 2, offset: CGSize(width: 20, height: -15))
        )
        let id = UUID()
        let result = PadDocumentScopedWorkspacePolicy.resettingIfNeeded(dirty, previousDocumentID: id, currentDocumentID: nil)
        XCTAssertEqual(result, dirty, "closing tears the view down on its own -- this policy must not also reset state that's about to be discarded anyway")
    }

    func testStateIsUntouchedWhenTheDocumentIDIsUnchanged() {
        let dirty = PadDocumentScopedWorkspaceState(
            canvasViewport: PadCanvasViewport(scale: 2.2, offset: CGSize(width: 30, height: 15))
        )
        let id = UUID()
        let result = PadDocumentScopedWorkspacePolicy.resettingIfNeeded(dirty, previousDocumentID: id, currentDocumentID: id)
        XCTAssertEqual(result, dirty)
    }
}
