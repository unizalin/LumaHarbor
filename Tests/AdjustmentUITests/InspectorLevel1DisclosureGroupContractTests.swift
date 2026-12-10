@testable import AdjustmentUI
import Foundation
import SwiftUI
import XCTest

/// T4b: Mac and iPad now render every Level 1 group through the one shared
/// `InspectorLevel1DisclosureGroup`. These contracts used to be parsed out of
/// Mac's `InspectorView.inspectorGroup(...)`; they now apply once to the
/// shared component, and the Mac/iPad chrome differences are checked as
/// `InspectorLevel1Style` values instead of source text.
final class InspectorLevel1DisclosureGroupContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private static func componentSource() throws -> String {
        try String(
            contentsOf: repositoryRootURL.appendingPathComponent("Sources/AdjustmentUI/InspectorLevel1DisclosureGroup.swift"),
            encoding: .utf8
        )
    }

    // MARK: Style values (behavior)

    func testSidebarStyleKeepsTheMacChrome() {
        let style = InspectorLevel1Style.sidebar
        XCTAssertEqual(style.headerAlignment, .center, "Mac centers the chevron against title and summary")
        XCTAssertFalse(style.drawsDivider, "Mac draws a full-strength sibling divider itself")
        XCTAssertNil(style.disclosureAnimation, "Mac disclosure is not animated")
    }

    func testStandardStyleKeepsTheIPadChrome() {
        let style = InspectorLevel1Style.standard
        XCTAssertEqual(style.headerAlignment, .firstTextBaseline)
        XCTAssertTrue(style.drawsDivider)
        XCTAssertNotNil(style.disclosureAnimation)
    }

    // MARK: Layout contracts moved from InspectorView

    /// 2026-09-14 acceptance: content inset must be the title-relative
    /// constant and apply only to the expanded content, never through a
    /// native `DisclosureGroup`.
    func testExpandedContentIsIndentedRelativeToItsOwnHeader() throws {
        let source = try Self.componentSource()
        XCTAssertFalse(source.contains("DisclosureGroup {"))
        XCTAssertFalse(source.contains(" DisclosureGroup("))
        let expanded = try XCTUnwrap(source.range(of: "if isExpanded {"))
        let tail = source[expanded.upperBound...]
        XCTAssertTrue(tail.contains("content()"))
        XCTAssertTrue(tail.contains(".padding(.leading, InspectorHierarchyMetrics.level1ContentLeadingInset)"))
    }

    /// The whole header row keeps a 44pt hit height, the blank gap belongs
    /// to the toggle button, and trailing accessories are siblings of the
    /// toggle button so tapping them never toggles disclosure.
    func testHeaderRowHasAFullHitTargetAndKeepsAccessoriesOutsideTheToggle() throws {
        let source = try Self.componentSource()
        XCTAssertTrue(source.contains(".frame(minHeight: InspectorHierarchyMetrics.level1MinRowHeight)"))

        let headerStart = try XCTUnwrap(source.range(of: "private var header: some View {"))
        let header = source[headerStart.upperBound...]
        let button = try XCTUnwrap(header.range(of: "Button {"))
        let style = try XCTUnwrap(header.range(of: ".buttonStyle(.plain)", range: button.upperBound..<header.endIndex))
        let label = header[button.upperBound..<style.lowerBound]
        XCTAssertTrue(label.contains("Spacer(minLength: 8)"))
        XCTAssertTrue(label.contains(".contentShape(Rectangle())"))
        XCTAssertTrue(label.contains("minHeight: InspectorHierarchyMetrics.level1MinRowHeight"))
        XCTAssertFalse(label.contains("trailing()"), "accessories must not be nested inside the toggle button")

        let body = try XCTUnwrap(source.range(of: "public var body: some View {"))
        let bodyText = source[body.upperBound..<headerStart.lowerBound]
        XCTAssertTrue(bodyText.contains("trailing()"), "accessories render beside the header, in the body")
    }

    /// 2026-09-14 acceptance: the title uses the scaled 18pt metric outside
    /// the collapsed-only summary conditional, never `.subheadline`.
    func testTitleFontIsAppliedUnconditionallyAndUsesTheSharedSize() throws {
        let source = try Self.componentSource()
        XCTAssertTrue(source.contains(
            "@ScaledMetric(relativeTo: .headline) private var titleFontSize: CGFloat = InspectorHierarchyMetrics.level1TitleBaseSize"
        ))
        XCTAssertTrue(source.contains(
            "@ScaledMetric(relativeTo: .caption) private var summaryFontSize: CGFloat = InspectorHierarchyMetrics.level1SummaryBaseSize"
        ))
        XCTAssertFalse(source.contains(".subheadline"))
        XCTAssertFalse(source.contains(".font(.caption)"))
        let titleStack = try XCTUnwrap(source.range(of: "VStack(alignment: .leading, spacing: 2) {"))
        let summaryGate = try XCTUnwrap(source.range(of: "if !isExpanded", range: titleStack.upperBound..<source.endIndex))
        let titleOnly = source[titleStack.upperBound..<summaryGate.lowerBound]
        XCTAssertTrue(titleOnly.contains("Text(title)"))
        XCTAssertTrue(titleOnly.contains(".font(.system(size: titleFontSize, weight: .semibold))"))
    }

    /// Toggling disclosure only flips the host-owned binding; the component
    /// has no `EditorSession` dependency, so it cannot render, write
    /// history, or save.
    func testDisclosureToggleOnlyFlipsTheExpansionBinding() throws {
        let source = try Self.componentSource()
        XCTAssertFalse(source.contains("import EditorCore"))
        XCTAssertFalse(source.contains("EditorSession"))
        XCTAssertTrue(source.contains("isExpanded.toggle()"))
    }
}
