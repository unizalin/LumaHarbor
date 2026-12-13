import AppKit
import Carbon.HIToolbox
@testable import LumaHarborApp
import XCTest

@MainActor
final class PhotoDigitShortcutTests: XCTestCase {
    func testRoutesNumberRowAndKeypadDigitsToCuration() async throws {
        let numberRow = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                         kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        let keypad = [kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
                      kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
        let expected: [PhotoDigitShortcut] = (0...5).map(PhotoDigitShortcut.rating)
            + [.colorLabel(.red), .colorLabel(.yellow), .colorLabel(.green), .colorLabel(.blue)]

        for (digit, expectedAction) in expected.enumerated() {
            XCTAssertEqual(try action(numberRow[digit], characters: String(digit)), expectedAction)
            XCTAssertEqual(try action(keypad[digit], characters: String(digit), modifiers: .numericPad), expectedAction)
        }
    }

    func testZhuyinCharactersDoNotChangePhysicalDigitShortcuts() async throws {
        XCTAssertEqual(try action(kVK_ANSI_5, characters: "ㄓ"), .rating(5))
        XCTAssertEqual(try action(kVK_ANSI_6, characters: "ˊ"), .colorLabel(.red))
        XCTAssertNil(try action(kVK_ANSI_A, characters: "5"))
    }

    func testLeavesTextInputAndModifiedDigitsAlone() async throws {
        for key in [kVK_ANSI_5, kVK_ANSI_Keypad6] {
            XCTAssertNil(try action(key, firstResponder: NSTextField(frame: .zero)))
            XCTAssertNil(try action(key, firstResponder: NSTextView(frame: .zero)))
            for modifier: NSEvent.ModifierFlags in [.command, .control, .option, .shift] {
                XCTAssertNil(try action(key, modifiers: modifier))
            }
        }
    }

    func testLeavesComposingTextAlone() async throws {
        let client = CompositionClient()
        XCTAssertEqual(try action(kVK_ANSI_5, firstResponder: client), .rating(5))
        client.setMarkedText("ㄓ", selectedRange: NSRange(location: 0, length: 1),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertNil(try action(kVK_ANSI_5, firstResponder: client))
        client.unmarkText()
        XCTAssertEqual(try action(kVK_ANSI_5, firstResponder: client), .rating(5))
    }

    func testDigitRepeatsAreSwallowedWithoutHandlingTheActionAgain() async throws {
        var handled: [PhotoDigitShortcut] = []
        let handle: (PhotoDigitShortcut) -> Void = { handled.append($0) }
        for key in [kVK_ANSI_5, kVK_ANSI_Keypad6] {
            let initial = try keyEvent(key)
            let repeated = try keyEvent(key, isARepeat: true)
            XCTAssertNil(PhotoDigitShortcut.route(initial, firstResponder: nil, isEnabled: { true }, handle: handle))
            XCTAssertNil(PhotoDigitShortcut.route(repeated, firstResponder: nil, isEnabled: { true }, handle: handle))
        }
        XCTAssertEqual(handled, [.rating(5), .colorLabel(.red)])
    }

    func testDigitsPassThroughWhenShortcutsAreInactive() async throws {
        var isEnabled = false
        var handled: [PhotoDigitShortcut] = []
        let route: (NSEvent) -> NSEvent? = { event in
            PhotoDigitShortcut.route(event, firstResponder: nil, isEnabled: { isEnabled }) {
                handled.append($0)
            }
        }
        for key in [kVK_ANSI_5, kVK_ANSI_Keypad6] {
            let initial = try keyEvent(key)
            let repeated = try keyEvent(key, isARepeat: true)
            XCTAssertTrue(route(initial) === initial)
            XCTAssertTrue(route(repeated) === repeated)
            isEnabled = true
            XCTAssertNil(route(initial))
            isEnabled = false
            XCTAssertTrue(route(repeated) === repeated)
        }
        XCTAssertEqual(handled, [.rating(5), .colorLabel(.red)])
    }

    func testRepeatsOutsideShortcutContextArePassedThrough() async throws {
        let digit = try keyEvent(kVK_ANSI_6, isARepeat: true)
        let nonDigit = try keyEvent(kVK_ANSI_A, isARepeat: true)
        let handle: (PhotoDigitShortcut) -> Void = { _ in
            XCTFail("A typing event must not invoke the shortcut handler")
        }
        let typing = PhotoDigitShortcut.route(digit, firstResponder: NSTextView(), isEnabled: { true }, handle: handle)
        let other = PhotoDigitShortcut.route(nonDigit, firstResponder: nil, isEnabled: { true }, handle: handle)
        XCTAssertTrue(typing === digit)
        XCTAssertTrue(other === nonDigit)
    }

    private func action(
        _ keyCode: Int,
        characters: String = "",
        modifiers: NSEvent.ModifierFlags = [],
        firstResponder: NSResponder? = nil
    ) throws -> PhotoDigitShortcut? {
        let event = try keyEvent(keyCode, characters: characters, modifiers: modifiers)
        return PhotoDigitShortcut.action(for: event, firstResponder: firstResponder)
    }

    private func keyEvent(
        _ keyCode: Int, characters: String = "", modifiers: NSEvent.ModifierFlags = [], isARepeat: Bool = false
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: isARepeat, keyCode: UInt16(keyCode)
        ))
    }
}

private final class CompositionClient: NSResponder, NSTextInputClient {
    private var marked = NSRange(location: NSNotFound, length: 0)

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = selectedRange
    }

    func unmarkText() { marked = NSRange(location: NSNotFound, length: 0) }
    func hasMarkedText() -> Bool { marked.location != NSNotFound }
    func markedRange() -> NSRange { marked }
    func selectedRange() -> NSRange { marked }
    func insertText(_ string: Any, replacementRange: NSRange) {}
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect { .zero }
    func characterIndex(for point: NSPoint) -> Int { 0 }
}
