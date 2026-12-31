import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest
@testable import RawProcessingCore

/// A fast drag records points further apart than the brush is wide. The
/// picture must still show one continuous stroke, as the outline on the canvas
/// does, and not a row of dots.
final class LocalBrushStrokeTests: XCTestCase {
    // The short side is 200 px, so a radius of 0.05 is 10 px.
    private let width = 300, height = 200

    // MARK: - Gaps

    func testStrokeIsContinuousBetweenPointsThatAreFarApart() {
        for feather in [0.0, 50, 100] {
            let mask = weights(stroke([(0.1, 0.5), (0.5, 0.5), (0.9, 0.5)], feather: feather))
            let line = (30...269).map { mask[100 * width + $0] }
            XCTAssertGreaterThan(line.min() ?? 0, 0.99, "feather \(feather)")
        }
    }

    func testSlantedStrokeIsContinuous() {
        let mask = weights(stroke([(0.1, 0.2), (0.9, 0.8)], feather: 50))
        let line = (0...100).map { step -> Float in
            let t = Double(step) / 100
            let x = Int((0.1 + 0.8 * t) * Double(width)), y = Int((0.2 + 0.6 * t) * Double(height))
            return mask[y * width + x]
        }
        XCTAssertGreaterThan(line.min() ?? 0, 0.95)
    }

    func testHardStrokeIsAsWideAsItsOutlineEverywhere() {
        let mask = weights(stroke([(0.1, 0.5), (0.9, 0.5)], feather: 0))
        let covered = (30...269).map { x in (0..<height).filter { mask[$0 * width + x] > 0.5 }.count }
        XCTAssertGreaterThanOrEqual(covered.min() ?? 0, 19)
        XCTAssertLessThanOrEqual(covered.max() ?? 0, 21)
    }

    /// A stroke must not depend on how fast it was drawn.
    func testFastAndSlowStrokesLookAlike() {
        for feather in [0.0, 50, 100] {
            let fast = weights(stroke([(0.1, 0.5), (0.9, 0.5)], feather: feather))
            let slow = weights(stroke((0...120).map { (0.1 + 0.8 * Double($0) / 120, 0.5) }, feather: feather))
            let largest = zip(fast, slow).map { abs($0 - $1) }.max() ?? 1
            XCTAssertLessThan(largest, feather == 0 ? 0.6 : 0.15, "feather \(feather)")
        }
    }

    /// One kernel draws all dots of a gap. The oracle draws them one by one.
    func testGapLooksLikeDotsAQuarterRadiusApart() {
        for feather in [0.0, 35, 100] {
            // 180 px at a spacing of 2.5 px is 72 steps.
            let dots = (0...72).map { (0.2 + 0.6 * Double($0) / 72, 0.5) }
            let expected = floats(preFixMask(stroke(dots, feather: feather), extent: gray().extent))
            let actual = floats(LocalAdjustmentRenderer.makeMask(
                .brush, geometry: stroke([(0.2, 0.5), (0.8, 0.5)], feather: feather), in: gray()
            ))
            let largest = zip(actual, expected).map { abs($0 - $1) }.max() ?? 1
            XCTAssertLessThan(largest, 0.005, "feather \(feather)")
        }
    }

    func testStrokeLeavesTheRestAlone() {
        let mask = weights(stroke([(0.3, 0.5), (0.7, 0.5)], feather: 50))
        let outside = mask.indices.filter { index in
            let x = index % width, y = index / width
            return abs(y - 100) > 11 || x < 79 || x > 221
        }
        XCTAssertEqual(outside.map { mask[$0] }.max(), 0)
    }

    func testSeparateStrokesAreNotJoined() {
        var geometry = stroke([(0.2, 0.5)], feather: 0)
        geometry.brushStrokes.append(contentsOf: stroke([(0.8, 0.5)], feather: 0).brushStrokes)
        let mask = weights(geometry)
        XCTAssertEqual(mask[100 * width + 60], 1, accuracy: 0.01)
        XCTAssertEqual(mask[100 * width + 240], 1, accuracy: 0.01)
        XCTAssertEqual(mask[100 * width + 150], 0)
    }

