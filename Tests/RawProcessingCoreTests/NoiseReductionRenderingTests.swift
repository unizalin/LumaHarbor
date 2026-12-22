import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest
@testable import RawProcessingCore

final class NoiseReductionRenderingTests: XCTestCase {
    private let side = 128
    private let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) as Any
    ])

    /// Mid-grey with independent noise in each channel, the same on every run.
    private lazy var noisy = makeNoise(strength: 0.025)

    private func makeNoise(strength: Float) -> CIImage {
        var state: UInt64 = 7
        func random() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(state >> 40) / Float(1 << 24) - 0.5
        }
        var pixels = [Float]()
        for _ in 0..<(side * side) {
            for _ in 0..<3 { pixels.append(0.25 + strength * (random() + random())) }
            pixels.append(1)
        }
        return CIImage(
            bitmapData: pixels.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: side * 16,
            size: CGSize(width: side, height: side), format: .RGBAf,
            colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        )
    }

    private struct Noise {
        let luminance: Double
        let color: Double
    }

    private func pixels(_ image: CIImage) -> [Float] {
        var values = [Float](repeating: 0, count: side * side * 4)
        context.render(
            image, toBitmap: &values, rowBytes: side * 16,
            bounds: CGRect(x: 0, y: 0, width: side, height: side), format: .RGBAf,
            colorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB)
        )
        return values
    }

    private func noise(_ image: CIImage) -> Noise {
        let values = pixels(image)
        var luminance = [Double](), color = [Double]()
        for row in 16..<(side - 16) {
            for column in 16..<(side - 16) {
                let i = (row * side + column) * 4
                let y = 0.299 * Double(values[i]) + 0.587 * Double(values[i + 1]) + 0.114 * Double(values[i + 2])
                luminance.append(y)
                color.append(Double(values[i]) - y)
            }
        }
        func deviation(_ list: [Double]) -> Double {
            let mean = list.reduce(0, +) / Double(list.count)
            return (list.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(list.count)).squareRoot()
        }
        return Noise(luminance: deviation(luminance), color: deviation(color))
    }

    private func render(_ settings: NoiseReduction) -> CIImage {
        AdjustmentPipeline().apply(PhotoAdjustments(noiseReduction: settings), to: noisy)
    }

    private func largestDifference(_ a: CIImage, _ b: CIImage) -> Float {
        zip(pixels(a), pixels(b)).map { abs($0 - $1) }.max() ?? .infinity
    }

    private func originalFilter(amount: Double, detail: Double) -> CIImage {
        let filter = CIFilter.noiseReduction()
        filter.inputImage = noisy
        filter.noiseLevel = Float(amount * 0.001)
        filter.sharpness = Float(detail * 0.02)
        return filter.outputImage!
    }

    func testMoreIsAlwaysSmoother() {
        let amounts: [Double] = [0, 5, 10, 25, 50, 75, 100]
        let results = amounts.map { noise(render(NoiseReduction(luminanceAmount: $0, colorAmount: $0))) }
        for (index, pair) in zip(results, results.dropFirst()).enumerated() {
            XCTAssertLessThan(pair.1.luminance, pair.0.luminance, "luminance after \(amounts[index])")
            XCTAssertLessThan(pair.1.color, pair.0.color, "color after \(amounts[index])")
        }
    }

    /// Noise above the filter's threshold survives a pass, and a pass that
    /// sharpens would then make it stronger each time.
    func testExtraPassesDoNotAmplifyStrongNoise() {
        let strong = makeNoise(strength: 0.1)
        func result(_ amount: Double) -> Noise {
            noise(AdjustmentPipeline().apply(
                PhotoAdjustments(noiseReduction: NoiseReduction(luminanceAmount: amount, colorAmount: amount)), to: strong
            ))
        }
        XCTAssertLessThanOrEqual(result(100).luminance, result(50).luminance)
        XCTAssertLessThanOrEqual(result(100).color, result(50).color)
    }

    func testColorAmountLeavesLuminanceAlone() {
        let before = noise(noisy), after = noise(render(NoiseReduction(colorAmount: 50)))
        XCTAssertLessThan(after.color, before.color * 0.7)
        XCTAssertEqual(after.luminance, before.luminance, accuracy: before.luminance * 0.03)
    }

    func testLuminanceAmountLeavesColorAlone() {
        let before = noise(noisy), after = noise(render(NoiseReduction(luminanceAmount: 50)))
        XCTAssertLessThan(after.luminance, before.luminance * 0.7)
        XCTAssertEqual(after.color, before.color, accuracy: before.color * 0.03)
    }

    func testBothAtFiftyLookLikeBefore() {
        let result = render(NoiseReduction(luminanceAmount: 50, colorAmount: 50))
        XCTAssertLessThan(largestDifference(result, originalFilter(amount: 50, detail: 50)), 0.001)
    }

    /// Different details use the combining kernel, which must agree with the direct path.
    func testCombiningEqualAmountsMatchesTheDirectPath() {
        let direct = render(NoiseReduction(luminanceAmount: 50, colorAmount: 50))
        let combined = render(NoiseReduction(
            luminanceAmount: 50, luminanceDetail: 50, colorAmount: 50, colorDetail: 50.0001
        ))
        XCTAssertLessThan(largestDifference(direct, combined), 0.002)
    }

    func testSavedEditsWithoutAVersionKeepTheirLook() throws {
        let saved = #"{"luminanceAmount":10,"luminanceDetail":40,"colorAmount":30,"colorDetail":80}"#
        let settings = try JSONDecoder().decode(NoiseReduction.self, from: Data(saved.utf8))
        XCTAssertLessThan(largestDifference(render(settings), originalFilter(amount: 20, detail: 60)), 0.0001)
        var changed = settings
        changed.colorAmount = 31
        XCTAssertGreaterThan(largestDifference(render(changed), render(settings)), 0.01)
    }

    func testEachSliderAloneIsAlwaysSmootherAtAnyDetail() {
        let amounts: [Double] = [0, 10, 25, 50, 75, 100]
        for detail in [0.0, 50, 100] {
            let luminance = amounts.map { noise(render(NoiseReduction(luminanceAmount: $0, luminanceDetail: detail))).luminance }
            let color = amounts.map { noise(render(NoiseReduction(colorAmount: $0, colorDetail: detail))).color }
            for values in [luminance, color] {
                for (earlier, later) in zip(values, values.dropFirst()) {
                    XCTAssertLessThan(later, earlier, "detail \(detail): \(values)")
                }
            }
        }
    }

    private func apply(_ settings: NoiseReduction, to image: CIImage) -> [Float] {
        pixels(AdjustmentPipeline().apply(PhotoAdjustments(noiseReduction: settings), to: image))
    }

    private let mixedSettings = [
        NoiseReduction(luminanceAmount: 25, colorAmount: 25),
        NoiseReduction(luminanceAmount: 75, colorAmount: 75),
        NoiseReduction(luminanceAmount: 80, colorAmount: 20),
        NoiseReduction(colorAmount: 100),
    ]

    func testTransparentEdgesStayValid() {
        let half = noisy.cropped(to: CGRect(x: 0, y: 0, width: side / 2, height: side))
            .composited(over: CIImage(color: .clear).cropped(to: noisy.extent))
        for settings in mixedSettings {
            let values = apply(settings, to: half)
            for i in stride(from: 0, to: values.count, by: 4) {
                let alpha = values[i + 3], brightest = values[i..<(i + 3)].max() ?? .infinity
                XCTAssertTrue((0...1).contains(alpha), "alpha \(alpha)")
                XCTAssertTrue((-0.0001...1).contains(brightest), "\(settings): \(brightest)")
                if alpha == 0 { XCTAssertEqual(brightest, 0, accuracy: 0.0001) }
            }
        }
    }

    func testSaturatedColorsDoNotTurnNegative() {
        let red = CIFilter.colorMatrix()
        red.inputImage = noisy
        red.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        red.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        for settings in mixedSettings {
            let values = apply(settings, to: red.outputImage!)
            XCTAssertGreaterThanOrEqual(values.min() ?? -1, -0.0001, "\(settings)")
        }
    }

    func testExtentIsKeptAwayFromTheOrigin() {
        let moved = noisy.transformed(by: CGAffineTransform(translationX: 300, y: -70))
        for settings in mixedSettings {
            let result = AdjustmentPipeline().apply(PhotoAdjustments(noiseReduction: settings), to: moved)
            XCTAssertEqual(result.extent, moved.extent)
            let back = result.transformed(by: CGAffineTransform(translationX: -300, y: 70))
            XCTAssertLessThan(largestDifference(back, render(settings)), 0.002)
        }
    }
}
