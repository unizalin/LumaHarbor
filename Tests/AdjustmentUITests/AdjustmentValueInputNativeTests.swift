#if os(macOS)
import SwiftUI
import XCTest
@testable import AdjustmentUI

@MainActor
private final class ComposingAdjustmentTextView: NSTextView {
    override func hasMarkedText() -> Bool { true }
}

@MainActor
final class AdjustmentValueInputNativeTests: XCTestCase {
    func testMacNativeInputKeepsVisiblePointerNudgeButtons() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/AdjustmentUI/AdjustmentValueInput.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("stepButton(systemName: \"minus\""))
        XCTAssertTrue(source.contains("stepButton(systemName: \"plus\""))
        XCTAssertFalse(source.contains("#if os(iOS)\n            stepButton"))
        XCTAssertFalse(source.contains(".foregroundStyle(Color.white)"))
    }

    func testNumericInputPaletteMeetsTextContrastInBothAppearances() {
        for isDark in [false, true] {
            for increasedContrast in [false, true] {
                let palette = InputPalette(isDark: isDark, increasedContrast: increasedContrast)
                for foreground in [palette.text, palette.supportingText, palette.errorText] {
                    XCTAssertGreaterThanOrEqual(contrast(foreground, palette.fieldBackground), 4.5)
                    XCTAssertGreaterThanOrEqual(contrast(foreground, isDark ? 0x202124 : 0xffffff), 4.5)
                }
                XCTAssertGreaterThanOrEqual(contrast(palette.border, palette.fieldBackground), 3)
            }
        }
    }

    private func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        func luminance(_ rgb: UInt32) -> Double {
            let channels = [16, 8, 0].map { shift in
                let channel = Double((rgb >> shift) & 0xff) / 255
                return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
        }
        let a = luminance(first)
        let b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testControllerSubmitsChangedNativeDraftOnceAndBlurIsIdempotent() {
        var value = 6500.0
        var writes: [Double] = []
        let controller = AdjustmentInputController(
            value: Binding(get: { value }, set: { value = $0; writes.append($0) }),
            range: 2000...50000, fractionDigits: 0,
            identity: AnyHashable("photo-A-temperature"), revision: 0, unit: "K"
        )
        controller.focus()
        controller.edit("7000")
        controller.submit()
        controller.submit()
        XCTAssertEqual(value, 7000)
        XCTAssertEqual(writes, [7000])
    }

    func testReturnCommitsAndReleasesTheNativeFieldEditor() throws {
        _ = NSApplication.shared
        var value = 3_200.0
        let controller = AdjustmentInputController(
            value: Binding(get: { value }, set: { value = $0 }),
            range: 2_000...50_000, fractionDigits: 0, identity: "white-balance", revision: 0, unit: "K"
        )
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 80),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let field = NSTextField()
        let coordinator = AdjustmentNativeTextField.Coordinator(controller)
        field.delegate = coordinator
        window.contentView = field
        let textView = try XCTUnwrap(window.fieldEditor(true, for: field) as? NSTextView)
        XCTAssertTrue(window.makeFirstResponder(textView))
        controller.focus()
        controller.edit("3500")

        XCTAssertTrue(coordinator.control(field, textView: textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))

        XCTAssertEqual(value, 3_500)
        XCTAssertFalse(window.firstResponder === textView)
    }

    func testReturnDuringIMECompositionLeavesTheNumericDraftUnsubmitted() {
        var value = 0.0
        let controller = AdjustmentInputController(
            value: Binding(get: { value }, set: { value = $0 }),
            range: 0...1, fractionDigits: 1, identity: "luminance-minimum", revision: 0, unit: ""
        )
        let coordinator = AdjustmentNativeTextField.Coordinator(controller)
        controller.focus()
        controller.edit("0.5")

        let handled = coordinator.control(
            NSTextField(), textView: ComposingAdjustmentTextView(),
            doCommandBy: #selector(NSResponder.insertNewline(_:))
        )

        XCTAssertFalse(handled)
        XCTAssertEqual(value, 0)
        XCTAssertTrue(controller.state.isEditing)
        XCTAssertNil(controller.state.error)
    }

    func testLuminanceMinimumAcceptsIMEWidthAndDecimalVariantsAndClearsValidation() async {
        for draft in ["0.5", "0,5", "０．５", "０，５", "٠٫٥"] {
            var value = 0.0
            var writes: [Double] = []
            let controller = AdjustmentInputController(
                value: Binding(get: { value }, set: { value = $0; writes.append($0) }),
                range: 0...1, fractionDigits: 1, identity: "luminance-minimum", revision: 0, unit: ""
            )
            controller.focus()
            controller.edit("not a number")
            controller.submit()
            XCTAssertEqual(controller.state.error, .invalidNumber)

            controller.focus()
            controller.edit(draft)
            controller.submit()
            controller.submit()
            await Task.yield()

            XCTAssertEqual(value, 0.5, draft)
            XCTAssertEqual(writes, [0.5], draft)
            XCTAssertNil(controller.state.error, draft)
            XCTAssertNil(controller.presentation.message, draft)
        }
    }

    func testControllerRejectsOutOfRangeAndRendersNativeTextAndHelp() {
        var value = 6500.0
        let controller = AdjustmentInputController(
            value: Binding(get: { value }, set: { value = $0 }),
            range: 2000...50000, fractionDigits: 0,
            identity: AnyHashable("photo-A-temperature"), revision: 0, unit: "K"
        )
        var rendered: (String, String?)?
        controller.render = { rendered = ($0, $1) }
        controller.focus()
        controller.edit("60000")
        controller.submit()
        XCTAssertEqual(value, 6500)
        XCTAssertEqual(rendered?.0, "6500")
        XCTAssertTrue(rendered?.1?.contains("2000") == true)
        XCTAssertTrue(rendered?.1?.contains("50000") == true)
    }
}
#endif
