import Foundation
import SwiftUI
import XCTest
@testable import AdjustmentUI

final class InspectorHierarchyMetricsTests: XCTestCase {
    // MARK: Titles

    /// User feedback on 2026-12-27: "Basic" looked like the settings below it,
    /// and "Shadows" was smaller than they are.
    func testNoTitleIsSmallerThanTheSettingsBelowIt() {
        let touchSetting: CGFloat = 16
        let pointerSetting: CGFloat = 13
        XCTAssertEqual(PanelTitleLevel.allCases.map(\.touchSize), [22, 20, 17, 16])
        XCTAssertEqual(PanelTitleLevel.allCases.map(\.pointerSize), [17, 17, 14, 13])
        for level in PanelTitleLevel.allCases {
            XCTAssertGreaterThanOrEqual(level.touchSize, touchSetting)
            XCTAssertGreaterThanOrEqual(level.pointerSize, pointerSetting)
        }
        XCTAssertEqual(PanelTitleLevel.allCases.map(\.weight), [.bold, .bold, .semibold, .semibold])
    }

    /// The same section is a group on a page of its own, and a part of a group
    /// in the "Adjustments" tab.
    func testTheTitleOfASectionFollowsFromTheSectionsAroundIt() {
        XCTAssertEqual(PanelTitleLevel(sectionDepth: 0), .group)
        XCTAssertEqual(PanelTitleLevel(sectionDepth: 1), .subgroup)
        XCTAssertEqual(PanelTitleLevel(sectionDepth: 2), .part)
        XCTAssertEqual(PanelTitleLevel(sectionDepth: 3), .part)
        XCTAssertEqual(EnvironmentValues().inspectorSectionDepth, 0)
    }

    /// A scaled factor is rounded: the titles stayed the same size up to the
    /// largest ordinary text size, while the names of the settings grew.
    func testTheTitlesGrowWithTheSettings() throws {
        let source = try Self.source("Sources/AdjustmentUI/TouchPanelControls.swift")
        XCTAssertTrue(source.contains("_size = ScaledMetric(wrappedValue: points, relativeTo: .callout)"))
        XCTAssertTrue(source.contains(".font(.system(size: size, weight: level.weight))"))
    }

    /// The Mac pane once had its own fonts, so it did not get the title levels
    /// of the iPad. Both devices now draw their titles in one place.
    func testEveryPanelTitleOfBothDevicesUsesASharedLevel() throws {
        let pad = "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/"
        XCTAssertTrue(try Self.source(pad + "PadEditorInspectorContainer.swift")
            .contains("Text(headerTitle)\n                .panelTitle(.page)"))
        XCTAssertTrue(try Self.source(pad + "PadInspectorHost.swift")
            .contains("Text(title)\n                .panelTitle(.group)"))
        let sections = try Self.level2ComponentsSource()
        XCTAssertEqual(
            sections.components(separatedBy: ".panelTitle(PanelTitleLevel(sectionDepth: depth))").count - 1, 2
        )
        for sheet in ["ExportSheet", "BatchExportSheet", "CreatePresetSheet", "EditPresetSheet", "ImportPresetSheet"] {
            XCTAssertTrue(
                try Self.source("Sources/LumaHarborApp/Views/\(sheet).swift").contains(".panelTitle(.page)"), sheet
            )
        }
        let macPane = try Self.source("Sources/LumaHarborApp/Views/InspectorView.swift")
        for font in [".font(.headline", ".font(.title", ".font(.subheadline", ".font(.caption"] {
            XCTAssertFalse(macPane.contains(font), font)
        }
        for panel in ["Color", "ColorGrading", "Curve", "Detail", "Effects", "Geometry"] {
            let source = try Self.source("Sources/AdjustmentUI/\(panel)AdjustmentPanel.swift")
            XCTAssertFalse(source.contains(".font(.caption"), panel)
            XCTAssertFalse(source.contains(".font(.headline"), panel)
        }
    }

    // MARK: One leading edge

    /// User decision on 2026-12-27: nothing is indented. Size and lines show
    /// what belongs together.
    func testNoSectionIndentsItsSettings() throws {
        for source in [try Self.level1ComponentsSource(), try Self.level2ComponentsSource()] {
            XCTAssertFalse(source.contains(".padding(.leading, InspectorHierarchyMetrics"))
        }
        for panel in ["GeometryAdjustmentPanel", "LocalAdjustmentsPanel", "SnapshotsPanel", "DetailAdjustmentPanel"] {
            XCTAssertFalse(
                try Self.source("Sources/AdjustmentUI/\(panel).swift").contains(".padding(.leading, InspectorHierarchyMetrics"),
                panel
            )
        }
    }

