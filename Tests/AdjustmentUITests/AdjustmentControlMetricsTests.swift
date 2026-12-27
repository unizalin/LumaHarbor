import AppKit
import XCTest
@testable import AdjustmentUI

/// The sizes of a setting's row (user decision of 2026-12-27). These tests run on the macOS host, so they pin the macOS branch of
/// each constant; the iOS branch is exercised by the iPad Simulator
/// `xcodebuild` used elsewhere in this repo's verification, not by
/// `swift test` on macOS.
final class AdjustmentControlMetricsTests: XCTestCase {
    func testMacButtonsOfASettingKeepAPointerSizedTarget() {
        XCTAssertEqual(AdjustmentControlMetrics.nudgeHitTarget, 24)
        XCTAssertEqual(AdjustmentControlMetrics.resetHitTarget, 24)
    }

    func testMacNumericFieldShowsTheLongestValues() {
        let font = NSFont.monospacedDigitSystemFont(ofSize: AdjustmentControlMetrics.numericFontSize, weight: .regular)
        for value in ["-100.0", "+100.0", "50000", "+5.00"] {
            let width = (value as NSString).size(withAttributes: [.font: font]).width
            // While the field has the keyboard, a border of 2 points is inside each edge.
            XCTAssertLessThanOrEqual(width + 2 * AdjustmentValueInput.fieldPadding, AdjustmentControlMetrics.numericFieldWidth, value)
            XCTAssertLessThanOrEqual(width + 2 * 2, AdjustmentControlMetrics.numericFieldWidth, value)
        }
    }

    func testMacOSRowVerticalGapIsWithinTheSpecifiedRange() {
        XCTAssertTrue((6...8).contains(AdjustmentControlMetrics.rowVerticalGap), "macOS row vertical gap must be 6-8pt")
    }

    func testMacOSDoesNotReserveTheIPadMinimumHitTarget() {
        XCTAssertLessThan(AdjustmentControlMetrics.nudgeHitTarget, 44, "macOS pointer controls must not reserve the iPad-sized 44pt frame")
    }

    func testMacOSActionHeightStaysCompact() {
        XCTAssertEqual(AdjustmentControlMetrics.actionMinimumHeight, 28)
    }
}
