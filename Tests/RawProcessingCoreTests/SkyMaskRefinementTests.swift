import CoreImage
import XCTest
@testable import RawProcessingCore

final class SkyMaskRefinementTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: NSNull()])

    func testRefinementChangesTheBoundaryWithoutTouchingStableRegions() throws {
        let guide = makeGuide(width: 224, height: 144)
        let coarse = grid(guide.extent)
        let refined = try XCTUnwrap(SkyMaskRefiner.refine(mask, coarse: coarse, guide: guide))
        for y in [18, 38, 111, 125] {
            XCTAssertEqual(value(refined, x: 100, y: y), value(coarse, x: 100, y: y), accuracy: 0.001)
        }
        let boundary = 72..<82
        let difference = boundary.map { abs(value(refined, x: 100, y: $0) - value(coarse, x: 100, y: $0)) }
        XCTAssertGreaterThan(difference.max() ?? 0, 0.08)
        XCTAssertGreaterThan(value(refined, x: 100, y: 81), value(refined, x: 100, y: 74))
    }

    func testPreviewAndFullResolutionAgreeAndTileHasNoSeam() throws {
        let preview = makeGuide(width: 224, height: 144)
        let full = makeGuide(width: 896, height: 576)
        let low = try XCTUnwrap(SkyMaskRefiner.refine(mask, coarse: grid(preview.extent), guide: preview))
        let high = try XCTUnwrap(SkyMaskRefiner.refine(mask, coarse: grid(full.extent), guide: full))
        let reduced = high.transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25))
        let whole = bitmap(low, bounds: low.extent)
        let scaled = bitmap(reduced, bounds: low.extent)
        let worst = zip(whole, scaled).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThanOrEqual(worst, 0.10)

        let lowerTile = CGRect(x: 0, y: 0, width: 896, height: 288)
        let upperTile = lowerTile.offsetBy(dx: 0, dy: 288)
        let tiled = bitmap(high, bounds: upperTile) + bitmap(high, bounds: lowerTile)
        let fullMask = bitmap(high, bounds: high.extent)
        let tileDifference = zip(fullMask, tiled).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThanOrEqual(tileDifference, 1.0 / 255.0)
    }

    private var mask: SkyCoarseMask {
        SkyCoarseMask(width: 48, height: 32, pixels:
            Array(repeating: 255, count: 48 * 16) + Array(repeating: 0, count: 48 * 16)
        )
    }

    private func grid(_ extent: CGRect) -> CIImage {
        mask.makeImage().samplingLinear().clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: extent.width / 48, y: extent.height / 32))
            .cropped(to: extent)
    }

    private func makeGuide(width: Int, height: Int) -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let edge = CGFloat(height) * 77 / 144
        let dark = CIImage(color: CIColor(red: 0.003, green: 0.003, blue: 0.003)).cropped(to: extent)
        let sky = CIImage(color: CIColor(red: 0.04, green: 0.05, blue: 0.06))
            .cropped(to: CGRect(x: 0, y: edge, width: extent.width, height: extent.height - edge))
        return sky.composited(over: dark)
    }

    private func value(_ image: CIImage, x: Int, y: Int) -> Float {
        bitmap(image, bounds: CGRect(x: x, y: y, width: 1, height: 1))[0]
    }

    private func bitmap(_ image: CIImage, bounds: CGRect) -> [Float] {
        var pixels = [Float](repeating: 0, count: Int(bounds.width * bounds.height))
        context.render(image, toBitmap: &pixels, rowBytes: Int(bounds.width) * MemoryLayout<Float>.stride,
                       bounds: bounds, format: .Rf, colorSpace: nil)
        return pixels
    }
}
