import CoreImage
import XCTest
@testable import RawProcessingCore

/// D-057: a radial mask taller than wide covered more than its outline. New
/// masks match the outline. Edits saved before the fix keep their look through
/// `LocalAdjustment.blendVersion`.
final class LocalAdjustmentOvalVersionTests: XCTestCase {
    private let width = 300, height = 200
    private let oldVersions = [LocalAdjustment.legacyBlendVersion, LocalAdjustment.linearBlendVersion]

    // MARK: - Version field

    func testNewMasksUseTheVersionWithExactOvals() {
        XCTAssertEqual(LocalAdjustment.exactOvalBlendVersion, 3)
        XCTAssertEqual(LocalAdjustment.currentBlendVersion, LocalAdjustment.exactOvalBlendVersion)
        XCTAssertEqual(LocalAdjustment(kind: .radialGradient).blendVersion, 3)
    }

    func testSavedEditsKeepTheirVersionAndBytes() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for version in oldVersions {
            var saved = oval(0.1, 0.2)
            saved.blendVersion = version
            let data = try encoder.encode(saved)
            let decoded = try JSONDecoder().decode(LocalAdjustment.self, from: data)
            XCTAssertEqual(decoded.blendVersion, version)
            XCTAssertEqual(try encoder.encode(decoded), data)
        }
    }

    // MARK: - Single masks

    func testNewMaskCoversExactlyItsOutline() {
        // Short side is 200 px, so 0.1 is 20 px.
        for (x, y) in [(0.2, 0.2), (0.3, 0.1), (0.1, 0.2), (0.15, 0.2), (0.05, 0.3)] {
            let size = coverage(oval(x, y))
            XCTAssertEqual(size.x, x * 200, accuracy: 1, "\(x) x \(y)")
            XCTAssertEqual(size.y, y * 200, accuracy: 1, "\(x) x \(y)")
        }
    }

    func testFeatherOfATallMaskFollowsBothRadii() {
        // At feather 50 the effect falls to half at three quarters of the radius.
        let size = coverage(oval(0.1, 0.2, feather: 50))
        XCTAssertEqual(size.x, 15, accuracy: 1)
        XCTAssertEqual(size.y, 30, accuracy: 1)
    }

    func testSavedTallMaskKeepsItsOldLook() {
        for version in oldVersions {
            for feather in [0.0, 50] {
                var saved = oval(0.1, 0.2, feather: feather)
                saved.blendVersion = version
                // The old renderer drew this mask twice as large on both axes.
                assertSamePixels(saved, oval(0.2, 0.4, feather: feather), "version \(version)")
            }
        }
    }

    /// The oracle is a verbatim copy of the mask before D-057.
    func testOldMasksMatchThePreFixDrawingPixelForPixel() {
        for (x, y) in [(0.1, 0.2), (0.05, 0.9), (0.31, 0.32), (0.3, 0.1), (0.2, 0.2)] {
            for feather in [0.0, 35, 100] {
                var geometry = oval(x, y, feather: feather).geometry
                geometry.x = 0.37
                geometry.y = 0.61
                let actual = LocalAdjustmentRenderer.makeMask(
                    .radialGradient, geometry: geometry, in: gray, exactOval: false
                )
                XCTAssertEqual(floats(actual), floats(preFixMask(geometry)), "\(x) x \(y), feather \(feather)")
            }
        }
    }

    func testRoundAndWideMasksLookTheSameInEveryVersion() {
        for version in oldVersions {
            for (x, y) in [(0.2, 0.2), (0.3, 0.1)] {
                var saved = oval(x, y, feather: 40)
                saved.blendVersion = version
                assertSamePixels(saved, oval(x, y, feather: 40), "version \(version), \(x) x \(y)")
            }
        }
    }

    // MARK: - Combined masks

    func testTallMaskInsideACombinedMaskFollowsTheVersion() {
        func subtracting(_ x: Double, _ y: Double, version: Int) -> LocalAdjustment {
            var layer = LocalAdjustment(
                kind: .radialGradient,
                geometry: LocalAdjustmentGeometry(x: 0.5, y: 0.5, radius: 0.9, feather: 0),
                adjustments: .init(exposure: 1)
            )
            layer.appendComponent(LocalMaskComponent(
                kind: .radialGradient, geometry: oval(x, y).geometry, operation: .subtract
            ))
            layer.blendVersion = version
            return layer
        }
        let current = LocalAdjustment.currentBlendVersion
        for version in oldVersions {
            assertSamePixels(
                subtracting(0.1, 0.2, version: version), subtracting(0.2, 0.4, version: current), "version \(version)"
            )
        }
        let hole = coverage(subtracting(0.1, 0.2, version: current), counting: { $0 < 0.5 })
        XCTAssertEqual(hole.x, 20, accuracy: 1)
        XCTAssertEqual(hole.y, 40, accuracy: 1)
    }

    func testAddingAComponentToASavedEditDoesNotChangeItsVersion() {
        var saved = oval(0.1, 0.2)
        saved.blendVersion = LocalAdjustment.linearBlendVersion
        saved.appendComponent(LocalMaskComponent(kind: .linearGradient, operation: .intersect))
        XCTAssertEqual(saved.blendVersion, LocalAdjustment.linearBlendVersion)
    }

    // MARK: - Helpers

    private lazy var context = CIContext(options: [
        .workingColorSpace: ImageRenderService.workingColorSpace, .workingFormat: CIFormat.RGBAf,
    ])
    private var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
    private var gray: CIImage { CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2)).cropped(to: bounds) }

    private func oval(_ x: Double, _ y: Double, feather: Double = 0) -> LocalAdjustment {
        LocalAdjustment(
            kind: .radialGradient,
            geometry: LocalAdjustmentGeometry(x: 0.5, y: 0.5, radius: x, feather: feather, radialRadiusY: y),
            adjustments: .init(exposure: 1)
        )
    }

    /// The effect at every pixel. 1 is the strongest effect in the frame.
    private func effect(_ adjustment: LocalAdjustment) -> [Float] {
        let before = red(gray), after = red(LocalAdjustmentRenderer.apply([adjustment], to: gray))
        let change = zip(after, before).map { $0 - $1 }
        let strongest = change.max() ?? 0
        XCTAssertGreaterThan(strongest, 0.01)
        return change.map { $0 / strongest }
    }

    /// Half the width and height of the covered area, through the centre.
    private func coverage(
        _ adjustment: LocalAdjustment, counting isCovered: (Float) -> Bool = { $0 > 0.5 }
    ) -> (x: Double, y: Double) {
        let values = effect(adjustment)
        let row = (0..<width).filter { isCovered(values[height / 2 * width + $0]) }.count
        let column = (0..<height).filter { isCovered(values[$0 * width + width / 2]) }.count
        return (Double(row) / 2, Double(column) / 2)
    }

    private func assertSamePixels(
        _ first: LocalAdjustment, _ second: LocalAdjustment, _ message: String, line: UInt = #line
    ) {
        let largest = zip(effect(first), effect(second)).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThan(largest, 0.002, message, line: line)
    }

    private func preFixMask(_ geometry: LocalAdjustmentGeometry) -> CIImage {
        let extent = bounds
        let center = CGPoint(
            x: extent.minX + CGFloat(geometry.x) * extent.width,
            y: extent.minY + CGFloat(1 - geometry.y) * extent.height
        )
        let minDim = min(extent.width, extent.height)
        let radiusX = max(CGFloat(geometry.radius), 0.001) * minDim
        let radiusY = max(CGFloat(geometry.radialRadiusY ?? geometry.radius), 0.001) * minDim
        let maxRadius = max(radiusX, radiusY)
        let innerRadius = max(maxRadius * (1 - CGFloat(min(max(geometry.feather / 100, 0), 1))), 0)
        let filter = CIFilter(name: "CIRadialGradient")!
        filter.setValue(CIVector(cgPoint: center), forKey: "inputCenter")
        filter.setValue(Float(innerRadius), forKey: "inputRadius0")
        filter.setValue(Float(maxRadius), forKey: "inputRadius1")
        filter.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor0")
        filter.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 0), forKey: "inputColor1")
        var mask = filter.outputImage!
        if abs(radiusX - radiusY) > 0.001 {
            var t = CGAffineTransform(translationX: -center.x, y: -center.y)
            t = t.concatenating(CGAffineTransform(scaleX: 1.0, y: radiusY / radiusX))
            t = t.concatenating(CGAffineTransform(translationX: center.x, y: center.y))
            mask = mask.transformed(by: t)
        }
        return mask.cropped(to: extent)
    }

    private func red(_ image: CIImage) -> [Float] {
        let data = floats(image)
        return stride(from: 0, to: data.count, by: 4).map { data[$0] }
    }

    private func floats(_ image: CIImage) -> [Float] {
        var data = [Float](repeating: 0, count: width * height * 4)
        data.withUnsafeMutableBytes {
            context.render(
                image, toBitmap: $0.baseAddress!, rowBytes: width * 16, bounds: bounds, format: .RGBAf,
                colorSpace: ImageRenderService.workingColorSpace
            )
        }
        return data
    }
}
