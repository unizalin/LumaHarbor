#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import AdjustmentUI

@MainActor
final class BrandViewsTests: XCTestCase {
    private func height(of view: some View, width: CGFloat) -> CGFloat {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 0)).height
    }

    /// The first version of the About window was as tall as its texts, so nobody saw the artwork.
    func testAWindowThatMeasuresItsContentLeavesRoomForTheArtwork() {
        let height = height(of: AboutAppContent().frame(width: 340), width: 340)
        XCTAssertGreaterThan(height, 210)
        XCTAssertLessThan(height, 300)
    }

    /// The smallest place for the first-run screen still shows the whole wordmark.
    func testTheFirstRunScreenShrinksWithoutLosingItsShape() {
        let wide = height(of: BrandHeader(symbol: .appSymbol, symbolWidth: 148, wordmark: .appWordmark, wordmarkWidth: 264), width: 400)
        let narrow = height(of: BrandHeader(symbol: .appSymbol, symbolWidth: 148, wordmark: .appWordmark, wordmarkWidth: 264), width: 120)
        XCTAssertGreaterThan(wide, 180)
        XCTAssertLessThan(narrow, wide)
        XCTAssertGreaterThan(narrow, 120)
    }
}
#endif
