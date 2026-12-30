import Foundation
import PhotoLibraryCore
import RawProcessingCore
import XCTest
@testable import EditorCore

@MainActor
final class NightSkyPhotoOpeningTests: XCTestCase {
    func testStackAndSkyEntryEligibility() {
        XCTAssertFalse(NightSkyPhotoOpening.canStack(selectionCount: 2))
        XCTAssertTrue(NightSkyPhotoOpening.canStack(selectionCount: 3))
        XCTAssertTrue(NightSkyPhotoOpening.canStack(selectionCount: 4))
        XCTAssertFalse(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: nil, kind: .stars))
        XCTAssertFalse(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: 3, kind: nil))
        XCTAssertFalse(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: 3, kind: .trails))
        XCTAssertFalse(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: 3, kind: .clean))
        XCTAssertTrue(NightSkyPhotoOpening.canAdjustSky(stackedPhotoCount: 3, kind: .stars))
    }

    func testSuccessiveNewPhotosKeepTheirOwnEditsWhenOpeningIsSuperseded() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PhotoDocumentStore(rootURL: root.appendingPathComponent("Documents"))
        let opening = NightSkyPhotoOpening()

        for (name, exposure) in [("A.dng", 0.5), ("B.dng", 1.0)] {
            let url = root.appendingPathComponent(name)
            let contents = Data(repeating: UInt8(exposure * 2), count: 4096)
            try contents.write(to: url)
            let creation = try await store.openInPlace(url, bookmarkData: nil)
            var adjustments = PhotoAdjustments.neutral
            adjustments.exposure = exposure
            let intent = opening.intent
            let selected = try await opening.prepare({
                if exposure == 0.5 { opening.navigationChanged() }
                try await NightSkyPhotoOpening.keep(creation, adjustments: adjustments, in: store)
                return creation.document.id
            }, for: intent)

            XCTAssertEqual(selected, exposure == 0.5 ? nil : creation.document.id)
            let reopened = try await store.committedInPlaceDocument(matching: url)
            XCTAssertEqual(reopened?.id, creation.document.id)
            let state = try await store.loadEditState(documentID: creation.document.id)
            XCTAssertEqual(state.adjustments, adjustments)
            XCTAssertEqual(try Data(contentsOf: url), contents)
        }
    }
}
