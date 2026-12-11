import Localization
import RawProcessingCore
import XCTest
@testable import AdjustmentUI

/// W2-1, D-018 item 4: an empty sky mask tells the user why, and how to
/// paint the sky with a brush component instead.
final class SkyMaskStatusPresentationTests: XCTestCase {
    func testEmptyMasksExplainTheReasonAndOfferTheBrush() {
        let noSky = SkyMaskStatusPresentation(.noSkyDetected)
        let noSource = SkyMaskStatusPresentation(.sourceUnavailable)

        XCTAssertTrue(noSky.isEmptyMask)
        XCTAssertTrue(noSource.isEmptyMask)
        XCTAssertNotEqual(noSky.title, noSource.title)
        XCTAssertTrue(noSky.accessibilityText.contains(SkyMaskStatusPresentation.brushHint))
        XCTAssertTrue(noSource.accessibilityText.contains(SkyMaskStatusPresentation.brushHint))
    }

    func testDetectedAndCheckingDoNotShowTheBrushHint() {
        XCTAssertFalse(SkyMaskStatusPresentation(.detected).isEmptyMask)
        XCTAssertFalse(SkyMaskStatusPresentation(nil).isEmptyMask)
        XCTAssertEqual(SkyMaskStatusPresentation(.detected).accessibilityText, L10n.t("Sky detected."))
    }

    func testEveryLanguageTranslatesTheSkyStrings() throws {
        let keys = [
            "Sky",
            "No sky was detected in this photo. The sky mask is empty.",
            "This photo has no sky information. The sky mask is empty.",
            "To select the sky by hand, choose Add, then Brush, and paint the sky.",
            "Looking for sky…",
            "Sky detected."
        ]
        XCTAssertEqual(L10n.availableLanguageCodes.count, 8)
        for code in L10n.availableLanguageCodes where code != "en" {
            let path = try XCTUnwrap(L10n.bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: code))
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
            for key in keys {
                let value = try XCTUnwrap(table[key], "\(code) misses \(key)")
                XCTAssertNotEqual(value, key, "\(code) leaves \(key) untranslated")
            }
        }
    }
}
