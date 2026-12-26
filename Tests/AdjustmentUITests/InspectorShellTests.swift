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

    // MARK: Favorite target fallback

    /// iPad's toolbar favorite star falls back to the first catalog section
    /// of the active submode or domain. Pin those first sections so a
    /// catalog reorder cannot silently retarget the star (Muse review SF4).
    func testFirstCatalogSectionOfEachSubmodeAndDomainMatchesTheFavoriteFallback() {
        XCTAssertEqual(InspectorCatalog.sections(in: PadAdjustSubmode.light).first?.id, .basic)
        XCTAssertEqual(InspectorCatalog.sections(in: PadAdjustSubmode.color).first?.id, .whiteBalance)
        XCTAssertEqual(InspectorCatalog.sections(in: PadAdjustSubmode.detail).first?.id, .detail)
        XCTAssertEqual(InspectorCatalog.sections(in: PadInspectorDomain.geometry).first?.id, .geometry)
        XCTAssertEqual(InspectorCatalog.sections(in: PadInspectorDomain.local).first?.id, .local)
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
    }

    func testPointerMetricsKeepTheCompactMacSidebarControls() {
        XCTAssertEqual(InspectorShellMetrics.pointer.clearButtonSide, 28)
        XCTAssertNil(InspectorShellMetrics.pointer.minimumControlSide)
        XCTAssertTrue(InspectorShellMetrics.pointer.usesPlainClearButton)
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

    func testPageResetClearsOnlyThatPageAsOneUndoableEdit() {
        var adjustments = PhotoAdjustments()
        adjustments.exposure = 1
        adjustments.presence.clarity = 10
        adjustments.hsl.red.hue = 10
        adjustments.colorGrading.balance = 20
        adjustments.sharpening.amount = 80
        adjustments.vignette.amount = -20
        adjustments.geometry.flipHorizontal = true

        for page in PadAdjustSubmode.allCases {
            let editor = makeOpenEditor(adjustments)
            XCTAssertTrue(editor.canResetInspectorPage(page))

            editor.resetInspectorPage(page)

            let neutral = PhotoAdjustments()
            let result = editor.adjustments
            XCTAssertEqual(result.exposure, page == .light ? neutral.exposure : 1, "\(page)")
            XCTAssertEqual(result.presence.clarity, page == .light ? neutral.presence.clarity : 10, "\(page)")
            XCTAssertEqual(result.hsl.red.hue, page == .color ? 0 : 10, "\(page)")
            XCTAssertEqual(result.colorGrading.balance, page == .color ? neutral.colorGrading.balance : 20, "\(page)")
            XCTAssertEqual(result.sharpening.amount, page == .detail ? neutral.sharpening.amount : 80, "\(page)")
            XCTAssertEqual(result.vignette.amount, page == .detail ? neutral.vignette.amount : -20, "\(page)")
            XCTAssertTrue(result.geometry.flipHorizontal, "\(page)")
            XCTAssertFalse(editor.canResetInspectorPage(page))

            editor.undo()
            XCTAssertEqual(editor.adjustments, adjustments)
        }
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

    /// Closing the photo must disable the domain reset even though the
    /// photo had edits. `close()` also resets history, so the public API
    /// cannot isolate the `photo != nil` guard from the neutral check; this
    /// pins the observable contract both hosts rely on.
    func testDomainResetIsUnavailableAfterThePhotoCloses() {
        var adjustments = PhotoAdjustments()
        adjustments.exposure = 1
        let editor = makeOpenEditor(adjustments)
        XCTAssertTrue(editor.canResetInspectorDomain(.adjust))

        editor.close()

        XCTAssertFalse(editor.canResetInspectorDomain(.adjust))
        XCTAssertFalse(EditorSession().canResetInspectorDomain(.adjust))
    }

    // MARK: Shared controls wiring (no SwiftUI renderer in this package)

    private static func shellSource() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/AdjustmentUI/InspectorShell.swift"), encoding: .utf8)
    }

    private static func body(of declaration: String, in source: String) throws -> Substring {
        let start = try XCTUnwrap(source.range(of: declaration))
        let end = source.range(of: "\npublic ", range: start.upperBound..<source.endIndex)?.lowerBound ?? source.endIndex
        return source[start.lowerBound..<end]
    }

    /// The host contract tests now only check that Mac and iPad mount
    /// `InspectorSearchField`; this checks the field itself keeps the query
    /// binding, the label, the clear action, and the metric-driven sizes.
    func testSearchFieldBindsTheQueryAndClearsThroughTheNavigationModel() throws {
        let field = try Self.body(of: "public struct InspectorSearchField", in: Self.shellSource())
        XCTAssertTrue(field.contains("text: $navigation.searchQuery"))
        XCTAssertTrue(field.contains("L10n.t(\"Search Adjustments\")"))
        XCTAssertTrue(field.contains("if !navigation.searchQuery.isEmpty"))
        XCTAssertTrue(field.contains("navigation.clearSearch()"))
        XCTAssertTrue(field.contains(".frame(minWidth: metrics.clearButtonSide, minHeight: metrics.clearButtonSide)"))
        XCTAssertTrue(field.contains(".frame(minHeight: metrics.minimumControlSide)"))
        XCTAssertTrue(field.contains("L10n.t(\"Clear Search\")"))
    }

    func testPinButtonTogglesPinAndExposesItsSelectedState() throws {
        let pin = try Self.body(of: "public struct InspectorPinButton", in: Self.shellSource())
        XCTAssertTrue(pin.contains("navigation.togglePin()"))
        XCTAssertTrue(pin.contains("navigation.isPinned ? \"pin.fill\" : \"pin\""))
        XCTAssertTrue(pin.contains(".accessibilityAddTraits(navigation.isPinned ? .isSelected : [])"))
        XCTAssertTrue(pin.contains(".frame(minWidth: metrics.minimumControlSide, minHeight: metrics.minimumControlSide)"))
    }
}
