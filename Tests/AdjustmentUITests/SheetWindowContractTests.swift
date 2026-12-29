import AppKit
import Localization
import SwiftUI
import XCTest
@testable import AdjustmentUI

/// The Mac windows share one layout, so that a change of it reaches all of them.
final class SheetWindowContractTests: XCTestCase {
    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheMacWindowsUseTheSharedLayout() throws {
        for (path, count) in [
            ("LumaHarborApp/Views/LibraryFilterSheets", 2), ("LumaHarborApp/Views/ImportPresetSheet", 1),
            ("AdjustmentUI/AdjustmentSettingsSheet", 1), ("AdjustmentUI/LightroomImportView", 1),
            ("AdjustmentUI/LocalAdjustmentsPanel", 1), ("AdjustmentUI/StarStackWindow", 1),
            ("AdjustmentUI/SkyColorWindow", 1)
        ] {
            let source = try Self.source("Sources/\(path).swift")
            XCTAssertEqual(source.components(separatedBy: "SheetWindow(\n").count - 1, count, path)
        }
        for path in ["LibraryFilterSheets", "SettingsView"] {
            let source = try Self.source("Sources/LumaHarborApp/Views/\(path).swift")
            XCTAssertFalse(source.contains("Form {"), path)
            XCTAssertTrue(source.contains("SheetRow(L10n.t("), path)
        }
    }

    func testTheWayOutIsOnTheLeftAndTheMainActionOnTheRight() throws {
        let window = try Self.source("Sources/AdjustmentUI/SheetWindow.swift")
        let leave = try XCTUnwrap(window.range(of: "button(leave).keyboardShortcut(.cancelAction)"))
        let space = try XCTUnwrap(window.range(of: "Spacer()\n", range: leave.upperBound..<window.endIndex))
        XCTAssertNotNil(window.range(of: "button(main).keyboardShortcut(.defaultAction)", range: space.upperBound..<window.endIndex))
        XCTAssertTrue(window.contains(".panelTitle(.page)"))
    }

    /// Spanish and Japanese need more room than the row has.
    @MainActor
    func testLongChoicesBecomeAMenuInsteadOfAWiderWindow() {
        func controls(_ titles: [String]) -> [NSView] {
            let host = NSHostingView(rootView: SheetWindow("Title", leave: nil) {
                SheetRow("Name") {
                    Picker("", selection: .constant(titles[0])) { ForEach(titles, id: \.self) { Text($0).tag($0) } }
                        .sheetChoices()
                }
            })
            host.frame = NSRect(x: 0, y: 0, width: 440, height: 200)
            host.layoutSubtreeIfNeeded()
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            for view in all(host) where view is NSControl {
                let frame = view.convert(view.bounds, to: host)
                XCTAssertGreaterThanOrEqual(frame.minX, 20, titles[0])
                XCTAssertLessThanOrEqual(frame.maxX, 420, titles[0])
            }
            return all(host)
        }
        XCTAssertTrue(controls(["One", "Two"]).contains { $0 is NSSegmentedControl })
        let long = controls(["Mis ajustes preestablecidos", "Esta biblioteca de fotos"])
        XCTAssertFalse(long.contains { $0 is NSSegmentedControl })
        XCTAssertTrue(long.contains { $0 is NSPopUpButton })
        // One choice alone can be too long as well. The menu then shortens it.
        XCTAssertTrue(controls([String(repeating: "Mis ajustes preestablecidos ", count: 4), "B"]).contains { $0 is NSPopUpButton })
    }

    /// In an open sheet a new `ViewThatFits` or lazy row made the window keep its
    /// small height, and the app hung with VoiceOver on. Both only happen in the
    /// app itself, not in a test, so this checks the two parts of the solution.
    func testTheStackingWindowHasAHostAndAHeightOfItsOwn() throws {
        let source = try Self.source("Sources/AdjustmentUI/StarStackWindow.swift")
        XCTAssertTrue(source.contains("SheetHost { window }"))
        XCTAssertTrue(source.contains(".frame(height: contentHeight.map"))
        XCTAssertFalse(source.contains("idealHeight"))
    }

    /// `ViewThatFits` builds the content again when it changes its mind. All
    /// pictures were then loaded once more, and the strip jumped to its start.
    func testTheLightroomWindowKeepsItsContentAtTheHeightLimit() throws {
        let source = try Self.source("Sources/AdjustmentUI/LightroomImportView.swift")
        XCTAssertFalse(source.contains("ViewThatFits(in: .vertical)"))
        XCTAssertTrue(source.contains(".frame(idealHeight: contentHeight, maxHeight: contentHeight)"))
    }

    /// The button once said "a copy", the word for the name of a duplicate.
    func testTheCopyButtonNamesAnAction() throws {
        for (language, action) in [
            ("zh-Hant", "複製"), ("zh-Hans", "复制"), ("de", "Kopieren"), ("fr", "Copier"), ("es", "Copiar"),
            ("ja", "コピー"), ("ko", "복사"), ("en", "Copy")
        ] {
            let strings = try Self.source("Sources/Localization/Resources/\(language).lproj/Localizable.strings")
            XCTAssertTrue(strings.contains("\"Copy (button)\" = \"\(action)\";"), language)
        }
        // In English both words are "Copy", so the label alone proves nothing.
        let sheet = try Self.source("Sources/AdjustmentUI/AdjustmentSettingsSheet.swift")
        XCTAssertTrue(sheet.contains("case .copy: L10n.t(\"Copy (button)\")"))
        let strings = try Self.source("Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings")
        XCTAssertTrue(strings.contains("\"Copy\" = \"副本\";"))
    }
}
