import Foundation
import XCTest

final class InspectorCrossPlatformHierarchyContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private static let iPadHostPaths = [
        "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift",
    ]

    func testBothIPadHostsUseTheSharedLevel1Hierarchy() throws {
        for relativePath in Self.iPadHostPaths {
            let source = try String(
                contentsOf: Self.repositoryRootURL.appendingPathComponent(relativePath),
                encoding: .utf8
            )
            XCTAssertTrue(
                source.contains("InspectorLevel1DisclosureGroup"),
                "\(relativePath) must use the shared Level 1 hierarchy component"
            )
            XCTAssertTrue(
                source.contains("expandedSections"),
                "\(relativePath) must preserve section expansion state"
            )
        }
    }

    func testDedicatedIPadDomainsKeepTheirLevel1PageHost() throws {
        for relativePath in Self.iPadHostPaths {
            let source = try String(
                contentsOf: Self.repositoryRootURL.appendingPathComponent(relativePath),
                encoding: .utf8
            )

            // The panel's title already names these pages, so they show their
            // sections without a second title. A search still scrolls to them.
            for (page, panel) in [("geometry", "GeometryAdjustmentPanel"), ("local", "LocalAdjustmentsPanel")] {
                XCTAssertFalse(source.contains("level1Section(.\(page)"), relativePath)
                XCTAssertTrue(source.contains("\(panel)(editor: editor"), relativePath)
                XCTAssertTrue(source.contains(".id(InspectorSectionID.\(page))"), relativePath)
            }
            XCTAssertTrue(
                source.contains(".geometry") && source.contains(".local"),
                "\(relativePath) must expose Geometry and Local as dedicated Level 1 domains"
            )
            XCTAssertTrue(
                source.contains("InspectorGroupSummary.combined(") && source.contains(".localizedText"),
                "\(relativePath) must preserve the collapsed adjusted/not-adjusted summary"
            )
        }
    }

    /// 2026-12-22 user decision: the selected tab already names the page, so
    /// the Mac pages show their sections without a second title or its inset.
    func testMacDedicatedDomainsShowTheirPanelsWithoutASecondTitle() throws {
        let source = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Sources/LumaHarborApp/Views/InspectorView.swift"
            ),
            encoding: .utf8
        )

        for (page, panel) in [("geometry", "GeometryAdjustmentPanel"), ("local", "LocalAdjustmentsPanel")] {
            XCTAssertTrue(source.contains(
                "case .\(page):\n                    page { \(panel)(editor: model.editor"
            ), page)
        }
    }

    func testCatalogSearchDoesNotReplacePresetOrInfoPageControls() throws {
        let source = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift"
            ),
            encoding: .utf8
        )

        XCTAssertTrue(
            source.contains("private var showsCatalogNavigation"),
            "the Xcode iPad host must make catalog search visibility explicit"
        )
        XCTAssertTrue(
            source.contains("case .adjust, .geometry, .local:"),
            "catalog navigation belongs to editable adjustment domains"
        )
        XCTAssertTrue(
            source.contains("case .firstEdit, .preset, .info:"),
            "One-Tap Edit, Preset and Info must keep their own page-specific controls"
        )
        let searchGate = try XCTUnwrap(source.range(of: "else if !showsDomainBar, showsCatalogNavigation, isSearching {"))
        let results = try XCTUnwrap(source.range(of: "searchResultsList", range: searchGate.upperBound..<source.endIndex))
        XCTAssertTrue(source.contains("!navigation.searchQuery"), "editable pages show results only for an active query")
        XCTAssertTrue(source[results.upperBound...].contains("activeDomainContent"), "Preset and Info use their own content")
    }

    func testGeometrySlidersUseContinuousPreviewLifecycle() throws {
        let source = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Sources/AdjustmentUI/GeometryAdjustmentPanel.swift"
            ),
            encoding: .utf8
        )
        let previewCount = source.components(separatedBy: "onPreview:").count - 1
        let commitCount = source.components(separatedBy: "onCommitPreview:").count - 1

        XCTAssertGreaterThanOrEqual(
            previewCount,
            6,
            "Geometry sliders should render live without recording every drag tick"
        )
        XCTAssertEqual(
            previewCount,
            commitCount,
            "Each Geometry preview must commit exactly once when the gesture ends"
        )
    }

    func testLocalAdjustmentSlidersUseContinuousPreviewLifecycle() throws {
        let source = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Sources/AdjustmentUI/LocalAdjustmentsPanel.swift"
            ),
            encoding: .utf8
        )
        let sliderCount = source.components(separatedBy: "AdjustmentSliderRow(").count - 1
        let previewCount = source.components(separatedBy: "onPreview:").count - 1
        let commitCount = source.components(separatedBy: "onCommitPreview:").count - 1

        XCTAssertGreaterThanOrEqual(
            sliderCount,
            19,
            "Local mask and repair controls should keep their full slider surface"
        )
        XCTAssertEqual(
            sliderCount,
            previewCount,
            "Every Local slider must preview continuously instead of committing every tick"
        )
        XCTAssertEqual(
            previewCount,
            commitCount,
            "Every Local preview must commit exactly once when the gesture ends"
        )
    }

    func testIPadCanvasMountsEveryInteractiveLocalMaskOverlay() throws {
        let source = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift"
            ),
            encoding: .utf8
        )

        for expected in [
            "RadialMaskOverlayView(editor: editor, imageFrame: imageFrame)",
            "BrushMaskOverlayView(editor: editor, imageFrame: imageFrame)",
            "LinearGradientMaskOverlayView(editor: editor, imageFrame: imageFrame)",
            "SpotHealMaskOverlayView(editor: editor, imageFrame: imageFrame)",
        ] {
            XCTAssertTrue(source.contains(expected), "iPad canvas must mount \(expected)")
        }
    }

    func testIPadAdvancedMaskOverlaysUse44PointTouchTargets() throws {
        let source = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Sources/AdjustmentUI/PadAdvancedMaskOverlayViews.swift"
            ),
            encoding: .utf8
        )

        XCTAssertEqual(source.components(separatedBy: "private static let handleHitAreaSize: CGFloat = 44").count - 1, 2)
        XCTAssertGreaterThanOrEqual(source.components(separatedBy: ".frame(width: Self.handleHitAreaSize, height: Self.handleHitAreaSize)").count - 1, 2)
    }

    func testIPadInspectorToolbarControlsKeepStableTouchHeights() throws {
        let source = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift"
            ),
            encoding: .utf8
        )

        // T4b: the search row is the shared `InspectorSearchField`; its 44pt
        // floor comes from `InspectorShellMetrics.touch`, asserted in
        // `InspectorShellTests.testTouchMetricsKeepFortyFourPointTargets`.
        XCTAssertTrue(
            source.contains("InspectorSearchField(navigation: navigation, metrics: .touch"),
            "the iPad catalog search control must keep a stable 44pt touch height even before text is entered"
        )
        for relativePath in Self.iPadHostPaths {
            let host = try String(
                contentsOf: Self.repositoryRootURL.appendingPathComponent(relativePath),
                encoding: .utf8
            )
            XCTAssertTrue(
                host.contains("private var submodePicker: some View")
                    && host.range(of: #"\.pickerStyle\(\.segmented\)\s*\.frame\(minHeight: 44\)"#, options: .regularExpression) != nil,
                "\(relativePath) must keep the wide adjustment submode picker at the same 44pt height as its menu fallback"
            )
        }
    }

    func testIPadDomainNavigationUsesTheWholeStableCellAsTheHitArea() throws {
        let railSource = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadToolRail.swift"
            ),
            encoding: .utf8
        )

        XCTAssertTrue(railSource.contains(".frame(minWidth: 64, minHeight: 44)"))
        XCTAssertTrue(
            railSource.contains(".contentShape(Rectangle())"),
            "the canonical iPad rail must make the full 44pt cell tappable"
        )
        let row = try XCTUnwrap(railSource.range(of: "struct PadPanelToolRow: View {"))
        let cell = try XCTUnwrap(railSource[row.upperBound...].components(separatedBy: "private func cell(").last)
        XCTAssertTrue(cell.contains("minHeight: 48"))
        XCTAssertTrue(cell.contains(".contentShape(Rectangle())"), "the whole cell of the portrait row is tappable")
    }

    func testSharedInspectorPickersUsePlatformTouchMetrics() throws {
        for relativePath in [
            "Sources/AdjustmentUI/GeometryAdjustmentPanel.swift",
            "Sources/AdjustmentUI/LocalAdjustmentsPanel.swift",
            // `adjustmentMenuRow`, the row of every picker with a name.
            "Sources/AdjustmentUI/TouchPanelControls.swift"
        ] {
            let source = try String(
                contentsOf: Self.repositoryRootURL.appendingPathComponent(relativePath),
                encoding: .utf8
            )
            XCTAssertTrue(
                source.contains("AdjustmentControlMetrics.actionMinimumHeight"),
                "\(relativePath) must use the shared platform-specific picker/action height"
            )
        }
    }

    /// A page chosen beside the photo stays open when the iPad turns to
    /// portrait. Otherwise the list of tools would come back and end the crop.
    func testChoicesInLandscapeAlsoSetThePortraitPage() throws {
        let editor = try String(contentsOf: Self.repositoryRootURL.appendingPathComponent(
            "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift"), encoding: .utf8)
        let start = try XCTUnwrap(editor.range(of: "PadToolRail(")).upperBound
        let end = try XCTUnwrap(editor.range(of: ".disabled(", range: start..<editor.endIndex)).lowerBound
        let rail = editor[start..<end]
        XCTAssertTrue(rail.contains("inspector.selectPage(PadPanelPage(domain: $0, submode: inspector.adjustSubmode))"))
        XCTAssertTrue(rail.contains("inspectorNavigation.clearSearch()"), "the open page ends the search too")
        let host = try String(contentsOf: Self.repositoryRootURL.appendingPathComponent(
            "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift"), encoding: .utf8)
        XCTAssertTrue(host.contains("set: { selectPage(PadPanelPage(domain: .adjust, submode: $0)) }"), "a tab also ends the search")
        XCTAssertTrue(host.contains("if activeDomain == .adjust, !isSearching { adjustSubmodePicker }"))
        XCTAssertTrue(host.contains("if isSearching, page == .tools, !showsCatalogNavigation { inspector.selectDomain(.adjust) }"))
        XCTAssertTrue(host.contains("if showsDomainBar, isSearching { inspector.selectPage(.tools) }"))
        XCTAssertTrue(host.contains("if isCropping { inspector.selectPage(.geometry) }"))
    }

    /// A text field reports the width of its text as its ideal width. Without
    /// a fixed one, a long text moves the row to its two-line layout, and the
    /// field loses the keyboard while the user types.
    func testALongTextDoesNotChangeTheRowOfItsField() throws {
        for (file, row) in [
            ("PadInspectorHost", "catalogSearchField.frame(minWidth: 160, idealWidth: 160)"),
            ("PadInspectorHost", "catalogSearchField.frame(minWidth: 240, idealWidth: 240)"),
            ("PadEditorPresetViews", "searchBar.frame(minWidth: 160, idealWidth: 160)"),
            ("PadEditorInfoViews", "keywordEditor.frame(minWidth: 220, idealWidth: 220)")
        ] {
            let source = try String(contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/\(file).swift"), encoding: .utf8)
            XCTAssertTrue(source.contains(row), "\(file): \(row)")
        }
    }
}
