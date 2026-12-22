import Foundation
import XCTest

/// `AppServices.makeDefault()` opens the real library, so its wiring is read
/// from the source, like the other contract tests here.
final class ThumbnailRenderServiceContractTests: XCTestCase {
    func testThumbnailsDoNotShareTheEditorsRenderService() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/LumaHarborApp/AppServices.swift"), encoding: .utf8
        )
        let start = try XCTUnwrap(source.range(of: "thumbnailProvider: ThumbnailProvider("))
        let end = try XCTUnwrap(source.range(of: "previewScheduler:", range: start.upperBound..<source.endIndex))
        XCTAssertTrue(
            source[start.upperBound..<end.lowerBound].contains("renderService: ImageRenderService()"),
            "In a shared service, editor frames wait behind the thumbnails being rendered"
        )
    }
}
