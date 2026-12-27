@testable import AdjustmentUI
import Foundation
import SwiftUI
import XCTest

/// Mac and iPad draw every group through the one shared
/// `InspectorLevel1DisclosureGroup` and the header and frame below it.
final class InspectorLevel1DisclosureGroupContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private static func source(_ name: String) throws -> String {
        try String(
            contentsOf: repositoryRootURL.appendingPathComponent("Sources/AdjustmentUI/\(name).swift"), encoding: .utf8
        )
    }

    private static func componentSource() throws -> String { try source("InspectorLevel1DisclosureGroup") }

    private static func part(_ name: String) throws -> String {
        let source = try source("Level2DisclosureGroup")
        let start = try XCTUnwrap(source.range(of: "struct \(name)"))
        let end = source.range(of: "\n}\n", range: start.upperBound..<source.endIndex)?.lowerBound ?? source.endIndex
        return String(source[start.lowerBound..<end])
    }

    func testAGroupUsesTheSharedHeaderAndFrame() throws {
        let source = try Self.componentSource()
        XCTAssertTrue(source.contains("PanelSection(showsContent: isExpanded, isFirst: isFirst)"))
        XCTAssertTrue(source.contains("PanelDisclosureHeader("))
        XCTAssertFalse(source.contains(".font("))
        XCTAssertFalse(source.contains(".padding("))
    }

    /// The settings are in the tree only while the group is open, and keep the
    /// leading edge of the title.
    func testTheFrameShowsTheSettingsOnlyWhileOpenAndWithoutAnIndent() throws {
        let frame = try Self.part("PanelSection<")
        XCTAssertFalse(frame.contains("DisclosureGroup"))
        XCTAssertEqual(frame.components(separatedBy: "if showsContent {").count - 1, 3)
        XCTAssertFalse(frame.contains(".leading, Inspector"))
        XCTAssertTrue(frame.contains(".environment(\\.inspectorSectionDepth, depth + 1)"))
        XCTAssertTrue(frame.contains(".panelBox()"), "the Mac draws a box around a group")
    }

    /// The gap in the title row belongs to the toggle button. The section's
    /// own buttons are beside it, so a click on one never opens or closes.
    func testHeaderRowHasAFullHitTargetAndKeepsAccessoriesOutsideTheToggle() throws {
        let title = try Self.part("PanelSectionTitle")
        XCTAssertTrue(title.contains(".frame(maxWidth: .infinity, minHeight:"))
        XCTAssertTrue(title.contains("minHeight: InspectorHierarchyMetrics.headerRowHeight"))
        XCTAssertTrue(title.contains(".contentShape(Rectangle())"))

        let header = try Self.part("PanelDisclosureHeader<")
        let split = try XCTUnwrap(header.range(of: "private var titleButton: some View {"))
        XCTAssertTrue(header[..<split.lowerBound].contains("trailing()"))
        XCTAssertFalse(header[split.upperBound...].contains("trailing()"))
        XCTAssertTrue(header[split.upperBound...].contains(".buttonStyle(.plain)"))
    }

    /// The arrow repeats the title button. VoiceOver and the Tab key skip it.
    func testTheArrowIsNotASecondStopForVoiceOverOrTheKeyboard() throws {
        let header = try Self.part("PanelDisclosureHeader<")
        let arrow = try XCTUnwrap(header.range(of: "PanelArrow(isExpanded: isExpanded)"))
        let end = try XCTUnwrap(header.range(of: "private var titleButton"))
        let modifiers = header[arrow.upperBound..<end.lowerBound]
        XCTAssertTrue(modifiers.contains(".focusable(false)"))
        XCTAssertTrue(modifiers.contains(".accessibilityHidden(true)"))
    }

    /// Toggling only flips the binding of the host; the component has no
    /// `EditorSession` dependency, so it cannot render, write history, or save.
    func testDisclosureToggleOnlyFlipsTheExpansionBinding() throws {
        for source in [try Self.componentSource(), try Self.source("Level2DisclosureGroup")] {
            XCTAssertFalse(source.contains("import EditorCore"))
            XCTAssertFalse(source.contains("EditorSession"))
        }
        XCTAssertEqual(
            try Self.part("PanelDisclosureHeader<").components(separatedBy: "isExpanded.toggle()").count - 1, 2
        )
    }
}
