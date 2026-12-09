import AppKit
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI
import XCTest
@testable import EditorCore
@testable import LumaHarborApp

final class WipeCompareRenderingTests: XCTestCase {
    @MainActor
    func testVerticalWipeShowsCanvasBackgroundInEachSidesLetterbox() throws {
        let model = LibraryViewModel()
        let photo = PhotoAsset(
            id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
            fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready
        )
        var adjustments = PhotoAdjustments()
        adjustments.exposure = 1
        model.editor.open(
            photo: photo, sourceURL: URL(fileURLWithPath: photo.relativePath),
            adjustments: adjustments, isReadOnly: false
        )
        model.editor.enableComparisonForTesting() // Opaque black square original.
        model.editor.setCompareMode(.verticalWipe)
        XCTAssertEqual(model.editor.compareMode, .verticalWipe)

        model.editor.renderState.previewImage = try makeRedImage(width: 10, height: 40)
        model.editor.setWipePosition(0.5)
        let portraitCompare = try renderEditor(model)
        let background = try XCTUnwrap(portraitCompare.colorAt(x: 8, y: 100))
        // These mirrored points are both inside the square original and outside the narrow edit.
        let originalPixel = try XCTUnwrap(portraitCompare.colorAt(x: 400, y: 100)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(originalPixel.brightnessComponent, 0.05)
        XCTAssertEqual(portraitCompare.colorAt(x: 600, y: 100), background)

        model.editor.renderState.previewImage = try makeRedImage(width: 40, height: 10)
        for position in [0.25, 0.5, 0.75] {
            model.editor.setWipePosition(position)
            let bitmap = try renderEditor(model)
            // Sample well inside both sides and outside the square original's fitted frame.
            XCTAssertEqual(bitmap.colorAt(x: 100, y: 100), background, "position \(position)")
            let rightPixel = try XCTUnwrap(bitmap.colorAt(x: 900, y: 100)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(rightPixel.redComponent - rightPixel.greenComponent, 0.7, "position \(position)")
        }
    }

    @MainActor
    private func renderEditor(_ model: LibraryViewModel) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: EditorView().environmentObject(model).frame(width: 1000, height: 400))
        return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
    }

    private func makeRedImage(width: Int, height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}
