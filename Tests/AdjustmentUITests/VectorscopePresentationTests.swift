import CoreGraphics
import XCTest
@testable import AdjustmentUI
import RawProcessingCore

final class VectorscopePresentationTests: XCTestCase {
    private let center = CGPoint(x: 100, y: 100)

    func testChromaMapsWithCbRightAndCrUp() {
        let origin = VectorscopePresentation.point(cb: 0, cr: 0, center: center, radius: 50)
        XCTAssertEqual(origin, center)

        let extent = VectorscopeData.chromaExtent
        let right = VectorscopePresentation.point(cb: extent, cr: 0, center: center, radius: 50)
        XCTAssertEqual(right.x, 150, accuracy: 0.001)
        XCTAssertEqual(right.y, 100, accuracy: 0.001)

        let up = VectorscopePresentation.point(cb: 0, cr: extent, center: center, radius: 50)
        XCTAssertEqual(up.x, 100, accuracy: 0.001)
        XCTAssertEqual(up.y, 50, accuracy: 0.001, "+Cr must point up on screen")
    }

    func testSkinToneLineEndsUpperLeftOnTheRim() {
        let end = VectorscopePresentation.skinToneLineEnd(center: center, radius: 50)
        XCTAssertLessThan(end.x, center.x)
        XCTAssertLessThan(end.y, center.y)
        let length = hypot(end.x - center.x, end.y - center.y)
        XCTAssertEqual(length, 50, accuracy: 0.001)
    }

    func testEmptyDataDrawsNothing() {
        let data = VectorscopeData.empty(gridSize: 4)
        XCTAssertNil(VectorscopePresentation.densityImage(data))
        XCTAssertTrue(VectorscopePresentation.densityPixels(data).allSatisfy { $0 == 0 })
    }

    func testOccupiedCellIsFlippedSoPositiveCrIsTheTopRow() throws {
        // One sample in the top-right data cell (high Cb, high Cr).
        var counts = Array(repeating: 0, count: 16)
        counts[(3 * 4) + 3] = 5
        let data = VectorscopeData(gridSize: 4, counts: counts, sampleCount: 5)

        let pixels = VectorscopePresentation.densityPixels(data)
        let topRightAlpha = pixels[((0 * 4) + 3) * 4 + 3]
        let bottomRightAlpha = pixels[((3 * 4) + 3) * 4 + 3]
        XCTAssertEqual(topRightAlpha, 255, "the peak cell is fully opaque")
        XCTAssertEqual(bottomRightAlpha, 0)
        XCTAssertNotNil(VectorscopePresentation.densityImage(data))
    }

    func testRedChromaGetsARedDisplayColor() {
        let red = VectorscopeMath.chroma(red: 1, green: 0, blue: 0)
        let color = VectorscopePresentation.hueColor(cb: red.cb, cr: red.cr)
        XCTAssertEqual(color.red, 1, accuracy: 0.001)
        XCTAssertLessThan(color.green, 0.3)
        XCTAssertLessThan(color.blue, 0.3)
    }

    func testNeutralChromaIsWhite() {
        let color = VectorscopePresentation.hueColor(cb: 0, cr: 0)
        XCTAssertEqual(color.red, 1, accuracy: 0.001)
        XCTAssertEqual(color.green, 1, accuracy: 0.001)
        XCTAssertEqual(color.blue, 1, accuracy: 0.001)
    }

    /// Every fully saturated sRGB color must stay inside the drawn circle;
    /// green and magenta reach a chroma radius of about 0.6.
    func testFullySaturatedColorsStayInsideTheCircle() {
        let corners: [(Double, Double, Double)] = [
            (1, 0, 0), (1, 0, 1), (0, 0, 1), (0, 1, 1), (0, 1, 0), (1, 1, 0),
        ]
        for (red, green, blue) in corners {
            let chroma = VectorscopeMath.chroma(red: red, green: green, blue: blue)
            let point = VectorscopePresentation.point(cb: chroma.cb, cr: chroma.cr, center: center, radius: 50)
            XCTAssertLessThanOrEqual(
                hypot(point.x - center.x, point.y - center.y), 50,
                "(\(red), \(green), \(blue)) must not fall outside the plot"
            )
        }
    }

    func testDensityImageHasTheGridSize() throws {
        var counts = Array(repeating: 0, count: 9)
        counts[4] = 1
        let image = try XCTUnwrap(VectorscopePresentation.densityImage(
            VectorscopeData(gridSize: 3, counts: counts, sampleCount: 1)
        ))
        XCTAssertEqual(image.width, 3)
        XCTAssertEqual(image.height, 3)
    }

    func testDominantCastNamesTheNearestHueOrNeutral() {
        func data(_ pixels: [UInt8]) -> VectorscopeData {
            VectorscopeComputer.vectorscope(rgbaPixels: pixels)
        }
        XCTAssertEqual(VectorscopePresentation.dominantCastKey(.empty()), "Neutral")
        XCTAssertEqual(VectorscopePresentation.dominantCastKey(data([128, 128, 128, 255])), "Neutral")
        XCTAssertEqual(VectorscopePresentation.dominantCastKey(data([230, 150, 120, 255])), "Red")
        XCTAssertEqual(VectorscopePresentation.dominantCastKey(data([60, 160, 60, 255])), "Green")
        XCTAssertEqual(VectorscopePresentation.dominantCastKey(data([80, 120, 230, 255])), "Blue")
        // A small warm cast in mostly gray pixels is still reported.
        var mostlyGray: [UInt8] = []
        for _ in 0..<9 { mostlyGray += [128, 128, 128, 255] }
        mostlyGray += [255, 200, 0, 255]
        XCTAssertEqual(VectorscopePresentation.dominantCastKey(data(mostlyGray)), "Yellow")
    }
}
