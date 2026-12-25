import EditorCore
@testable import AdjustmentUI
@testable import Localization
@testable import LumaHarborApp
import PhotoLibraryCore
import XCTest

@MainActor
final class PhotoGridCellAccessibilityTests: XCTestCase {
    func testTruncatedFilenameAndStatusHaveTheirOwnHelpModifiers() async throws {
        // Off-screen SwiftUI hosting does not expose the tooltip nodes.
        let thumbnailURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LumaHarborApp/Views/ThumbnailView.swift")
        let source = try String(contentsOf: thumbnailURL, encoding: .utf8)
        XCTAssertTrue(source.contains("let fileHelp = photo.statusMessage ?? photo.relativePath"))
        let filename = try XCTUnwrap(source.range(of: "Text(closedBurst?.nameRange ?? photo.variantName ?? photo.filename)"))
        let subtitle = try XCTUnwrap(source.range(of: "Text(subtitle)", range: filename.upperBound..<source.endIndex))
        let statusColor = try XCTUnwrap(source.range(of: "private var subtitle", range: subtitle.upperBound..<source.endIndex))
        XCTAssertTrue(source[filename.upperBound..<subtitle.lowerBound].contains(".help(fileHelp)"))
        XCTAssertTrue(source[subtitle.upperBound..<statusColor.lowerBound].contains(".help(fileHelp)"))
    }

    func testLabelOnlyThumbnailUsesLocalizedColorLabelHelp() async throws {
        let photo = PhotoAsset(id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.DNG",
                               fingerprint: .init(fileSize: 1, edgeDigest: "fixture"), colorLabel: .green)
        XCTAssertEqual(photo.rating, 0)
        XCTAssertEqual(photo.flag, .none)
        let cell = PhotoGridCell(photo: photo, sourceURL: nil, isOnline: false, isSelected: false,
                                 isBatchSelected: false, provider: nil, saves: PhotoSaveCounts())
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
