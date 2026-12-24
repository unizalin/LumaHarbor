import CoreGraphics
import Foundation

/// A small clockwise turn around the middle of the frame, like the Straighten
/// slider. Places are shares of the frame from the top left. The renderer keeps
/// the frame, so a turn leaves empty corners that a crop must avoid.
public struct FirstEditTurn: Hashable, Sendable {
    public let degrees: Double
    /// Frame height divided by frame width.
    public let frameAspect: Double

    /// Keeps the half-transparent pixels at the turned edge out of a crop, also
    /// after the renderer rounds the crop outwards to whole pixels.
    private static let margin = 0.003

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

    /// A search for the largest crop passes no `slack`: a crop that uses the
    /// slack up is too large for `moved` and could not be dragged.
    func holds(minX: Double, minY: Double, maxX: Double, maxY: Double, slack: Double = 1e-9) -> Bool {
        guard !isNone else { return true }
        let inside = Self.margin - slack...1 - Self.margin + slack
        return [(minX, minY), (maxX, minY), (minX, maxY), (maxX, maxY)].allSatisfy { corner in
            let place = unturned(x: corner.0, y: corner.1)
            return inside.contains(place.x) && inside.contains(place.y)
        }
    }

    func holds(_ box: FirstEditBox, slack: Double = 1e-9) -> Bool {
        holds(minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY, slack: slack)
    }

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
        let share = largestCentered(width: 1, height: 1)
        return NormalizedCropRect(x: 0.5 - share / 2, y: 0.5 - share / 2, width: share, height: share)
    }

    /// How much of a frame in the middle of the photo shows no empty corner.
    func largestCentered(width: Double, height: Double) -> Double {
        Self.largestShare { share in
            let across = width * share / 2, down = height * share / 2
            return holds(minX: 0.5 - across, minY: 0.5 - down, maxX: 0.5 + across, maxY: 0.5 + down, slack: 0)
        }
    }

    /// The place closest to a dragged target that stays in the canvas and has
    /// no empty corner. A crop that touches the slanted edge slides along it.
    public func moved(_ crop: NormalizedCropRect, to target: NormalizedCropRect) -> NormalizedCropRect {
        isNone || holds(target) ? target : closestPlace(to: target) ?? crop
    }

    /// The place closest to `target` for a crop of its size, without an empty
    /// corner and with all of `kept`. `nil` when there is none.
    func closestPlace(to target: NormalizedCropRect, keeping kept: FirstEditBox? = nil) -> NormalizedCropRect? {
        typealias Point = (x: Double, y: Double)
        // Four strips limit where the middle of the crop may stand: two for the
        // canvas and `kept`, two for the turned photo. Lengths are shares of the
        // frame width, from the middle of the frame.
        func strip(_ across: Point, _ low: Double, _ high: Double) -> (across: Point, low: Double, high: Double) {
            // Rounding must not close a strip that just fits.
            guard low > high, low - high < 1e-6 else { return (across, low, high) }
            let middle = (low + high) / 2
            return (across, middle, middle)
        }
        let angle = degrees * .pi / 180, sine = sin(angle), cosine = cos(angle), edge = 0.5 - Self.margin
        let halfWidth = target.width / 2, halfHeight = target.height / 2 * frameAspect
        var left = halfWidth - 0.5, right = 0.5 - halfWidth
        var top = halfHeight - 0.5 * frameAspect, bottom = 0.5 * frameAspect - halfHeight
        if let kept {
            left = max(left, kept.maxX - 0.5 - halfWidth)
            right = min(right, kept.minX - 0.5 + halfWidth)
            top = max(top, (kept.maxY - 0.5) * frameAspect - halfHeight)
            bottom = min(bottom, (kept.minY - 0.5) * frameAspect + halfHeight)
        }
        let along = edge - halfWidth * abs(cosine) - halfHeight * abs(sine)
        let down = edge * frameAspect - halfWidth * abs(sine) - halfHeight * abs(cosine)
        guard along > -1e-8, down > -1e-8 else { return nil }
        let strips = [
            strip((1, 0), left, right), strip((0, 1), top, bottom),
            strip((cosine, sine), -along, along), strip((-sine, cosine), -down, down),
        ]
        func dot(_ a: Point, _ b: Point) -> Double { a.x * b.x + a.y * b.y }
        let wanted: Point = (target.x + halfWidth - 0.5, (target.y + target.height / 2 - 0.5) * frameAspect)
        // The closest place is the target, on one edge of the allowed area or on a corner of it.
        let lines: [(Point, Double)] = strips.flatMap { [($0.across, $0.low), ($0.across, $0.high)] }
        var places: [Point] = [wanted]
        for (index, (across, limit)) in lines.enumerated() {
            let step = limit - dot(across, wanted)
            places.append((wanted.x + across.x * step, wanted.y + across.y * step))
            for (other, otherLimit) in lines[(index + 1)...] {
                let area = across.x * other.y - across.y * other.x
                guard abs(area) > 1e-9 else { continue }
                places.append(((limit * other.y - otherLimit * across.y) / area, (otherLimit * across.x - limit * other.x) / area))
            }
        }
        func isAllowed(_ place: Point) -> Bool {
            strips.allSatisfy { strip in
                let position = dot(strip.across, place)
                return position >= strip.low - 1e-10 && position <= strip.high + 1e-10
            }
        }
        func distance(_ place: Point) -> Double { hypot(place.x - wanted.x, place.y - wanted.y) }
        guard let closest = places.filter(isAllowed).min(by: { distance($0) < distance($1) }) else { return nil }
        return NormalizedCropRect(
            x: closest.x + 0.5 - halfWidth, y: closest.y / frameAspect + 0.5 - target.height / 2,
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
