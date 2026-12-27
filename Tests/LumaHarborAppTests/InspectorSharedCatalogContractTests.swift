import Foundation
import XCTest

/// P2 (`2026-09-10-shared-professional-inspector-catalog.md` §5): proves Mac's
/// `InspectorView` actually wires up the shared `InspectorCatalog`/
/// `InspectorNavigationModel` -- search, favorites, pin, smart follow, and
/// section/domain reset -- rather than these types existing unused in
/// `AdjustmentUI`. Same source-parsing approach as the sibling
/// `InspectorAdjustmentGroupsContractTests` (no SwiftUI view-inspection
/// dependency in this package).
final class InspectorSharedCatalogContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // InspectorSharedCatalogContractTests.swift
            .deletingLastPathComponent() // LumaHarborAppTests
            .deletingLastPathComponent() // Tests
    }()

    private static func inspectorSource() throws -> String {
        try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent("Sources/LumaHarborApp/Views/InspectorView.swift"),
            encoding: .utf8
        )
    }

    func testInspectorViewOwnsTheSharedNavigationModel() throws {
        let source = try Self.inspectorSource()
        XCTAssertTrue(source.contains("InspectorNavigationModel()"),
                      "InspectorView must attach the shared navigation model, not a Mac-only reimplementation")
    }

    /// T4b: the query binding and "Search Adjustments" label moved into the
    /// shared `InspectorSearchField`; Mac must host that component with its
    /// pointer metrics rather than a second copy.
    func testInspectorViewHostsTheSharedSearchField() throws {
        let source = try Self.inspectorSource()
        XCTAssertTrue(source.contains("InspectorSearchField(navigation: navigation, metrics: .pointer)"))
    }

    func testInspectorViewExposesFavoriteTogglesThroughTheSharedModel() throws {
        let source = try Self.inspectorSource()
        XCTAssertTrue(source.contains("navigation.toggleFavorite"))
        XCTAssertTrue(source.contains("navigation.isFavorite"))
    }

    /// T4b: pin toggling moved into the shared `InspectorPinButton`.
    func testInspectorViewHostsTheSharedPinButton() throws {
        let source = try Self.inspectorSource()
        XCTAssertTrue(source.contains("InspectorPinButton(navigation: navigation, metrics: .pointer)"))
    }

    func testInspectorViewFollowsCanvasToolModeChanges() throws {
        let source = try Self.inspectorSource()
        XCTAssertTrue(source.contains("navigation.follow(toolMode:"))
        XCTAssertTrue(source.contains("model.editor.toolMode"))
    }

    func testInspectorViewOffersSectionAndDomainResetThroughTheSharedCatalog() throws {
        let source = try Self.inspectorSource()
        // T4b: the domain reset routine is `EditorSession.resetInspectorDomain`
        // (shared with iPad, behavior-tested in `InspectorShellTests`).
        XCTAssertTrue(source.contains("model.editor.resetInspectorDomain(domain)"), "domain reset must use the shared routine, not a duplicated reset")
        XCTAssertTrue(source.contains("model.editor.canResetInspectorDomain(domain)"))
        XCTAssertTrue(source.contains("L10n.t(\"Reset Adjust\")"))
        XCTAssertTrue(source.contains("L10n.t(\"Reset Geometry\")"))
        XCTAssertTrue(source.contains("L10n.t(\"Reset Local Adjustments\")"))
    }

    func testInspectorViewUsesAllSummarySectionsForAVisualGroupReset() throws {
        let source = try Self.inspectorSource()

        // T4b: the reset itself is `EditorSession.resetInspectorSections`,
        // covered by `InspectorShellTests`. This only checks Mac passes every
        // bundled section to it.
        XCTAssertTrue(source.contains("actionSectionIDs: sections"))
        XCTAssertTrue(source.contains("model.editor.resetInspectorSections(actionSectionIDs)"))
        XCTAssertTrue(source.contains("InspectorCatalog.isNeutral(actionSectionIDs"))
    }

    func testWhiteBalanceUsesLevel2AndLevel3CumulativeHierarchy() throws {
        let source = try Self.inspectorSource()

        XCTAssertTrue(source.contains("Level2Section(L10n.t(\"White Balance\")"))
    }

    /// The Mac draws every group through the shared component, and keeps the
    /// actions menu in the trailing slot, outside the disclosure button.
    func testInspectorGroupUsesTheSharedLevel1Component() throws {
        let source = try Self.inspectorSource()
        let funcRange = try XCTUnwrap(source.range(of: "private func inspectorGroup"))
        let nextFuncRange = try XCTUnwrap(source.range(of: "\n    private func", range: funcRange.upperBound..<source.endIndex))
        let functionBody = String(source[funcRange.lowerBound..<nextFuncRange.lowerBound])

        XCTAssertTrue(functionBody.contains("InspectorLevel1DisclosureGroup("))
        XCTAssertTrue(functionBody.contains("summary: summary == .notAdjusted ? nil : summary.localizedText"),
                      "a group without changes says nothing")
        XCTAssertFalse(
            functionBody.replacingOccurrences(of: "InspectorLevel1DisclosureGroup(", with: "").contains("DisclosureGroup("),
            "no native DisclosureGroup fallback"
        )
        XCTAssertFalse(functionBody.contains("Button {"), "the disclosure button belongs to the shared component")
        let trailing = try XCTUnwrap(functionBody.range(of: #"content: content\s*\)\s*\{"#, options: .regularExpression))
        XCTAssertNotNil(
            functionBody.range(of: "groupActionsMenu(", range: trailing.upperBound..<functionBody.endIndex),
            "the actions menu must sit in the trailing accessory slot, a sibling of the disclosure button"
        )
    }

    /// `Menu` draws an arrow of its own, which would look like a second arrow
    /// for opening the section.
    func testGroupActionsMenuHasNoSecondDisclosureIndicator() throws {
        XCTAssertTrue(try Self.inspectorSource().contains("return PanelActionsMenu(title) {"))
        let shared = try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent("Sources/AdjustmentUI/Level2DisclosureGroup.swift"),
            encoding: .utf8
        )
        let menu = try XCTUnwrap(shared.components(separatedBy: "public struct PanelActionsMenu").last)
        XCTAssertTrue(menu.contains(".menuIndicator(.hidden)"))
    }

    /// Every tab is a column of boxes with one margin and one gap, and nothing
    /// between them.
    func testEveryTabIsAColumnOfBoxesWithTheSameMargins() throws {
        let source = try Self.inspectorSource()
        XCTAssertTrue(source.contains("VStack(alignment: .leading, spacing: InspectorHierarchyMetrics.boxSpacing, content: content)"))
        XCTAssertEqual(source.components(separatedBy: "ScrollView {").count - 1, 1, "only the shared page scrolls")
        XCTAssertFalse(source.contains(".padding(14)"))
    }

    func testInspectorViewDoesNotDeclareItsOwnSeparateFieldVocabulary() throws {
        let source = try Self.inspectorSource()
        XCTAssertFalse(source.contains("static let toneKinds: [AdjustmentKind] = [\n"),
                       "tone kinds must be derived from InspectorCatalog, not hand-duplicated")
    }
}
