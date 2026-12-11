import CoreGraphics
import Foundation

/// Computes a `VectorscopeData` from a rendered preview image. Like
/// `HistogramComputer`, it is a pure function with no scheduler or session
/// state; the caller decides how to run it off the main actor.
///
/// The image is first drawn into a small sRGB buffer (long edge at most
/// `maxSampleDimension`). A vectorscope shows a chroma distribution, so a
/// few tens of thousands of samples are enough, and the scan stays cheap
/// while sliders drag.
public enum VectorscopeComputer {
    public static let maxSampleDimension = 256

    /// `nil` only when the pixels cannot be read into an 8-bit RGBA buffer.
    public static func vectorscope(
        for image: CGImage,
        gridSize: Int = VectorscopeData.defaultGridSize
    ) -> VectorscopeData? {
        guard image.width > 0, image.height > 0, gridSize > 0 else { return nil }

        let scale = min(1, Double(maxSampleDimension) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let bytesPerRow = 4 * width
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)

        let drew: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return nil }

        return vectorscope(rgbaPixels: pixels, gridSize: gridSize)
    }

    /// Bins premultiplied 8-bit RGBA pixels. Fully transparent pixels are
    /// skipped; an empty buffer gives an all-zero grid with `sampleCount` 0.
    public static func vectorscope(
        rgbaPixels pixels: [UInt8],
        gridSize: Int = VectorscopeData.defaultGridSize
    ) -> VectorscopeData {
        var counts = [Int](repeating: 0, count: gridSize * gridSize)
        var samples = 0
        let pixelCount = pixels.count / 4
        for index in 0..<pixelCount {
            let offset = index * 4
            let alpha = Double(pixels[offset + 3])
            guard alpha > 0 else { continue }
            let red = Double(pixels[offset]) / alpha
            let green = Double(pixels[offset + 1]) / alpha
            let blue = Double(pixels[offset + 2]) / alpha
            let point = VectorscopeMath.chroma(red: red, green: green, blue: blue)
            let cell = VectorscopeData.bin(cb: point.cb, cr: point.cr, gridSize: gridSize)
            counts[(cell.row * gridSize) + cell.column] += 1
            samples += 1
        }
        return VectorscopeData(gridSize: gridSize, counts: counts, sampleCount: samples)
    }
}
