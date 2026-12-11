import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest
@testable import RawProcessingCore

/// Pins `BrushCoordinateMapping` to the pixels `GeometryRenderer.apply`
/// actually produces, on realistic camera extents and with a 1 px tolerance.
///
/// The older `BrushCoordinateMappingTests` oracle uses a 64×48 image with a
/// 3.5 px tolerance. That is about 5% of the frame, so it could not see the
/// straighten drift on non-square images (G1, focus-point survey §4.2): a
/// 6000×4000 frame straightened 15° put a brush point about 155 px away from
/// the rendered pixel.
///
/// The oracle renders a small radial marker at the source point, runs the
/// real geometry stage, and measures the marker's intensity-weighted centroid
/// in a window of the output. Only the window is rendered, so a full-size
/// extent stays cheap.
final class BrushCoordinateMappingRealExtentTests: XCTestCase {
    private static let context = CIContext(options: [
        .workingColorSpace: NSNull(),
        .outputColorSpace: NSNull(),
        .cacheIntermediates: false
    ])

    private static let tolerance: CGFloat = 1.0
    private static let windowHalfSize: CGFloat = 400

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// Returns the rendered marker centroid, in display pixels relative to
    /// the rendered output's top-left corner (y down), the same frame as
    /// `BrushCoordinateMapping.sourceToDisplay` relative to `displayExtent`.
    private func renderedMarkerCentroid(
        sourcePoint: CGPoint,
        sourceSize: CGSize,
        geometry: GeometryAdjustments,
        expectedDisplayNormalized: CGPoint
    ) throws -> (centroid: CGPoint, outputExtent: CGRect) {
        let sourceExtent = CGRect(origin: .zero, size: sourceSize)
        let center = CGPoint(
            x: sourcePoint.x * sourceSize.width,
            y: (1 - sourcePoint.y) * sourceSize.height
        )
        let gradient = CIFilter.radialGradient()
        gradient.center = center
        gradient.radius0 = 3
        gradient.radius1 = 9
        gradient.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        gradient.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let marker = gradient.outputImage?.cropped(to: sourceExtent) else {
            throw Failure(description: "marker filter failed")
        }

        let output = GeometryRenderer.apply(geometry, to: marker)
        let outExtent = output.extent
        guard !outExtent.isInfinite, outExtent.width > 0, outExtent.height > 0 else {
            throw Failure(description: "empty output extent")
        }

        // Search around the mapping's own prediction. The window is far
        // larger than the 1 px tolerance, so a prediction that is wrong by
        // less than about 390 px still finds the marker and reports the true
        // distance. A larger error throws with the prediction in the message.
        let predicted = CGPoint(
            x: outExtent.minX + expectedDisplayNormalized.x * outExtent.width,
            y: outExtent.maxY - expectedDisplayNormalized.y * outExtent.height
        )
        let window = CGRect(
            x: (predicted.x - Self.windowHalfSize).rounded(.down),
            y: (predicted.y - Self.windowHalfSize).rounded(.down),
            width: 2 * Self.windowHalfSize,
            height: 2 * Self.windowHalfSize
        ).intersection(outExtent.integral)
        guard !window.isEmpty else { throw Failure(description: "window outside output") }

        let width = Int(window.width)
        let height = Int(window.height)
        var pixels = [Float](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            Self.context.render(
                output,
                toBitmap: buffer.baseAddress!,
                rowBytes: width * 4 * MemoryLayout<Float>.size,
                bounds: window,
                format: .RGBAf,
                colorSpace: nil
            )
        }

        var sumX = 0.0
        var sumY = 0.0
        var sumWeight = 0.0
        for row in 0..<height {
            // CIContext bitmaps are top row first.
            let ciY = Double(window.maxY) - Double(row) - 0.5
            for column in 0..<width {
                let weight = Double(pixels[(row * width + column) * 4])
                guard weight > 0.001 else { continue }
                sumX += (Double(window.minX) + Double(column) + 0.5) * weight
                sumY += ciY * weight
                sumWeight += weight
            }
        }
        guard sumWeight > 0 else {
            throw Failure(
                description: "marker not found within \(Self.windowHalfSize) px of predicted=\(predicted) "
                    + "(CI coordinates, output extent=\(outExtent)) for source=\(sourcePoint) geometry=\(geometry)"
            )
        }
        let ciCentroid = CGPoint(x: sumX / sumWeight, y: sumY / sumWeight)
        return (
            CGPoint(x: ciCentroid.x - outExtent.minX, y: outExtent.maxY - ciCentroid.y),
            outExtent
        )
    }

