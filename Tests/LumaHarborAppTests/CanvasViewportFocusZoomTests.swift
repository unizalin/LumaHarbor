import CoreGraphics
import RawProcessingCore
import XCTest
@testable import LumaHarborApp

/// W2-4 (F2): "zoom to focus point" on the Mac canvas zooms at preview
/// resolution and puts the focus point at the viewport center.
final class CanvasViewportFocusZoomTests: XCTestCase {
    private let viewportSize = CGSize(width: 1000, height: 700)
    private let imageSize = CGSize(width: 968, height: 645)

    func testCenteringPutsThePointInTheMiddleOfTheViewport() {
        var viewport = CanvasViewportState(scale: 1, offset: .zero, mode: .fit)
        viewport.center(on: CGPoint(x: 400, y: 300), scale: 3, imageSize: imageSize, viewportSize: viewportSize)

        XCTAssertEqual(viewport.scale, 3)
        XCTAssertEqual(viewport.mode, .custom)
        // center + (p - center) * scale + offset == center
        XCTAssertEqual(viewport.offset.width, 300, accuracy: 1e-9)
        XCTAssertEqual(viewport.offset.height, 150, accuracy: 1e-9)
    }

    func testCenteringClampsAtThePhotoEdge() {
        var viewport = CanvasViewportState(scale: 1, offset: .zero, mode: .fit)
        viewport.center(on: CGPoint(x: 16, y: 27), scale: 3, imageSize: imageSize, viewportSize: viewportSize)

        XCTAssertEqual(viewport.offset.width, (968 * 3 - 1000) / 2, accuracy: 1e-9)
        XCTAssertEqual(viewport.offset.height, (645 * 3 - 700) / 2, accuracy: 1e-9)
    }

    func testFocusZoomScaleIsThreeTimesFitAndNeverZoomsOut() {
        let fit = CanvasViewportState.focusZoomScale(current: 1.03, fitScale: 1.03)
        XCTAssertEqual(fit, 3.09, accuracy: 1e-9)
        XCTAssertEqual(CanvasViewportState.focusZoomScale(current: 6, fitScale: 1.03), 6)
        XCTAssertEqual(CanvasViewportState.focusZoomScale(current: 1, fitScale: 4), CanvasViewportState.maximumScale)
    }

    func testEditorViewFocusZoomAutomaticallyEnablesOverlayWhenZoomSucceeds() {
        let location = SonyFocusLocation(
            imageWidth: 6000, imageHeight: 4000, x: 1200, y: 1200, frameSize: nil
        )
        var viewport = CanvasViewportState(scale: 1, offset: .zero, mode: .fit)
        var showFocusPoint = false

        let zoomed = EditorView.applyFocusZoom(
            canZoom: true,
            location: location,
            orientation: 1,
            geometry: .neutral,
            imageSize: CGSize(width: 6000, height: 4000),
            viewportSize: viewportSize,
            viewport: &viewport,
            showFocusPoint: &showFocusPoint
        )
        XCTAssertTrue(zoomed)
        XCTAssertTrue(showFocusPoint)
        XCTAssertEqual(viewport.mode, .custom)
        XCTAssertGreaterThan(viewport.scale, 1)

        var blockedViewport = CanvasViewportState(scale: 1, offset: .zero, mode: .fit)
        var blockedShowFocusPoint = false
        let blocked = EditorView.applyFocusZoom(
            canZoom: false,
            location: location,
            orientation: 1,
            geometry: .neutral,
            imageSize: CGSize(width: 6000, height: 4000),
            viewportSize: viewportSize,
            viewport: &blockedViewport,
            showFocusPoint: &blockedShowFocusPoint
        )
        XCTAssertFalse(blocked)
        XCTAssertFalse(blockedShowFocusPoint)
        XCTAssertEqual(blockedViewport, CanvasViewportState(scale: 1, offset: .zero, mode: .fit))
    }
}
