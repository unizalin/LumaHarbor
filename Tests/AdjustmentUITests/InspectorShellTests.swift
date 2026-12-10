import AdjustmentUI
import EditorCore
import Foundation
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI
import XCTest

/// Behavior tests for the inspector shell shared by Mac `InspectorView` and
/// iPad `PadInspectorHost` (T4b). They replace source-string checks that
/// pinned the same logic inside each host file.
@MainActor
final class InspectorShellTests: XCTestCase {
    private func makeOpenEditor(_ adjustments: PhotoAdjustments = .neutral) -> EditorSession {
        let editor = EditorSession()
        let photo = PhotoAsset(
            id: PhotoID(),
            libraryID: LibraryID(),
            relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"),
            status: .ready
        )
        editor.open(
            photo: photo,
            sourceURL: URL(fileURLWithPath: "/fixture.ARW"),
            adjustments: adjustments,
            isReadOnly: false
        )
        return editor
    }

    // MARK: Host section

    func testWhiteBalanceIsHostedByTheHSLKeyedColorGroup() {
        XCTAssertEqual(InspectorSectionExpansionPolicy.hostSection(for: .whiteBalance), .hsl)
    }

    func testEveryOtherSectionHostsItself() {
        for section in InspectorSectionID.allCases where section != .whiteBalance {
            XCTAssertEqual(InspectorSectionExpansionPolicy.hostSection(for: section), section)
        }
    }

    // MARK: Expansion binding

    func testExpansionBindingReadsAndWritesOneSectionOnly() {
        var expanded: Set<InspectorSectionID> = [.basic]
        let set = Binding(get: { expanded }, set: { expanded = $0 })

        XCTAssertTrue(set.isExpanded(.basic).wrappedValue)
        XCTAssertFalse(set.isExpanded(.curve).wrappedValue)

        set.isExpanded(.curve).wrappedValue = true
        XCTAssertEqual(expanded, [.basic, .curve])

        set.isExpanded(.basic).wrappedValue = false
        XCTAssertEqual(expanded, [.curve])
    }

    // MARK: Combined summary

    func testCombinedSummaryAddsEveryBundledSection() {
        var adjustments = PhotoAdjustments()
        adjustments.temperature = 500
        adjustments.hsl.red.hue = 10
        adjustments.hsl.blue.saturation = -5

        XCTAssertEqual(InspectorGroupSummary.combined([.whiteBalance, .hsl], in: adjustments), .adjusted(count: 3))
        XCTAssertEqual(
            InspectorGroupSummary.combined([.whiteBalance], in: adjustments),
            InspectorGroupSummary.summary(for: .whiteBalance, in: adjustments)
        )
    }

    func testCombinedSummaryIsNotAdjustedWhenEveryBundledSectionIsNeutral() {
        XCTAssertEqual(InspectorGroupSummary.combined([.whiteBalance, .hsl], in: PhotoAdjustments()), .notAdjusted)
    }

    // MARK: Favorite wording

    func testFavoriteActionTitleFollowsTheCurrentState() {
        XCTAssertEqual(InspectorFavoriteAction.title(isFavorite: false), L10n.t("Add to Favorites"))
        XCTAssertEqual(InspectorFavoriteAction.title(isFavorite: true), L10n.t("Remove from Favorites"))
    }

    // MARK: Metrics

    func testTouchMetricsKeepFortyFourPointTargets() {
        XCTAssertEqual(InspectorShellMetrics.touch.clearButtonSide, 44)
        XCTAssertEqual(InspectorShellMetrics.touch.minimumControlSide, 44)
        XCTAssertFalse(InspectorShellMetrics.touch.fixesClearButtonSize)
    }

    func testPointerMetricsKeepTheCompactMacSidebarControls() {
        XCTAssertEqual(InspectorShellMetrics.pointer.clearButtonSide, 28)
        XCTAssertTrue(InspectorShellMetrics.pointer.fixesClearButtonSize)
        XCTAssertNil(InspectorShellMetrics.pointer.minimumControlSide)
        XCTAssertTrue(InspectorShellMetrics.pointer.usesPlainButtons)
    }

    // MARK: Resets

    func testSectionResetClearsOnlyTheBundledSectionsAsOneUndoableEdit() {
        var adjustments = PhotoAdjustments()
        adjustments.exposure = 1
        // Tint, not temperature: a temperature write needs a decoded
        // white-balance baseline, which this photo-less fixture lacks.
        adjustments.tint = 12
        adjustments.hsl.red.hue = 10
        let editor = makeOpenEditor(adjustments)

        editor.resetInspectorSections([.whiteBalance, .hsl])

        XCTAssertEqual(editor.adjustments.tint, PhotoAdjustments().tint)
        XCTAssertEqual(editor.adjustments.hsl.red.hue, 0)
        XCTAssertEqual(editor.adjustments.exposure, 1, "Basic is outside the reset sections")

        editor.undo()
        XCTAssertEqual(editor.adjustments, adjustments)
    }

    func testDomainResetClearsTheWholeDomainAndLeavesOtherDomains() {
        var adjustments = PhotoAdjustments()
        adjustments.exposure = 1
        adjustments.hsl.red.hue = 10
        adjustments.geometry.flipHorizontal = true
        let editor = makeOpenEditor(adjustments)

        XCTAssertTrue(editor.canResetInspectorDomain(.adjust))
        editor.resetInspectorDomain(.adjust)

        XCTAssertEqual(editor.adjustments.exposure, 0)
        XCTAssertEqual(editor.adjustments.hsl.red.hue, 0)
        XCTAssertEqual(editor.adjustments.geometry.flipHorizontal, true)
        XCTAssertFalse(editor.canResetInspectorDomain(.adjust))
        XCTAssertTrue(editor.canResetInspectorDomain(.geometry))
    }

    func testDomainResetIsUnavailableWithoutAnOpenPhoto() {
        XCTAssertFalse(EditorSession().canResetInspectorDomain(.adjust))
    }
}