    private func assertMappingMatchesRender(
        sourceSize: CGSize,
        geometry: GeometryAdjustments,
        points: [CGPoint],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let mapping = try BrushCoordinateMapping(sourceSize: sourceSize, geometry: geometry)
        for point in points {
            let display = try mapping.sourceToDisplay(point)
            let normalized = CGPoint(
                x: (display.x - mapping.displayExtent.minX) / mapping.displayExtent.width,
                y: (display.y - mapping.displayExtent.minY) / mapping.displayExtent.height
            )
            let rendered = try renderedMarkerCentroid(
                sourcePoint: point,
                sourceSize: sourceSize,
                geometry: geometry,
                expectedDisplayNormalized: normalized
            )
            // Only the size is compared. `displayExtent` is a top-left, y-down
            // frame that keeps the source origin, and every caller uses it
            // relative to that origin. The Core Image output extent is y-up
            // and its origin moves with each stage (a quarter turn about the
            // centre gives -1000 on 6000×4000; a crop gives the crop offset),
            // so the two origins are not the same quantity. Pin the mapping's
            // own side of that contract instead.
            XCTAssertEqual(
                mapping.displayExtent.origin, .zero,
                "display origin size=\(sourceSize) geometry=\(geometry)", file: file, line: line
            )
            XCTAssertEqual(
                mapping.displayExtent.width, rendered.outputExtent.width, accuracy: 0.5,
                "display width size=\(sourceSize) geometry=\(geometry)", file: file, line: line
            )
            XCTAssertEqual(
                mapping.displayExtent.height, rendered.outputExtent.height, accuracy: 0.5,
                "display height size=\(sourceSize) geometry=\(geometry)", file: file, line: line
            )
            let expected = CGPoint(
                x: normalized.x * rendered.outputExtent.width,
                y: normalized.y * rendered.outputExtent.height
            )
            let distance = hypot(expected.x - rendered.centroid.x, expected.y - rendered.centroid.y)
            XCTAssertLessThanOrEqual(
                distance, Self.tolerance,
                "size=\(sourceSize) point=\(point) geometry=\(geometry) "
                    + "mapped=\(expected) rendered=\(rendered.centroid)",
                file: file, line: line
            )

            let roundTrip = try mapping.displayToSource(display)
            XCTAssertEqual(roundTrip.x, point.x, accuracy: 1e-6, file: file, line: line)
            XCTAssertEqual(roundTrip.y, point.y, accuracy: 1e-6, file: file, line: line)
        }
    }

    private static let landscape = CGSize(width: 6000, height: 4000)
    private static let portrait = CGSize(width: 4000, height: 6000)
    /// A preview-scale decode of the landscape frame. Straighten and
    /// perspective depend only on aspect ratio, so this size must agree with
    /// the full-size result.
    private static let previewLandscape = CGSize(width: 1500, height: 1000)
    private static let points = [
        CGPoint(x: 0.7, y: 0.3),
        CGPoint(x: 0.35, y: 0.62),
        CGPoint(x: 0.52, y: 0.47)
    ]
    /// Points about 0.15–0.2 from the source centre, on both diagonals. With corner pins, perspective, and the
    /// asymmetric crop combined, the outer `points` can leave the crop.
    private static let centralPoints = [
        CGPoint(x: 0.36, y: 0.36),
        CGPoint(x: 0.62, y: 0.60),
        CGPoint(x: 0.60, y: 0.38)
    ]
    /// Points near the corners, where straighten and perspective errors are
    /// largest. They stay inside the frame for the small angles they are
    /// used with.
    private static let cornerPoints = [
        CGPoint(x: 0.9, y: 0.12),
        CGPoint(x: 0.12, y: 0.88),
        CGPoint(x: 0.14, y: 0.12),
        CGPoint(x: 0.88, y: 0.9)
    ]
    /// Off-centre and non-square, so it does not commute with flips, quarter
    /// turns, or straighten. A centred square crop would hide crop-order and
    /// y-axis errors.
    private static let asymmetricCrop = NormalizedCropRect(x: 0.08, y: 0.16, width: 0.72, height: 0.58)

    func testSurveyExampleStraightenFifteenOnLandscape() throws {
        // Focus-point survey §4.2: (0.8, 0.2) rendered at (5049.2, 1306.7).
        let mapping = try BrushCoordinateMapping(
            sourceSize: Self.landscape,
            geometry: GeometryAdjustments(straightenDegrees: 15)
        )
        let display = try mapping.sourceToDisplay(CGPoint(x: 0.8, y: 0.2))
        XCTAssertEqual(display.x, 5049.2, accuracy: 0.5)
        XCTAssertEqual(display.y, 1306.7, accuracy: 0.5)
        try assertMappingMatchesRender(
            sourceSize: Self.landscape,
            geometry: GeometryAdjustments(straightenDegrees: 15),
            points: [CGPoint(x: 0.8, y: 0.2)]
        )
    }