    /// A cropped picture keeps its place, so its corner is not at zero.
    func testStrokeIsTheSameInAPictureThatDoesNotStartAtZero() {
        let geometry = stroke([(0.1, 0.3), (0.6, 0.7), (1, 0.2)], feather: 50)
        let moved = gray().transformed(by: CGAffineTransform(translationX: 1300, y: -700))
        let expected = floats(LocalAdjustmentRenderer.makeMask(.brush, geometry: geometry, in: gray()))
        let actual = floats(LocalAdjustmentRenderer.makeMask(.brush, geometry: geometry, in: moved))
        XCTAssertLessThan(zip(actual, expected).map { abs($0 - $1) }.max() ?? 1, 0.001)
    }

    /// Holding the pointer still records the same point again.
    func testRepeatedPointsAreDrawnAsBefore() {
        let geometry = stroke([(0.4, 0.5), (0.4, 0.5), (0.4, 0.5)], feather: 50)
        XCTAssertEqual(
            floats(LocalAdjustmentRenderer.makeMask(.brush, geometry: geometry, in: gray())),
            floats(preFixMask(geometry, extent: gray().extent))
        )
    }

    func testPressureChangesEvenlyBetweenPoints() {
        var geometry = LocalAdjustmentGeometry()
        geometry.brushStrokes = [BrushStroke(
            points: [BrushPoint(x: 0.1, y: 0.5, pressure: 1), BrushPoint(x: 0.9, y: 0.5, pressure: 0.2)],
            radius: 0.1, feather: 0
        )]
        let mask = weights(geometry)
        func covered(_ x: Int) -> Double { Double((0..<height).filter { mask[$0 * width + x] > 0.5 }.count) }
        XCTAssertEqual(covered(30), 40, accuracy: 2)
        XCTAssertEqual(covered(150), 24, accuracy: 2)
        XCTAssertEqual(covered(269), 8, accuracy: 2)
    }

    /// The preview is smaller than the export.
    func testSmallAndLargePicturesShowTheSameStroke() {
        let geometry = stroke([(0.1, 0.3), (0.6, 0.7), (0.9, 0.2)], feather: 60)
        let small = weights(geometry), large = weights(geometry, scale: 4)
        var largest: Float = 0
        for y in 0..<height {
            for x in 0..<width {
                var sum: Float = 0
                for dy in 0..<4 { for dx in 0..<4 { sum += large[(y * 4 + dy) * width * 4 + x * 4 + dx] } }
                largest = max(largest, abs(sum / 16 - small[y * width + x]))
            }
        }
        XCTAssertLessThan(largest, 0.05)
    }

    func testCombinedAndInvertedMasksUseTheContinuousStroke() {
        let geometry = stroke([(0.1, 0.5), (0.9, 0.5)], feather: 0)
        let alone = LocalAdjustment(kind: .brush, geometry: geometry, adjustments: .init(exposure: -2))
        var inverted = alone
        inverted.isInverted = true
        var combined = LocalAdjustment(
            kind: .radialGradient, geometry: .init(x: 0.5, y: 0.5, radius: 0.01, feather: 0),
            adjustments: .init(exposure: -2)
        )
        combined.appendComponent(LocalMaskComponent(kind: .brush, geometry: geometry, operation: .add))
        let middle = 100 * width + 90, above = 40 * width + 90
        let before = red(gray()), full = red(LocalAdjustmentPatchRenderer.apply(alone.adjustments, to: gray(), scaleFactor: 1))
        for (layer, onStroke) in [(alone, true), (combined, true), (inverted, false)] {
            let after = red(LocalAdjustmentRenderer.apply([layer], to: gray()))
            XCTAssertEqual(after[middle], onStroke ? full[middle] : before[middle], accuracy: 0.002)
            XCTAssertEqual(after[above], onStroke ? before[above] : full[above], accuracy: 0.002)
        }
    }

    // MARK: - Saved edits

