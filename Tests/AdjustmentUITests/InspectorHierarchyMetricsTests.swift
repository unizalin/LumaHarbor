import Foundation
import SwiftUI
import XCTest
@testable import AdjustmentUI

final class InspectorHierarchyMetricsTests: XCTestCase {
    func testContentInsetGrowsWithTheMacPaneUpToItsFullValue() {
        func inset(_ width: CGFloat) -> CGFloat {
            InspectorHierarchyMetrics.contentInset(paneWidth: width, minimumPaneWidth: 280)
        }
        XCTAssertEqual(inset(260), 0)
        XCTAssertEqual(inset(280), 0)
        XCTAssertEqual(inset(300), 20)
        XCTAssertEqual(inset(324), InspectorHierarchyMetrics.level1ContentLeadingInset)
        XCTAssertEqual(inset(420), InspectorHierarchyMetrics.level1ContentLeadingInset)
        XCTAssertEqual(
            EnvironmentValues().inspectorContentInset, InspectorHierarchyMetrics.level1ContentLeadingInset,
            "iPad never sets the inset, so the default is its layout"
        )
    }

    func testEveryNestedLevelHasACumulativeLeadingInset() {
        XCTAssertEqual(InspectorHierarchyMetrics.level1Inset, 0)
        XCTAssertGreaterThan(InspectorHierarchyMetrics.level2Inset, InspectorHierarchyMetrics.level1Inset)
        XCTAssertGreaterThan(InspectorHierarchyMetrics.level3Inset, InspectorHierarchyMetrics.level2Inset)
        XCTAssertEqual(
            InspectorHierarchyMetrics.level3Inset,
            InspectorHierarchyMetrics.level2Inset + InspectorHierarchyMetrics.level3RelativeInset
        )
    }

    func testLevel2ChevronIsVisuallySmallerThanTheSystemLevel1Disclosure() {
        XCTAssertLessThan(InspectorHierarchyMetrics.level2ChevronSize, 12)
    }

    /// Level 1's chevron is the largest of the three disclosure levels
    /// (spec §5.1: "Level 1 rows use the largest disclosure chevron").
    func testLevel1ChevronIsTheLargestDisclosureIndicator() {
        XCTAssertGreaterThan(InspectorHierarchyMetrics.level1ChevronSize, InspectorHierarchyMetrics.level2ChevronSize)
    }

    /// A 2026-09-14 user acceptance pass found that bumping `level2Inset`'s
    /// numeric value alone never produced a visible gap between the Level 1
    /// title text and its expanded content -- the Level 1 host's native
    /// `DisclosureGroup` silently absorbed the padding in real windowed
    /// rendering. `level1ContentLeadingInset` fixes this at the type level:
    /// it is *defined* as `level1TitleLeadingOffset + level2Inset`, so this
    /// test (unlike checking a bare literal) would fail if a future edit
    /// changed the computation to drop the relationship, even if the
    /// resulting literal value happened to still be a plausible-looking
    /// number.
    func testLevel1ContentLeadingInsetIsMeasuredFromTheTitleTextNotAnUnrelatedOrigin() {
        XCTAssertEqual(
            InspectorHierarchyMetrics.level1TitleLeadingOffset,
            InspectorHierarchyMetrics.level1ChevronColumnWidth + InspectorHierarchyMetrics.level1HeaderSpacing
        )
        XCTAssertEqual(
            InspectorHierarchyMetrics.level1ContentLeadingInset,
            InspectorHierarchyMetrics.level1TitleLeadingOffset + InspectorHierarchyMetrics.level2Inset
        )
        // The user-visible quantity: content text must land exactly
        // `level2Inset` to the right of where the title text itself starts.
        XCTAssertEqual(
            InspectorHierarchyMetrics.level1ContentLeadingInset - InspectorHierarchyMetrics.level1TitleLeadingOffset,
            InspectorHierarchyMetrics.level2Inset
        )
    }

    /// Header row height and the actions menu's own hit target (spec §5.1 /
    /// this session's acceptance pass: "at least 44 pt").
    func testLevel1MinRowHeightMeetsThePointerAndTouchTargetFloor() {
        XCTAssertGreaterThanOrEqual(InspectorHierarchyMetrics.level1MinRowHeight, 44)
    }

