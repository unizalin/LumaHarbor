import Foundation
import PhotoLibraryCore
import PresetCore
import XCTest
@testable import Localization

final class PresetDisplayLocalizationTests: XCTestCase {
    private let traditionalChinese = L10n.resolveBundle(preferences: ["zh-Hant-TW"])

    private func translate(_ key: String) -> String {
        traditionalChinese.localizedString(forKey: key, value: nil, table: "Localizable")
    }

    func testBuiltInLocalPresetsHaveLocalizedNamesInEveryLanguage() {
        let presets = BuiltInLocalPreset.allCases
        XCTAssertEqual(presets.map(\.rawValue), ["ND 1 stop", "ND 2 stops", "Warm sky", "Cool sky", "Sunset"])
        XCTAssertEqual(BuiltInLocalPreset.ndOneStop.patch.exposure, -1)
        XCTAssertEqual(BuiltInLocalPreset.ndTwoStops.patch.exposure, -2)
        for preset in [BuiltInLocalPreset.warmSky, .coolSky, .sunset] {
            XCTAssertGreaterThan(preset.patch.colorOverlay?.saturation ?? 0, 0)
        }

        XCTAssertEqual(L10n.availableLanguageCodes.count, 8)
        for language in L10n.availableLanguageCodes {
            let bundle = L10n.resolveBundle(preferences: [language])
            for preset in presets {
                let text = PresetDisplayText(preset) {
                    bundle.localizedString(forKey: $0, value: "MISSING", table: "Localizable")
                }
                XCTAssertNotEqual(text.name, "MISSING", "\(language): \(preset.rawValue)")
                if language != "en" {
                    XCTAssertNotEqual(text.name, preset.rawValue, "\(language): \(preset.rawValue)")
                }
            }
        }
    }

    func testBuiltInNamesAndGroupAreLocalizedForDisplay() throws {
        let expected = ["High Contrast": "高對比", "Flat (Low Contrast)": "平淡（低對比）"]
        let presets = BuiltInPresetRepository.defaultPresets
        XCTAssertEqual(Set(presets.map(\.name)), Set(expected.keys))

        for preset in presets {
            let text = PresetDisplayText(preset, isBuiltIn: true, localize: translate)
            XCTAssertEqual(text.name, try XCTUnwrap(expected[preset.name]))
            XCTAssertEqual(text.groupPath, ["內建"])
            XCTAssertEqual(preset.groupPath, ["Built-In"])
        }
    }

    func testUserPresetWithBuiltInNameAndGroupKeepsTheirText() {
        let preset = PresetDocument(name: "High Contrast", groupPath: ["Built-In"], patch: AdjustmentPatch())
        let text = PresetDisplayText(preset, isBuiltIn: false, localize: translate)

        XCTAssertEqual(text.name, "High Contrast")
        XCTAssertEqual(text.groupPath, ["Built-In"])
    }

    func testFixedIDOutsideBuiltInScopeKeepsStoredText() throws {
        let preset = try XCTUnwrap(BuiltInPresetRepository.defaultPresets.first)
        let text = PresetDisplayText(preset, isBuiltIn: false, localize: translate)

        XCTAssertEqual(text.name, preset.name)
        XCTAssertEqual(text.groupPath, preset.groupPath)
    }

    func testUnknownBuiltInIDKeepsStoredText() {
        let preset = PresetDocument(name: "High Contrast", groupPath: ["Built-In"], patch: AdjustmentPatch())
        let text = PresetDisplayText(preset, isBuiltIn: true, localize: translate)

        XCTAssertEqual(text.name, "High Contrast")
        XCTAssertEqual(text.groupPath, ["Built-In"])
    }

    func testSearchMatchesLocalizedAndStoredNamesAndGroups() throws {
        let preset = try XCTUnwrap(BuiltInPresetRepository.defaultPresets.first { $0.name == "High Contrast" })
        let text = PresetDisplayText(preset, isBuiltIn: true, localize: translate)

        for query in ["高對比", "內建", "high contrast", "built-in"] {
            XCTAssertTrue(text.matchesSearch(query, storedPreset: preset), query)
        }
        XCTAssertFalse(text.matchesSearch("低對比", storedPreset: preset))
    }
}
