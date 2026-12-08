import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest
@testable import RawProcessingCore

final class MaskPreviewRegressionTests: XCTestCase {
    private let extent = CGRect(x: 32, y: 16, width: 7008, height: 4672)
    private let linear = ImageRenderService.workingColorSpace

    private func context() -> CIContext {
        CIContext(options: [
            .workingColorSpace: linear, .outputColorSpace: linear,
            .workingFormat: CIFormat.RGBAf, .cacheIntermediates: false
        ])
    }

    private func row(_ image: CIImage, y: CGFloat, in context: CIContext, columns: CGRect? = nil) -> [Float] {
        let columns = columns ?? extent
        let count = Int(columns.width)
        var pixels = [Float](repeating: 0, count: count * 4)
        context.render(image, toBitmap: &pixels, rowBytes: count * 16,
                       bounds: CGRect(x: columns.minX, y: y, width: columns.width, height: 1),
                       format: .RGBAf, colorSpace: linear)
        return stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
    }

    private func gray(_ value: CGFloat) throws -> CIColor {
        try XCTUnwrap(CIColor(red: value, green: value, blue: value, colorSpace: linear))
    }

    private func horizontalRamp(from low: CGFloat, to high: CGFloat) throws -> CIImage {
        let gradient = CIFilter.linearGradient()
        gradient.point0 = CGPoint(x: extent.minX, y: extent.midY)
        gradient.point1 = CGPoint(x: extent.maxX, y: extent.midY)
        gradient.color0 = try gray(low)
        gradient.color1 = try gray(high)
        return try XCTUnwrap(gradient.outputImage).cropped(to: extent)
    }

    func testLuminanceFeatherIsContinuousForStandaloneAndIntersectMasks() throws {
        let context = context()
        let source = try horizontalRamp(from: 0.2, to: 1.0)
        let before = row(source, y: extent.midY, in: context)
        XCTAssertGreaterThan(before.last! - before.first!, 0.75)
        func closestIndex(to luminance: Float) -> Int {
            before.indices.min { abs(before[$0] - luminance) < abs(before[$1] - luminance) }!
        }

        for intersect in [false, true] {
            for feather in [50.0, 100.0] {
                let geometry = LocalAdjustmentGeometry(feather: feather, luminanceMin: 0.5, luminanceMax: 1)
                var edit = LocalAdjustment(kind: .luminanceRange, geometry: geometry, adjustments: .init(exposure: -1))
                if intersect {
                    edit.components = [
                        LocalMaskComponent(kind: .linearGradient, geometry: .init(x: 0, range: 0.01, feather: 0)),
                        LocalMaskComponent(kind: .luminanceRange, geometry: geometry, operation: .intersect)
                    ]
                }
                let output = row(LocalAdjustmentRenderer.apply([edit], to: source), y: extent.midY, in: context)
                let weights = zip(before, output).map { 2 * (1 - $1 / $0) }
                let falloff = closestIndex(to: 0.35)...closestIndex(to: 0.55)
                let steps = zip(weights[falloff], weights[falloff].dropFirst()).map { $1 - $0 }
                let maximumJump = steps.map(abs).max()!
                let shoulder = weights[closestIndex(to: 0.45)]
                let highlight = weights[closestIndex(to: 0.995)]
                print("F1 intersect=\(intersect) feather=\(feather) max step=\(maximumJump) min step=\(steps.min()!) shoulder=\(shoulder) highlight=\(highlight)")
                XCTAssertLessThan(maximumJump, 0.005)
                XCTAssertGreaterThan(steps.min()!, -0.001)
                XCTAssertEqual(shoulder, feather == 50 ? 0.5 : 0.84375, accuracy: 0.005)
                XCTAssertEqual(highlight, 1, accuracy: 0.005)
            }
        }
    }

