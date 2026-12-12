import CoreGraphics
import EditorCore
import RawProcessingCore
import XCTest
@testable import AdjustmentUI

/// W2-4 (F2): when the focus overlay toggle is usable, when the overlay is
/// drawn, where the preference lives, and how "zoom to focus point" moves the
/// canvas.
final class FocusPointOverlayPolicyTests: XCTestCase {
    private let location = SonyFocusLocation(imageWidth: 6000, imageHeight: 4000, x: 1200, y: 1200, frameSize: nil)

    // MARK: - Toggle state

    func testToggleIsDisabledWithoutFocusData() {
        XCTAssertFalse(FocusPointOverlayPolicy.isToggleAvailable(focusLocation: nil))
        XCTAssertTrue(FocusPointOverlayPolicy.isToggleAvailable(focusLocation: location))
    }

    func testUnavailableHelpExplainsMissingData() {
        XCTAssertEqual(
            FocusPointOverlayPolicy.toggleHelp(focusLocation: nil),
            L10nKey.noFocusData
        )
        XCTAssertEqual(
            FocusPointOverlayPolicy.toggleHelp(focusLocation: location),
            L10nKey.showFocusPointHelp
        )
    }

    func testOverlayDrawsOnlyWhenEnabledWithDataInTheSingleAdjustView() {
        XCTAssertTrue(draw())
        XCTAssertFalse(draw(isEnabled: false))
        XCTAssertFalse(draw(hasLocation: false))
        XCTAssertFalse(draw(isShowingOriginal: true))
        XCTAssertFalse(draw(compareMode: .sideBySide))
        XCTAssertFalse(draw(compareMode: .verticalWipe))
    }

    func testOverlayHidesWhileAnEditingToolOwnsTheCanvas() {
        for mode in EditorToolMode.allCasesForFocusOverlayTest where mode != .adjust {
            XCTAssertFalse(draw(toolMode: mode), "\(mode)")
        }
    }

    func testPreferenceIsAnAppPreferenceDefaultingToOff() throws {
        let suiteName = "FocusPointOverlayPolicyTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertFalse(FocusPointOverlayPolicy.isEnabled(in: defaults))
        defaults.set(true, forKey: FocusPointOverlayPolicy.storageKey)
        XCTAssertTrue(FocusPointOverlayPolicy.isEnabled(in: defaults))
        XCTAssertFalse(FocusPointOverlayPolicy.storageKey.isEmpty)
    }

    // MARK: - Line width

    func testStrokeWidthStaysConstantOnScreenWhenZoomed() {
        XCTAssertEqual(FocusPointOverlayPolicy.compensated(2, viewportScale: 1), 2)
        XCTAssertEqual(FocusPointOverlayPolicy.compensated(2, viewportScale: 4), 0.5)
        // A broken scale never produces an infinite or zero stroke.
        XCTAssertEqual(FocusPointOverlayPolicy.compensated(2, viewportScale: 0), 2)
        XCTAssertEqual(FocusPointOverlayPolicy.compensated(2, viewportScale: .nan), 2)
    }

    // MARK: - Zoom to focus point

    func testCenteringOffsetPutsThePointInTheViewportCenter() {
        let canvas = CGSize(width: 800, height: 600)
        let offset = FocusPointOverlayPolicy.centeringOffset(
            for: CGPoint(x: 300, y: 200), scale: 3, canvasSize: canvas
        )
        // The scale effect is anchored at the canvas center:
        // center + (p - center) * scale + offset == center.
        XCTAssertEqual(offset, CGSize(width: 300, height: 300))
    }

    func testPadViewportCentersOnTheFocusPointAndClampsAtEdges() {
        let viewportSize = CGSize(width: 800, height: 600)
        let fitted = CGSize(width: 800, height: 533)
        let centered = PadCanvasViewport.centered(
            on: CGPoint(x: 300, y: 250),
            scale: 3,
            fittedContentSize: fitted,
            viewportSize: viewportSize
        )
        XCTAssertEqual(centered.scale, 3)
        XCTAssertEqual(centered.offset.width, 300, accuracy: 1e-9)
        XCTAssertEqual(centered.offset.height, 150, accuracy: 1e-9)

        let corner = PadCanvasViewport.centered(
            on: CGPoint(x: 0, y: 34),
            scale: 3,
            fittedContentSize: fitted,
            viewportSize: viewportSize
        )
        // Clamped to the photo edge: (800 * 3 - 800) / 2 and (533 * 3 - 600) / 2.
        XCTAssertEqual(corner.offset.width, 800, accuracy: 1e-9)
        XCTAssertEqual(corner.offset.height, 499.5, accuracy: 1e-9)
    }

    func testPadZoomScaleNeverZoomsOut() {
        XCTAssertEqual(FocusPointOverlayPolicy.padZoomScale(current: 1), 3)
        XCTAssertEqual(FocusPointOverlayPolicy.padZoomScale(current: 4), 4)
        XCTAssertEqual(FocusPointOverlayPolicy.padZoomScale(current: 9), 5)
    }

