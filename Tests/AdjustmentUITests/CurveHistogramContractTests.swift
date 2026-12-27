import Foundation
import XCTest

final class CurveHistogramContractTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: Self.root.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    func testCurvePanelKeepsTheInteractiveGraphAndGestureLifecycle() throws {
        let source = try source("Sources/AdjustmentUI/CurveAdjustmentPanel.swift")

        XCTAssertTrue(source.contains("ToneCurveGraph("))
        XCTAssertTrue(source.contains("ToneCurveChannel.allCases"))
        XCTAssertTrue(source.contains("Canvas"))
        XCTAssertTrue(source.contains("DragGesture(minimumDistance: 0)"))
        XCTAssertTrue(source.contains("editor.beginAdjustmentGesture()"))
        XCTAssertTrue(source.contains("editor.endAdjustmentGesture()"))
        XCTAssertTrue(source.contains("Button(L10n.t(\"Reset Channel\")"))
        XCTAssertTrue(source.contains("Button(L10n.t(\"Reset All\")"))
    }

    func testCurveChannelPickerFallsBackToAMenuInNarrowColumns() throws {
        let source = try source("Sources/AdjustmentUI/CurveAdjustmentPanel.swift")

        XCTAssertTrue(source.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(source.contains(".pickerStyle(.segmented)"))
        XCTAssertTrue(source.contains(".pickerStyle(.menu)"))
        XCTAssertTrue(source.contains(".frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight, alignment: .leading)"))
        XCTAssertTrue(source.contains(".panelLink()"))
    }

    /// A frame around a text button adds space, but only the text takes the tap.
    func testTextButtonsInPanelsTakeTheTapInTheirWholeHeight() throws {
        let controls = try source("Sources/AdjustmentUI/TouchPanelControls.swift")
        let style = try XCTUnwrap(controls.components(separatedBy: "private struct PanelLinkButtonStyle").last?
            .components(separatedBy: "#endif").first)
        XCTAssertTrue(style.contains("minHeight: 44"))
        XCTAssertTrue(style.contains(".contentShape(Rectangle())"))
        let masks = try source("Sources/AdjustmentUI/LocalAdjustmentsPanel.swift")
        XCTAssertGreaterThanOrEqual(
            masks.components(separatedBy: ".panelLink(").count + masks.components(separatedBy: ".sectionAction()").count - 2, 8
        )
        XCTAssertTrue(controls.contains("#if os(iOS)\n        panelLink(alignment: .trailing)"))
        XCTAssertFalse(masks.contains(".disabled(editor.photo == nil)\n        .frame(minHeight: 44)"))
    }

    func testPadInfoDomainUsesTheSharedHistogramInsteadOfAPlaceholder() throws {
        let host = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift")
        let inlinedHost = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorInfoViews.swift")

        XCTAssertTrue(host.contains("histogram: editor.histogram, vectorscope: editor.vectorscope, isExpanded: $infoSections.histogram"))
        XCTAssertFalse(host.contains("EXIF metadata and histogram are not yet wired."))
        XCTAssertTrue(inlinedHost.contains("HistogramPanel(histogram: histogram, vectorscope: vectorscope, isExpanded: $isExpanded)"))
    }

    func testHistogramModePickerUsesPlatformTouchMetrics() throws {
        let source = try source("Sources/AdjustmentUI/HistogramPanel.swift")

        XCTAssertTrue(
            source.contains(".frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)"),
            "histogram mode switching must use 44pt on iPad while retaining the Mac metric"
        )
    }
}
