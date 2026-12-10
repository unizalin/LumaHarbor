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

    /// T4b: Mac's Level 1 header is the shared `InspectorLevel1DisclosureGroup`
    /// in its `.sidebar` style. The header layout contracts that used to be
    /// parsed out of this file (content inset, 44pt hit row, blank gap inside
    /// the toggle, unconditional title font) now live in
    /// `InspectorLevel1DisclosureGroupContractTests` against that one shared
    /// component. This test only checks Mac routes every group through it and
    /// keeps the actions menu in the trailing accessory slot, outside the
    /// disclosure button.
    func testInspectorGroupUsesTheSharedLevel1ComponentWithMacSidebarChrome() throws {
        let source = try Self.inspectorSource()
        let funcRange = try XCTUnwrap(source.range(of: "private func inspectorGroup"))
        let nextFuncRange = try XCTUnwrap(source.range(of: "\n    private func", range: funcRange.upperBound..<source.endIndex))
        let functionBody = String(source[funcRange.lowerBound..<nextFuncRange.lowerBound])

        XCTAssertTrue(functionBody.contains("InspectorLevel1DisclosureGroup("))
        XCTAssertTrue(functionBody.contains("style: .sidebar"))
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

    /// This session's user acceptance pass: the actions menu (ellipsis)
    /// must not render a second, competing disclosure-looking chevron next
    /// to it -- the left-side chevron built in `inspectorGroup` is the
    /// row's only disclosure indicator. `Menu` renders its own caret by
    /// default; `.menuIndicator(.hidden)` is required to suppress it.
    func testGroupActionsMenuHasNoSecondDisclosureIndicator() throws {
        let source = try Self.inspectorSource()

        guard let funcRange = source.range(of: "private func groupActionsMenu") else {
            XCTFail("expected InspectorView to still declare groupActionsMenu(...)")
            return
        }
        let functionBody = String(source[funcRange.lowerBound...])

        XCTAssertTrue(
            functionBody.contains(".menuIndicator(.hidden)"),
            "groupActionsMenu must hide Menu's own automatic caret so the ellipsis button does not look " +
            "like a second section-disclosure toggle next to the row's actual chevron"
        )
    }

    /// This session's user acceptance pass: "每個區塊與區塊之間需要更清楚的間距與分隔" --
    /// the previous layout put `Divider()` as the *last child* inside the
    /// header/content `VStack(spacing: 0)`, gluing it directly against the
    /// last content row with zero gap, and risking it sitting flush against
    /// a nested subsection's own lighter divider (reading as one doubled-up
    /// line). The divider must instead be a sibling of that VStack, so the
    /// outer `adjustmentContent` `VStack(alignment: .leading, spacing: 12)`
    /// supplies a consistent 12pt gap on both sides of it automatically, in
    /// both the collapsed and expanded state.
    func testLevel1DividerIsASiblingOfTheHeaderContentStackNotGluedInsideIt() throws {
        let source = try Self.inspectorSource()

        guard let funcRange = source.range(of: "private func inspectorGroup") else {
            XCTFail("expected InspectorView to still declare the shared inspectorGroup(...) builder")
            return
        }
        guard let nextFuncRange = source.range(of: "\n    private func", range: funcRange.upperBound..<source.endIndex) else {
            XCTFail("expected another private func declaration after inspectorGroup(...) to bound its body")
            return
        }
        let functionBody = String(source[funcRange.lowerBound..<nextFuncRange.lowerBound])

        let fullRange = NSRange(functionBody.startIndex..<functionBody.endIndex, in: functionBody)
        let dedentedDividerRegex = try NSRegularExpression(pattern: "^ {8}Divider\\(\\)$", options: [.anchorsMatchLines])
        let nestedDividerRegex = try NSRegularExpression(pattern: "^ {12}Divider\\(\\)$", options: [.anchorsMatchLines])

        XCTAssertEqual(
            dedentedDividerRegex.numberOfMatches(in: functionBody, range: fullRange), 1,
            "the trailing Divider() must be dedented to the same indentation as the header/content " +
            "VStack (a sibling of it), so the outer adjustmentContent VStack's own 12pt spacing applies " +
            "uniformly before and after it"
        )
        XCTAssertEqual(
            nestedDividerRegex.numberOfMatches(in: functionBody, range: fullRange), 0,
            "Divider() must not remain nested as the last child inside the spacing-0 header/content VStack"
        )
    }

    func testInspectorViewDoesNotDeclareItsOwnSeparateFieldVocabulary() throws {
        let source = try Self.inspectorSource()
        XCTAssertFalse(source.contains("static let toneKinds: [AdjustmentKind] = [\n"),
                       "tone kinds must be derived from InspectorCatalog, not hand-duplicated")
    }
}
