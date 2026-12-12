import CoreGraphics
import EditorCore
import RawProcessingCore
import XCTest
@testable import AdjustmentUI

/// W2-4 (F2, D-019): projects the Sony focus location from sensor coordinates
/// into the displayed (oriented, rotated, straightened, cropped) preview.
final class FocusPointOverlayGeometryTests: XCTestCase {
    private let frame = CGRect(x: 10, y: 20, width: 600, height: 400)
    private let accuracy: CGFloat = 1e-6

    /// 6000×4000 sensor, focus at (0.2, 0.3), frame 600×400 (half extent 0.05).
    private let location = SonyFocusLocation(
        imageWidth: 6000,
        imageHeight: 4000,
        x: 1200,
        y: 1200,
        frameSize: .init(width: 600, height: 400)
    )

    private func viewPoint(_ normalized: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + normalized.x * frame.width, y: frame.minY + normalized.y * frame.height)
    }

    private func assertPoint(
        _ actual: CGPoint?,
        _ expected: CGPoint,
        accuracy: CGFloat = 1e-6,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let actual else {
            XCTFail("Expected a point, got nil", file: file, line: line)
            return
        }
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
    }

    // MARK: - Orientation 1-8

    func testNeutralGeometryPlacesTheCenterAtTheNormalizedSensorPoint() throws {
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: .neutral, imageFrame: frame
        ))
        assertPoint(layout.center, viewPoint(CGPoint(x: 0.2, y: 0.3), in: frame))
        assertPoint(layout.normalizedCenter, CGPoint(x: 0.2, y: 0.3))
    }

    func testEveryExifOrientationMovesTheCenterLikeTheDecoderRotatesThePixels() throws {
        let expected: [Int: CGPoint] = [
            1: CGPoint(x: 0.2, y: 0.3),
            2: CGPoint(x: 0.8, y: 0.3),
            3: CGPoint(x: 0.8, y: 0.7),
            4: CGPoint(x: 0.2, y: 0.7),
            5: CGPoint(x: 0.3, y: 0.2),
            6: CGPoint(x: 0.7, y: 0.2),
            7: CGPoint(x: 0.7, y: 0.8),
            8: CGPoint(x: 0.3, y: 0.8),
        ]
        for orientation in 1...8 {
            // 5-8 show a portrait image, so give the view a portrait frame.
            let viewFrame = orientation >= 5 ? CGRect(x: 0, y: 0, width: 400, height: 600) : frame
            let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
                for: location, orientation: orientation, geometry: .neutral, imageFrame: viewFrame
            ), "orientation \(orientation)")
            assertPoint(layout.normalizedCenter, expected[orientation]!)
            assertPoint(layout.center, viewPoint(expected[orientation]!, in: viewFrame))
        }
    }

    func testMissingOrInvalidOrientationFallsBackToUpLikeTheDecoder() throws {
        for orientation in [nil, 0, 9] as [Int?] {
            let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
                for: location, orientation: orientation, geometry: .neutral, imageFrame: frame
            ))
            assertPoint(layout.normalizedCenter, CGPoint(x: 0.2, y: 0.3))
        }
    }

    func testQuarterTurnOrientationsSwapTheFrameExtent() throws {
        let landscape = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: .neutral, imageFrame: frame
        ))
        let portraitFrame = CGRect(x: 0, y: 0, width: 400, height: 600)
        let portrait = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 6, geometry: .neutral, imageFrame: portraitFrame
        ))
        // 600×400 px on a 6000×4000 sensor: 0.1 × 0.1 of the image either way,
        // i.e. 60×40 pt in the landscape view and 40×60 pt in the portrait view.
        XCTAssertEqual(landscape.polygonBounds.width, 60, accuracy: accuracy)
        XCTAssertEqual(landscape.polygonBounds.height, 40, accuracy: accuracy)
        XCTAssertEqual(portrait.polygonBounds.width, 40, accuracy: accuracy)
        XCTAssertEqual(portrait.polygonBounds.height, 60, accuracy: accuracy)
    }

    // MARK: - Crop, rotation, straighten

    func testCropMovesTheCenterIntoTheCroppedFrame() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.crop = NormalizedCropRect(x: 0.1, y: 0.2, width: 0.5, height: 0.5)
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: geometry, imageFrame: frame
        ))
        assertPoint(layout.normalizedCenter, CGPoint(x: (0.2 - 0.1) / 0.5, y: (0.3 - 0.2) / 0.5))
    }

    func testCenterOutsideTheCropHidesTheOverlay() {
        var geometry = GeometryAdjustments.neutral
        geometry.crop = NormalizedCropRect(x: 0.5, y: 0, width: 0.5, height: 1)
        XCTAssertNil(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: geometry, imageFrame: frame
        ))
    }

    func testFramePartlyOutsideTheCropIsClippedToTheCropEdge() throws {
        var geometry = GeometryAdjustments.neutral
        // Crop starts at x = 0.18: the center (0.2) stays inside, the frame's
        // left edge (0.15) falls outside.
        geometry.crop = NormalizedCropRect(x: 0.18, y: 0, width: 0.5, height: 1)
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: geometry, imageFrame: frame
        ))
        guard case let .frame(polygon) = layout.marker else {
            return XCTFail("Expected a frame marker")
        }
        XCTAssertGreaterThanOrEqual(polygon.count, 4)
        for point in polygon {
            XCTAssertGreaterThanOrEqual(point.x, frame.minX - accuracy)
            XCTAssertLessThanOrEqual(point.x, frame.maxX + accuracy)
            XCTAssertGreaterThanOrEqual(point.y, frame.minY - accuracy)
            XCTAssertLessThanOrEqual(point.y, frame.maxY + accuracy)
        }
        XCTAssertEqual(layout.polygonBounds.minX, frame.minX, accuracy: accuracy)
        // Unclipped right edge: (0.25 - 0.18) / 0.5 = 0.14 of the frame width.
        XCTAssertEqual(layout.polygonBounds.maxX, frame.minX + 0.14 * frame.width, accuracy: 1e-4)
    }

    func testClockwiseQuarterTurnRotatesTheCenter() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.rotationDegrees = 90
        let portraitFrame = CGRect(x: 0, y: 0, width: 400, height: 600)
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: geometry, imageFrame: portraitFrame
        ))
        // Clockwise: (u, v) -> (1 - v, u).
        assertPoint(layout.normalizedCenter, CGPoint(x: 0.7, y: 0.2))
        XCTAssertEqual(layout.polygonBounds.width, 40, accuracy: 1e-4)
        XCTAssertEqual(layout.polygonBounds.height, 60, accuracy: 1e-4)
    }

    func testQuarterTurnThenCropUsesTheRotatedFrame() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.rotationDegrees = 90
        geometry.crop = NormalizedCropRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: geometry, imageFrame: frame
        ))
        // Rotated center (0.7, 0.2) inside crop x 0.5...1, y 0...0.5.
        assertPoint(layout.normalizedCenter, CGPoint(x: 0.4, y: 0.4), accuracy: 1e-6)
    }

    func testExifOrientationAndUserRotationCompose() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.rotationDegrees = 270
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 6, geometry: geometry, imageFrame: frame
        ))
        // Orientation 6: (0.7, 0.2). Counter-clockwise quarter turn: (u, v) -> (v, 1 - u).
        assertPoint(layout.normalizedCenter, CGPoint(x: 0.2, y: 0.3))
    }

    func testFlipHorizontalMirrorsTheCenter() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.flipHorizontal = true
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: geometry, imageFrame: frame
        ))
        assertPoint(layout.normalizedCenter, CGPoint(x: 0.8, y: 0.3))
    }

    func testStraightenAgreesWithTheBrushMappingAndTiltsTheFrame() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.straightenDegrees = 10
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: geometry, imageFrame: frame
        ))
        let mapping = try BrushCoordinateMapping(
            sourceSize: CGSize(width: 6000, height: 4000), geometry: geometry
        )
        let display = try mapping.sourceToDisplay(CGPoint(x: 0.2, y: 0.3))
        let expected = CGPoint(
            x: (display.x - mapping.displayExtent.minX) / mapping.displayExtent.width,
            y: (display.y - mapping.displayExtent.minY) / mapping.displayExtent.height
        )
        assertPoint(layout.normalizedCenter, expected, accuracy: 1e-9)
        guard case let .frame(polygon) = layout.marker else {
            return XCTFail("Expected a frame marker")
        }
        XCTAssertEqual(polygon.count, 4)
        // A tilted frame: the top edge is no longer horizontal.
        XCTAssertGreaterThan(abs(polygon[0].y - polygon[1].y), 0.5)
    }

    func testStraightenedFrameCornerMatchesBrushCoordinateMapping() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.straightenDegrees = 10
        let centered = SonyFocusLocation(
            imageWidth: 6000, imageHeight: 4000, x: 3000, y: 2000,
            frameSize: .init(width: 600, height: 400)
        )
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: centered, orientation: 1, geometry: geometry, imageFrame: frame
        ))
        assertPoint(layout.normalizedCenter, CGPoint(x: 0.5, y: 0.5), accuracy: 1e-9)
        guard case let .frame(polygon) = layout.marker else {
            return XCTFail("Expected a frame marker")
        }
        // Corner order: top-left, top-right, bottom-right, bottom-left.
        // The brush mapping turns the photo by -straighten (counter-rotation);
        // whichever way it goes, the overlay must match that mapping.
        let mapping = try BrushCoordinateMapping(
            sourceSize: CGSize(width: 6000, height: 4000), geometry: geometry
        )
        let topLeft = try mapping.sourceToDisplay(CGPoint(x: 0.45, y: 0.45))
        let expectedTopLeft = CGPoint(
            x: frame.minX + (topLeft.x - mapping.displayExtent.minX) / mapping.displayExtent.width * frame.width,
            y: frame.minY + (topLeft.y - mapping.displayExtent.minY) / mapping.displayExtent.height * frame.height
        )
        assertPoint(polygon[0], expectedTopLeft, accuracy: 1e-6)
    }

    // MARK: - Bodies without FocusFrameSize

    func testBodyWithoutFrameSizeUsesTheFixedMarker() throws {
        let noFrame = SonyFocusLocation(imageWidth: 6000, imageHeight: 4000, x: 1200, y: 1200, frameSize: nil)
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: noFrame, orientation: 1, geometry: .neutral, imageFrame: frame
        ))
        XCTAssertEqual(layout.marker, .fixedMarker)
        assertPoint(layout.center, viewPoint(CGPoint(x: 0.2, y: 0.3), in: frame))
    }

    func testFixedMarkerIsStillHiddenOutsideTheCrop() {
        let noFrame = SonyFocusLocation(imageWidth: 6000, imageHeight: 4000, x: 1200, y: 1200, frameSize: nil)
        var geometry = GeometryAdjustments.neutral
        geometry.crop = NormalizedCropRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        XCTAssertNil(FocusPointOverlayGeometry.layout(
            for: noFrame, orientation: 1, geometry: geometry, imageFrame: frame
        ))
    }

    func testEmptyImageFrameHidesTheOverlay() {
        XCTAssertNil(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: .neutral, imageFrame: .zero
        ))
    }

    // MARK: - Polygon clipping

    func testClipKeepsAPolygonThatIsAlreadyInside() {
        let square = [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.4, y: 0.2), CGPoint(x: 0.4, y: 0.4), CGPoint(x: 0.2, y: 0.4)]
        XCTAssertEqual(FocusPointOverlayGeometry.clipToUnitSquare(square), square)
    }

    func testClipCutsAPolygonCrossingTwoEdges() {
        let square = [CGPoint(x: 0.9, y: -0.1), CGPoint(x: 1.1, y: -0.1), CGPoint(x: 1.1, y: 0.1), CGPoint(x: 0.9, y: 0.1)]
        let clipped = FocusPointOverlayGeometry.clipToUnitSquare(square)
        XCTAssertEqual(Set(clipped.map { "\($0.x.rounded(toPlaces: 6)),\($0.y.rounded(toPlaces: 6))" }),
                       ["0.9,0.0", "1.0,0.0", "1.0,0.1", "0.9,0.1"])
    }

    func testClipReturnsEmptyForAPolygonFullyOutside() {
        let square = [CGPoint(x: 1.2, y: 0.2), CGPoint(x: 1.4, y: 0.2), CGPoint(x: 1.4, y: 0.4), CGPoint(x: 1.2, y: 0.4)]
        XCTAssertTrue(FocusPointOverlayGeometry.clipToUnitSquare(square).isEmpty)
    }

    // MARK: - Accessibility region

    func testRegionDescribesTheCenterInThirds() {
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.1, y: 0.1)), .topLeading)
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.5, y: 0.1)), .top)
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.9, y: 0.1)), .topTrailing)
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.1, y: 0.5)), .leading)
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.5, y: 0.5)), .center)
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.9, y: 0.5)), .trailing)
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.1, y: 0.9)), .bottomLeading)
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.5, y: 0.9)), .bottom)
        XCTAssertEqual(FocusPointOverlayGeometry.region(for: CGPoint(x: 0.9, y: 0.9)), .bottomTrailing)
    }

    func testEveryRegionHasADistinctLocalizedDescription() {
        let descriptions = FocusPointOverlayGeometry.Region.allCases.map(\.localizedDescription)
        XCTAssertEqual(Set(descriptions).count, FocusPointOverlayGeometry.Region.allCases.count)
    }

    func testAccessibilityLabelIncludesLocalizedRegion() throws {
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: .neutral, imageFrame: frame
        ))
        let label = FocusPointOverlayGeometry.accessibilityLabel(for: layout)
        XCTAssertTrue(label.contains(FocusPointOverlayGeometry.Region.topLeading.localizedDescription))
    }

    func testPortraitOrientationStraightenUsesUprightPortraitSourceSize() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.straightenDegrees = 10
        let portraitFrame = CGRect(x: 0, y: 0, width: 400, height: 600)
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 6, geometry: geometry, imageFrame: portraitFrame
        ))
        let mapping = try BrushCoordinateMapping(
            sourceSize: CGSize(width: 4000, height: 6000), geometry: geometry
        )
        let orientedCenter = try XCTUnwrap(
            SonyFocusLocation.orientedNormalizedPoint(location.normalizedCenter, orientation: 6)
        )
        let display = try mapping.sourceToDisplay(orientedCenter)
        let expected = CGPoint(
            x: (display.x - mapping.displayExtent.minX) / mapping.displayExtent.width,
            y: (display.y - mapping.displayExtent.minY) / mapping.displayExtent.height
        )
        assertPoint(layout.normalizedCenter, expected, accuracy: 1e-9)
    }

    func testPerspectiveProjectsFourCornersIndependently() throws {
        var geometry = GeometryAdjustments.neutral
        geometry.perspectiveHorizontal = 25
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: location, orientation: 1, geometry: geometry, imageFrame: frame
        ))
        guard case let .frame(polygon) = layout.marker else {
            return XCTFail("Expected a frame marker")
        }
        XCTAssertEqual(polygon.count, 4)
        let topWidth = abs(polygon[1].x - polygon[0].x)
        let bottomWidth = abs(polygon[2].x - polygon[3].x)
        XCTAssertNotEqual(topWidth, bottomWidth, accuracy: 0.1)
    }

    func testFrameExtendingPastSensorEdgeIsClampedToImageBounds() throws {
        let edgeLocation = SonyFocusLocation(
            imageWidth: 6000, imageHeight: 4000, x: 60, y: 40,
            frameSize: .init(width: 600, height: 400)
        )
        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: edgeLocation, orientation: 1, geometry: .neutral, imageFrame: frame
        ))
        XCTAssertEqual(layout.polygonBounds.minX, frame.minX, accuracy: accuracy)
        XCTAssertEqual(layout.polygonBounds.minY, frame.minY, accuracy: accuracy)
    }

    func testFrameExtendingPastSensorEdgeWithStraightenMatchesProjectedClip() throws {
        let edgeLocation = SonyFocusLocation(
            imageWidth: 6000, imageHeight: 4000, x: 120, y: 1200,
            frameSize: .init(width: 600, height: 400)
        )
        var geometry = GeometryAdjustments.neutral
        geometry.straightenDegrees = 10

        let layout = try XCTUnwrap(FocusPointOverlayGeometry.layout(
            for: edgeLocation, orientation: 1, geometry: geometry, imageFrame: frame
        ))
        guard case let .frame(polygon) = layout.marker else {
            return XCTFail("Expected a frame marker")
        }

        let center = edgeLocation.normalizedCenter
        let half = try XCTUnwrap(edgeLocation.normalizedFrameHalfExtent)
        let rawSensorCorners = [
            CGPoint(x: center.x - half.width, y: center.y - half.height),
            CGPoint(x: center.x + half.width, y: center.y - half.height),
            CGPoint(x: center.x + half.width, y: center.y + half.height),
            CGPoint(x: center.x - half.width, y: center.y + half.height),
        ]
        XCTAssertTrue(rawSensorCorners.contains { $0.x < 0 })

        let mapping = try BrushCoordinateMapping(
            sourceSize: CGSize(width: 6000, height: 4000),
            geometry: geometry
        )
        let projectedCorners = try rawSensorCorners.map {
            try XCTUnwrap(mapping.projectSourceToNormalizedDisplay($0))
        }
        XCTAssertTrue(projectedCorners.contains { $0.x < 0 })

        let expected = FocusPointOverlayGeometry.clipToUnitSquare(projectedCorners)
            .map { viewPoint($0, in: frame) }
        XCTAssertEqual(polygon.count, expected.count)
        for (actualPoint, expectedPoint) in zip(polygon, expected) {
            assertPoint(actualPoint, expectedPoint, accuracy: accuracy)
        }

        // Verify that pre-clamping corners to [0, 1]² before projection would distort the frame.
        let preClampedCorners = try rawSensorCorners.map { corner in
            let clamped = CGPoint(x: min(max(corner.x, 0), 1), y: min(max(corner.y, 0), 1))
            return try XCTUnwrap(mapping.projectSourceToNormalizedDisplay(clamped))
        }
        let preClampedPolygon = FocusPointOverlayGeometry.clipToUnitSquare(preClampedCorners)
            .map { viewPoint($0, in: frame) }
        XCTAssertNotEqual(polygon, preClampedPolygon)
    }
}

private extension CGFloat {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10, Double(places))
        return (Double(self) * factor).rounded() / factor
    }
}
