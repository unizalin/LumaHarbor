import AppKit
@testable import LumaHarborApp
import XCTest

@MainActor
final class PhotoDigitShortcutTests: XCTestCase {
    func testRoutesUnmodifiedDigitsToCuration() async {
        for rating in 0...5 {
            XCTAssertEqual(action(String(rating)), .rating(rating))
        }
        XCTAssertEqual(action("6"), .colorLabel(.red))
        XCTAssertEqual(action("7"), .colorLabel(.yellow))
        XCTAssertEqual(action("8"), .colorLabel(.green))
        XCTAssertEqual(action("9", modifiers: .numericPad), .colorLabel(.blue))
    }

    func testLeavesTextInputAndModifiedDigitsAlone() async {
        for digit in ["0", "6"] {
            XCTAssertNil(action(digit, firstResponder: NSTextField(frame: .zero)))
            XCTAssertNil(action(digit, firstResponder: NSTextView(frame: .zero)))
            XCTAssertNil(action(digit, modifiers: .command))
            XCTAssertNil(action(digit, modifiers: .shift))
        }
        XCTAssertNil(action("10"))
        XCTAssertNil(action("a"))
    }

    private func action(
        _ characters: String,
        modifiers: NSEvent.ModifierFlags = [],
        firstResponder: NSResponder? = nil
    ) -> PhotoDigitShortcut? {
        PhotoDigitShortcut.action(for: characters, modifiers: modifiers, firstResponder: firstResponder)
    }
}
