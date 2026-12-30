import CoreImage
import Foundation
import simd

/// Where the distortion slider moves a place of the photo. Core Image does not
/// say how its filters bend a picture, so this looks at what they do to a small
/// one.
public struct LensShift: Equatable, Sendable {
    /// The distance from the middle that is seen at every step, both from 0 in
    /// the middle to 1 in the corner.
    private let seen: [Double]
    private let size: SIMD2<Double>

    /// `nil` when the slider moves nothing.
    public init?(_ lens: LensCorrectionAdjustments, width: Double, height: Double) {
        guard lens.mode == .manual || lens.mode == .bundledProfile, lens.distortionAmount != 0, lens.distortionAmount.isFinite, width > 0, height > 0, width + height < .infinity else { return nil }
        let scale = 384 / max(width, height), w = max(2, Int((width * scale).rounded())), h = max(2, Int((height * scale).rounded()))
        // Every pixel knows where it was.
        var places = [Float](repeating: 0, count: 4 * w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = 4 * (y * w + x)
                (places[i], places[i + 1], places[i + 3]) = ((Float(x) + 0.5) / Float(w), (Float(y) + 0.5) / Float(h), 1)
            }
        }
        let image = CIImage(
            bitmapData: places.withUnsafeBytes { Data($0) }, bytesPerRow: 16 * w, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: nil
        )
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: CIFormat.RGBAf, .cacheIntermediates: false])
        AdjustmentPipeline.applyLensDistortion(lens, to: image).render(into: &places, context: context, width: w, height: h)
        size = SIMD2(width, height) / simd_length(SIMD2(width, height)) * 2
        let steps = 192
        var seen = [0.0]
        for step in 1...steps {
            // From the middle to a corner, and a little less, because beyond
            // the edge there is nothing to see.
            let part = Double(step) / Double(steps) * 0.99, x = min(w - 1, Int((0.5 + part / 2) * Double(w))), y = min(h - 1, Int((0.5 + part / 2) * Double(h)))
            let at = SIMD2((Double(x) + 0.5) / Double(w) - 0.5, (Double(y) + 0.5) / Double(h) - 0.5), i = 4 * (y * w + x)
            guard places[i + 3] > 0.99 else { break }
            let from = SIMD2(Double(places[i]) - 0.5, Double(places[i + 1]) - 0.5)
            let ratio = simd_length(from * size) / max(1e-9, simd_length(at * size))
            // The distances grow all the time, or there would be no way back.
            seen.append(max(seen.last! + 1e-6, part * ratio))
        }
        guard seen.count > 8 else { return nil }
        self.seen = seen
    }

    /// Where a place of the photo is seen. Both from 0 to 1.
    public func callAsFunction(_ place: SIMD2<Double>) -> SIMD2<Double> {
        let away = place - 0.5, distance = simd_length(away * size)
        guard distance > 1e-9 else { return place }
        // Beyond the last step it goes on as in the last eight.
        let k = seen.firstIndex { $0 >= distance }, last = seen.count - 1, from = k.map { max(1, $0) - 1 } ?? last - 8, to = k.map { max(1, $0) } ?? last
        let step = 0.99 / 192, there = (Double(from) + (distance - seen[from]) / (seen[to] - seen[from]) * Double(to - from)) * step
        return 0.5 + away * (there / distance)
    }
}

private extension CIImage {
    func render(into pixels: inout [Float], context: CIContext, width: Int, height: Int) {
        pixels.withUnsafeMutableBytes {
            context.render(
                self, toBitmap: $0.baseAddress!, rowBytes: 16 * width, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBAf, colorSpace: nil
            )
        }
    }
}