    func testDefaultLinearGradientHasUniformExposureWeightAcrossEachRow() throws {
        let context = context()
        let ramp = try horizontalRamp(from: 0.18, to: 0.6)
        let bright = CIImage(color: try gray(0.9))
            .cropped(to: extent.divided(atDistance: extent.width * 0.75, from: .minXEdge).remainder)
        let source = bright.composited(over: ramp)
        let edit = LocalAdjustment(kind: .linearGradient, adjustments: .init(exposure: -2))
        // An explicitly vertical direction is the control for exposure, blending, and Core Image tiling.
        let explicitHorizontal = LocalAdjustment(
            kind: .linearGradient, geometry: .init(angleDegrees: -90), adjustments: edit.adjustments
        )
        let adjusted = LocalAdjustmentRenderer.apply([edit], to: source)
        let control = LocalAdjustmentRenderer.apply([explicitHorizontal], to: source)
        var rowWeights: [Float] = []
        for y in [extent.minY + 128, extent.midY, extent.maxY - 128] {
            let before = row(source, y: y, in: context)
            XCTAssertGreaterThan(before.last! - before.first!, 0.65)
            let output = row(adjusted, y: y, in: context)
            let controlOutput = row(control, y: y, in: context)
            let weights = zip(before, output).map { (1 - $1 / $0) / 0.75 }
            let controlWeights = zip(before, controlOutput).map { (1 - $1 / $0) / 0.75 }
            let spread = weights.max()! - weights.min()!
            let controlSpread = controlWeights.max()! - controlWeights.min()!
            print("F2 y offset=\(y - extent.minY) default spread=\(spread) control spread=\(controlSpread) mean=\(weights.reduce(0, +) / Float(weights.count))")
            XCTAssertLessThan(controlSpread, 0.002)
            XCTAssertLessThan(spread, 0.002)
            let strip = CGRect(x: extent.minX + 5100, y: y, width: 300, height: 1)
            let isolated = row(adjusted, y: y, in: context, columns: strip)
            let matching = output[5100..<5400]
            XCTAssertLessThan(zip(isolated, matching).map { abs($0 - $1) }.max()!, 0.001)
            rowWeights.append(weights[weights.count / 2])
        }
        XCTAssertGreaterThan(rowWeights[2] - rowWeights[0], 0.9)
    }

    func testColorRangeStaysContinuousAcrossAColorRamp() throws {
        let context = context()
        let gradient = CIFilter.linearGradient()
        gradient.point0 = CGPoint(x: extent.minX, y: extent.midY)
        gradient.point1 = CGPoint(x: extent.maxX, y: extent.midY)
        gradient.color0 = try gray(0.2)
        gradient.color1 = try XCTUnwrap(CIColor(red: 0.9, green: 0.2, blue: 0.2, colorSpace: linear))
        let source = try XCTUnwrap(gradient.outputImage).cropped(to: extent)
        let before = row(source, y: extent.midY, in: context)
        let edit = LocalAdjustment(
            kind: .colorRange, geometry: .init(colorTargetHue: 0, colorHueTolerance: 180),
            adjustments: .init(exposure: -1)
        )
        let result = row(LocalAdjustmentRenderer.apply([edit], to: source), y: extent.midY, in: context)
        let weights = zip(before, result).map { 2 * (1 - $1 / $0) }
        let maxJump = zip(weights, weights.dropFirst()).map { abs($1 - $0) }.max()!
        print("F1 color-range control max step=\(maxJump)")
        XCTAssertLessThan(maxJump, 0.002)
        XCTAssertGreaterThan(weights.last! - weights.first!, 0.6)
    }

    func testDefaultLinearGradientAppliesUniformColorOverlayWeight() throws {
        let context = context()
        let source = try horizontalRamp(from: 0.18, to: 0.9)
        let patch = LocalAdjustmentPatch(colorOverlay: LocalColorOverlay(hue: 38, saturation: 0.8))
        let edit = LocalAdjustment(kind: .linearGradient, adjustments: patch)
        let adjusted = LocalAdjustmentRenderer.apply([edit], to: source)
        let fullyTinted = LocalAdjustmentPatchRenderer.apply(patch, to: source, scaleFactor: 1)
        let y = extent.midY
        let before = row(source, y: y, in: context)
        let output = row(adjusted, y: y, in: context)
        let tinted = row(fullyTinted, y: y, in: context)
        let weights = zip(zip(before, output), tinted).map { channel, full in
            (channel.1 - channel.0) / (full - channel.0)
        }
        let spread = weights.max()! - weights.min()!
        print("F2 color overlay same-row spread=\(spread)")
        XCTAssertLessThan(spread, 0.002)
        XCTAssertEqual(weights[weights.count / 2], 0.5, accuracy: 0.002)
    }

}