    func testStraightenMatchesRenderOnLandscapeAndPortrait() throws {
        for size in [Self.landscape, Self.portrait] {
            for degrees in [15.0, -15.0, 4.5] {
                try assertMappingMatchesRender(
                    sourceSize: size,
                    geometry: GeometryAdjustments(straightenDegrees: degrees),
                    points: Self.points
                )
            }
        }
    }

    func testStraightenAfterQuarterTurnsAndFlipsMatchesRender() throws {
        let cases: [GeometryAdjustments] = [
            GeometryAdjustments(rotationDegrees: 90, straightenDegrees: 15),
            GeometryAdjustments(rotationDegrees: 270, straightenDegrees: -15),
            GeometryAdjustments(rotationDegrees: 180, straightenDegrees: 15),
            GeometryAdjustments(flipHorizontal: true, straightenDegrees: 15),
            GeometryAdjustments(flipVertical: true, straightenDegrees: -15),
            GeometryAdjustments(rotationDegrees: 90, flipHorizontal: true, straightenDegrees: -15)
        ]
        for size in [Self.landscape, Self.portrait] {
            for geometry in cases {
                try assertMappingMatchesRender(sourceSize: size, geometry: geometry, points: Self.points)
            }
        }
    }

    func testPerspectiveMatchesRenderForEveryQuarterTurn() throws {
        for size in [Self.landscape, Self.portrait] {
            for rotation in [0.0, 90.0, 180.0, 270.0] {
                for (horizontal, vertical) in [(25.0, 0.0), (-25.0, 0.0), (0.0, 25.0), (0.0, -25.0), (25.0, -25.0)] {
                    try assertMappingMatchesRender(
                        sourceSize: size,
                        geometry: GeometryAdjustments(
                            rotationDegrees: rotation,
                            perspectiveHorizontal: horizontal,
                            perspectiveVertical: vertical
                        ),
                        points: Self.points
                    )
                }
            }
        }
    }

    func testFlipsQuarterTurnsAndCropMatchRender() throws {
        let crop = Self.asymmetricCrop
        let cases: [GeometryAdjustments] = [
            GeometryAdjustments(flipHorizontal: true),
            GeometryAdjustments(flipVertical: true),
            GeometryAdjustments(rotationDegrees: 90),
            GeometryAdjustments(rotationDegrees: 270, flipVertical: true),
            GeometryAdjustments(crop: crop),
            GeometryAdjustments(crop: crop, rotationDegrees: 90),
            GeometryAdjustments(crop: crop, rotationDegrees: 180),
            GeometryAdjustments(crop: crop, rotationDegrees: 270, flipHorizontal: true),
            GeometryAdjustments(crop: crop, flipVertical: true, straightenDegrees: 6)
        ]
        for size in [Self.landscape, Self.portrait] {
            for geometry in cases {
                try assertMappingMatchesRender(sourceSize: size, geometry: geometry, points: Self.points)
            }
        }
    }

    func testCombinedGeometryWithCornerPinsAndCropMatchesRender() throws {
        let crop = Self.asymmetricCrop
        let pins = PerspectiveCornerPins(
            topLeft: NormalizedPoint(x: 0.05, y: 0.08),
            topRight: NormalizedPoint(x: 0.95, y: 0.03),
            bottomLeft: NormalizedPoint(x: 0.02, y: 0.94),
            bottomRight: NormalizedPoint(x: 0.97, y: 0.9)
        )
        let cases: [GeometryAdjustments] = [
            GeometryAdjustments(cornerPins: pins),
            GeometryAdjustments(rotationDegrees: 90, cornerPins: pins),
            GeometryAdjustments(
                crop: crop, rotationDegrees: 90, flipHorizontal: true, straightenDegrees: -8,
                perspectiveHorizontal: 20, perspectiveVertical: -15
            ),
            GeometryAdjustments(
                crop: crop, rotationDegrees: 270, straightenDegrees: 6,
                perspectiveHorizontal: -10, perspectiveVertical: 12, cornerPins: pins
            )
        ]
        for size in [Self.landscape, Self.portrait] {
            for geometry in cases {
                try assertMappingMatchesRender(sourceSize: size, geometry: geometry, points: Self.centralPoints)
            }
        }
    }

