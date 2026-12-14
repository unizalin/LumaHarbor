@testable import AdjustmentUI
@testable import Localization
@testable import LumaHarborApp
import PhotoLibraryCore
import XCTest

@MainActor
final class PhotoGridCellAccessibilityTests: XCTestCase {
    func testLabelOnlyThumbnailUsesLocalizedColorLabelHelp() async throws {
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.DNG",
                               fingerprint: .init(fileSize: 1, edgeDigest: "fixture"), colorLabel: .green)
        XCTAssertEqual(photo.rating, 0)
        XCTAssertEqual(photo.flag, .none)
        let cell = PhotoGridCell(photo: photo, sourceURL: nil, isOnline: false, isSelected: false,
                                 isBatchSelected: false, provider: nil)
        let mark = try XCTUnwrap(cell.colorLabelMark)
        XCTAssertEqual(mark.helpText, String(format: L10n.t("Color Label: %@"), L10n.t("Green")))
    }

    func testEveryLanguageHasItsOwnColorLabelHelpFormat() async {
        let key = "Color Label: %@"
        let expectedFormats = [
            "en": key, "zh-Hant": "色標：%@", "zh-Hans": "色标：%@", "ja": "カラーラベル：%@",
            "ko": "색상 레이블: %@", "es": "Etiqueta de color: %@", "fr": "Libellé de couleur : %@",
            "de": "Farbmarkierung: %@"
        ]
        XCTAssertEqual(Set(L10n.availableLanguageCodes.map { $0.lowercased() }),
                       Set(expectedFormats.keys.map { $0.lowercased() }))
        for (language, format) in expectedFormats {
            let bundle = L10n.resolveBundle(preferences: [language])
            XCTAssertEqual(bundle.localizedString(forKey: key, value: "", table: nil), format, language)
        }
    }
}
