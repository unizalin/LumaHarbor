import CoreGraphics
import EditorCore
import Foundation
import ImageIO
import PhotoLibraryCore
import RawProcessingCore
import UniformTypeIdentifiers
import XCTest

@MainActor
final class PhotoComparisonModelTests: XCTestCase {
    func testSelectionRequiresExactlyTwoAvailableDistinctPhotosInDisplayOrder() async throws {
        let library = LibraryID()
        let a = photo("A.ARW", in: library)
        let b = photo("B.ARW", in: library)
        let c = photo("C.ARW", in: library)

        XCTAssertNil(PhotoComparisonSelection(selectedIDs: [], photos: [a, b, c]))
        XCTAssertNil(PhotoComparisonSelection(selectedIDs: [a.id], photos: [a, a, b]))
        XCTAssertNil(PhotoComparisonSelection(selectedIDs: [a.id, b.id], photos: [a, a, c]))
        XCTAssertNil(PhotoComparisonSelection(selectedIDs: [a.id, b.id, c.id], photos: [a, b, c]))
        let selection = try XCTUnwrap(PhotoComparisonSelection(selectedIDs: [a.id, c.id], photos: [c, b, a]))
        XCTAssertEqual(selection.first.id, c.id)
        XCTAssertEqual(selection.second.id, a.id)
    }

    func testBothPanesShareZoomAndNormalizedPanAcrossAspectRatios() async {
        let model = PhotoComparisonModel()
        let pane = CGSize(width: 400, height: 400)
        let landscape = CGSize(width: 400, height: 300)
        let portrait = CGSize(width: 300, height: 400)
        model.zoom(by: 2)
        XCTAssertEqual(model.viewport.scale, 2)
        model.applyGesture(
            from: model.viewport, magnification: 1,
            translation: CGSize(width: 80, height: -60), fittedImage: landscape, pane: pane
        )
        XCTAssertEqual(model.viewport.offset(fittedImage: landscape, pane: pane).width, 80, accuracy: 0.001)
        XCTAssertEqual(model.viewport.offset(fittedImage: portrait, pane: pane).width, 60, accuracy: 0.001)
        XCTAssertEqual(model.viewport.offset(fittedImage: portrait, pane: pane).height, -80, accuracy: 0.001)

        model.applyGesture(
            from: model.viewport, magnification: 2,
            translation: CGSize(width: 60, height: 0), fittedImage: portrait, pane: pane
        )
        XCTAssertEqual(model.viewport.scale, 4)
        XCTAssertEqual(model.viewport.offset(fittedImage: portrait, pane: pane).width, 180, accuracy: 0.001)
        XCTAssertEqual(model.viewport.offset(fittedImage: landscape, pane: pane).width, 240, accuracy: 0.001)

        model.resetZoom()
        XCTAssertEqual(model.viewport.scale, 1)
        XCTAssertEqual(model.viewport.offset(fittedImage: portrait, pane: pane), .zero)
    }

    func testPanStopsAtImageEdgeAndMagnificationStaysInRange() async {
        let model = PhotoComparisonModel()
        let size = CGSize(width: 400, height: 300)
        model.applyGesture(
            from: model.viewport, magnification: 100,
            translation: CGSize(width: 50_000, height: -50_000), fittedImage: size, pane: size
        )
        XCTAssertEqual(model.viewport.scale, 5)
        XCTAssertEqual(model.viewport.offset(fittedImage: size, pane: size), CGSize(width: 800, height: -600))
        model.zoom(by: 0.01)
        XCTAssertEqual(model.viewport.scale, 1)
        XCTAssertEqual(model.viewport.offset(fittedImage: size, pane: size), .zero)
    }

    func testEndingMagnificationKeepsZoomWhileDragContinues() async {
        let model = PhotoComparisonModel()
        let size = CGSize(width: 400, height: 300)
        var gesture = PhotoComparisonGesture()

        gesture.update(model: model, magnification: 3, translation: CGSize(width: 40, height: 0),
                       fittedImage: size, pane: size)
        gesture.update(model: model, magnification: nil, translation: CGSize(width: 60, height: 0),
                       fittedImage: size, pane: size)

        XCTAssertEqual(model.viewport.scale, 3)
        XCTAssertEqual(model.viewport.offset(fittedImage: size, pane: size).width, 60, accuracy: 0.001)

        gesture.update(model: model, magnification: 1.5, translation: CGSize(width: 60, height: 0),
                       fittedImage: size, pane: size)
        XCTAssertEqual(model.viewport.scale, 4.5)
    }

    func testEndingDragKeepsPanWhileMagnificationContinues() async {
        let model = PhotoComparisonModel()
        let size = CGSize(width: 400, height: 300)
        var gesture = PhotoComparisonGesture()

        gesture.update(model: model, magnification: 2, translation: CGSize(width: 60, height: 0),
                       fittedImage: size, pane: size)
        gesture.update(model: model, magnification: 3, translation: nil, fittedImage: size, pane: size)

        XCTAssertEqual(model.viewport.scale, 3)
        XCTAssertEqual(model.viewport.offset(fittedImage: size, pane: size).width, 90, accuracy: 0.001)

        gesture.update(model: model, magnification: 3, translation: CGSize(width: 10, height: 0),
                       fittedImage: size, pane: size)
        XCTAssertEqual(model.viewport.offset(fittedImage: size, pane: size).width, 100, accuracy: 0.001)
    }

