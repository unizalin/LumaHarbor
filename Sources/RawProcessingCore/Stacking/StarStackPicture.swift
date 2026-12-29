import CoreGraphics
import Foundation

/// A linear picture that a window can show, whole or in part.
public final class StarStackPicture: Sendable {
    package let image: StackImage
    public var width: Int { image.width }
    public var height: Int { image.height }

    package init(_ image: StackImage) { self.image = image }

    /// A part of the picture, one pixel for each of its own.
    /// - Parameters:
    ///   - center: 0 to 1 from the top left. The part stays inside the picture.
    public func part(center: CGPoint, width: Int, height: Int, tone: StarStackTone) -> CGImage? {
        let w = min(max(1, width), self.width), h = min(max(1, height), self.height)
        let left = min(self.width - w, max(0, Int((center.x * CGFloat(self.width)).rounded()) - w / 2))
        let top = min(self.height - h, max(0, Int((center.y * CGFloat(self.height)).rounded()) - h / 2))
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        bytes.withUnsafeMutableBufferPointer { bytes in
            let out = StackMutablePointer(bytes.baseAddress!)
            stackRows(h) { rows in
                for y in rows {
                    let source = self.image.pixels + (top + y) * self.width + left, row = out.address + y * w * 4
                    for x in 0..<w { tone.write(wide(source[x]), to: row + x * 4) }
                }
            }
        }
        guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    public func whole(tone: StarStackTone) -> CGImage? {
        part(center: CGPoint(x: 0.5, y: 0.5), width: width, height: height, tone: tone)
    }
}

/// Makes the night bright enough to compare two pictures. The same tone for
/// both, or the comparison would say nothing.
public struct StarStackTone: Sendable {
    private static let last = 4095
    private let black: Float
    private let gain: Float
    private let curve: [UInt8]

    /// - Parameter reference: Its typical brightness becomes a dark grey.
    package init(reference: StackImage) {
        let step = max(1, reference.count / 50_000)
        let light = stackMedian(stride(from: 0, to: reference.count, by: step).map {
            let value = wide(reference.pixels[$0])
            return (value.x + value.y + value.z) / 3
        })
        let typical = max(light, 0.0005)
        black = typical * 0.4
        gain = 0.09 / (typical * 0.6)
        // Bright stars come close to white and never reach it.
        curve = (0...Self.last).map { index in
            let v = Float(index) / Float(Self.last) * 4, soft = v / (1 + v) * 1.25
            let encoded = soft <= 0.0031308 ? soft * 12.92 : 1.055 * pow(soft, 1 / 2.4) - 0.055
            return UInt8(min(255, max(0, encoded * 255)))
        }
    }

    @inline(__always)
    fileprivate func write(_ value: SIMD4<Float>, to pixel: UnsafeMutablePointer<UInt8>) {
        let v = (value - black) * gain
        // From the wide colours of the stack to those of the screen.
        let red = 1.6605 * v.x - 0.5876 * v.y - 0.0728 * v.z
        let green = -0.1246 * v.x + 1.1329 * v.y - 0.0083 * v.z
        let blue = -0.0182 * v.x - 0.1006 * v.y + 1.1187 * v.z
        pixel[0] = encoded(red)
        pixel[1] = encoded(green)
        pixel[2] = encoded(blue)
    }

    @inline(__always)
    private func encoded(_ value: Float) -> UInt8 {
        // Also catches values that are not a number.
        guard value > 0 else { return curve[0] }
        return curve[Int(min(value / 4, 1) * Float(Self.last))]
    }
}

/// Small copies of the photos, kept from the analysis, so that a window can
/// show every choice at once instead of reading all photos again.
struct StarStackSmallFrames: Sendable {
    /// How many pixels of the full size one pixel stands for, in a row.
    let scale: Int
    var images: [URL: StackImage] = [:]

    /// - Parameters:
    ///   - width: Half the size of the photos.
    ///   - bytes: For all copies together.
    init(width: Int, height: Int, count: Int, bytes: Int) {
        let pixels = Double(bytes) / Double(max(1, count) * MemoryLayout<SIMD4<Float16>>.stride)
        let bySpace = (Double(width * height) / pixels).squareRoot()
        // More than a window can show would be a waste.
        let bySide = Double(max(width, height)) / 1_200
        scale = 2 * max(1, min(width, height, Int(max(bySpace, bySide).rounded(.up))))
    }
}

extension StackImage {
    /// The mean of every square of this many pixels.
    func shrunk(by factor: Int) -> StackImage {
        let factor = min(factor, width, height)
        if factor <= 1 { return self }
        let result = StackImage(width: max(1, width / factor), height: max(1, height / factor))
        let share = 1 / Float(factor * factor)
        stackRows(result.height, chunk: 8) { rows in
            for y in rows {
                for x in 0..<result.width {
                    var sum = SIMD4<Float>.zero
                    for row in 0..<factor {
                        let source = self.pixels + (y * factor + row) * self.width + x * factor
                        for column in 0..<factor { sum += wide(source[column]) }
                    }
                    result.pixels[y * result.width + x] = narrow(sum * share)
                }
            }
        }
        return result
    }
}
