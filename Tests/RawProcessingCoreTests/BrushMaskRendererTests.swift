import CoreGraphics
import CoreImage
import XCTest
@testable import RawProcessingCore

final class BrushMaskRendererTests: XCTestCase {
    private func baseImage(size: CGSize = CGSize(width: 100, height: 60)) -> CIImage {
        CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    private func sample(_ image: CIImage, at point: CGPoint) throws -> (UInt8, UInt8, UInt8, UInt8) {
        let cg = try ImageRenderService().makeCGImage(image)
        return try sample(cg, at: point)
    }

    private func sample(_ cg: CGImage, at point: CGPoint) throws -> (UInt8, UInt8, UInt8, UInt8) {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cg, in: CGRect(
            x: -point.x, y: -(CGFloat(cg.height) - point.y - 1),
            width: CGFloat(cg.width), height: CGFloat(cg.height)
        ))
        return (bytes[0], bytes[1], bytes[2], bytes[3])
    }

    func testCoverageTileSizeMatchesAcceptanceSpec() {
        XCTAssertEqual(BrushMaskRenderer.coverageTileSize, 128)
    }

    func testCoveragePreviewIsBoundedAndPreservesTransparentOutsidePaint() throws {
        let mask = BrushMask(
            strokes: [BrushMaskStroke(
                points: [BrushMaskPoint(x: 0.5, y: 0.5)],
                size: 0.2,
                feather: 0.2
            )]
        )
        let image = try BrushMaskRenderer.renderCoveragePreview(
            mask,
            sourceExtent: CGRect(x: 0, y: 0, width: 4_000, height: 2_000),
            maxDimension: 512
        )

        XCTAssertEqual(max(image.width, image.height), 512)
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 256)

