import Combine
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

    func testLiftingOneTouchKeepsZoomAcrossPinchEndAndPanRestart() async {
        assertTouchSequence([
            ([0: 150, 1: 250], 1, 0),
            ([0: 77.5, 1: 322.5], 2.45, 0),
            // Pinch ends. The remaining touch starts its pan at its live position.
            ([0: 77.5], 2.45, 0),
            ([0: 77.5], 2.45, 0),
            ([0: 89.5], 2.45, 12),
            ([:], 2.45, 12)
        ])
    }

    func testThirdTouchAndPinchRestartKeepTheLastTwoTouchZoom() async {
        let resumedDistance = 245 * (2.86 / 2.45)
        assertTouchSequence([
            ([0: 150, 1: 250], 1, 0),
            ([0: 77.5, 1: 322.5], 2.45, 0),
            // End the first pinch and keep the three-finger phase at current zoom.
            ([0: 77.5, 1: 322.5, 2: 350], 2.45, 0),
            ([0: 87.5, 1: 332.5, 2: 360], 2.45, 10),
            // Restart with the original pair. Its centroid shift is not a drag.
            ([0: 87.5, 1: 332.5], 2.45, 10),
            ([0: 210 - resumedDistance / 2, 1: 210 + resumedDistance / 2], 2.86, 10),
            ([:], 2.86, 10)
        ])
    }

    func testStartingWithThreeTouchesRebasesTheNewPairAtCurrentZoom() async {
        let movedDistance = 100 * (3.1 / 2.86)
        assertTouchSequence([
            ([0: 50, 1: 150, 2: 250], 2.86, 0),
            ([0: 50, 1: 150, 2: 250], 2.86, 0),
            // Pan rebases and the new pinch starts at the displayed scale.
            ([1: 150, 2: 250], 2.86, 0),
            ([1: 200 - movedDistance / 2, 2: 200 + movedDistance / 2], 3.1, 0),
            ([:], 3.1, 0)
        ], startingZoom: 2.86)
    }

    func testPairReplacementAndCompleteRestartDoNotReuseTouchBaselines() async {
        assertTouchSequence([
            ([0: 100, 1: 300], 2, 0),
            ([0: 100, 2: 250], 2, 0),
            ([0: 75, 2: 275], 8.0 / 3, 0),
            ([2: 275], 8.0 / 3, 0),
            ([:], 8.0 / 3, 0),
            ([3: 190, 4: 210], 8.0 / 3, 0),
            ([3: 185, 4: 215], 4, 0),
            ([:], 4, 0)
        ], startingZoom: 2)
    }

    func testLandscapeDragKeepsVerticalPanInPortraitPane() async {
        let model = PhotoComparisonModel()
        let pane = CGSize(width: 580, height: 700)
        let landscape = CGSize(width: 580, height: 387)
        let portrait = CGSize(width: 467, height: 700)
        model.zoom(by: 1.5)
        model.applyGesture(from: model.viewport, magnification: 1, translation: CGSize(width: 0, height: 120),
                           fittedImage: portrait, pane: pane, keepPanInPoints: true)
        model.applyGesture(from: model.viewport, magnification: 1, translation: CGSize(width: 30, height: 0),
                           fittedImage: landscape, pane: pane, keepPanInPoints: true)

        XCTAssertEqual(model.viewport.offset(fittedImage: landscape, pane: pane), CGSize(width: 30, height: 0))
        XCTAssertEqual(model.viewport.offset(fittedImage: portrait, pane: pane).height, 120, accuracy: 0.001)
    }

    func testPinchReversesImmediatelyAfterClampingToFit() async {
        assertTouchSequence([
            ([0: 50, 1: 350], 1, 0),
            ([0: 125, 1: 275], 1, 0),
            ([0: 90, 1: 310], 220.0 / 150, 0)
        ])
    }

    func testPinchReversesImmediatelyAfterClampingToMaximum() async {
        assertTouchSequence([
            ([0: 150, 1: 250], 4, 0),
            ([0: 100, 1: 300], 5, 0),
            ([0: 110, 1: 290], 4.5, 0)
        ], startingZoom: 4)
    }

    func testAnUnchangedViewportDoesNotPublish() async {
        let model = PhotoComparisonModel()
        let size = CGSize(width: 400, height: 300)
        var updates: [PhotoComparisonViewport] = []
        let subscription = model.$viewport.dropFirst().sink { updates.append($0) }
        defer { subscription.cancel() }

        model.applyGesture(from: model.viewport, magnification: 1, translation: CGSize(width: 20, height: 0),
                           fittedImage: size, pane: size, keepPanInPoints: true)
        model.resetZoom()
        XCTAssertTrue(updates.isEmpty)
        model.zoom(by: 2)
        XCTAssertEqual(updates.map(\.scale), [2])
    }

    private func assertTouchSequence(
        _ samples: [(contacts: [Int: CGFloat], zoom: CGFloat, offsetX: CGFloat)],
        startingZoom: CGFloat = 1, line: UInt = #line
    ) {
        let model = PhotoComparisonModel()
        model.zoom(by: startingZoom)
        let size = CGSize(width: 400, height: 300)
        var gesture = PhotoComparisonTouchGesture<Int>()
        for (index, sample) in samples.enumerated() {
            gesture.update(contacts: sample.contacts.mapValues { CGPoint(x: $0, y: 100) },
                           model: model, fittedImage: size, pane: size)
            XCTAssertEqual(model.viewport.scale, sample.zoom, accuracy: 0.001, "Event \(index)", line: line)
            XCTAssertEqual(model.viewport.offset(fittedImage: size, pane: size).width, sample.offsetX,
                           accuracy: 0.001, "Event \(index)", line: line)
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
