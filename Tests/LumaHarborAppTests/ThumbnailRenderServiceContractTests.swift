import Foundation
import XCTest

/// `AppServices.makeDefault()` opens the real library, so its wiring is read
/// from the source, like the other contract tests here.
final class ThumbnailRenderServiceContractTests: XCTestCase {
    func testThumbnailsDoNotShareTheEditorsRenderService() throws {
        let source = try Self.source("Sources/LumaHarborApp/AppServices.swift")
        let start = try XCTUnwrap(source.range(of: "thumbnailProvider: ThumbnailProvider("))
        let end = try XCTUnwrap(source.range(of: "previewScheduler:", range: start.upperBound..<source.endIndex))
        XCTAssertTrue(
            source[start.upperBound..<end.lowerBound].contains("renderService: ImageRenderService()"),
            "In a shared service, editor frames wait behind the thumbnails being rendered"
        )
    }

    /// Opening a photo tells the user about damaged edits, and sets the file
    /// aside. Thumbnails and comparisons cannot tell, so they must not. Nor
    /// must the reads of the Mac editor, because the user can leave meanwhile.
    func testThumbnailsAndComparisonsLeaveDamagedEditsForTheOpening() throws {
        for (path, start, end, reads) in [
            ("Sources/LumaHarborApp/AppServices.swift", "edits: EditedThumbnailSource(", "previewScheduler:",
             ["libraryService.readAdjustments(for:"]),
            ("Sources/LumaHarborApp/AppServices.swift", "decoder: decoder,\n            renderService: renderService,",
             "saveAdjustments:", ["libraryService.readAdjustments(for:"]),
            ("Sources/LumaHarborApp/ViewModels/LibraryViewModel.swift", "func loadComparisonPreview(", "\n    }",
             ["libraryService.readAdjustments(for:"]),
            ("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadAppServices.swift", "static func loadAdjustments(", "\n    }",
             ["documentStore.readAppCopyAdjustments(", "documentStore.readIndexedAdjustments("]),
            ("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadAppServices.swift", "edits: EditedThumbnailSource(",
             "self.exporter =", ["Self.loadAdjustments("]),
            ("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadAppServices.swift", "func loadComparisonPreview(", "\n    }",
             ["Self.loadAdjustments("]),
        ] {
            let source = try Self.source(path)
            let from = try XCTUnwrap(source.range(of: start), path).upperBound
            let to = try XCTUnwrap(source.range(of: end, range: from..<source.endIndex), path).lowerBound
            for read in reads { XCTAssertTrue(source[from..<to].contains(read), "\(path): \(read)") }
            XCTAssertFalse(source[from..<to].contains("services.loadAdjustments("), path)
            XCTAssertFalse(source[from..<to].contains("documentStore.loadAdjustments("), path)
            XCTAssertFalse(source[from..<to].contains(".adjustments(for:"), path)
        }
    }

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
