import CoreGraphics
import EditorCore
import PhotoLibraryCore
import RawProcessingCore
import XCTest
@testable import AdjustmentUI

/// What the iPad panels show: the pages, the crop choices, the filters that are
/// on, and the text for each group of settings.
@MainActor
final class PadPanelPageTests: XCTestCase {
    func testEveryPageLeadsBackToItsPlace() {
        for page in PadPanelPage.allCases where page != .tools {
            let domain = page.domain
            XCTAssertNotNil(domain)
            XCTAssertEqual(PadPanelPage(domain: domain ?? .info, submode: page.submode ?? .light), page)
        }
        XCTAssertNil(PadPanelPage.tools.domain, "the list of tools leaves the open page as it is")
        XCTAssertEqual(Set(PadPanelPage.allCases.map(\.titleKey)).count, PadPanelPage.allCases.count)
    }

    // MARK: Height in portrait

    func testThePanelStartsHigherWithTheLargestTextSizes() {
        XCTAssertEqual(PadPanelHeightRule(chosen: nil).shown, .medium)
        XCTAssertEqual(PadPanelHeightRule(chosen: nil, isAccessibilitySize: true).shown, .high)
        for height in PadPanelHeight.allCases {
            XCTAssertEqual(PadPanelHeightRule(chosen: height).shown, height)
            XCTAssertEqual(PadPanelHeightRule(chosen: height, isAccessibilitySize: true).shown, height)
        }
    }

    func testCroppingIsLowAndKeepsTheChosenHeight() {
        for chosen in [nil, .low, .medium, .high] as [PadPanelHeight?] {
            let rule = PadPanelHeightRule(chosen: chosen, isCropping: true)
            XCTAssertEqual(rule.shown, .low)
            for asked in PadPanelHeight.allCases { XCTAssertEqual(rule.chosen(asking: asked), chosen) }
        }
        // The largest text sizes need the room for the crop controls.
        XCTAssertEqual(PadPanelHeightRule(chosen: nil, isCropping: true, isAccessibilitySize: true).shown, .high)
        XCTAssertEqual(PadPanelHeightRule(chosen: nil, isCropping: true, isAccessibilitySize: true).chosen(asking: .low), .low)
    }

    func testTheSuggestionsAreNeverLowAndDoNotLowerThePanelAfterwards() {
        let low = PadPanelHeightRule(chosen: .low, isReviewingSuggestions: true)
        XCTAssertEqual(low.shown, .medium)
        XCTAssertEqual(low.chosen(asking: .medium), .low, "a small drag that changes nothing keeps the chosen height")
        XCTAssertEqual(low.chosen(asking: .high), .high)
        XCTAssertEqual(PadPanelHeightRule(chosen: .low, isCropping: true, isReviewingSuggestions: true).shown, .medium)
        for chosen in [nil, .medium, .high] as [PadPanelHeight?] {
            let rule = PadPanelHeightRule(chosen: chosen, isReviewingSuggestions: true)
            XCTAssertEqual(rule.shown, chosen ?? .medium)
            XCTAssertEqual(rule.chosen(asking: .low), chosen, "the panel would shrink when the suggestions close")
        }
    }

    func testTheUserChoosesTheHeight() {
        XCTAssertEqual(PadPanelHeightRule(chosen: nil).chosen(asking: .low), .low)
        XCTAssertEqual(PadPanelHeightRule(chosen: .low).chosen(asking: .high), .high)
        XCTAssertEqual(PadPanelHeightRule(chosen: .high, isAccessibilitySize: true).chosen(asking: .medium), .medium)
    }

    // MARK: Crop

    func testTheRatiosFollowTheShapeOfThePhotoAndCanTurn() {
        let landscape = CGSize(width: 3, height: 2), portrait = CGSize(width: 2, height: 3)
        let wide = CropRatioChoices.all(for: .freeform, frameSize: landscape)
        let tall = CropRatioChoices.all(for: .freeform, frameSize: portrait)
        XCTAssertEqual(Array(wide.prefix(3)), [.freeform, .original, .square])
        XCTAssertTrue(wide.contains(.custom(width: 3, height: 2)))
        XCTAssertFalse(wide.contains(.custom(width: 2, height: 3)))
        XCTAssertTrue(tall.contains(.custom(width: 2, height: 3)))

        let turned = CropRatioChoices.turned(.custom(width: 3, height: 2))
        XCTAssertEqual(turned, .custom(width: 2, height: 3))
        XCTAssertTrue(CropRatioChoices.all(for: .custom(width: 2, height: 3), frameSize: landscape).contains(.custom(width: 2, height: 3)))
        XCTAssertNil(CropRatioChoices.turned(.freeform))
        XCTAssertNil(CropRatioChoices.turned(.original))
        XCTAssertNil(CropRatioChoices.turned(.square))
    }

    func testAnImportedRatioStaysInTheList() {
        let odd = CropAspectRatio.custom(width: 7, height: 5.5)
        XCTAssertEqual(CropRatioChoices.all(for: odd, frameSize: CGSize(width: 3, height: 2)).last, odd)
        XCTAssertEqual(CropRatioChoices.title(of: .custom(width: 16, height: 9)), "16:9")
    }

    // MARK: Filters

    private func makeLibrary() -> LibraryBrowserSession {
        struct NotUsed: Error {}
        return LibraryBrowserSession(dependencies: LibraryBrowserDependencies(
            restoreSources: { [] }, fetchPage: { _, _, _ in throw NotUsed() }, childDirectories: { _, _ in [] },
            addSource: { _, _, _ in throw NotUsed() }, relinkSource: { _, _ in throw NotUsed() },
            runScan: { _, _ in }, folderChange: { _ in .none }, existingPhotos: { _, _ in [] },
            removeSource: { _ in }, resolveOpenAsset: { _ in throw NotUsed() }
        ))
    }

    func testEachFilterCanBeTakenAwayAlone() {
        let library = makeLibrary()
        XCTAssertTrue(library.activeFilters.isEmpty)
        library.setCatalogFilters(
            rating: .atLeast(3), colorLabel: .unlabeled, flag: .pick, hasEdits: true, format: "ARW",
            camera: "Camera", lens: "Lens", captureDate: PhotoDateRange(start: .distantPast, end: nil), keyword: "sea"
        )
        XCTAssertEqual(library.activeFilters.map(\.id), ActiveLibraryFilter.Kind.allCases)
        XCTAssertFalse(library.activeFilters.contains { $0.title.isEmpty })

        for kind in ActiveLibraryFilter.Kind.allCases {
            let before = library.activeFilters.map(\.id)
            library.clearFilter(kind)
            XCTAssertEqual(library.activeFilters.map(\.id), before.filter { $0 != kind })
        }
        XCTAssertTrue(library.activeFilters.isEmpty)
    }

    // MARK: Settings to copy

    func testEveryGroupSaysWhatItCopies() {
        for group in AdjustmentSyncGroup.allCases { XCTAssertFalse(group.contentSummary.isEmpty) }
        let summaries = AdjustmentSyncGroup.allCases.filter { !$0.fields.isEmpty }.map(\.contentSummary)
        XCTAssertEqual(Set(summaries).count, summaries.count)
    }
}
