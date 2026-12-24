import CoreGraphics
import Foundation

/// A small clockwise turn around the middle of the frame, like the Straighten
/// slider. Places are shares of the frame from the top left. The renderer keeps
/// the frame, so a turn leaves empty corners that a crop must avoid.
public struct FirstEditTurn: Hashable, Sendable {
    public let degrees: Double
    /// Frame height divided by frame width.
    public let frameAspect: Double

    /// Keeps the half-transparent pixels at the turned edge out of a crop.
    private static let margin = 0.001

    public init(degrees: Double, frameSize: CGSize) {
        self.degrees = degrees
        frameAspect = frameSize.width > 0 && frameSize.height > 0 ? Double(frameSize.height / frameSize.width) : 1
    }

    public var isNone: Bool { degrees == 0 }

    private func rotated(_ x: Double, _ y: Double, by degrees: Double) -> (x: Double, y: Double) {
        guard degrees != 0 else { return (x, y) }
        let angle = degrees * .pi / 180, across = x - 0.5, down = (y - 0.5) * frameAspect
        return (0.5 + across * cos(angle) - down * sin(angle),
                0.5 + (across * sin(angle) + down * cos(angle)) / frameAspect)
    }

    /// Where a place of the photo stands after the turn.
    public func turned(x: Double, y: Double) -> (x: Double, y: Double) { rotated(x, y, by: degrees) }
    /// The place of the photo that a turned place shows.
    public func unturned(x: Double, y: Double) -> (x: Double, y: Double) { rotated(x, y, by: -degrees) }

    func holds(minX: Double, minY: Double, maxX: Double, maxY: Double) -> Bool {
        guard !isNone else { return true }
        let inside = Self.margin - 1e-9...1 - Self.margin + 1e-9
        return [(minX, minY), (maxX, minY), (minX, maxY), (maxX, maxY)].allSatisfy { corner in
            let place = unturned(x: corner.0, y: corner.1)
            return inside.contains(place.x) && inside.contains(place.y)
        }
    }

    func holds(_ box: FirstEditBox) -> Bool { holds(minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY) }

    public func holds(_ crop: NormalizedCropRect) -> Bool {
        holds(minX: crop.x, minY: crop.y, maxX: crop.x + crop.width, maxY: crop.y + crop.height)
    }

    /// The largest share for which `fits` is true. `fits` must hold for every
    /// smaller share too.
    static func largestShare(_ fits: (Double) -> Bool) -> Double {
        if fits(1) { return 1 }
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if fits(middle) { low = middle } else { high = middle }
        }
        return low
    }

    /// The largest crop in the ratio of the photo without empty corners.
    public var wholeCrop: NormalizedCropRect {
        guard !isNone else { return .full }
        let share = Self.largestShare {
            holds(minX: 0.5 - $0 / 2, minY: 0.5 - $0 / 2, maxX: 0.5 + $0 / 2, maxY: 0.5 + $0 / 2)
        }
        return NormalizedCropRect(x: 0.5 - share / 2, y: 0.5 - share / 2, width: share, height: share)
    }

    /// The place closest to a dragged target that has no empty corner. A crop
    /// that touches the slanted edge slides along it.
    public func moved(_ crop: NormalizedCropRect, to target: NormalizedCropRect) -> NormalizedCropRect {
        guard !holds(target) else { return target }
        // In the unturned photo the middle of a crop of this size may stand
        // anywhere in an upright rectangle.
        let angle = degrees * .pi / 180
        let halfWidth = target.width / 2, halfHeight = target.height / 2 * frameAspect
        let across = halfWidth * abs(cos(angle)) + halfHeight * abs(sin(angle)) + Self.margin
        let down = (halfWidth * abs(sin(angle)) + halfHeight * abs(cos(angle))) / frameAspect + Self.margin
        guard across <= 0.5, down <= 0.5 else { return crop }
        let wanted = unturned(x: target.x + target.width / 2, y: target.y + target.height / 2)
        let middle = turned(x: min(max(wanted.x, across), 1 - across), y: min(max(wanted.y, down), 1 - down))
        return NormalizedCropRect(
            x: middle.x - target.width / 2, y: middle.y - target.height / 2,
            width: target.width, height: target.height
        )
    }

    /// The box around a turned box. What the turn pushes out of the levelled
    /// picture is lost in any case.
    func turned(_ box: FirstEditBox) -> FirstEditBox {
        guard !isNone else { return box }
        let corners = [(box.minX, box.minY), (box.maxX, box.minY), (box.minX, box.maxY), (box.maxX, box.maxY)]
            .map { turned(x: $0.0, y: $0.1) }
        let around = FirstEditBox(
            minX: corners.map(\.x).min()!, minY: corners.map(\.y).min()!,
            maxX: corners.map(\.x).max()!, maxY: corners.map(\.y).max()!
        )
        let limited = around.limited(to: bounds)
        return limited.width > 0 && limited.height > 0 ? limited : around
    }

    var bounds: FirstEditBox {
        let crop = wholeCrop
        return FirstEditBox(minX: crop.x, minY: crop.y, maxX: crop.x + crop.width, maxY: crop.y + crop.height)
    }

    func turned(_ subject: FirstEditSubject) -> FirstEditSubject {
        guard !isNone else { return subject }
        let center = turned(x: subject.centerX, y: subject.centerY)
        return FirstEditSubject(
            box: turned(subject.box), centerX: center.x, centerY: center.y, kind: subject.kind,
            head: subject.head.map(turned)
        )
    }

    /// The picture after the turn, for the small pictures. Empty corners are black.
    public func image(of image: CGImage, dimension: Int = 900) -> CGImage {
        guard !isNone else { return image }
        let scale = min(1, Double(dimension) / Double(max(image.width, image.height, 1)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        context.interpolationQuality = .medium
        context.translateBy(x: Double(width) / 2, y: Double(height) / 2)
        context.rotate(by: -degrees * .pi / 180)
        context.draw(image, in: CGRect(x: -Double(width) / 2, y: -Double(height) / 2, width: Double(width), height: Double(height)))
        return context.makeImage() ?? image
    }
}