    func testCornerPointsMatchRenderUnderStraightenAndPerspective() throws {
        let cases: [GeometryAdjustments] = [
            GeometryAdjustments(straightenDegrees: 4.5),
            GeometryAdjustments(straightenDegrees: -4.5),
            GeometryAdjustments(rotationDegrees: 90, straightenDegrees: 3),
            GeometryAdjustments(perspectiveHorizontal: 25, perspectiveVertical: -25),
            GeometryAdjustments(rotationDegrees: 270, perspectiveHorizontal: -20, perspectiveVertical: 15)
        ]
        for size in [Self.landscape, Self.portrait] {
            for geometry in cases {
                try assertMappingMatchesRender(sourceSize: size, geometry: geometry, points: Self.cornerPoints)
            }
        }
    }

    func testPreviewScaleMatchesRenderAndFullSizeMapping() throws {
        let cases: [GeometryAdjustments] = [
            GeometryAdjustments(straightenDegrees: 15),
            GeometryAdjustments(rotationDegrees: 90, straightenDegrees: -8),
            GeometryAdjustments(rotationDegrees: 270, perspectiveHorizontal: 25, perspectiveVertical: -15),
            GeometryAdjustments(
                crop: Self.asymmetricCrop, rotationDegrees: 90, straightenDegrees: 6,
                perspectiveHorizontal: -10, perspectiveVertical: 12
            )
        ]
        for geometry in cases {
            try assertMappingMatchesRender(
                sourceSize: Self.previewLandscape, geometry: geometry, points: Self.points
            )
            // Preview and export decode the same photo at different sizes.
            // The normalized mapping must not depend on that size.
            let preview = try BrushCoordinateMapping(sourceSize: Self.previewLandscape, geometry: geometry)
            let full = try BrushCoordinateMapping(sourceSize: Self.landscape, geometry: geometry)
            for point in Self.points {
                let previewDisplay = try preview.sourceToDisplay(point)
                let fullDisplay = try full.sourceToDisplay(point)
                XCTAssertEqual(
                    previewDisplay.x / preview.displayExtent.width,
                    fullDisplay.x / full.displayExtent.width,
                    accuracy: 1e-9, "geometry=\(geometry) point=\(point)"
                )
                XCTAssertEqual(
                    previewDisplay.y / preview.displayExtent.height,
                    fullDisplay.y / full.displayExtent.height,
                    accuracy: 1e-9, "geometry=\(geometry) point=\(point)"
                )
            }
        }
    }

    func testNegativeQuarterTurnMapsLikeTheEquivalentPositiveTurn() throws {
        // `GeometryAdjustments` normalizes rotation to 0, 90, 180, or 270,
        // so the 90°/270° canvas swap in the mapping never sees -90.
        let negative = GeometryAdjustments(
            rotationDegrees: -90, straightenDegrees: 10, perspectiveHorizontal: 20
        )
        XCTAssertEqual(negative.rotationDegrees, 270)
        let positive = GeometryAdjustments(
            rotationDegrees: 270, straightenDegrees: 10, perspectiveHorizontal: 20
        )
        let negativeMapping = try BrushCoordinateMapping(sourceSize: Self.landscape, geometry: negative)
        let positiveMapping = try BrushCoordinateMapping(sourceSize: Self.landscape, geometry: positive)
        XCTAssertEqual(negativeMapping.displayExtent, positiveMapping.displayExtent)
        for point in Self.points {
            let a = try negativeMapping.sourceToDisplay(point)
            let b = try positiveMapping.sourceToDisplay(point)
            XCTAssertEqual(a.x, b.x, accuracy: 1e-9)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-9)
        }
        try assertMappingMatchesRender(sourceSize: Self.landscape, geometry: negative, points: Self.points)
    }

    func testZeroOrNonFiniteExtentIsRejectedBeforeAnyStraightenDivision() {
        // A negative size is not listed: `CGRect` reports a standardized,
        // positive width and height for it, so it describes the same valid
        // rectangle and never reaches a division by zero.
        let geometry = GeometryAdjustments(straightenDegrees: 15, perspectiveHorizontal: 20)
        for size in [
            CGSize(width: 0, height: 4000),
            CGSize(width: 6000, height: 0),
            CGSize.zero,
            CGSize(width: CGFloat.infinity, height: 4000),
            CGSize(width: 6000, height: CGFloat.infinity),
            CGSize(width: -CGFloat.infinity, height: 4000),
            CGSize(width: CGFloat.nan, height: 4000),
            CGSize(width: 6000, height: CGFloat.nan)
        ] {
            XCTAssertThrowsError(try BrushCoordinateMapping(sourceSize: size, geometry: geometry)) { error in
                XCTAssertEqual(error as? BrushCoordinateMappingError, .invalidExtent, "size=\(size)")
            }
        }
    }
}
