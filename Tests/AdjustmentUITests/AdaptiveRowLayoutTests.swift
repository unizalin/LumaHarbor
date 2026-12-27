import XCTest
@testable import AdjustmentUI

/// Inspector hierarchy/typography spec (2026-09-14) §5.4: rows switch
/// composition at a fixed width threshold instead of continuously scaling
/// type. Pure model, independent of any SwiftUI measurement.
final class AdaptiveRowLayoutTests: XCTestCase {
    func testWidthAtOrAboveThresholdUsesInlineComposition() {
        XCTAssertEqual(AdaptiveRowLayout.composition(forAvailableWidth: 340), .inline)
        XCTAssertEqual(AdaptiveRowLayout.composition(forAvailableWidth: 440), .inline)
        XCTAssertEqual(AdaptiveRowLayout.composition(forAvailableWidth: 1000), .inline)
    }

    func testWidthBelowThresholdUsesStackedComposition() {
        XCTAssertEqual(AdaptiveRowLayout.composition(forAvailableWidth: 339.9), .stacked)
        XCTAssertEqual(AdaptiveRowLayout.composition(forAvailableWidth: 300), .stacked)
        XCTAssertEqual(AdaptiveRowLayout.composition(forAvailableWidth: 0), .stacked)
    }

    func testAccessibilityTextStacksTheLabelEvenWhenThePaneIsWide() {
        XCTAssertEqual(AdaptiveRowLayout.composition(forAvailableWidth: 600, isAccessibilitySize: true), .stacked)
    }

    func testLargeValueMovesActionsOntoTheirOwnLineWhenNeeded() {
        XCTAssertFalse(AdaptiveRowLayout.stacksActions(availableWidth: 260, valueWidth: 96, actionsWidth: 144, spacing: 6))
        XCTAssertTrue(AdaptiveRowLayout.stacksActions(availableWidth: 260, valueWidth: 160, actionsWidth: 144, spacing: 6))
    }

    /// 834 and 744 points are portrait on the 11-inch iPad and the iPad mini.
    func testTheWidePortraitPanelShowsTwoColumns() {
        let twoColumns = AdaptiveRowLayout.stackedWidthThreshold * 2 + AdjustmentColumns.spacing
        XCTAssertEqual(AdjustmentColumns.count(forWidth: twoColumns), 2)
        XCTAssertEqual(AdjustmentColumns.count(forWidth: twoColumns - 0.1), 1)
        XCTAssertEqual(AdjustmentColumns.count(forWidth: 340), 1, "the landscape panel keeps one column")
    }

    /// The label column is never narrower than one word, so a word cannot break.
    func testTheWidestWordIgnoresTextThatCanBreakAnywhere() {
        XCTAssertEqual(AdjustmentRowLabel.widestWord(in: "Noise Reduction"), "Reduction")
        XCTAssertEqual(AdjustmentRowLabel.widestWord(in: "雜訊抑制"), "")
        XCTAssertEqual(AdjustmentRowLabel.widestWord(in: "RGB 曲線"), "RGB")
    }

    func testThresholdIsExactly340Points() {
        XCTAssertEqual(AdaptiveRowLayout.stackedWidthThreshold, 340)
    }
}