    func testCanZoomToFocusPointRequiresVisibleCenterInSingleAdjustView() {
        XCTAssertTrue(FocusPointOverlayPolicy.canZoomToFocusPoint(
            focusLocation: location, orientation: 1, geometry: .neutral,
            toolMode: .adjust, compareMode: .single, isShowingOriginal: false
        ))
        XCTAssertFalse(FocusPointOverlayPolicy.canZoomToFocusPoint(
            focusLocation: nil, orientation: 1, geometry: .neutral,
            toolMode: .adjust, compareMode: .single, isShowingOriginal: false
        ))
        XCTAssertFalse(FocusPointOverlayPolicy.canZoomToFocusPoint(
            focusLocation: location, orientation: 1, geometry: .neutral,
            toolMode: .crop, compareMode: .single, isShowingOriginal: false
        ))
        XCTAssertFalse(FocusPointOverlayPolicy.canZoomToFocusPoint(
            focusLocation: location, orientation: 1, geometry: .neutral,
            toolMode: .adjust, compareMode: .sideBySide, isShowingOriginal: false
        ))
        XCTAssertFalse(FocusPointOverlayPolicy.canZoomToFocusPoint(
            focusLocation: location, orientation: 1, geometry: .neutral,
            toolMode: .adjust, compareMode: .single, isShowingOriginal: true
        ))

        var croppedOut = GeometryAdjustments.neutral
        croppedOut.crop = NormalizedCropRect(x: 0.5, y: 0, width: 0.5, height: 1)
        XCTAssertFalse(FocusPointOverlayPolicy.canZoomToFocusPoint(
            focusLocation: location, orientation: 1, geometry: croppedOut,
            toolMode: .adjust, compareMode: .single, isShowingOriginal: false
        ))
    }

    func testZoomHelpExplainsMissingDataAndCroppedOutCenter() {
        XCTAssertEqual(
            FocusPointOverlayPolicy.zoomHelp(
                focusLocation: nil, orientation: 1, geometry: .neutral
            ),
            FocusPointOverlayPolicy.Strings.noFocusData
        )
        XCTAssertEqual(
            FocusPointOverlayPolicy.zoomHelp(
                focusLocation: location, orientation: 1, geometry: .neutral
            ),
            FocusPointOverlayPolicy.Strings.zoomToFocusPointHelp
        )

        var croppedOut = GeometryAdjustments.neutral
        croppedOut.crop = NormalizedCropRect(x: 0.5, y: 0, width: 0.5, height: 1)
        XCTAssertEqual(
            FocusPointOverlayPolicy.zoomHelp(
                focusLocation: location, orientation: 1, geometry: croppedOut
            ),
            FocusPointOverlayPolicy.Strings.focusPointOutsideCrop
        )
    }

    func testApplyPadFocusZoomEnablesOverlayAutomaticallyWhenZoomSucceeds() {
        let viewportSize = CGSize(width: 800, height: 600)
        let imageFrame = CGRect(x: 0, y: 33.5, width: 800, height: 533)
        var viewport = PadCanvasViewport.fit
        var showFocusPoint = false

        let zoomed = FocusPointOverlayPolicy.applyPadFocusZoom(
            location: location,
            orientation: 1,
            geometry: .neutral,
            toolMode: .adjust,
            compareMode: .single,
            isShowingOriginal: false,
            imageFrame: imageFrame,
            viewportSize: viewportSize,
            viewport: &viewport,
            showFocusPoint: &showFocusPoint
        )
        XCTAssertTrue(zoomed)
        XCTAssertTrue(showFocusPoint)
        XCTAssertEqual(viewport.scale, 3)

        var blockedViewport = PadCanvasViewport.fit
        var blockedShowFocusPoint = false
        var croppedOut = GeometryAdjustments.neutral
        croppedOut.crop = NormalizedCropRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let blocked = FocusPointOverlayPolicy.applyPadFocusZoom(
            location: location,
            orientation: 1,
            geometry: croppedOut,
            toolMode: .adjust,
            compareMode: .single,
            isShowingOriginal: false,
            imageFrame: imageFrame,
            viewportSize: viewportSize,
            viewport: &blockedViewport,
            showFocusPoint: &blockedShowFocusPoint
        )
        XCTAssertFalse(blocked)
        XCTAssertFalse(blockedShowFocusPoint)
        XCTAssertEqual(blockedViewport, .fit)
    }

    private func draw(
        isEnabled: Bool = true,
        hasLocation: Bool = true,
        toolMode: EditorToolMode = .adjust,
        compareMode: EditorSession.CompareMode = .single,
        isShowingOriginal: Bool = false
    ) -> Bool {
        FocusPointOverlayPolicy.shouldDraw(
            isEnabled: isEnabled,
            hasLocation: hasLocation,
            toolMode: toolMode,
            compareMode: compareMode,
            isShowingOriginal: isShowingOriginal
        )
    }
}

private enum L10nKey {
    static let noFocusData = FocusPointOverlayPolicy.Strings.noFocusData
    static let showFocusPointHelp = FocusPointOverlayPolicy.Strings.showFocusPointHelp
}

private extension EditorToolMode {
    static let allCasesForFocusOverlayTest: [EditorToolMode] = [
        .adjust, .crop, .whiteBalance, .linearGradient, .radialGradient, .brush, .brushMask, .spotHeal,
    ]
}
