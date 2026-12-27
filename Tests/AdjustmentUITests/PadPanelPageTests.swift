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

    func testShortPagesLeaveTheRoomToThePhoto() {
        XCTAssertEqual(PadPanelPage.firstEdit.height(isCropping: false), .low)
        XCTAssertEqual(PadPanelPage.geometry.height(isCropping: true), .low)
        XCTAssertEqual(PadPanelPage.geometry.height(isCropping: false), .medium)
        XCTAssertEqual(PadPanelPage.light.height(isCropping: false), .medium)
        XCTAssertEqual(PadPanelPage.tools.height(isCropping: false), .high)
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
