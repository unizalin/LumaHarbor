import CoreImage
import Foundation

/// Where the frames of a stack come from. Tests hand in made-up ones.
package protocol StackFrameReading: Sendable {
    func metadata(of url: URL) throws -> RawMetadata
    /// Whether this is a finished stack and not a photo.
    func isStacked(_ url: URL) -> Bool
    /// The photo in linear light. Half the size is enough to find stars.
    func frame(at url: URL, halfSize: Bool) throws -> StackImage
    func origin(of url: URL) throws -> LinearDNG.Origin
    /// 1 where the sky is, or `nil` when no sky was found.
    func sky(in url: URL) async throws -> StackPlane?
}

package struct RawStackFrameReader: StackFrameReading {
    private static let stripHeight = 600
    private static let margin = 32
    private let decoder = CoreImageRawDecoder()
    private let context: CIContext
    private let skyMasks: SkyMaskStore

    package init(skyMasks: SkyMaskStore = .shared) {
        self.skyMasks = skyMasks
        context = CIContext(options: [
            .workingColorSpace: LinearDNG.colorSpace, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false
        ])
    }

    package func metadata(of url: URL) throws -> RawMetadata { try decoder.readMetadata(at: url) }

    package func isStacked(_ url: URL) -> Bool { decoder.stackedPhotoCount(at: url) != nil }

    package func frame(at url: URL, halfSize: Bool) throws -> StackImage {
        try autoreleasepool {
            defer { context.clearCaches() }
            let image = try decoder.decodeLinear(at: url, halfSize: halfSize).image
            let bounds = image.extent.integral
            let result = StackImage(width: Int(bounds.width), height: Int(bounds.height))
            // In strips the decoder needs half of the memory and the same time.
            // Next to the edge of a strip it knows fewer pixels and gives
            // other values, so every strip gets some rows more than it needs.
            let part = StackImage(width: result.width, height: Self.stripHeight + 2 * Self.margin)
            for top in stride(from: 0, to: result.height, by: Self.stripHeight) {
                let rows = min(Self.stripHeight, result.height - top)
                let first = max(0, top - Self.margin), end = min(result.height, top + rows + Self.margin)
                autoreleasepool {
                    context.render(
                        image.clampedToExtent(), toBitmap: part.pixels, rowBytes: result.width * 8,
                        bounds: CGRect(
                            x: bounds.minX, y: bounds.maxY - CGFloat(end), width: bounds.width, height: CGFloat(end - first)
                        ),
                        format: .RGBAh, colorSpace: LinearDNG.colorSpace
                    )
                }
                (result.pixels + top * result.width).update(from: part.pixels + (top - first) * result.width, count: rows * result.width)
            }
            return result
        }
    }

    package func origin(of url: URL) throws -> LinearDNG.Origin { try decoder.decodeLinear(at: url, halfSize: true).origin }

    package func sky(in url: URL) async throws -> StackPlane? {
        // The model knows finished photos, not linear light.
        let decoded = try decoder.decode(RawDecodeRequest(
            url: url, quality: .highQuality(maximumPixelDimension: 3072), lensCorrection: LensCorrectionAdjustments(mode: .automatic)
        ))
        let found = try await skyMasks.resolve(SkyMaskSourceRequest(
            url: url, preview: decoded.image, decodeVersion: "star-stack-v1"
        ))
        let extent = decoded.image.extent.integral
        guard found.availability == .detected,
              let mask = found.renderMask(sourceExtent: extent, geometry: .neutral, guide: decoded.image) else { return nil }
        let width = Int(extent.width), height = Int(extent.height)
        var pixels = [Float](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { data in
            context.render(
                mask, toBitmap: data.baseAddress!, rowBytes: width * 4, bounds: extent, format: .Rf, colorSpace: nil
            )
        }
        context.clearCaches()
        return StackPlane(width: width, height: height, pixels: pixels.map { min(1, max(0, $0)) })
    }
}

extension StackImage {
    package func light() -> StackPlane {
        var result = [Float](repeating: 0, count: count)
        result.withUnsafeMutableBufferPointer { result in
            let out = StackMutablePointer(result.baseAddress!)
            stackRows(height) { rows in
                for i in rows.lowerBound * self.width..<rows.upperBound * self.width {
                    let value = wide(self.pixels[i])
                    out.address[i] = (value.x + value.y + value.z) / 3
                }
            }
        }
        return StackPlane(width: width, height: height, pixels: result)
    }
}

extension StackPlane {
    /// The value under a point of a picture of another size.
    func value(at point: SIMD2<Double>, width: Int, height: Int) -> Float {
        let x = Int((point.x + 0.5) * Double(self.width) / Double(width)), y = Int((point.y + 0.5) * Double(self.height) / Double(height))
        return pixels[min(self.height - 1, max(0, y)) * self.width + min(self.width - 1, max(0, x))]
    }

    /// 1 where the sky reaches this far around the pixel, otherwise 0. The sky
    /// of one frame may lie behind the ground in the next one.
    func openSky(margin: Int) -> StackPlane {
        let sky = StackPlane(width: width, height: height, pixels: pixels.map { $0 > 0.5 ? 1 : 0 })
        guard min(width, height) > 2 * margin else { return sky }
        return StackPlane(width: width, height: height, pixels: sky.boxBlurred(radius: margin).pixels.map { $0 > 0.999 ? 1 : 0 })
    }
}
