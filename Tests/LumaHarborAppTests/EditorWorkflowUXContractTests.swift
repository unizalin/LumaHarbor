import AppKit
import EditorCore
import Foundation
import PresetCore
import RawProcessingCore
import XCTest
@testable import LumaHarborApp
@testable import PhotoLibraryCore

final class EditorWorkflowUXContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private static func loadSource(_ relativePath: String) throws -> String {
        try String(
            contentsOf: repositoryRootURL.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    func testInspectorHasSeparateAdjustmentPresetAndInfoTabs() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/InspectorView.swift")

        XCTAssertTrue(source.contains("enum InspectorTab"))
        XCTAssertTrue(source.contains("ForEach(InspectorTab.visible(showsFirstEdit: showsFirstEdit))"))
        XCTAssertTrue(source.contains("PresetBrowserView()"))
        XCTAssertTrue(source.contains("MetadataPanel"))
        XCTAssertTrue(source.contains("adjustmentContent"))
    }

    func testMacInspectorSeparatesWhiteBalanceFromTheBasicTonePanel() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/InspectorView.swift")

        XCTAssertTrue(source.contains("kinds: MacBasicAdjustmentPanel.toneKinds"))
        XCTAssertTrue(source.contains("kinds: MacBasicAdjustmentPanel.whiteBalanceKinds"))
    }

    func testMacLibraryExposesSearchSortDensityAndSelectionMode() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/LibraryGridView.swift")

        XCTAssertTrue(source.contains("searchable"))
        XCTAssertTrue(source.contains("PhotoSort"))
        XCTAssertTrue(source.contains("gridDensity"))
        XCTAssertTrue(source.contains("isSelecting"))
        XCTAssertTrue(source.contains("selectedPhotoIDs.count"))
    }

    func testMacLibraryGridScrollsToTheReturnAnchorOnce() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/LibraryGridView.swift")

        XCTAssertTrue(source.contains("ScrollViewReader { proxy in"))
        XCTAssertTrue(source.contains(".onChange(of: model.pendingScrollAnchor, initial: true)"))
        // The photo can be inside a closed burst, which has one cell for all.
        XCTAssertTrue(source.contains("model.burstGrouping.tileID(showing: anchor)"))
        XCTAssertTrue(source.contains("proxy.scrollTo(tile, anchor: .center)"))
        XCTAssertTrue(source.contains("model.acknowledgeScrollToAnchor()"))
    }

    func testMacLibraryExposesCurationFiltersAndCellBadges() throws {
        let grid = try Self.loadSource("Sources/LumaHarborApp/Views/LibraryGridView.swift")
        let cell = try Self.loadSource("Sources/LumaHarborApp/Views/ThumbnailView.swift")

        XCTAssertTrue(grid.contains("line.3.horizontal.decrease.circle"))
        XCTAssertTrue(grid.contains("ratingFilter"))
        XCTAssertTrue(grid.contains("flagFilter"))
        XCTAssertTrue(cell.contains("photo.rating"))
        XCTAssertTrue(cell.contains("photo.flag"))
    }

    func testMacLibraryExposesAdvancedCatalogFiltersAndKeywordEditing() throws {
        let grid = try Self.loadSource("Sources/LumaHarborApp/Views/LibraryGridView.swift")
        let sheets = try Self.loadSource("Sources/LumaHarborApp/Views/LibraryFilterSheets.swift")
        let model = try Self.loadSource("Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift")

        XCTAssertTrue(grid.contains("LibraryFilterSheet"))
        XCTAssertTrue(grid.contains("PhotoKeywordEditorSheet"))
        XCTAssertTrue(grid.contains("Edit Keywords"))
        XCTAssertTrue(sheets.contains("formatFilter"))
        XCTAssertTrue(sheets.contains("captureDateStartFilter"))
        XCTAssertTrue(sheets.contains("parseKeywords"))
        XCTAssertTrue(model.contains("setKeywordsForPhoto"))
    }

    func testMacLibraryOffersKeyboardSelectionCommands() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/LumaHarborCommands.swift")

        XCTAssertTrue(source.contains("model.selectAllVisible()"))
        XCTAssertTrue(source.contains("keyboardShortcut(\"a\", modifiers: .command)"))
        XCTAssertFalse(
            source.contains(".disabled(model.visiblePhotos.isEmpty)"),
            "Select All must stay enabled so SwiftUI never caches a stale disabled state across focus changes or empty search results"
        )
    }

    @MainActor
    func testSelectAllWithFocusedSearchFieldEditorSelectsTextNotPhotos() async throws {
        let (model, _, cleanup) = try await makeSelectAllFixture(photoCount: 3)
        defer { cleanup() }

        let window = makeFieldWindow()
        defer { window.close() }
        let searchField = NSSearchField()
        window.contentView = searchField
        XCTAssertTrue(window.makeFirstResponder(searchField))
        searchField.selectText(nil)
        let editor = try XCTUnwrap(searchField.currentEditor() as? NSTextView)
        XCTAssertTrue(window.firstResponder === editor)

        // Empty search field with focus must not select all photos.
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: window.firstResponder,
                hasActiveMarkedText: false
            ),
            .textResponder
        )
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 0))
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)
        XCTAssertFalse(model.isSelecting)

        // Search field with text selects the field text natively and leaves photos untouched.
        editor.string = "IMG_"
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: window.firstResponder,
                hasActiveMarkedText: false
            ),
            .textResponder
        )
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 4))
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)
        XCTAssertFalse(model.isSelecting)
    }

    @MainActor
    func testSelectAllStillSelectsSearchTextWhenSearchResultsAreEmpty() async throws {
        let (model, _, cleanup) = try await makeSelectAllFixture(photoCount: 3)
        defer { cleanup() }

        model.searchText = "no-match-term"
        await waitForSelectAllCondition("empty search results to publish") {
            await MainActor.run { model.visiblePhotos.isEmpty }
        }

        let window = makeFieldWindow()
        defer { window.close() }
        let searchField = NSSearchField()
        window.contentView = searchField
        XCTAssertTrue(window.makeFirstResponder(searchField))
        searchField.selectText(nil)
        let editor = try XCTUnwrap(searchField.currentEditor() as? NSTextView)
        editor.string = "no-match-term"
        editor.setSelectedRange(NSRange(location: 13, length: 0))

        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: window.firstResponder,
                hasActiveMarkedText: false
            ),
            .textResponder
        )
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 13))
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)
        XCTAssertFalse(model.isSelecting)

        // Without text focus, Select All on empty results stays a no-op.
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: window.firstResponder,
                hasActiveMarkedText: false
            ),
            .ignored
        )
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)
        XCTAssertFalse(model.isSelecting)
    }

    @MainActor
    func testSelectAllRoutesOtherAppKitTextRespondersWithoutRecursion() async throws {
        let (model, _, cleanup) = try await makeSelectAllFixture(photoCount: 3)
        defer { cleanup() }

        let textView = RecordingSelectAllTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        textView.string = "notes"
        textView.setSelectedRange(NSRange(location: 5, length: 0))
        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: textView,
                hasActiveMarkedText: false
            ),
            .textResponder
        )
        XCTAssertEqual(textView.selectAllCallCount, 1)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 5))
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)

        // A child responder inside a text view routes directly to that text view once.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        let childView = NSView(frame: .zero)
        childView.nextResponder = textView
        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: childView,
                hasActiveMarkedText: false
            ),
            .textResponder
        )
        XCTAssertEqual(textView.selectAllCallCount, 2)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 5))
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)

        // A direct NSTextField without an active field editor selects its text natively.
        let window = makeFieldWindow()
        defer { window.close() }
        let field = NSTextField(string: "1.25")
        field.isEditable = true
        field.isSelectable = true
        window.contentView = field
        XCTAssertNil(field.currentEditor())
        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: field,
                hasActiveMarkedText: false
            ),
            .textResponder
        )
        let fieldEditor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertEqual(fieldEditor.selectedRange(), NSRange(location: 0, length: 4))
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)

        // Active IME composition on a non-text responder blocks photo selection.
        let composing = SelectAllCompositionResponder()
        composing.setMarkedText(
            "ㄓ",
            selectedRange: NSRange(location: 0, length: 1),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertFalse(LumaHarborCommands.isPhotoShortcutAllowed(for: composing, hasActiveMarkedText: false))
        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: composing,
                hasActiveMarkedText: false
            ),
            .ignored
        )
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)
        XCTAssertFalse(model.isSelecting)
        composing.unmarkText()
        XCTAssertTrue(LumaHarborCommands.isPhotoShortcutAllowed(for: composing, hasActiveMarkedText: false))
    }

    @MainActor
    func testSelectAllWithoutTextFocusSelectsPhotosAcrossPages() async throws {
        let gate = AsyncGate()
        defer { Task { await gate.open() } }
        let (model, expectedIDs, cleanup) = try await makeSelectAllFixture(
            photoCount: 401,
            expectedInitialVisibleCount: 200
        ) { index, query, cursor, limit in
            if cursor != nil { await gate.enter() }
            return try index.page(matching: query, after: cursor, limit: limit)
        }
        defer { cleanup() }

        await waitForSelectAllCondition("the second page to be held") {
            await gate.enteredCount == 1
        }
        XCTAssertEqual(model.visiblePhotos.count, 200)

        let window = makeFieldWindow()
        defer { window.close() }
        let nonTextView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        window.contentView = nonTextView
        XCTAssertTrue(LumaHarborCommands.isPhotoShortcutAllowed(for: nonTextView, hasActiveMarkedText: false))
        XCTAssertTrue(LumaHarborCommands.isPhotoShortcutAllowed(for: nil, hasActiveMarkedText: false))

        XCTAssertEqual(
            LumaHarborCommands.performSelectAll(
                for: model,
                firstResponder: nonTextView,
                hasActiveMarkedText: false
            ),
            .photos
        )

        await gate.open()
        await waitForSelectAllCondition("all paged photos to load") {
            await MainActor.run { model.visiblePhotos.count == expectedIDs.count }
        }
        XCTAssertEqual(model.selectedPhotoIDs.count, expectedIDs.count)
        XCTAssertEqual(model.selectedPhotoIDs, Set(expectedIDs))
        XCTAssertEqual(model.selectionAnchor, expectedIDs.first)
        XCTAssertTrue(model.isSelecting)
    }

    func testMacLibraryOffersCurationShortcutsWithoutTakingOverTextInput() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/LumaHarborCommands.swift")

        XCTAssertTrue(source.contains("keyboardShortcut(\"p\", modifiers: [])"))
        XCTAssertTrue(source.contains("keyboardShortcut(\"x\", modifiers: [])"))
        XCTAssertTrue(source.contains("keyboardShortcut(\"u\", modifiers: [])"))
        XCTAssertTrue(source.contains("allowsPhotoShortcut"))
        XCTAssertTrue(source.contains("NSTextField"))
        XCTAssertTrue(source.contains("NSTextView"))
    }

    /// W1-5: the filter half (rejected photos are excluded unless the user
    /// opts in) is now a behavior test, below and in
    /// `ExportOptionsWiringTests.testBatchExportExcludesRejectedPhotosUnlessExplicitlyIncluded`.
    /// The toggle itself lives in a private SwiftUI body with no testable
    /// entry point, so that half stays a source check.
    func testBatchExportMakesRejectInclusionAnExplicitChoice() throws {
        let sheet = try Self.loadSource("Sources/LumaHarborApp/Views/BatchExportSheet.swift")

        XCTAssertTrue(sheet.contains("includeRejectedInBatchExport"))
        XCTAssertTrue(sheet.contains("Include rejected photos"))
    }

    @MainActor
    func testBatchExportExcludesRejectedPhotosByDefault() {
        XCTAssertFalse(
            LibraryViewModel().includeRejectedInBatchExport,
            "including rejected photos must be an explicit opt-in, never the default"
        )
    }

    func testMacLibraryQueriesTheSharedIndexRatherThanReimplementingSearchAndSort() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift")

        XCTAssertTrue(source.contains("indexStore.page(matching: query, after: cursor, limit:"))
        XCTAssertFalse(
            source.contains("localizedCaseInsensitiveContains"),
            "search must go through PhotoIndexStore's own filename-search contract, not a second Swift-side filter"
        )
    }

    func testMacEditorUsesAViewportStateAndMagnificationGesture() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("CanvasViewportState"))
        XCTAssertTrue(source.contains("MagnificationGesture()"))
        XCTAssertTrue(source.contains("DragGesture"))
        XCTAssertTrue(source.contains("viewportTransform"))
    }

    func testViewportClampsPanAndPreservesTheAnchorWhenZooming() {
        var viewport = CanvasViewportState(scale: 1, offset: .zero, mode: .fit)
        let bounds = CGSize(width: 800, height: 600)
        let image = bounds

        viewport.zoom(to: 2, anchor: CGPoint(x: 400, y: 300), imageSize: image, viewportSize: bounds)
        viewport.pan(by: CGSize(width: 10_000, height: -10_000), imageSize: image, viewportSize: bounds)

        XCTAssertEqual(viewport.scale, 2)
        XCTAssertEqual(viewport.offset.width, 400, accuracy: 0.001)
        XCTAssertEqual(viewport.offset.height, -300, accuracy: 0.001)
    }

    // MARK: - Mac canvas viewport: Command shortcuts, double-click, Space pan

    func testEditorOffersCommandKeyboardShortcutsForFitOneToOneAndSteppedZoom() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains(#".keyboardShortcut("0", modifiers: .command)"#))
        XCTAssertTrue(source.contains(#".keyboardShortcut("1", modifiers: .command)"#))
        XCTAssertTrue(source.contains(#".keyboardShortcut("+", modifiers: .command)"#))
        XCTAssertTrue(source.contains(#".keyboardShortcut("-", modifiers: .command)"#))
        XCTAssertTrue(source.contains("zoomViewportStepped"))
        XCTAssertTrue(source.contains("CanvasViewportState.steppedScale"))
    }

    func testEditorTogglesFitAndOneToOneOnDoubleClickAndPansOnlyWithSpaceHeld() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("SpatialTapGesture(count: 2)"))
        XCTAssertTrue(source.contains("viewportDoubleClick"))
        XCTAssertTrue(source.contains("isSpaceKeyDown"))
        XCTAssertTrue(source.contains("NSEvent.addLocalMonitorForEvents"))
        XCTAssertFalse(
            source.contains("CGEventTap"),
            "Space-key tracking must use a local NSEvent monitor, never a global event tap"
        )
    }

    // MARK: - Phase 2.1: Before/After comparison (side-by-side and vertical wipe)

    func testOriginalCanvasBadgeRequiresOriginalPixels() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")
        let badge = try XCTUnwrap(source.range(of: #"Text(L10n.t("Original"))"#))
        let condition = source[..<badge.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isNewline).last
        XCTAssertTrue(condition?.contains("model.editor.originalImage != nil") == true)
    }

    func testCompareButtonUsesEditorStateForPinAndIgnoresReleaseAfterAReset() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")
        let button = try XCTUnwrap(source.components(separatedBy: "struct CompareButton: View").last)
        XCTAssertFalse(button.contains("@State private var isPinned"))
        XCTAssertTrue(button.contains("wasShowingOriginal: model.editor.isShowingOriginal"))
        XCTAssertTrue(button.contains("guard let press, model.editor.isShowingOriginal"))
    }

    func testEditorOffersACompareModePickerGatedOnCanCompareWithOriginal() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("model.editor.compareMode"))
        XCTAssertTrue(source.contains("EditorSession.CompareMode.sideBySide") || source.contains(".sideBySide"))
        XCTAssertTrue(source.contains("EditorSession.CompareMode.verticalWipe") || source.contains(".verticalWipe"))
        XCTAssertTrue(source.contains("setCompareMode"))
        XCTAssertTrue(
            source.contains(".disabled(!model.editor.canCompareWithOriginal)"),
            "the compare-mode picker must be disabled exactly like the existing hold/pin CompareButton when there is nothing to compare"
        )
    }

    func testSideBySideAndWipeCompareViewsShareTheSameViewportTransform() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("sideBySideCompareView"))
        XCTAssertTrue(source.contains("wipeCompareView"))
        // Both compare layouts must be driven by the single shared `viewport`
        // state, never a second, independently-tracked scale/offset pair.
        XCTAssertTrue(source.contains("viewport.scale"))
        XCTAssertTrue(source.contains("viewport.offset"))
        XCTAssertFalse(
            source.contains("compareViewport") || source.contains("sideBySideViewport") || source.contains("wipeViewport"),
            "compare layouts must reuse the single shared CanvasViewportState, not a second copy"
        )
    }

    func testCompareViewsLabelOriginalAndEditedClearly() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains(#"L10n.t("Original")"#))
        XCTAssertTrue(source.contains(#"L10n.t("Edited")"#))
    }

    func testWipeDividerIsDraggableAndClampedThroughEditorSession() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("setWipePosition"))
        XCTAssertTrue(source.contains("DragGesture"))
        XCTAssertTrue(
            source.contains("model.editor.wipePosition"),
            "the wipe divider's on-screen position must be driven by EditorSession's own clamped wipePosition"
        )
    }

    /// Phase 2.1 follow-up: the wipe handle's own `DragGesture` reports
    /// `location`/`translation` in the handle's small local coordinate
    /// space, not the canvas's, so the divider must be driven by
    /// `baseline + translation` (a relative delta) rather than the raw
    /// handle-local `location.x`.
    func testWipeDragPositionAppliesTranslationToTheBaselineAndClamps() {
        XCTAssertEqual(EditorView.wipeDragPosition(baseline: 0.5, translation: 100, width: 1000), 0.6)
        XCTAssertEqual(EditorView.wipeDragPosition(baseline: 0.5, translation: -100, width: 1000), 0.4)
        XCTAssertEqual(
            EditorView.wipeDragPosition(baseline: 0.9, translation: 1000, width: 200),
            EditorSession.maximumWipePosition
        )
        XCTAssertEqual(
            EditorView.wipeDragPosition(baseline: 0.1, translation: -1000, width: 200),
            EditorSession.minimumWipePosition
        )
        XCTAssertEqual(
            EditorView.wipeDragPosition(baseline: 0.5, translation: 100, width: 0),
            0.5,
            "must not divide by a zero canvas width"
        )
    }

    func testWipeDragUsesTranslationFromABaselineRatherThanHandleLocalLocation() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("wipeDragBaseline"))
        XCTAssertTrue(source.contains("value.translation.width"))
        XCTAssertFalse(
            source.contains("value.location.x / size.width"),
            "the wipe handle's DragGesture reports locations in the handle's own local coordinate space, not the canvas's -- driving the divider from it silently breaks dragging"
        )
    }

    func testSideBySideCompareViewPartitionsLeftAndRightWithAnHStack() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(
            source.contains("HStack"),
            "side-by-side must lay the two panes out left/right, not stack them"
        )
    }

    func testPadCompareMenuUsesLocalizedVisibleModeNames() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift")

        XCTAssertTrue(source.contains(#"Label(L10n.t("Compare Mode")"#))
        XCTAssertTrue(source.contains(#"L10n.t("Single View")"#))
        XCTAssertTrue(source.contains(#"L10n.t("Side by Side")"#))
        XCTAssertTrue(source.contains(#"L10n.t("Wipe")"#))
        XCTAssertFalse(
            source.contains(#"L10n.t("Single view")"#),
            "the iPad menu must use the shared localization key casing"
        )
        XCTAssertFalse(
            source.contains(#"L10n.t("Side by side")"#),
            "the iPad menu must use the shared localization key casing"
        )
    }

    /// Type and behavior contract for the compare API the Mac and iPad
    /// compare menus depend on. W1-5: this used to read
    /// `EditorSession.swift` as text, which broke on any file move (W3-3
    /// splits that file into extensions). The exhaustive switch fails to
    /// compile if a case is added or removed; the calls below pin the API
    /// shape and the wipe clamp. The positive path (entering side-by-side
    /// and wipe with a real edit) lives in `EditorSessionCompareModeTests`.
    @MainActor
    func testEditorSessionExposesCompareModeAndClampedWipePosition() {
        func caseName(_ mode: EditorSession.CompareMode) -> String {
            switch mode {
            case .single: return "single"
            case .sideBySide: return "sideBySide"
            case .verticalWipe: return "verticalWipe"
            }
        }
        XCTAssertEqual(
            [EditorSession.CompareMode.single, .sideBySide, .verticalWipe].map(caseName),
            ["single", "sideBySide", "verticalWipe"]
        )

        let editor = EditorSession()
        XCTAssertEqual(editor.compareMode, .single)
        let setCompareMode: (EditorSession.CompareMode) -> Void = editor.setCompareMode
        setCompareMode(.sideBySide)
        XCTAssertEqual(
            editor.compareMode, .single,
            "with no photo there is nothing to compare, so only .single is allowed"
        )
        setCompareMode(.verticalWipe)
        XCTAssertEqual(editor.compareMode, .single)
        setCompareMode(.single)
        XCTAssertEqual(editor.compareMode, .single)

        XCTAssertGreaterThan(EditorSession.minimumWipePosition, 0)
        XCTAssertLessThan(EditorSession.maximumWipePosition, 1)
        XCTAssertLessThan(EditorSession.minimumWipePosition, EditorSession.maximumWipePosition)

        editor.setWipePosition(0.3)
        XCTAssertEqual(editor.wipePosition, 0.3)
        editor.setWipePosition(-1)
        XCTAssertEqual(editor.wipePosition, EditorSession.minimumWipePosition)
        editor.setWipePosition(2)
        XCTAssertEqual(editor.wipePosition, EditorSession.maximumWipePosition)
    }

    // MARK: - Phase 2.2: copy, paste, sync adjustments (spec §6.2)

    func testMacEditorAndGridPresentTheSharedAdjustmentSettingsSheet() throws {
        let inspector = try Self.loadSource("Sources/LumaHarborApp/Views/InspectorView.swift")
        let grid = try Self.loadSource("Sources/LumaHarborApp/Views/LibraryGridView.swift")
        let root = try Self.loadSource("Sources/LumaHarborApp/Views/RootView.swift")
        XCTAssertTrue(inspector.contains("adjustmentTransferAction = .copy"))
        XCTAssertTrue(inspector.contains("adjustmentTransferAction = .paste"))
        XCTAssertTrue(inspector.contains("adjustmentTransferAction = .sync"))
        XCTAssertTrue(grid.contains("adjustmentTransferAction = .sync"))
        XCTAssertTrue(root.contains("AdjustmentSettingsSheet("))
        XCTAssertTrue(root.contains("let capturedTargets = model.selectedPhotoIDs"))
        // The sheet counts exactly the photos that the sync then changes.
        XCTAssertTrue(root.contains("targetIDs: capturedTargets\n        ) { groups, source in"))
    }

    func testSteppedScaleWalksTheFixedZoomLadderAndClampsAtTheEnds() {
        XCTAssertEqual(CanvasViewportState.steppedScale(from: 1, direction: 1), 2)
        XCTAssertEqual(CanvasViewportState.steppedScale(from: 1, direction: -1), 0.5)
        XCTAssertEqual(CanvasViewportState.steppedScale(from: 8, direction: 1), 8, "must clamp at the top of the ladder")
        XCTAssertEqual(CanvasViewportState.steppedScale(from: 0.1, direction: -1), 0.1, "must clamp at the bottom of the ladder")
        // Off-ladder values (e.g. left over from a pinch) step to the nearest
        // neighbour in the requested direction, not past it.
        XCTAssertEqual(CanvasViewportState.steppedScale(from: 0.6, direction: 1), 1)
        XCTAssertEqual(CanvasViewportState.steppedScale(from: 0.6, direction: -1), 0.5)
    }

    // MARK: - Phase 2.3: Mac focus workspace (spec §6.3)

    func testRootViewBindsAppStorageToEveryWorkspaceLayoutStorageKey() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/RootView.swift")

        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.showSidebar)"))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.showInspector)"))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.showFilmstrip)"))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.focusMode)"))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.inspectorWidth)"))
    }

    func testRootViewDrivesColumnVisibilityAndInspectorPaneThroughWorkspaceLayoutStateEffectiveVisibility() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/RootView.swift")

        XCTAssertTrue(source.contains("WorkspaceLayoutState("))
        XCTAssertTrue(
            source.contains("effectiveShowSidebar"),
            "the sidebar column's visibility must be driven by the shared policy, not a second ad hoc check"
        )
        XCTAssertTrue(
            source.contains("effectiveShowInspector"),
            "whether the inspector pane is included in the detail HStack must be driven by the shared policy"
        )
        XCTAssertTrue(source.contains("NavigationSplitViewVisibility"))
    }

    func testRootViewClampsInspectorWidthThroughWorkspaceLayoutStateRatherThanRawAppStorage() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/RootView.swift")

        XCTAssertTrue(
            source.contains("WorkspaceLayoutState.clampedInspectorWidth("),
            "both the drag-to-resize handle and any direct-entry control (e.g. a slider) must clamp through the shared policy, not duplicate 280...420 inline"
        )
    }

    func testMacInspectorResizeHandleHasAVisibleDirectionalSignpost() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/RootView.swift")

        XCTAssertTrue(
            source.contains(#"Image(systemName: "arrow.left.and.right")"#),
            "the resize handle needs a visible directional cue instead of relying on hover alone"
        )
        XCTAssertTrue(
            source.contains(".frame(width: 20)"),
            "the resize handle needs a wider, discoverable hit area than the divider itself"
        )
    }

    func testRootViewOffersAVisibleWorkspaceMenuWithThreeShowTogglesFocusModeAndInspectorWidthControl() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/RootView.swift")

        XCTAssertTrue(source.contains(#"Label(L10n.t("Workspace"), caption: L10n.t("Layout"), systemImage:"#), "the menu must be an icon + localized label, not three identical-looking rounded text buttons")
        XCTAssertTrue(source.contains(#"Toggle(L10n.t("Show Sidebar"), isOn: $showSidebar)"#))
        XCTAssertTrue(source.contains(#"Toggle(L10n.t("Show Inspector"), isOn: $showInspector)"#))
        XCTAssertTrue(source.contains(#"Toggle(L10n.t("Show Filmstrip"), isOn: $showFilmstrip)"#))
        XCTAssertTrue(source.contains(#"Toggle(L10n.t("Distraction-Free Mode"), isOn: $focusMode)"#))
        XCTAssertTrue(source.contains("Slider("), "an inspector-width control must be discoverable from the same menu, not only via dragging the divider")
    }

    func testEditorViewShowsFilmstripOnlyWhenTheSharedWorkspaceLayoutSaysSo() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.showFilmstrip)"))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.focusMode)"))
        XCTAssertTrue(
            source.contains("effectiveShowFilmstrip"),
            "the filmstrip must be gated by the same focus-mode-aware policy the sidebar/inspector use, not a second ad hoc bool"
        )
        XCTAssertTrue(source.contains("FilmstripView()"))
    }

    /// Spec §6.3: "focus mode 隱藏非必要 chrome，但 Undo、Redo、比較控制與返回圖庫仍可達" --
    /// none of these four must ever be gated behind the workspace layout
    /// state, in focus mode or otherwise.
    func testEditorToolbarKeepsBackToLibraryUndoRedoAndCompareReachableRegardlessOfFocusMode() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")
        let toolbar = try Self.extractProperty(named: "toolbarContent", from: source)

        XCTAssertTrue(toolbar.contains(#"Label(L10n.t("Back to Library""#))
        XCTAssertTrue(toolbar.contains("EditorHistoryControls("))
        XCTAssertTrue(source.contains("editor.undo()"))
        XCTAssertTrue(source.contains("editor.redo()"))
        XCTAssertTrue(toolbar.contains("CompareButton()"))
        XCTAssertFalse(
            toolbar.contains("focusMode"),
            "the editor toolbar's own content must never itself branch on focus mode -- focus mode only ever hides the sidebar/inspector/filmstrip chrome around it"
        )
    }

    func testLumaHarborCommandsOffersAViewMenuWithWorkspaceTogglesAndADistractionFreeModeShortcut() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/LumaHarborCommands.swift")

        XCTAssertTrue(source.contains(#"CommandMenu(L10n.t("View"))"#))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.showSidebar)"))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.showInspector)"))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.showFilmstrip)"))
        XCTAssertTrue(source.contains("@AppStorage(WorkspaceLayoutState.StorageKey.focusMode)"))
        XCTAssertTrue(source.contains(#"Toggle(L10n.t("Distraction-Free Mode"), isOn: $focusMode)"#))
        XCTAssertTrue(
            source.contains(#".keyboardShortcut("f", modifiers: [.command, .shift])"#),
            "the shortcut must require Command, so it can never fire from a plain \"f\" typed into a text field"
        )
    }

    /// Curation sidecar v3 plan Task 7: rating/flag/keyword edits must go
    /// through `PhotoLibraryService`'s sidecar-first mutation API, not
    /// straight to `PhotoIndexStore`, which is only a rebuildable
    /// projection (spec §6.1 rule 1). This is a source-contract test, not
    /// only a behavioral one, so a future regression that reintroduces a
    /// direct `indexStore.set*` call fails immediately even if some other
    /// path happens to still pass the sidecar-first integration tests.
    func testLibraryViewModelCurationMutationsGoThroughLibraryServiceNotIndexStoreDirectly() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift")

        for name in ["setRatingForSelectedPhoto", "setFlagForSelectedPhoto", "setKeywordsForPhoto"] {
            let body = try Self.extractFunction(named: name, from: source)
            XCTAssertFalse(body.contains("indexStore.setRating"), "\(name) must not call indexStore.setRating directly")
            XCTAssertFalse(body.contains("indexStore.setFlag"), "\(name) must not call indexStore.setFlag directly")
            XCTAssertFalse(body.contains("indexStore.setKeywords"), "\(name) must not call indexStore.setKeywords directly")
        }
        XCTAssertTrue(try Self.extractFunction(named: "setRatingForSelectedPhoto", from: source).contains("libraryService.setRating"))
        XCTAssertTrue(try Self.extractFunction(named: "setFlagForSelectedPhoto", from: source).contains("libraryService.setFlag"))
        XCTAssertTrue(try Self.extractFunction(named: "setKeywordsForPhoto", from: source).contains("libraryService.setKeywords"))
    }

    func testWorkspaceLayoutStateItselfNeverReferencesThePhotoSidecarOrAdjustmentTypes() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Models/WorkspaceLayoutState.swift")

        XCTAssertFalse(source.contains("import EditorCore"))
        XCTAssertFalse(source.contains("import PhotoLibraryCore"))
        XCTAssertFalse(source.contains("PhotoAdjustments"))
    }

    /// Pulls the body of `private var <name>: some ... { ... }` (or
    /// `@ToolbarContentBuilder private var <name>: some ToolbarContent { ... }`)
    /// out of `source` by brace-matching from the property's opening brace,
    /// so a test can assert things about *only* that property instead of
    /// the whole file -- used above to confirm focus mode never appears
    /// inside `toolbarContent` specifically, even though the word appears
    /// elsewhere in the same file (the `@AppStorage` declaration itself).
    private static func extractProperty(named name: String, from source: String) throws -> String {
        guard let declRange = source.range(of: "var \(name):") else {
            throw XCTSkip("no property named \(name) found")
        }
        guard let openBraceIndex = source[declRange.upperBound...].firstIndex(of: "{") else {
            throw XCTSkip("no opening brace found for property \(name)")
        }
        var depth = 0
        var index = openBraceIndex
        while index < source.endIndex {
            let character = source[index]
            if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(source[openBraceIndex...index])
                }
            }
            index = source.index(after: index)
        }
        throw XCTSkip("unbalanced braces while extracting property \(name)")
    }

    /// Same brace-matching approach as `extractProperty(named:from:)`, but
    /// for a `func <name>(...) { ... }` declaration instead of a property.
    private static func extractFunction(named name: String, from source: String) throws -> String {
        guard let declRange = source.range(of: "func \(name)(") else {
            throw XCTSkip("no function named \(name) found")
        }
        guard let openBraceIndex = source[declRange.upperBound...].firstIndex(of: "{") else {
            throw XCTSkip("no opening brace found for function \(name)")
        }
        var depth = 0
        var index = openBraceIndex
        while index < source.endIndex {
            let character = source[index]
            if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(source[openBraceIndex...index])
                }
            }
            index = source.index(after: index)
        }
        throw XCTSkip("unbalanced braces while extracting function \(name)")
    }

    @MainActor
    private func makeFieldWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        return window
    }

    @MainActor
    private func makeSelectAllFixture(
        photoCount: Int = 3,
        expectedInitialVisibleCount: Int? = nil,
        fetchVisiblePage: (@Sendable (PhotoIndexStore, LibraryQuery, PhotoPageCursor?, Int) async throws -> PhotoPage)? = nil
    ) async throws -> (model: LibraryViewModel, expectedIDs: [PhotoID], cleanup: () -> Void) {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("LumaHarborSelectAllTests-\(UUID().uuidString)", isDirectory: true)
        let supportDir = tempDir.appendingPathComponent("ApplicationSupport", isDirectory: true)
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let cleanup: () -> Void = { try? FileManager.default.removeItem(at: tempDir) }

        do {
            let locations = ApplicationSupportLocations(baseURL: supportDir)
            try locations.createDirectories()
            let decoder = StubRawDecoder()
            let renderService = ImageRenderService()
            let libraryService = try PhotoLibraryService(
                locations: locations,
                decoder: decoder,
                scanner: FolderScanner(batchSize: 1)
            )
            let cache = try DiskCache(directoryURL: locations.thumbnailCacheURL, byteBudget: 1_000_000)
            let renderer = IdlePreviewRenderer()
            let services = AppServices(
                locations: locations,
                libraryService: libraryService,
                myPresetsRepository: FilePresetRepository(scope: .myPresets(rootURL: locations.presetsDirectoryURL)),
                thumbnailProvider: ThumbnailProvider(cache: cache, decoder: decoder, renderService: renderService),
                previewScheduler: PreviewScheduler(renderer: renderer),
                exporter: PhotoExporter(decoder: decoder, renderService: renderService),
                decoder: decoder,
                renderService: renderService,
                previewRenderer: renderer,
                loadAdjustments: { photo in try await libraryService.adjustments(for: photo) },
                saveAdjustments: { adjustments, photo in try await libraryService.saveAdjustments(adjustments, for: photo) },
                loadSnapshots: { photo in try await libraryService.snapshots(for: photo) },
                saveSnapshots: { snapshots, photo in try await libraryService.saveSnapshots(snapshots, for: photo) }
            )

            let libraryID = LibraryID()
            let photos = (0..<photoCount).map { row in
                PhotoAsset(
                    id: PhotoID(),
                    libraryID: libraryID,
                    relativePath: "IMG_\(row).ARW",
                    fingerprint: FileFingerprint(fileSize: 256, edgeDigest: "fixture-\(row)"),
                    metadata: RawMetadata(captureDate: Date(timeIntervalSince1970: Double(row))),
                    status: .ready
                )
            }
            let index = await services.libraryService.indexStore
            try index.upsert(photos: photos)

            let model = fetchVisiblePage.map(LibraryViewModel.init(fetchVisiblePage:)) ?? LibraryViewModel()
            await model.attachForTesting(services: services)
            await model.selectForTesting(libraryID: libraryID)

            let targetCount = expectedInitialVisibleCount ?? photoCount
            await waitForSelectAllCondition("visible photos to reach \(targetCount)") {
                await MainActor.run { model.visiblePhotos.count == targetCount }
            }
            return (model, photos.reversed().map(\.id), cleanup)
        } catch {
            cleanup()
            throw error
        }
    }

    @MainActor
    private func waitForSelectAllCondition(
        _ description: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @Sendable () async -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for \(description)", file: file, line: line)
    }
}

@MainActor
private final class RecordingSelectAllTextView: NSTextView {
    private(set) var selectAllCallCount = 0

    override func selectAll(_ sender: Any?) {
        selectAllCallCount += 1
        super.selectAll(sender)
    }
}

private final class SelectAllCompositionResponder: NSResponder, NSTextInputClient {
    private var marked = NSRange(location: NSNotFound, length: 0)

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = selectedRange
    }

    func unmarkText() { marked = NSRange(location: NSNotFound, length: 0) }
    func hasMarkedText() -> Bool { marked.location != NSNotFound }
    func markedRange() -> NSRange { marked }
    func selectedRange() -> NSRange { marked }
    func insertText(_ string: Any, replacementRange: NSRange) {}
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect { .zero }
    func characterIndex(for point: NSPoint) -> Int { 0 }
}
