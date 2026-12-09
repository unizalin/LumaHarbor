import CoreGraphics
import XCTest
@testable import AdjustmentUI

final class PadCanvasViewportTests: XCTestCase {
    private let viewportSize = CGSize(width: 800, height: 600)
    private let fittedSize = CGSize(width: 800, height: 400)

    func testPanMovesByTheDragDistanceInViewportPoints() {
        let zoomed = applying(to: .fit, magnification: 2)

        let firstPan = applying(to: zoomed, translation: CGSize(width: 180, height: -70))
        let secondPan = applying(to: firstPan, translation: CGSize(width: -20, height: 30))

        XCTAssertEqual(firstPan.offset, CGSize(width: 180, height: -70))
        XCTAssertEqual(secondPan.offset, CGSize(width: 160, height: -40))
        XCTAssertEqual(secondPan.scale, 2)
    }

    func testPanStopsAtThePhotoEdgesAndKeepsTheShortAxisCentered() {
        let zoomed = applying(to: .fit, magnification: 2)
        let edge = applying(to: zoomed, translation: CGSize(width: 900, height: -900))
        XCTAssertEqual(edge.offset, CGSize(width: 400, height: -100))

        let letterboxed = applying(to: .fit, magnification: 1.25)
        let panned = applying(to: letterboxed, translation: CGSize(width: -900, height: 900))
        XCTAssertEqual(panned.offset, CGSize(width: -100, height: 0))
    }

    func testPinchKeepsTheViewportCenterAndTakesPrecedenceOverDrag() {
        let zoomed = applying(to: .fit, magnification: 2)
        let panned = applying(to: zoomed, translation: CGSize(width: 100, height: 40))
        let pinched = applying(
            to: panned,
            magnification: 1.5,
            translation: CGSize(width: 100, height: -95)
        )

        XCTAssertEqual(pinched.scale, 3)
        XCTAssertEqual(pinched.offset, CGSize(width: 150, height: 60))
    }

    func testZoomBackToFitClearsPanAndFitCannotPan() {
        let zoomed = applying(to: .fit, magnification: 8)
        XCTAssertEqual(zoomed.scale, 5)
        let drag = CGSize(width: 200, height: -175)
        let panned = applying(to: zoomed, translation: drag)

        XCTAssertEqual(applying(to: panned, magnification: 0.1), .fit)
        XCTAssertEqual(applying(to: .fit, translation: drag), .fit)
    }

    func testFirstPanAfterResizeStartsAtTheVisibleOffset() {
        let zoomed = applying(to: .fit, magnification: 2)
        let edge = applying(to: zoomed, translation: CGSize(width: 900, height: 0))
        let resized = edge.applying(
            translation: CGSize(width: -25, height: 0),
            fittedContentSize: fittedSize,
            viewportSize: CGSize(width: 1200, height: 600)
        )

        XCTAssertEqual(resized.offset, CGSize(width: 175, height: 0))
    }

    #if DEBUG
    func testDebugLaunchArgumentsSetExactCenteredScale() {
        for (value, expectedScale) in [("1", 1.0), ("2", 2.0), ("2.5", 2.5), ("4", 4.0), ("5", 5.0)] {
            let viewport = PadCanvasViewport.debugInitialViewport(
                arguments: ["LumaHarborPad", "-LumaHarborCanvasScale", value, "-AppleLanguages", "(en)"]
            )
            XCTAssertEqual(viewport.scale, CGFloat(expectedScale))
            XCTAssertEqual(viewport.offset, .zero)
        }
    }

    func testDebugLaunchArgumentsClampFiniteScalesToCanvasRange() {
        for (value, expectedScale) in [("0.75", 1), ("-2", 1), ("100", 5)] {
            let viewport = PadCanvasViewport.debugInitialViewport(
                arguments: ["LumaHarborPad", "-LumaHarborCanvasScale", value]
            )
            XCTAssertEqual(viewport.scale, CGFloat(expectedScale))
            XCTAssertEqual(viewport.offset, .zero)
        }
    }

    func testDebugLaunchArgumentsUseFitForMissingOrInvalidValues() {
        let flag = "-LumaHarborCanvasScale"
        let invalidArguments = [[], [flag], ["-OtherFlag", "4"]] +
            ["", "two", "2,5", "nan", "inf", "-inf", "1e999"].map { [flag, $0] }
        for arguments in invalidArguments {
            XCTAssertEqual(
                PadCanvasViewport.debugInitialViewport(arguments: ["LumaHarborPad"] + arguments),
                .fit,
                "Arguments: \(arguments)"
            )
        }
    }
    #endif

    private func applying(
        to viewport: PadCanvasViewport,
        magnification: CGFloat? = nil,
        translation: CGSize = .zero
    ) -> PadCanvasViewport {
        viewport.applying(
            magnification: magnification,
            translation: translation,
            fittedContentSize: fittedSize,
            viewportSize: viewportSize
        )
    }
}
