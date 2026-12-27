import Foundation
import XCTest

/// Small errors found when all iPad pages were checked on 2026-12-27. The iPad
/// app has no test target, so these tests read its source.
final class SmallFixesContractTests: XCTestCase {
    private static let pad = "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/"

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// A name set on a menu picker takes the place of the choice, so VoiceOver
    /// read the name twice and never the choice.
    func testMenusOfThePadPanelsKeepTheirSpokenChoice() throws {
        let source = try Self.source("Sources/AdjustmentUI/TouchPanelControls.swift")
        let row = try XCTUnwrap(source.components(separatedBy: "func adjustmentMenuRow(").last)
        let pad = try XCTUnwrap(row.components(separatedBy: "#if os(iOS)").dropFirst().first?
            .components(separatedBy: "#else").first)
        XCTAssertTrue(pad.contains("let menu = labelsHidden()"))
        XCTAssertFalse(pad.contains(".accessibilityLabel("))

        let presets = try Self.source(Self.pad + "PadEditorPresetViews.swift")
        for name in ["scopePicker", "applyModePicker"] {
            let picker = try XCTUnwrap(presets.components(separatedBy: "private var \(name): some View {").last?
                .components(separatedBy: "\n    }\n").first)
            let menu = try XCTUnwrap(picker.components(separatedBy: "Picker(L10n.t(").last)
            XCTAssertTrue(menu.contains(".pickerStyle(.menu)"), name)
            XCTAssertFalse(menu.contains(".accessibilityLabel("), name)
        }
    }

    /// Text in the accent color must be easy to read on the gray of the buttons,
    /// and white text on a filled button.
    func testAccentColorsAreEasyToReadInDarkMode() throws {
        let data = Data(try Self.source(Self.pad + "Assets.xcassets/AccentColor.colorset/Contents.json").utf8)
        let colors = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["colors"] as? [[String: Any]])
        XCTAssertEqual(colors.count, 2)
        let parts = try colors.map { color in
            let parts = try XCTUnwrap((color["color"] as? [String: Any])?["components"] as? [String: String])
            return try ["red", "green", "blue"].map { try XCTUnwrap(Double(XCTUnwrap(parts[$0]))) }
        }
        let isDark = colors.map { ($0["appearances"] as? [[String: String]])?.contains { $0["value"] == "dark" } == true }
        XCTAssertEqual(isDark, [false, true])
        XCTAssertGreaterThanOrEqual(Self.contrast(parts[1], [44.0 / 255, 44.0 / 255, 46.0 / 255]), 4.5)
        XCTAssertGreaterThanOrEqual(Self.contrast(parts[0], [1, 1, 1]), 4.5)

        let controls = try Self.source("Sources/AdjustmentUI/TouchPanelControls.swift")
        let fill = parts[0].map { String($0) }
        XCTAssertTrue(controls.contains("Color(.sRGB, red: \(fill[0]), green: \(fill[1]), blue: \(fill[2]))"))
        XCTAssertTrue(controls.contains("isProminent ? Color.accentFill :"))
    }

    func testFilledButtonsOfThePadUseTheDarkerBlue() throws {
        for path in [
            "Sources/AdjustmentUI/TouchWindow.swift", "Sources/AdjustmentUI/PhotoBurstPickView.swift",
            "Sources/AdjustmentUI/FirstEditPanel.swift", Self.pad + "PadEditorInspectorContainer.swift",
            Self.pad + "PadEditorExportViews.swift"
        ] {
            let parts = try Self.source(path).components(separatedBy: ".buttonStyle(.borderedProminent)")
            XCTAssertGreaterThan(parts.count, 1, path)
            for after in parts.dropFirst() {
                XCTAssertTrue(
                    after.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(".tint(Color.accentFill)"), path)
            }
        }
    }

    private static func contrast(_ first: [Double], _ second: [Double]) -> Double {
        func luminance(_ color: [Double]) -> Double {
            let linear = color.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let values = [luminance(first), luminance(second)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }

    /// Yellow stays the color of the favorites, which only the Mac pane shows as a star.
    func testRatingStarsHaveOneColorEverywhere() throws {
        for (path, ratings, favorites) in [
            (Self.pad + "PadThumbnailCell.swift", 2, 0), (Self.pad + "PadEditorInfoViews.swift", 1, 0),
            ("Sources/LumaHarborApp/Views/InspectorView.swift", 1, 2), ("Sources/LumaHarborApp/Views/ThumbnailView.swift", 1, 0)
        ] {
            let source = try Self.source(path)
            XCTAssertEqual(source.components(separatedBy: "Color.photoRating").count - 1, ratings, path)
            XCTAssertEqual(source.components(separatedBy: ".yellow").count - 1, favorites, path)
        }
    }

    func testTheCompareMenuMarksTheModeInUse() throws {
        let toolbar = try Self.source(Self.pad + "PadEditorToolbar.swift")
        XCTAssertTrue(toolbar.contains("Toggle(isOn: Binding(get: { editor.compareMode == mode }"))
        XCTAssertFalse(toolbar.contains(".disabled(editor.compareMode == .single)"))
    }

    func testTheLibraryTitleNamesThePlaceItShows() throws {
        let root = try Self.source(Self.pad + "PadRootView.swift")
        let title = try XCTUnwrap(root.components(separatedBy: "private var navigationTitle: String {").last?
            .components(separatedBy: "\n    }\n").first)
        XCTAssertTrue(title.contains("switch library.selection"))
        XCTAssertFalse(title.contains("\"LumaHarbor\""))
    }
}