    func testLevel2RowsKeepAPlatformAppropriateFullRowHitTarget() throws {
        XCTAssertGreaterThanOrEqual(InspectorHierarchyMetrics.level2MinRowHeight, 32)
        let source = try Self.level2ComponentsSource()
        XCTAssertGreaterThanOrEqual(
            source.components(separatedBy: ".frame(maxWidth: .infinity, minHeight: InspectorHierarchyMetrics.level2MinRowHeight, alignment: .leading)").count - 1,
            2,
            "Level 2 headings must reserve a full-width platform-sized hit row"
        )
    }

    func testDisclosureHeadersExposeExpandedStateToAssistiveTechnology() throws {
        let level1 = try Self.level1ComponentsSource()
        let level2 = try Self.level2ComponentsSource()
        for source in [level1, level2] {
            XCTAssertTrue(source.contains("accessibilityValue(Text(L10n.t(isExpanded ? \"Expanded\" : \"Collapsed\")))"))
            XCTAssertTrue(source.contains("accessibilityAddTraits(.isHeader)"))
        }
    }

    /// User acceptance preference: Level 1 titles should be 18pt so they
    /// remain the strongest navigation signal in the inspector.
    func testLevel1MacTitleBaseSizeUsesTheEighteenPointHierarchyLevel() {
        XCTAssertEqual(InspectorHierarchyMetrics.level1MacTitleBaseSize, 18)
    }

    /// User acceptance preference: Level 2 subsection titles should be 16pt,
    /// clearly below Level 1 but above ordinary field labels.
    func testLevel2MacTitleBaseSizeUsesTheSixteenPointHierarchyLevel() throws {
        let source = try Self.level2ComponentsSource()
        XCTAssertTrue(
            source.contains("level2TitleBaseSize: CGFloat = 16"),
            "Level 2 headers must define and use the shared 16pt hierarchy metric"
        )
        XCTAssertLessThan(16, InspectorHierarchyMetrics.level1MacTitleBaseSize)
    }

    /// Collapsed-summary caption: "12-13pt" per this session's requirement,
    /// and it must stay visually secondary to (smaller than) the title.
    func testLevel1MacSummaryBaseSizeIsReadableButSecondaryToTheTitle() {
        XCTAssertGreaterThanOrEqual(InspectorHierarchyMetrics.level1MacSummaryBaseSize, 12)
        XCTAssertLessThanOrEqual(InspectorHierarchyMetrics.level1MacSummaryBaseSize, 13)
        XCTAssertLessThan(InspectorHierarchyMetrics.level1MacSummaryBaseSize, InspectorHierarchyMetrics.level1MacTitleBaseSize)
    }

    func testSharedHierarchyMetricsApplyToBothPlatforms() {
        XCTAssertEqual(InspectorHierarchyMetrics.level1TitleBaseSize, 18)
        XCTAssertEqual(InspectorHierarchyMetrics.level2TitleBaseSize, 16)
        XCTAssertEqual(InspectorHierarchyMetrics.level1SummaryBaseSize, 13)
    }

    /// User feedback on 2026-12-27: "Basic" looked like the settings below it,
    /// because both were 16 points.
    func testEveryTitleLevelOfAnIPadPanelLooksDifferentFromTheSettings() {
        let settingSize: CGFloat = 16
        XCTAssertEqual(PanelTitleLevel.allCases.map(\.size), [20, 18, 14])
        XCTAssertFalse(PanelTitleLevel.allCases.map(\.size).contains(settingSize))
        XCTAssertEqual(PanelTitleLevel.allCases.map(\.weight), [.bold, .bold, .semibold])
        XCTAssertEqual(PanelTitleLevel.allCases.map(\.opacity), [1, 1, 0.6])
    }

