import PhotoLibraryCore
import XCTest
@testable import AdjustmentUI

final class PhotoRatingFilterPickerTests: XCTestCase {
    func testChoicesAreCompleteAndEachHasItsOwnName() {
        XCTAssertEqual(PhotoRatingFilter.minimums, [5, 4, 3, 2, 1].map { .atLeast($0) })
        XCTAssertEqual(PhotoRatingFilter.exactRatings, [1, 2, 3, 4, 5].map { .exact($0) })
        let choices = PhotoRatingFilter.minimums + PhotoRatingFilter.exactRatings + [.unrated]
        XCTAssertEqual(Set(choices.map(\.localizedName)).count, choices.count)
        XCTAssertFalse(choices.contains { $0.localizedName.contains("%") })
    }

    func testBothLibrariesUseTheSharedChoices() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in [
            "Sources/LumaHarborApp/Views/LibraryGridView.swift",
            "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryGrid.swift"
        ] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(source.contains("PhotoRatingFilterPicker(selection:"), path)
        }
    }

    func testTheSyncCountLeavesTheSourceOut() {
        let source = PhotoID(), other = PhotoID()
        XCTAssertEqual(AdjustmentSettingsSheet.changedPhotoCount(targets: [source, other], source: source), 1)
        XCTAssertEqual(AdjustmentSettingsSheet.changedPhotoCount(targets: [other], source: source), 1)
        XCTAssertEqual(AdjustmentSettingsSheet.changedPhotoCount(targets: [source], source: source), 0)
        XCTAssertEqual(AdjustmentSettingsSheet.changedPhotoCount(targets: [source, other], source: nil), 0)
    }

    /// Both apps tell the sheet which photos the sync changes.
    func testTheSyncSheetKnowsWhichPhotosChange() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sheet = try String(
            contentsOf: root.appendingPathComponent("Sources/AdjustmentUI/AdjustmentSettingsSheet.swift"), encoding: .utf8
        )
        XCTAssertEqual(sheet.components(separatedBy: "(confirmTitle, isEnabled: canConfirm, run: confirm)").count - 1, 2,
                       "the main button of both platforms says how many photos change")
        for key in ["Copy from %@", "Applies to 1 other photo", "Applies to %d other photos", "Sync to 1 Photo", "Sync to %d Photos"] {
            XCTAssertTrue(sheet.contains(#"L10n.t("\#(key)")"#), "the sheet names the source and the number: \(key)")
        }
        for name in ["PadLibraryGrid", "PadEditorView"] {
            let path = "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/\(name).swift"
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(source.contains("targetIDs: targets"), path)
        }
    }
}