        let centre = try sample(image, at: CGPoint(x: 256, y: 128))
        let corner = try sample(image, at: CGPoint(x: 0, y: 0))
        XCTAssertGreaterThan(centre.3, 0)
        XCTAssertEqual(corner.3, 0)
    }

    func testCoveragePreviewHonoursEraseAndGeometryMapping() throws {
        let mask = BrushMask(strokes: [
            BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)], size: 0.3),
            BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)], mode: .erase, size: 0.1),
            BrushMaskStroke(points: [BrushMaskPoint(x: 0.05, y: 0.05)], size: 0.1)
        ])
        let geometry = GeometryAdjustments(
            crop: NormalizedCropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            rotationDegrees: 90
        )
        let mapping = try BrushCoordinateMapping(
            sourceExtent: CGRect(x: 0, y: 0, width: 800, height: 400),
            geometry: geometry
        )
        let image = try BrushMaskRenderer.renderCoveragePreview(
            mask,
            sourceExtent: mapping.sourceExtent,
            mapping: mapping,
            maxDimension: 512
        )

        XCTAssertEqual(image.width, 128)
        XCTAssertEqual(image.height, 256)
        let centre = try sample(image, at: CGPoint(x: 64, y: 128))
        XCTAssertEqual(centre.3, 0, accuracy: 3)
    }

    func testCoveragePreviewKeepsAnExtremelyNarrowCropRepresentable() throws {
        let geometry = GeometryAdjustments(
            crop: NormalizedCropRect(x: 0.49, y: 0.49, width: 0.01, height: 0.01)
        )
        let mapping = try BrushCoordinateMapping(
            sourceExtent: CGRect(x: 0, y: 0, width: 100, height: 10_000),
            geometry: geometry
        )
        let image = try BrushMaskRenderer.renderCoveragePreview(
            BrushMask(strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)])]),
            sourceExtent: mapping.sourceExtent,
            mapping: mapping
        )
        XCTAssertGreaterThan(image.width, 0)
        XCTAssertGreaterThan(image.height, 0)
    }

    func testCoverageRejectsExtentAtUnrepresentableIntegerBoundary() throws {
        let mask = BrushMask(
            strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)])],
            adjustments: BrushMaskPatch(exposure: 1)
        )
        XCTAssertThrowsError(try BrushMaskRenderer._testRenderCoverage(
            mask,
            imageExtent: CGRect(x: 0, y: 0, width: CGFloat(Int.max), height: 1)
        ))
    }

    func testPaintAndEraseRespectNonCentralQuadrant() throws {
        let path = BrushMaskPath(points: [
            BrushMaskPoint(x: 0.72, y: 0.25),
            BrushMaskPoint(x: 0.82, y: 0.25)
        ])
        let paint = BrushMaskStroke(path: path, size: 0.2, feather: 0.1, flow: 1)
        let erase = BrushMaskStroke(path: BrushMaskPath(points: [BrushMaskPoint(x: 0.77, y: 0.25)]), mode: .erase, size: 0.08)
        let mask = BrushMask(strokes: [paint, erase], adjustments: BrushMaskPatch(exposure: 2))
        let output = BrushMaskRenderer.apply([mask], to: baseImage())
        let affected = try sample(output, at: CGPoint(x: 72, y: 15))
        let affectedBottom = try sample(output, at: CGPoint(x: 77, y: 45))
        let untouched = try sample(output, at: CGPoint(x: 15, y: 45))
        XCTAssertGreaterThan(affected.0, untouched.0, "paint must affect the non-central stroke")
        XCTAssertEqual(affectedBottom.0, untouched.0, accuracy: 2)
    }

    func testEraseOverlapRemovesPaintAtTheStrokeCentre() throws {
        let mask = BrushMask(
            strokes: [
                BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)], size: 0.3),
                BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)], mode: .erase, size: 0.1)
            ],
            adjustments: BrushMaskPatch(exposure: 2)
        )
        let output = try BrushMaskRenderer.applyValidated([mask], to: baseImage())
        let centre = try sample(output, at: CGPoint(x: 50, y: 30))
        let paintedBand = try sample(output, at: CGPoint(x: 58, y: 30))
        XCTAssertEqual(centre.0, 128, accuracy: 3, "erase overlap must clear the painted centre")
        XCTAssertGreaterThan(paintedBand.0, 128, "paint outside the erase overlap must remain")
    }

    func testSparseAndDenseCollinearPathsProduceComparablePixels() throws {
        let sparse = BrushMaskPath(points: [BrushMaskPoint(x: 0.1, y: 0.8), BrushMaskPoint(x: 0.9, y: 0.8)])
        let dense = BrushMaskPath(points: stride(from: 0.1, through: 0.9, by: 0.05).map { BrushMaskPoint(x: $0, y: 0.8) })
        let a = BrushMaskRenderer.apply([BrushMask(strokes: [BrushMaskStroke(path: sparse, size: 0.08),], adjustments: BrushMaskPatch(exposure: 1))], to: baseImage())
        let b = BrushMaskRenderer.apply([BrushMask(strokes: [BrushMaskStroke(path: dense, size: 0.08),], adjustments: BrushMaskPatch(exposure: 1))], to: baseImage())
        let pa = try sample(a, at: CGPoint(x: 50, y: 48))
        let pb = try sample(b, at: CGPoint(x: 50, y: 48))
        XCTAssertLessThanOrEqual(abs(Int(pa.0) - Int(pb.0)), 6)
    }

    func testRepeatedPointsAndEmptyMasksAreSafeIdentity() throws {
        let repeated = BrushMaskPath(points: Array(repeating: BrushMaskPoint(x: 0.5, y: 0.5), count: 4))
        XCTAssertNoThrow(_ = BrushMaskRenderer.apply([BrushMask(strokes: [BrushMaskStroke(path: repeated, flow: 0.2)])], to: baseImage()))
        let source = baseImage()
        let output = BrushMaskRenderer.apply([], to: source)
        XCTAssertEqual(output.extent, source.extent)
    }

    func testStrictRendererRejectsOutsideMappingInsteadOfClamping() throws {
        let image = baseImage()
        let geometry = GeometryAdjustments(crop: NormalizedCropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        let mapping = try BrushCoordinateMapping(sourceExtent: image.extent, geometry: geometry)
        let mask = BrushMask(
            strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.05, y: 0.05)])],
            adjustments: BrushMaskPatch(exposure: 1)
        )
        XCTAssertThrowsError(try BrushMaskRenderer.applyValidated([mask], to: image, mapping: mapping))
    }

    func testBrushKernelIsRadialAndHonoursFeatherFlow() throws {
        let path = BrushMaskPath(points: [BrushMaskPoint(x: 0.5, y: 0.5)])
        let hard = BrushMaskStroke(path: path, size: 0.2, feather: 0, flow: 0.8)
        let soft = BrushMaskStroke(path: path, size: 0.2, feather: 0.35, flow: 0.4)
        let adjustment = BrushMaskPatch(exposure: 2)
        let hardImage = try BrushMaskRenderer.applyValidated([BrushMask(strokes: [hard], adjustments: adjustment)], to: baseImage())
        let softImage = try BrushMaskRenderer.applyValidated([BrushMask(strokes: [soft], adjustments: adjustment)], to: baseImage())
        let center = try sample(hardImage, at: CGPoint(x: 50, y: 30))
        let hardEdge = try sample(hardImage, at: CGPoint(x: 56, y: 30))
        let hardCorner = try sample(hardImage, at: CGPoint(x: 55, y: 25))
        let softEdge = try sample(softImage, at: CGPoint(x: 57, y: 30))
        XCTAssertGreaterThan(center.0, 128)
        XCTAssertEqual(hardEdge.0, 128, accuracy: 3, "outside radial radius must be untouched")
        XCTAssertEqual(hardCorner.0, 128, accuracy: 3, "square corners must not receive paint")
        XCTAssertGreaterThan(softEdge.0, 128)
        XCTAssertLessThan(softEdge.0, center.0)
    }

    func testArcSpacingKeepsOneRemainingDistanceAcrossTurns() throws {
        let sparse = BrushMaskPath(points: [
            BrushMaskPoint(x: 0.1, y: 0.2), BrushMaskPoint(x: 0.9, y: 0.2),
            BrushMaskPoint(x: 0.9, y: 0.8)
        ])
        let dense = BrushMaskPath(points: [
            BrushMaskPoint(x: 0.1, y: 0.2), BrushMaskPoint(x: 0.5, y: 0.2), BrushMaskPoint(x: 0.9, y: 0.2),
            BrushMaskPoint(x: 0.9, y: 0.5), BrushMaskPoint(x: 0.9, y: 0.8)
        ])
        let adjustment = BrushMaskPatch(exposure: 1)
        let a = BrushMaskRenderer.apply([BrushMask(strokes: [BrushMaskStroke(path: sparse, size: 0.08)], adjustments: adjustment)], to: baseImage())
        let b = BrushMaskRenderer.apply([BrushMask(strokes: [BrushMaskStroke(path: dense, size: 0.08)], adjustments: adjustment)], to: baseImage())
        for p in [CGPoint(x: 50, y: 12), CGPoint(x: 88, y: 30), CGPoint(x: 88, y: 48)] {
            let pa = try sample(a, at: p)
            let pb = try sample(b, at: p)
            XCTAssertLessThanOrEqual(abs(Int(pa.0) - Int(pb.0)), 8)
        }
    }

    func testTwoBrushesRenderExactlyOnceInPipelineOrder() throws {
        let first = BrushMask(
            strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)], size: 0.3)],
            adjustments: BrushMaskPatch(exposure: 1)
        )
        let second = BrushMask(
            strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.5, y: 0.5)], size: 0.3)],
            adjustments: BrushMaskPatch(blacks: 1)
        )
        let source = baseImage()
        let combined = try BrushMaskRenderer.applyValidated([first, second], to: source)
        let sequential = try BrushMaskRenderer.applyValidated(
            [second],
            to: try BrushMaskRenderer.applyValidated([first], to: source)
        )
        let combinedPixel = try sample(combined, at: CGPoint(x: 50, y: 30))
        let sequentialPixel = try sample(sequential, at: CGPoint(x: 50, y: 30))
        XCTAssertEqual(combinedPixel.0, sequentialPixel.0, accuracy: 1)
        XCTAssertEqual(combinedPixel.1, sequentialPixel.1, accuracy: 1)
    }
}
