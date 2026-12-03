import Foundation
import XCTest

/// Keeps the shared mask inspector honest about the geometry fields exposed
/// by the renderer. The panel is source-checked here because SwiftUI's view
/// tree is not available to the headless test target.
final class AdvancedMaskPanelContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private static func panelSource() throws -> String {
        try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(
                "Sources/AdjustmentUI/LocalAdjustmentsPanel.swift",
                isDirectory: false
            ),
            encoding: .utf8
        )
    }

    func testPanelExposesGeometryControlsForEveryParametricMask() throws {
        let source = try Self.panelSource()

        for field in [
            "geometry.x",
            "geometry.y",
            "geometry.radius",
            "geometry.radialRadiusY",
            "geometry.feather",
            "geometry.luminanceMin",
            "geometry.luminanceMax",
            "geometry.colorTargetHue",
            "geometry.colorHueTolerance"
        ] {
            XCTAssertTrue(source.contains(field), "selected mask panel must expose \(field)")
        }
    }

    func testPanelKeepsLuminanceBoundsOrdered() throws {
        let source = try Self.panelSource()
        XCTAssertTrue(source.contains("luminanceMin = Swift.min"))
        XCTAssertTrue(source.contains("luminanceMax = Swift.max"))
    }

    func testSelectingNonLinearMaskLeavesLinearCanvasEditingMode() throws {
        let source = try Self.panelSource()
        XCTAssertTrue(source.contains("mask.kind == .linearGradient"))
        XCTAssertTrue(source.contains("editor.toolMode == .linearGradient"))
        XCTAssertTrue(source.contains("editor.setToolMode(.adjust)"))
    }

    func testEditMasksButtonRequiresASelectedLinearMask() throws {
        let source = try Self.panelSource()
        XCTAssertTrue(source.contains("selectedMaskIsLinear"))
        XCTAssertTrue(source.contains("!selectedMaskIsLinear"))
    }

    func testMaskAndSpotHealRowsExposeTheWholeStableTouchTarget() throws {
        let source = try Self.panelSource()
        let buttons = [
            ("func maskSelectionButton", "func maskActions", ".frame(minHeight: 44, alignment: .leading)"),
            ("func spotHealSelectionButton", "func spotHealActions", ".frame(minHeight: 44, alignment: .leading)"),
            ("func adjustmentBrushRow", "adjustment-brush-enabled-", ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)"),
            ("if showsBrushMaskPreview, selected", "brush-mask-preview-toggle", ".frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, alignment: .leading)")
        ]
        for (start, end, frame) in buttons {
            let startRange = try XCTUnwrap(source.range(of: start))
            let endRange = try XCTUnwrap(source.range(of: end, range: startRange.upperBound..<source.endIndex))
            let button = source[startRange.upperBound..<endRange.lowerBound]
            XCTAssertTrue(button.contains(frame), start)
            XCTAssertTrue(button.contains(".contentShape(Rectangle())"), start)
        }
    }
}
