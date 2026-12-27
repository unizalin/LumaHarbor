import Foundation
import XCTest

/// All windows of the iPad app have one layout, and the library's places look
/// like it. The iPad app has no test target, so these tests read its source.
final class TouchWindowContractTests: XCTestCase {
    private static let pad = "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/"
    private static let shared = "Sources/AdjustmentUI/"

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testEveryWindowUsesTheSharedLayout() throws {
        for (path, count) in [
            (Self.pad + "PadEditorExportViews.swift", 2), (Self.pad + "PadEditorPresetViews.swift", 2),
            (Self.pad + "PadLibraryFilterSheet.swift", 1), (Self.pad + "PadLibraryGrid.swift", 1),
            (Self.pad + "PadLibrarySettingsView.swift", 1), (Self.shared + "AdjustmentSettingsSheet.swift", 1),
            (Self.shared + "LightroomImportView.swift", 1), (Self.shared + "LocalAdjustmentsPanel.swift", 1)
        ] {
            let source = try Self.source(path)
            XCTAssertEqual(source.components(separatedBy: "TouchWindow(\n").count - 1, count, path)
            XCTAssertFalse(source.contains("Form {"), path)
            XCTAssertFalse(source.contains(".navigationBarTitleDisplayMode(.large)"), path)
        }
    }

    /// The system makes its windows see-through, and draws the button that is
    /// off in a gray that cannot be seen on the gray of a bar.
    func testTheTextOfAWindowIsNeverOnASeeThroughBackground() throws {
        let window = try Self.source(Self.shared + "TouchWindow.swift")
        XCTAssertTrue(window.contains(".presentationBackground(Color(uiColor: .systemBackground))"))
        XCTAssertFalse(window.contains(".background(.bar)"))
        XCTAssertEqual(window.components(separatedBy: ".background(Color(uiColor: .systemBackground))").count - 1, 2)
    }

    /// With the message above or below the field, the row got another layout
    /// and the field lost the keyboard, or the message sat behind the button.
    func testAFieldKeepsItsPlaceWhenItsMessageAppears() throws {
        let window = try Self.source(Self.shared + "TouchWindow.swift")
        let field = try XCTUnwrap(window.components(separatedBy: "public struct TouchWindowField: View {").last?
            .components(separatedBy: "\n}\n").first)
        XCTAssertTrue(field.contains("title, message: message,"))
        XCTAssertFalse(field.contains("if let message"))
        // A spacer would take half of the width that the message needs.
        let beside = try XCTUnwrap(window.components(separatedBy: "private var beside: some View {").last?
            .components(separatedBy: "\n    }\n").first)
        XCTAssertTrue(beside.contains("name.frame(maxWidth: .infinity, alignment: .leading)"))
        XCTAssertFalse(beside.contains("Spacer("))
        let export = try Self.source(Self.pad + "PadEditorExportViews.swift")
        XCTAssertTrue(export.contains("message: isDPIInputValid ? nil : L10n.t(\"Enter a valid DPI.\")"))
    }

    func testAMenuTellsVoiceOverItsNameAndItsChoice() throws {
        let window = try Self.source(Self.shared + "TouchWindow.swift")
        XCTAssertTrue(window.contains(".accessibilityLabel(Text(title))\n            .accessibilityValue(Text(choice))"))
        XCTAssertTrue(window.contains(".accessibilityLabel(Text(title))\n                    .accessibilityValue(Text(valueText))"))
    }

    /// The settings window has its only button on the right.
    func testTheEscapeKeyClosesAWindowWithItsWayOutOnTheRight() throws {
        let window = try Self.source(Self.shared + "TouchWindow.swift")
        XCTAssertTrue(window.contains("KeyboardShortcut? { leading == nil ? .cancelAction : nil }"))
        XCTAssertEqual(window.components(separatedBy: ".keyboardShortcut(trailingShortcut)").count - 1, 3)
        XCTAssertEqual(window.components(separatedBy: ".keyboardShortcut(.cancelAction)").count - 1, 3)
        let settings = try Self.source(Self.pad + "PadLibrarySettingsView.swift")
        XCTAssertTrue(settings.contains("trailing: TouchWindowAction(L10n.t(\"Close\")) { dismiss() }"))
        let places = try Self.source(Self.pad + "PadLibraryView.swift")
        let sheet = try XCTUnwrap(places.components(separatedBy: "private var sidebarSheet: some View {").last?
            .components(separatedBy: "\n    }\n").first)
        XCTAssertTrue(sheet.contains(".keyboardShortcut(.cancelAction)"))
    }

    /// Hints can be switched off, so an error may not be only a hint.
    func testVoiceOverCanReadWhatIsWrongWithAValue() throws {
        let window = try Self.source(Self.shared + "TouchWindow.swift")
        let name = try XCTUnwrap(window.components(separatedBy: "private var name: some View {").last?
            .components(separatedBy: "\n    }\n").first)
        let message = try XCTUnwrap(name.components(separatedBy: "if let message {").last)
        XCTAssertFalse(message.contains(".accessibilityHidden(true)"))
        XCTAssertTrue(name.contains("Text(title).accessibilityHidden(true)"))
    }

    /// Some Lightroom edits do not come over. That stays on screen, also when
    /// nothing is left to bring over.
    func testTheLightroomWindowAlwaysShowsWhatIsLeftOut() throws {
        let view = try Self.source(Self.shared + "LightroomImportView.swift")
        XCTAssertTrue(view.contains("mainNote: leftOutNote"))
        let window = try Self.source(Self.shared + "TouchWindow.swift")
        XCTAssertTrue(window.contains("private var hasMainArea: Bool { main != nil || mainNote != nil }"))
    }

    func testChoosingAPlaceClosesTheWindowInFrontOfThePhotos() throws {
        let sidebar = try Self.source(Self.pad + "PadLibrarySidebar.swift")
        XCTAssertTrue(sidebar.contains("library.select(selection)\n        closeWindow?()"))
        XCTAssertEqual(sidebar.components(separatedBy: "library.select(").count - 1, 1)
        let library = try Self.source(Self.pad + "PadLibraryView.swift")
        XCTAssertEqual(library.components(separatedBy: "closeWindow: { isSidebarPresented = false }").count - 1, 1)
    }

    func testThePlacesOfTheLibraryLookTheSameInBothForms() throws {
        let sidebar = try Self.source(Self.pad + "PadLibrarySidebar.swift")
        XCTAssertTrue(sidebar.contains(".listRowSeparator(.hidden)"))
        XCTAssertEqual(sidebar.components(separatedBy: ".listRowBackground(").count - 1, 1)
        XCTAssertEqual(sidebar.components(separatedBy: "sectionTitle(L10n.t(").count - 1, 2)
        XCTAssertEqual(
            sidebar.components(separatedBy: ".accessibilityAddTraits(library.selection == selection ? .isSelected : [])")
                .count - 1, 2)
    }
}
