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

    func testTheHorizonLineStandsAtItsHeightOrGivesLevelLines() {
        func heights(_ height: Double?) -> [Double] {
            FirstEditGuideGeometry.lines(for: .horizon, isTall: false, spiralTurn: 0, horizonHeight: height).map {
                XCTAssertEqual($0[0].y, $0[1].y)
                return $0[0].y
            }
        }
        XCTAssertEqual(heights(0.4), [0.4])
        XCTAssertEqual(heights(1.2), [], "the crop may leave the horizon out")
        XCTAssertEqual(heights(nil).count, 5)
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

    /// Both platforms show the tab from the start, and Settings hides it on both.
    func testTheTabFollowsOneSharedSettingOnBothPlatforms() throws {
        XCTAssertTrue(FirstEditPreference.defaultValue)
        XCTAssertFalse(FirstEditPreference.showsTab(isOn: false, isRunning: false))
        XCTAssertTrue(FirstEditPreference.showsTab(isOn: false, isRunning: true), "Cancel must stay in reach")
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in [
            "Sources/LumaHarborApp/Views/InspectorView.swift", "Sources/LumaHarborApp/Views/SettingsView.swift",
            "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift",
            "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibrarySettingsView.swift"
        ] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(source.contains("@AppStorage(FirstEditPreference.storageKey)"), path)
            XCTAssertTrue(source.contains("private var isFirstEditOn = FirstEditPreference.defaultValue"), path)
            let isSwitch = path.contains("Settings")
            XCTAssertEqual(source.contains("FirstEditPreferenceToggle(isOn: $isFirstEditOn)"), isSwitch, path)
            let entry = path.contains("Pad") ? "editor.firstEdit" : "model.editor.firstEdit"
            XCTAssertEqual(source.contains("showsTab(isOn: isFirstEditOn, isRunning: \(entry) != nil)"), !isSwitch, path)
            XCTAssertEqual(source.components(separatedBy: "FirstEditStartPanel(").count - 1, isSwitch ? 0 : 1, path)
        }
    }
}