    func testLiftingOneFingerKeepsLastTwoFingerZoomAndContinuesPan() async {
        let model = PhotoComparisonModel()
        let size = CGSize(width: 400, height: 300)
        var gesture = PhotoComparisonGesture()
        gesture.update(model: model, magnification: 2.6, translation: CGSize(width: 40, height: 20),
                       fittedImage: size, pane: size)
        XCTAssertEqual(model.viewport.scale, 2.6, accuracy: 0.001)

        // The terminal sample can contain a smaller scale as one touch lifts.
        gesture.update(model: model, magnification: 1.66, translation: CGSize(width: 40, height: 20),
                       fittedImage: size, pane: size, magnificationEnded: true)
        XCTAssertEqual(model.viewport.scale, 2.6, accuracy: 0.001)
        XCTAssertEqual(model.viewport.offset(fittedImage: size, pane: size), CGSize(width: 40, height: 20))

        gesture.update(model: model, magnification: nil, translation: CGSize(width: 52, height: 13),
                       fittedImage: size, pane: size)
        XCTAssertEqual(model.viewport.scale, 2.6, accuracy: 0.001)
        let offset = model.viewport.offset(fittedImage: size, pane: size)
        XCTAssertEqual(offset.width, 52, accuracy: 0.001)
        XCTAssertEqual(offset.height, 13, accuracy: 0.001)

        gesture.update(model: model, magnification: 1.2, translation: CGSize(width: 52, height: 13),
                       fittedImage: size, pane: size)
        XCTAssertEqual(model.viewport.scale, 3.12, accuracy: 0.001)
    }

    func testPinchResumingAfterTouchCountChangesKeepsTheLastZoom() async {
        for interruptedTouchCount in [1, 3] {
            assertPinchZoom([
                (2, 1, 1), (2, 2.5, 2.5), (interruptedTouchCount, 2.4, 2.5),
                (2, 2.0, 2.5), (2, 2.4, 3.0)
            ])
        }
    }

    func testPinchStartingWithThreeTouchesWaitsForTwoTouchMovement() async {
        assertPinchZoom([(3, 1.2, 1), (3, 1.6, 1), (2, 2.0, 1), (2, 2.5, 1.25)])
    }

    func testUIKitPinchHandlerReadsScaleOnlyForLiveSamples() async throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AdjustmentUI/PhotoComparisonView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "func pinch(_ pinch: UIPinchGestureRecognizer)"))
        let end = try XCTUnwrap(source.range(of: "func pan(", range: start.upperBound..<source.endIndex))
        let handler = source[start.upperBound..<end.lowerBound]
        let terminal = try XCTUnwrap(handler.range(of: ".ended, .cancelled, .failed:"))

        XCTAssertTrue(handler[..<terminal.lowerBound].contains("pinch.scale"))
        XCTAssertFalse(handler[terminal.upperBound...].contains("pinch.scale"),
                       "The terminal branch must discard its scale sample")
    }

    private func assertPinchZoom(
        _ samples: [(touchCount: Int, scale: CGFloat, zoom: CGFloat)], line: UInt = #line
    ) {
        let model = PhotoComparisonModel()
        let size = CGSize(width: 400, height: 300)
        var gesture = PhotoComparisonGesture()
        var pinch = PhotoComparisonPinch()
        for sample in samples {
            gesture.update(model: model,
                           magnification: pinch.magnification(scale: sample.scale, touchCount: sample.touchCount),
                           translation: nil, fittedImage: size, pane: size)
            XCTAssertEqual(model.viewport.scale, sample.zoom, accuracy: 0.001,
                           "Touches: \(sample.touchCount), cumulative scale: \(sample.scale)", line: line)
        }
    }

    func testAppCopyPreviewUsesSourceOrientationPaneSizeAndCameraProfile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        var adjustments = PhotoAdjustments()
        adjustments.rawCameraProfile = .init(requestedName: "Adobe Color")
        let appCopy = photo("App copy.tiff", in: .appStorage)
        XCTAssertNil(appCopy.metadata.orientation)
        let result = try await PhotoComparisonPreview.load(
            photo: appCopy, url: url, adjustments: adjustments, targetPixelDimension: 768,
            renderer: ComparisonTestRenderer(image: .init(cgImage: image, pixelSize: CGSize(width: 4, height: 3)))
        )
        XCTAssertEqual(result.orientation, 6)
    }

    private func photo(_ path: String, in library: LibraryID) -> PhotoAsset {
        PhotoAsset(id: PhotoID(), libraryID: library, relativePath: path,
                   fingerprint: .init(fileSize: 1, edgeDigest: path))
    }
}

private struct ComparisonTestRenderer: PreviewRendering {
    let image: PreviewImage

    func render(_ request: PreviewRequest) async throws -> PreviewImage {
        XCTAssertEqual(request.targetPixelDimension, 768)
        XCTAssertEqual(request.cameraProfileRequest, RawCameraProfileRequest(sourceName: "Adobe Color"))
        return image
    }
}
