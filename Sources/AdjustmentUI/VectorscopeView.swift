import CoreGraphics
import Localization
import RawProcessingCore
import SwiftUI

/// A Cb/Cr vectorscope: the color distribution of the rendered preview on a
/// hue wheel, with the skin-tone line and 75% primary/secondary target boxes.
/// Shared by the Mac inspector and the iPad Info domain through
/// `HistogramPanel`; it only draws the data it is given.
///
/// The density raster is built off the main actor and cached per data value,
/// so redraws caused by other preview-state changes never rebuild it.
public struct VectorscopeView: View {
    let vectorscope: VectorscopeData
    @State private var density: CGImage?

    public init(vectorscope: VectorscopeData) {
        self.vectorscope = vectorscope
    }

    public var body: some View {
        Canvas { [density] context, size in
            let side = min(size.width, size.height)
            guard side > 4 else { return }
            let square = CGRect(
                x: (size.width - side) / 2,
                y: (size.height - side) / 2,
                width: side,
                height: side
            )
            Self.drawGraticuleBackground(in: &context, square: square)
            if let density {
                var clipped = context
                clipped.clip(to: Path(ellipseIn: square))
                clipped.draw(Image(decorative: density, scale: 1), in: square)
            }
            Self.drawGraticule(in: &context, square: square)
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: vectorscope) {
            let data = vectorscope
            let image = await Task.detached(priority: .utility) {
                VectorscopePresentation.densityImage(data)
            }.value
            guard !Task.isCancelled else { return }
            density = image
        }
        .accessibilityElement()
        .accessibilityLabel(Text(L10n.t("Vectorscope")))
        .accessibilityValue(Text(L10n.t(VectorscopePresentation.dominantCastKey(vectorscope))))
    }

    private static func drawGraticuleBackground(in context: inout GraphicsContext, square: CGRect) {
        context.fill(Path(ellipseIn: square), with: .color(.black.opacity(0.88)))
    }

    private static func drawGraticule(in context: inout GraphicsContext, square: CGRect) {
        let center = CGPoint(x: square.midX, y: square.midY)
        let radius = square.width / 2
        let line = Color.white.opacity(0.22)

        context.stroke(Path(ellipseIn: square.insetBy(dx: 0.5, dy: 0.5)), with: .color(line), lineWidth: 1)
        // Reference ring at chroma 0.5, the per-axis limit of BT.709.
        let ring = radius * CGFloat(0.5 / VectorscopeData.chromaExtent)
        let ringRect = CGRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2)
        context.stroke(Path(ellipseIn: ringRect), with: .color(line.opacity(0.6)), lineWidth: 0.5)

        var cross = Path()
        cross.move(to: CGPoint(x: square.minX, y: center.y))
        cross.addLine(to: CGPoint(x: square.maxX, y: center.y))
        cross.move(to: CGPoint(x: center.x, y: square.minY))
        cross.addLine(to: CGPoint(x: center.x, y: square.maxY))
        context.stroke(cross, with: .color(line), lineWidth: 0.5)

        // Skin-tone line from the center to the rim.
        let skin = VectorscopePresentation.skinToneLineEnd(center: center, radius: radius)
        var skinPath = Path()
        skinPath.move(to: center)
        skinPath.addLine(to: skin)
        context.stroke(skinPath, with: .color(Color(red: 1, green: 0.78, blue: 0.6).opacity(0.75)), lineWidth: 1)

        let box = max(4, radius * 0.07)
        for target in VectorscopeMath.targets() {
            let point = VectorscopePresentation.point(cb: target.cb, cr: target.cr, center: center, radius: radius)
            let rect = CGRect(x: point.x - box / 2, y: point.y - box / 2, width: box, height: box)
            context.stroke(Path(rect), with: .color(.white.opacity(0.55)), lineWidth: 1)
        }
    }
}

/// Pure geometry and rasterization for `VectorscopeView`, kept separate so
/// tests can check placement without rendering SwiftUI.
public enum VectorscopePresentation {
    /// Maps chroma into a circle of `radius` around `center`, with
    /// `VectorscopeData.chromaExtent` on the rim. +Cb points right and +Cr
    /// points up.
    public static func point(cb: Double, cr: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let extent = VectorscopeData.chromaExtent
        return CGPoint(
            x: center.x + CGFloat(cb / extent) * radius,
            y: center.y - CGFloat(cr / extent) * radius
        )
    }

    public static func skinToneLineEnd(center: CGPoint, radius: CGFloat) -> CGPoint {
        let radians = VectorscopeMath.skinToneAngleDegrees * .pi / 180
        let extent = VectorscopeData.chromaExtent
        return point(cb: extent * cos(radians), cr: extent * sin(radians), center: center, radius: radius)
    }

