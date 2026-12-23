import CoreGraphics
import EditorCore
import Foundation
import RawProcessingCore
import XCTest
@testable import AdjustmentUI

final class FirstEditGuideGeometryTests: XCTestCase {
    func testStraightGuidesStandAtTheirShares() {
        func shares(_ guide: FirstEditGuide) -> [Double] {
            FirstEditGuideGeometry.lines(for: guide, isTall: false, spiralTurn: 0)
                .filter { $0[0].x == $0[1].x }.map { $0[0].x }
        }
        XCTAssertEqual(shares(.off), [])
        XCTAssertEqual(shares(.centered), [0.5])
        XCTAssertEqual(shares(.thirds), [1.0 / 3, 2.0 / 3])
        XCTAssertEqual(shares(.golden)[0], 0.382, accuracy: 0.001)
        XCTAssertEqual(shares(.golden)[1], 0.618, accuracy: 0.001)
    }

    func testTheSpiralIsOneCurveInsideTheFrameForEveryTurn() throws {
        for isTall in [false, true] {
            var ends: Set<[Int]> = []
            for turn in 0..<4 {
                let line = try XCTUnwrap(
                    FirstEditGuideGeometry.lines(for: .spiral, isTall: isTall, spiralTurn: turn).first
                )
                for point in line {
                    XCTAssertTrue((-1e-9...1 + 1e-9).contains(point.x) && (-1e-9...1 + 1e-9).contains(point.y))
                }
                for (a, b) in zip(line, line.dropFirst()) {
                    XCTAssertLessThan(hypot(a.x - b.x, a.y - b.y), 0.11, "The arcs must join")
                }
                let end = try XCTUnwrap(line.last)
                // It winds into one of the four golden crossings.
                XCTAssertEqual(abs(end.x - 0.5), 0.2236, accuracy: 0.03)
                XCTAssertEqual(abs(end.y - 0.5), 0.2236, accuracy: 0.03)
                ends.insert([end.x < 0.5 ? 0 : 1, end.y < 0.5 ? 0 : 1])
            }
            XCTAssertEqual(ends.count, 4)
        }
    }

    func testEveryRefusalHasItsOwnText() {
        XCTAssertEqual(Set(FirstEditCloudRefusal.allCases.map(\.explanation)).count, FirstEditCloudRefusal.allCases.count)
    }

    /// The entry must stay hidden until the user turns it on.
    func testTheTrialIsOffByDefaultOnBothPlatforms() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in [
            "Sources/LumaHarborApp/Views/InspectorView.swift", "Sources/LumaHarborApp/Views/SettingsView.swift",
            "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift",
            "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibrarySettingsView.swift"
        ] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(source.contains("@AppStorage(FirstEditPreference.storageKey)"), path)
            XCTAssertTrue(source.contains("private var isFirstEditOn = false"), path)
            let isSwitch = path.contains("Settings")
            XCTAssertEqual(source.contains("FirstEditPreferenceToggle(isOn: $isFirstEditOn)"), isSwitch, path)
            // A running analysis keeps its Cancel button when the switch goes off.
            let entry = path.contains("Pad") ? "editor.firstEdit" : "model.editor.firstEdit"
            XCTAssertEqual(source.contains("if isFirstEditOn || \(entry) != nil { FirstEditStartPanel("), !isSwitch, path)
        }
    }
}