    /// The oracle is a verbatim copy of the drawing before the fix.
    func testStrokesWithoutGapsMatchTheOldDrawingPixelForPixel() {
        let slow = (0...60).map { i -> (Double, Double) in
            let t = Double(i) / 60
            return (0.2 + 0.4 * t, 0.5 + 0.1 * sin(t * 6))
        }
        var twoStrokes = stroke(slow, radius: 0.08, feather: 50)
        twoStrokes.brushStrokes.append(contentsOf: stroke([(0.8, 0.2)], radius: 0.1, feather: 20).brushStrokes)
        for geometry in [
            stroke(slow, radius: 0.08, feather: 0), stroke(slow, radius: 0.08, feather: 50),
            stroke(slow, radius: 0.2, feather: 100), stroke([(0.4, 0.6)], feather: 50), twoStrokes,
            LocalAdjustmentGeometry(x: 0.4, y: 0.6, radius: 0.2, feather: 50),
        ] {
            XCTAssertEqual(
                floats(LocalAdjustmentRenderer.makeMask(.brush, geometry: geometry, in: gray())),
                floats(preFixMask(geometry, extent: gray().extent))
            )
        }
    }

    // MARK: - Helpers

    private lazy var context = CIContext(options: [
        .workingColorSpace: ImageRenderService.workingColorSpace, .workingFormat: CIFormat.RGBAf,
    ])

    private func gray(scale: Int = 1) -> CIImage {
        CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: width * scale, height: height * scale))
    }

    private func stroke(_ points: [(Double, Double)], radius: Double = 0.05, feather: Double) -> LocalAdjustmentGeometry {
        var geometry = LocalAdjustmentGeometry()
        geometry.brushStrokes = [BrushStroke(
            points: points.map { BrushPoint(x: $0.0, y: $0.1) }, radius: radius, feather: feather
        )]
        return geometry
    }

    /// How much of the effect each pixel gets, row by row from the top.
    private func weights(_ geometry: LocalAdjustmentGeometry, scale: Int = 1) -> [Float] {
        let mask = floats(LocalAdjustmentRenderer.makeMask(.brush, geometry: geometry, in: gray(scale: scale)))
        return stride(from: 3, to: mask.count, by: 4).map { mask[$0] }
    }

    private func red(_ image: CIImage) -> [Float] {
        let data = floats(image)
        return stride(from: 0, to: data.count, by: 4).map { data[$0] }
    }

    private func floats(_ image: CIImage) -> [Float] {
        let size = image.extent.size
        var data = [Float](repeating: 0, count: Int(size.width) * Int(size.height) * 4)
        data.withUnsafeMutableBytes {
            context.render(
                image, toBitmap: $0.baseAddress!, rowBytes: Int(size.width) * 16, bounds: image.extent,
                format: .RGBAf, colorSpace: ImageRenderService.workingColorSpace
            )
        }
        return data
    }

    private func preFixMask(_ geometry: LocalAdjustmentGeometry, extent: CGRect) -> CIImage {
        func dot(_ x: Double, _ y: Double, _ radius: CGFloat, _ feather: Double) -> CIImage {
            let outerRadius = max(radius, 1)
            let featherFraction = CGFloat(min(max(feather / 100, 0), 1))
            let featherDistance = max(featherFraction * outerRadius, 0.5)
            let gradient = CIFilter.radialGradient()
            gradient.center = CGPoint(
                x: extent.minX + CGFloat(x) * extent.width, y: extent.minY + CGFloat(1 - y) * extent.height
            )
            gradient.radius0 = Float(max(outerRadius - featherDistance, 0))
            gradient.radius1 = Float(outerRadius)
            gradient.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
            gradient.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
            return (gradient.outputImage ?? CIImage(color: .clear)).cropped(to: extent)
        }
        let shortSide = min(extent.width, extent.height)
        guard !geometry.brushStrokes.isEmpty else {
            return dot(geometry.x, geometry.y, max(CGFloat(geometry.radius), 0.001) * shortSide, geometry.feather)
        }
        var mask = CIImage(color: .clear).cropped(to: extent)
        for stroke in geometry.brushStrokes {
            for point in stroke.points {
                let radius = max(max(CGFloat(stroke.radius), 0.001) * shortSide * CGFloat(point.pressure ?? 1), 1)
                let composite = CIFilter.sourceOverCompositing()
                composite.inputImage = dot(point.x, point.y, radius, stroke.feather)
                composite.backgroundImage = mask
                mask = composite.outputImage?.cropped(to: extent) ?? mask
            }
        }
        return mask
    }
}