    /// RGBA pixels, `gridSize` square, row 0 at the top (+Cr). Empty cells
    /// are transparent. Each occupied cell takes its own hue so the plot
    /// reads like a color wheel, and its opacity follows a log-scaled count
    /// so a dominant color does not hide sparse ones.
    /// A localization key naming the overall color cast, for VoiceOver: the
    /// sample-weighted mean chroma, named by the nearest of the six hues, or
    /// "Neutral" when that mean is close to the center.
    public static func dominantCastKey(_ data: VectorscopeData) -> String {
        guard data.sampleCount > 0 else { return "Neutral" }
        var sumCb = 0.0
        var sumCr = 0.0
        var total = 0.0
        for row in 0..<data.gridSize {
            for column in 0..<data.gridSize {
                let count = data.count(column: column, row: row)
                guard count > 0 else { continue }
                let chroma = VectorscopeData.chroma(column: column, row: row, gridSize: data.gridSize)
                sumCb += chroma.cb * Double(count)
                sumCr += chroma.cr * Double(count)
                total += Double(count)
            }
        }
        guard total > 0 else { return "Neutral" }
        let meanCb = sumCb / total
        let meanCr = sumCr / total
        guard ((meanCb * meanCb) + (meanCr * meanCr)).squareRoot() >= neutralCastRadius else { return "Neutral" }

        let angle = VectorscopeMath.angleDegrees(cb: meanCb, cr: meanCr)
        let hues: [(key: String, red: Double, green: Double, blue: Double)] = [
            ("Red", 1, 0, 0), ("Magenta", 1, 0, 1), ("Blue", 0, 0, 1),
            ("Aqua", 0, 1, 1), ("Green", 0, 1, 0), ("Yellow", 1, 1, 0),
        ]
        func distance(_ a: Double, _ b: Double) -> Double {
            let raw = abs(a - b).truncatingRemainder(dividingBy: 360)
            return min(raw, 360 - raw)
        }
        let nearest = hues.min { lhs, rhs in
            let left = VectorscopeMath.chroma(red: lhs.red, green: lhs.green, blue: lhs.blue)
            let right = VectorscopeMath.chroma(red: rhs.red, green: rhs.green, blue: rhs.blue)
            return distance(angle, VectorscopeMath.angleDegrees(cb: left.cb, cr: left.cr))
                < distance(angle, VectorscopeMath.angleDegrees(cb: right.cb, cr: right.cr))
        }
        return nearest?.key ?? "Neutral"
    }

    /// Mean chroma below this radius counts as no cast.
    public static let neutralCastRadius = 0.02

    public static func densityPixels(_ data: VectorscopeData) -> [UInt8] {
        let size = data.gridSize
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let peak = data.counts.max(), peak > 0 else { return pixels }
        let logPeak = log1p(Double(peak))

        for dataRow in 0..<size {
            let imageRow = size - 1 - dataRow
            for column in 0..<size {
                let count = data.count(column: column, row: dataRow)
                guard count > 0 else { continue }
                let strength = log1p(Double(count)) / logPeak
                let chroma = VectorscopeData.chroma(column: column, row: dataRow, gridSize: size)
                let color = hueColor(cb: chroma.cb, cr: chroma.cr)
                let alpha = UInt8(((0.3 + (0.7 * strength)) * 255).rounded())
                let offset = ((imageRow * size) + column) * 4
                // Premultiplied RGBA; color is in 0...1, so channel <= alpha.
                let scale = Double(alpha)
                pixels[offset] = UInt8((color.red * scale).rounded(.down))
                pixels[offset + 1] = UInt8((color.green * scale).rounded(.down))
                pixels[offset + 2] = UInt8((color.blue * scale).rounded(.down))
                pixels[offset + 3] = alpha
            }
        }
        return pixels
    }

    public static func densityImage(_ data: VectorscopeData) -> CGImage? {
        guard data.sampleCount > 0 else { return nil }
        let size = data.gridSize
        var pixels = densityPixels(data)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let base = buffer.baseAddress,
                  let context = CGContext(
                      data: base,
                      width: size,
                      height: size,
                      bitsPerComponent: 8,
                      bytesPerRow: size * 4,
                      space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                          | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else { return nil }
            return context.makeImage()
        }
    }

    /// A bright display color for a chroma position: the BT.709 inverse at
    /// mid luma, scaled so its largest channel is 1, and blended toward white
    /// near the center where hue is undefined.
    static func hueColor(cb: Double, cr: Double) -> (red: Double, green: Double, blue: Double) {
        let luma = 0.5
        let red = luma + (2 * (1 - VectorscopeMath.lumaRed) * cr)
        let blue = luma + (2 * (1 - VectorscopeMath.lumaBlue) * cb)
        let green = (luma - (VectorscopeMath.lumaRed * red) - (VectorscopeMath.lumaBlue * blue)) / VectorscopeMath.lumaGreen
        let r = min(max(red, 0), 1)
        let g = min(max(green, 0), 1)
        let b = min(max(blue, 0), 1)
        let peak = max(r, g, b, 0.001)
        let saturation = min(1, ((cb * cb) + (cr * cr)).squareRoot() / 0.15)
        func mix(_ channel: Double) -> Double { 1 - saturation + (saturation * channel / peak) }
        return (mix(r), mix(g), mix(b))
    }
}