    func testTheMarginOfTheMacBoxesFollowsTheWidthOfThePane() {
        XCTAssertEqual(InspectorHierarchyMetrics.panelInset(paneWidth: 280), 10)
        XCTAssertEqual(InspectorHierarchyMetrics.panelInset(paneWidth: 300), 10)
        XCTAssertEqual(InspectorHierarchyMetrics.panelInset(paneWidth: 420), 12)
    }

    // MARK: Title rows

    func testTitleRowsKeepAPlatformAppropriateFullRowHitTarget() throws {
        XCTAssertEqual(InspectorHierarchyMetrics.headerRowHeight, 30)
        let source = try Self.level2ComponentsSource()
        XCTAssertTrue(source.contains(
            ".frame(maxWidth: .infinity, minHeight: InspectorHierarchyMetrics.headerRowHeight, alignment: .leading)\n        .contentShape(Rectangle())"
        ))
        XCTAssertTrue(source.contains("#if os(iOS)\n    public static let headerRowHeight: CGFloat = 44"))
    }

    func testDisclosureHeadersExposeExpandedStateToAssistiveTechnology() throws {
        let source = try Self.level2ComponentsSource()
        XCTAssertTrue(source.contains("accessibilityValue(Text(L10n.t(isExpanded ? \"Expanded\" : \"Collapsed\")))"))
        XCTAssertTrue(source.contains("accessibilityAddTraits(.isHeader)"))
    }

    /// Closed groups stay one row high, so a page of closed groups is not longer.
    func testOnlyAnOpenGroupPushesTheNextTitleDown() throws {
        XCTAssertEqual(InspectorHierarchyMetrics.touchGroupGap, 12)
        XCTAssertTrue(try Self.level2ComponentsSource().contains(
            "Divider().padding(.bottom, showsContent ? InspectorHierarchyMetrics.touchGroupGap : 0)"
        ))
        // The parts of a group have a line above, so the last one does not end with two.
        XCTAssertTrue(try Self.level2ComponentsSource().contains("if depth > 0, !isFirst { Divider() }"))
    }

    func testIPadInspectorStartsWithOnlyBasicExpanded() {
        XCTAssertEqual(InspectorSectionExpansionPolicy.initialExpanded, [.basic])
    }

    func testIPadInspectorExpansionTogglesOnlyTheSelectedSection() {
        let expanded = InspectorSectionExpansionPolicy.toggled(.hsl, in: [.basic])
        XCTAssertEqual(expanded, [.basic, .hsl])
        XCTAssertEqual(InspectorSectionExpansionPolicy.toggled(.hsl, in: expanded), [.basic])
    }

    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // InspectorHierarchyMetricsTests.swift
            .deletingLastPathComponent() // AdjustmentUITests
            .deletingLastPathComponent() // Tests
    }()

    private static func source(_ path: String) throws -> String {
        try String(contentsOf: repositoryRootURL.appendingPathComponent(path), encoding: .utf8)
    }

    private static func level2ComponentsSource() throws -> String {
        try source("Sources/AdjustmentUI/Level2DisclosureGroup.swift")
    }

    private static func level1ComponentsSource() throws -> String {
        try source("Sources/AdjustmentUI/InspectorLevel1DisclosureGroup.swift")
    }

    /// The system default of the iPad is larger than the smallest title.
    @MainActor
    func testARowWithoutAFontOfItsOwnIsAsLargeAsTheSettings() {
        final class Seen { var fonts: [Font?] = [] }
        struct Probe: View {
            let seen: Seen
            @Environment(\.font) private var font
            var body: some View {
                seen.fonts.append(font)
                return Color.clear
            }
        }
        let page = Seen(), setting = Seen()
        for view in [AnyView(Probe(seen: page).panelContentInsets()), AnyView(Probe(seen: setting).panelSettingFont())] {
            NSHostingView(rootView: view).layoutSubtreeIfNeeded()
        }
        XCTAssertNotNil(page.fonts.last ?? nil)
        XCTAssertEqual(page.fonts.last, setting.fonts.last)
    }
}
