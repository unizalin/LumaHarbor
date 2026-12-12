import EditorCore
import Localization
import RawProcessingCore
import SwiftUI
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

    func testInvertedMaskWithNoSkyExplainsWholePhotoCoverageWithoutBrushHint() {
        let expected = L10n.t("No sky was found, so the inverted sky mask covers the whole photo.")
        for availability in [SkyMaskAvailability.noSkyDetected, .sourceUnavailable] {
            let presentation = SkyMaskStatusPresentation(availability, isInverted: true)
            XCTAssertFalse(presentation.isEmptyMask)
            XCTAssertEqual(presentation.title, expected)
            XCTAssertEqual(presentation.accessibilityText, expected)
        }
        XCTAssertEqual(SkyMaskStatusPresentation(.detected, isInverted: true).title, L10n.t("Sky detected."))
        XCTAssertEqual(SkyMaskStatusPresentation(nil, isInverted: true).title, L10n.t("Looking for sky…"))
    }

    func testSkyEditTargetUsesItsSelectedComponentsInversion() {
        var mask = LocalAdjustment(kind: .sky, isInverted: true)
        XCTAssertTrue(LocalMaskEditTarget(mask).isInverted)

        let component = LocalMaskComponent(kind: .sky, isInverted: false, operation: .subtract)
        mask.appendComponent(component)
        XCTAssertFalse(LocalMaskEditTarget(mask, component: component).isInverted)
    }

    func testLocalAdjustmentsPanelHidesFeatherForSkyMasksAndSkyComponents() {
        let sky = LocalAdjustment(kind: .sky)
        var brush = LocalAdjustment(kind: .brush)
        let skyComponent = LocalMaskComponent(kind: .sky, operation: .subtract)
        brush.appendComponent(skyComponent)

        XCTAssertFalse(LocalAdjustmentsPanel.showsMaskFeather(for: LocalMaskEditTarget(sky)))
        XCTAssertFalse(LocalAdjustmentsPanel.showsMaskFeather(for: LocalMaskEditTarget(brush, component: skyComponent)))
        XCTAssertTrue(LocalAdjustmentsPanel.showsMaskFeather(for: LocalMaskEditTarget(brush)))
    }

    func testSkyMaskPrewarmKeysEnabledSkyMasksByPhotoURL() {
        let first = URL(fileURLWithPath: "/first.dng")
        let second = URL(fileURLWithPath: "/second.dng")
        let sky = LocalAdjustment(kind: .sky)
        var combined = LocalAdjustment(kind: .brush)
        combined.appendComponent(LocalMaskComponent(kind: .sky, operation: .subtract))

        XCTAssertEqual(SkyMaskPrewarm.eligibleSourceURL(first, adjustments: [sky]), first)
        XCTAssertEqual(SkyMaskPrewarm.eligibleSourceURL(second, adjustments: [combined]), second)
    }

    func testSkyMaskPrewarmRequiresASourceAndAnEnabledSkyMask() {
        let url = URL(fileURLWithPath: "/photo.dng")
        let sky = LocalAdjustment(kind: .sky)
        var disabled = sky
        disabled.isEnabled = false
        var disabledCombined = LocalAdjustment(kind: .brush, isEnabled: false)
        disabledCombined.appendComponent(LocalMaskComponent(kind: .sky))

        XCTAssertNil(SkyMaskPrewarm.eligibleSourceURL(nil, adjustments: [sky]))
        XCTAssertNil(SkyMaskPrewarm.eligibleSourceURL(url, adjustments: []))
        XCTAssertNil(SkyMaskPrewarm.eligibleSourceURL(url, adjustments: [LocalAdjustment(kind: .brush), disabled, disabledCombined]))
    }

    #if os(macOS)
    @MainActor
    func testViewWithoutPhotoURLRendersNothing() {
        let status = NSHostingView(rootView: SkyMaskStatusView(url: nil, isInverted: false))
        XCTAssertEqual(status.fittingSize, .zero)
    }
    #endif

    func testEveryLanguageTranslatesTheSkyStrings() throws {
        let keys = [
            "Sky",
            "No sky was detected in this photo. The sky mask is empty.",
            "This photo has no sky information. The sky mask is empty.",
            "To select the sky by hand, choose Add, then Brush, and paint the sky.",
            "Looking for sky…",
            "Sky detected.",
            "No sky was found, so the inverted sky mask covers the whole photo."
        ]
        XCTAssertEqual(L10n.availableLanguageCodes.count, 8)
        for code in L10n.availableLanguageCodes where code != "en" {
            let table = try strings(for: code)
            for key in keys {
                let value = try XCTUnwrap(table[key], "\(code) misses \(key)")
                XCTAssertNotEqual(value, key, "\(code) leaves \(key) untranslated")
            }
        }
    }

    func testGermanLookingForSkyHasNoSpaceBeforeEllipsis() throws {
        XCTAssertEqual(try strings(for: "de")["Looking for sky…"], "Himmel wird gesucht…")
    }

    private func strings(for code: String) throws -> [String: String] {
        // L10n.bundle points to the preferred locale. Read its sibling tables directly.
        let languageDirectory = L10n.bundle.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("\(code).lproj")
        let url = languageDirectory.appendingPathComponent("Localizable.strings")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }
}