    /// A scaled factor is rounded: the titles stayed the same size up to the
    /// largest ordinary text size, while the names of the settings grew.
    func testTheTitlesGrowWithTheSettingsAndTheMacKeepsItsFonts() throws {
        let source = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent("Sources/AdjustmentUI/TouchPanelControls.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains("_size = ScaledMetric(wrappedValue: level.size, relativeTo: .callout)"))
        XCTAssertTrue(source.contains(".font(.system(size: size, weight: level.weight))"))
        XCTAssertTrue(source.contains("#else\n        content.font(macFont)\n        #endif"))
    }

    func testEveryIPadPanelTitleUsesASharedLevel() throws {
        func source(_ path: String) throws -> String {
            try String(contentsOf: Self.repositoryRootURL.appendingPathComponent(path), encoding: .utf8)
        }
        let pad = "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/"
        XCTAssertTrue(try source(pad + "PadEditorInspectorContainer.swift")
            .contains("Text(headerTitle)\n                .panelTitle(.page)"))
        XCTAssertTrue(try source(pad + "PadInspectorHost.swift")
            .contains("Text(title)\n                .panelTitle(.group)"))
        XCTAssertTrue(try source("Sources/AdjustmentUI/Level2DisclosureGroup.swift")
            .contains(".panelTitle(isNested ? .subgroup : .group)"))
        XCTAssertTrue(try source("Sources/AdjustmentUI/DetailAdjustmentPanel.swift")
            .contains(".panelTitle(.subgroup, macFont: .callout.weight(.semibold))"))
        XCTAssertTrue(try source("Sources/AdjustmentUI/FirstEditPanel.swift")
            .contains("Text(L10n.t(title)).panelTitle(.group)"))
        // Shadows and Highlights sit under the "Split Toning" title.
        XCTAssertTrue(try source("Sources/AdjustmentUI/LocalAdjustmentsPanel.swift")
            .contains(".fontWeight(.regular)\n            .panelTitle(.subgroup, macFont: .subheadline)"))
        // The parts of a mask that open, and the two colors inside one of them.
        XCTAssertEqual(
            try source("Sources/AdjustmentUI/LocalAdjustmentsPanel.swift")
                .components(separatedBy: "maskSectionLabel(").count - 1, 4
        )
        XCTAssertTrue(try source("Sources/AdjustmentUI/LocalAdjustmentsPanel.swift")
            .contains("Text(title).panelTitle(.subgroup).frame(minHeight: maskSectionLabelHeight)"))
        XCTAssertTrue(try source("Sources/AdjustmentUI/CurveAdjustmentPanel.swift")
            .contains("systemImage: \"chart.xyaxis.line\")\n            .panelTitle(.subgroup)"))
    }

    /// Closed groups stay one row high, so a page of closed groups is not longer.
    func testOnlyAnOpenGroupPushesTheNextTitleDown() throws {
        XCTAssertEqual(InspectorHierarchyMetrics.touchGroupGap, 12)
        XCTAssertTrue(try Self.level1ComponentsSource().contains(
            "Divider().padding(.bottom, isExpanded && !isNested ? InspectorHierarchyMetrics.touchGroupGap : 0)"
        ))
    }

    func testLevel1HeaderKeepsAReadableGapBetweenDisclosureAndTitle() {
        XCTAssertGreaterThanOrEqual(InspectorHierarchyMetrics.level1HeaderSpacing, 12)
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

    private static func level2ComponentsSource() throws -> String {
        try String(
            contentsOf: repositoryRootURL
                .appendingPathComponent("Sources/AdjustmentUI/Level2DisclosureGroup.swift"),
            encoding: .utf8
        )
    }

    private static func level1ComponentsSource() throws -> String {
        try String(
            contentsOf: repositoryRootURL
                .appendingPathComponent("Sources/AdjustmentUI/InspectorLevel1DisclosureGroup.swift"),
            encoding: .utf8
        )
    }

    /// `InspectorView.inspectorGroup` (the Level 1 host) applies
    /// `level2Inset` exactly once, to its whole expanded-content container
    /// (see `InspectorSharedCatalogContractTests
    /// .testLevel1ExpandedContentIsIndentedRelativeToItsOwnHeader`). If
    /// `Level2Section`/`Level2DisclosureGroup` also applied `level2Inset` to
    /// themselves, every Level 2 header nested inside a Level 1 group (White
    /// Balance, HSL, Sharpening, ...) would double-indent to 32pt instead of
    /// the spec's 12-16pt cumulative range. Only the Level 3 *relative* step
    /// belongs here.
    func testLevel2ComponentsDoNotReapplyTheLevel1HostsLeadingInset() throws {
        let source = try Self.level2ComponentsSource()

        XCTAssertFalse(
            source.contains(".padding(.leading, InspectorHierarchyMetrics.level2Inset)"),
            "Level2Section/Level2DisclosureGroup must not re-apply level2Inset -- their Level 1 host already applies it once"
        )
        XCTAssertTrue(
            source.contains(".padding(.leading, InspectorHierarchyMetrics.level3RelativeInset)"),
            "Level 3 content must still add the relative step beyond whatever inset its ancestors already applied"
        )
    }
}
