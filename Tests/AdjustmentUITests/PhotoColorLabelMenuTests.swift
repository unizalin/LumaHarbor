import XCTest
import PhotoLibraryCore
import SwiftUI
@testable import AdjustmentUI
#if os(iOS)
import UIKit
#endif

final class PhotoColorLabelMenuTests: XCTestCase {
    typealias Selection = PhotoColorLabelMenu.Selection

    func testEachLabelHasItsOwnColorAndOnlyTheSelectedLabelShowsACheck() {
        let swatches: [(PhotoColorLabel, Color)] = [
            (.red, .red), (.yellow, .yellow), (.green, .green), (.blue, .blue), (.purple, .purple)
        ]
        XCTAssertEqual(PhotoColorLabel.allCases.count, swatches.count)
        for (selected, expected) in swatches {
            XCTAssertEqual(selected.swatch, expected)
            let selection = Selection.uniform(selected)
            XCTAssertEqual(selection.symbol(for: nil), "circle")
            for (option, _) in swatches {
                XCTAssertEqual(selection.symbol(for: option), option == selected ? "checkmark.circle.fill" : "circle.fill")
            }
        }
    }

    func testUnlabeledMixedAndUnavailableAreDistinct() {
        XCTAssertEqual(Selection.uniform(nil).symbol(for: nil), "checkmark")
        for selection in [Selection.mixed, .unavailable] {
            XCTAssertEqual(selection.symbol(for: nil), "circle")
        }
        for color in PhotoColorLabel.allCases {
            for selection in [Selection.mixed, .unavailable, .uniform(nil)] {
                XCTAssertEqual(selection.symbol(for: color), "circle.fill")
            }
        }
    }

    #if os(iOS)
    @MainActor
    func testMenuImagesKeepOriginalRendering() throws {
        for color in PhotoColorLabel.allCases {
            for selection in [Selection.mixed, .uniform(color)] {
                let icon = try XCTUnwrap(PhotoColorLabelMenu.swatchImage(for: color, selection: selection))
                XCTAssertEqual(icon.renderingMode, .alwaysOriginal)
            }
        }
    }
    #endif
}
