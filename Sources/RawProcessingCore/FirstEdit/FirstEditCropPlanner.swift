import CoreGraphics
import Foundation

/// A box in shares of the frame, measured from the top left.
public struct FirstEditBox: Hashable, Sendable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    static let full = FirstEditBox(minX: 0, minY: 0, maxX: 1, maxY: 1)

    /// Grows by shares of its own size and stays inside the frame.
    func grown(left: Double, right: Double, top: Double, bottom: Double) -> FirstEditBox {
        FirstEditBox(
            minX: max(0, minX - width * left), minY: max(0, minY - height * top),
            maxX: min(1, maxX + width * right), maxY: min(1, maxY + height * bottom)
        )
    }

    /// The photo itself cuts this thing.
    var touchesFrame: Bool { minX < 0.015 || minY < 0.015 || maxX > 0.985 || maxY > 0.985 }

    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
    public var midX: Double { (minX + maxX) / 2 }
    public var midY: Double { (minY + maxY) / 2 }
    var area: Double { max(0, width) * max(0, height) }

    func overlap(_ other: FirstEditBox) -> Double {
        max(0, min(maxX, other.maxX) - max(minX, other.minX)) * max(0, min(maxY, other.maxY) - max(minY, other.minY))
    }

    /// Shared area divided by the area of both.
    func similarity(_ other: FirstEditBox) -> Double {
        let shared = overlap(other)
        return shared / max(1e-9, area + other.area - shared)
    }

    func union(_ other: FirstEditBox) -> FirstEditBox {
        FirstEditBox(
            minX: min(minX, other.minX), minY: min(minY, other.minY),
            maxX: max(maxX, other.maxX), maxY: max(maxY, other.maxY)
        )
    }

    func limited(to other: FirstEditBox) -> FirstEditBox {
        FirstEditBox(
            minX: max(minX, other.minX), minY: max(minY, other.minY),
            maxX: min(maxX, other.maxX), maxY: min(maxY, other.maxY)
        )
    }

    func contains(_ x: Double, _ y: Double) -> Bool { x >= minX && x <= maxX && y >= minY && y <= maxY }

    func distance(toX x: Double, y: Double) -> Double { hypot(max(minX - x, 0, x - maxX), max(minY - y, 0, y - maxY)) }
}

/// What a tap found.
public struct FirstEditSubject: Hashable, Sendable {
    public enum Kind: Sendable { case person, object, skyline, place }

    public var box: FirstEditBox
    /// Centre of weight, used to place the subject on a guide line.
    public var centerX: Double
    public var centerY: Double
    public var kind: Kind
    /// Set for a person whom the photo cuts, and for heads that fill the
    /// photo. The head then goes on the guide line, not the middle of the body.
    public var head: FirstEditBox?

    public init(
        box: FirstEditBox, centerX: Double? = nil, centerY: Double? = nil, kind: Kind, head: FirstEditBox? = nil
    ) {
        self.box = box
        self.centerX = centerX ?? box.midX
        self.centerY = centerY ?? box.midY
        self.kind = kind
        self.head = head
    }
}

/// People and vehicles anywhere in the photo.
public struct FirstEditThing: Hashable, Sendable {
    public var isPerson: Bool
    public var box: FirstEditBox

    public init(isPerson: Bool, box: FirstEditBox) {
        self.isPerson = isPerson
        self.box = box
    }
}

public enum FirstEditComposition: String, CaseIterable, Sendable {
    case golden, thirds, centered, space
}

public struct FirstEditRatio: Hashable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public static let all: [FirstEditRatio] = [
        .init(width: 2, height: 3), .init(width: 4, height: 5), .init(width: 1, height: 1),
        .init(width: 5, height: 4), .init(width: 3, height: 2), .init(width: 16, height: 9)
    ]

    public var value: Double { Double(width) / Double(height) }
    public var title: String { "\(width):\(height)" }
    public var cropAspectRatio: CropAspectRatio {
        width == height ? .square : .custom(width: Double(width), height: Double(height))
    }
}

public struct FirstEditCrop: Hashable, Sendable {
    public var composition: FirstEditComposition
    public var ratio: FirstEditRatio
    public var rect: NormalizedCropRect
    public var cutsPerson: Bool
    public var cutsVehicle: Bool
    public var score: Double
}

/// Crops that keep every tapped subject whole, best first. Constants come
/// from the offline trial (spec appendix B).
public struct FirstEditCropPlanner: Sendable {
    public let subjects: [FirstEditSubject]
    public let things: [FirstEditThing]
    /// Whole heads. A crop keeps each of them whole or leaves it out.
    public let heads: [FirstEditBox]
    /// Frame height divided by frame width, without a crop.
    public let frameAspect: Double
    /// The turn that levels the photo. Crops then avoid its empty corners.
    let turn: FirstEditTurn
    /// The part of the frame that the levelled photo keeps.
    private let bounds: FirstEditBox

    /// All places are those of the photo before the turn.
    public init(
        subjects: [FirstEditSubject], things: [FirstEditThing], heads: [FirstEditBox] = [], frameSize: CGSize,
        degrees: Double = 0
    ) {
        let turn = FirstEditTurn(degrees: degrees, frameSize: frameSize)
        self.turn = turn
        self.subjects = subjects.map(turn.turned)
        self.things = things.map { FirstEditThing(isPerson: $0.isPerson, box: turn.turned($0.box)) }
        self.heads = heads.map(turn.turned)
        bounds = turn.bounds
        frameAspect = turn.frameAspect
    }

    /// Several subjects count as one box and are placed by its centre (D-055).
    private var target: FirstEditSubject? {
        guard let first = subjects.first else { return nil }
        guard subjects.count > 1 else { return first }
        let heads = subjects.compactMap(\.head)
        return FirstEditSubject(
            box: subjects.dropFirst().reduce(first.box) { $0.union($1.box) }, kind: .place,
            head: heads.count == subjects.count ? heads.dropFirst().reduce(heads[0]) { $0.union($1) } : nil
        )
    }

    private var isCloseUp: Bool { (target?.head?.height ?? 0) > 0.3 }

    /// At most three different crops. Empty when nothing keeps the subjects whole.
    public func recommendations() -> [FirstEditCrop] {
        let portrait = frameAspect > 1
        let titles = portrait ? ["2:3", "4:5", "1:1", "5:4", "3:2"] : ["3:2", "5:4", "16:9", "1:1", "4:5"]
        let ratios = titles.compactMap { title in FirstEditRatio.all.first { $0.title == title } }
        func crops(_ make: (FirstEditComposition, FirstEditRatio) -> FirstEditCrop?) -> [FirstEditCrop] {
            ratios.flatMap { ratio in FirstEditComposition.allCases.compactMap { make($0, ratio) } }
                .filter { isRealCrop($0.rect) }
        }
        // Heads that fill the photo leave no room for empty space, and a flat
        // 16:9 cuts their hands. The user can still choose both.
        let isCloseUp = isCloseUp
        var all = crops { isCloseUp && ($0 == .space || $1.value > 1.6) ? nil : crop(composition: $0, ratio: $1) }
        // A subject at the frame edge cannot reach a line exactly. Subjects with
        // a head already have the nearest crops.
        if all.isEmpty, subjects.count == 1, target?.head == nil { all = crops { nearestCrop(composition: $0, ratio: $1) } }
        // A stable order keeps equal scores in the listed ratio order.
        let sorted = all.enumerated().sorted {
            $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset
        }.map(\.element)
        var picks: [FirstEditCrop] = []
        for crop in sorted {
            guard picks.count < 3, crop.score >= sorted[0].score - 0.8 else { break }
            if !picks.contains(where: { Self.alike($0, crop) }) { picks.append(crop) }
        }
        return picks
    }

    /// Nearly the whole photo is no crop.
    func isRealCrop(_ rect: NormalizedCropRect) -> Bool {
        turn.isNone ? rect.width * rect.height < 0.97 * bounds.area : Self.box(rect).similarity(bounds) < 0.97
    }

    private static func alike(_ a: FirstEditCrop, _ b: FirstEditCrop) -> Bool {
        let lines: Set<FirstEditComposition> = [.golden, .thirds]
        return a.composition == b.composition
            || (lines.contains(a.composition) && lines.contains(b.composition))
            || box(a.rect).similarity(box(b.rect)) > 0.8
    }

    private static func box(_ rect: NormalizedCropRect) -> FirstEditBox {
        FirstEditBox(minX: rect.x, minY: rect.y, maxX: rect.x + rect.width, maxY: rect.y + rect.height)
    }

    /// The best crop of one composition and ratio, or `nil` when it would cut
    /// a subject or remove too much.
    public func crop(composition: FirstEditComposition, ratio: FirstEditRatio) -> FirstEditCrop? {
        guard let subject = target else { return nil }
        if subject.head != nil { return nearestCrop(composition: composition, ratio: ratio) }
        let box = subject.box, isGroup = subjects.count > 1
        let keep = box.grown(left: 0.12, right: 0.12, top: 0.12, bottom: 0.12).limited(to: bounds)
        let others = others(than: box)
        guard keep.width > 0, keep.height > 0 else { return nil }
        let positions = Self.positions(for: composition)
        let shape = ratio.value * frameAspect
        var best: FirstEditCrop?
        for x in positions.x {
            for y in positions.y {
                let tallest = min(subject.centerY / y, (1 - subject.centerY) / (1 - y))
                var widest = min(subject.centerX / x, (1 - subject.centerX) / (1 - x), tallest * shape)
                func frame(_ size: Double) -> FirstEditBox {
                    let width = widest * size, height = widest / shape * size
                    return FirstEditBox(
                        minX: subject.centerX - width * x, minY: subject.centerY - height * y,
                        maxX: subject.centerX + width * (1 - x), maxY: subject.centerY + height * (1 - y)
                    )
                }
                if !turn.isNone { widest *= FirstEditTurn.largestShare { turn.holds(frame($0), slack: 0) } }
                for size in [1.0, 0.85, 0.7, 0.55] {
                    let candidate = frame(size)
                    guard candidate.minX <= keep.minX + 1e-6, candidate.minY <= keep.minY + 1e-6,
                          candidate.maxX >= keep.maxX - 1e-6, candidate.maxY >= keep.maxY - 1e-6,
                          candidate.area >= 0.15 else { continue }
                    let crop = scored(candidate, box: box, others: others, isGroup: isGroup, composition, ratio)
                    if best == nil || crop.score > best!.score { best = crop }
                }
            }
        }
        return best
    }

    private func others(than box: FirstEditBox) -> [FirstEditThing] {
        things.filter { thing in
            thing.box.overlap(box) < 0.5 * thing.box.area && thing.box.area < 0.6 && !(thing.isPerson && isCrowd(thing.box))
        }
    }

    /// The crop that comes nearest to the line while it stays in the photo.
    /// A person whom the photo already cuts may be cut a little higher.
    private func nearestCrop(composition: FirstEditComposition, ratio: FirstEditRatio) -> FirstEditCrop? {
        guard let subject = target else { return nil }
        let box = subject.box, shape = ratio.value * frameAspect
        var keep = box.grown(left: 0.06, right: 0.06, top: 0.06, bottom: 0.06).limited(to: bounds)
        var x = subject.centerX, y = subject.centerY, positions = Self.positions(for: composition)
        if let head = subject.head {
            x = head.midX
            y = head.midY
            if box.maxY > bounds.maxY - 0.015 { keep.maxY = box.minY + 0.62 * box.height }
            keep = keep.union(head).limited(to: bounds)
            switch composition {
            case .golden: positions.y = [0.382]
            case .thirds: positions.y = [0.3333]
            case .centered: positions.y = [0.4]
            case .space: positions.y = [0.58]
            }
        }
        guard keep.width > 0, keep.height > 0 else { return nil }
        let others = others(than: box), widest = min(1, shape)
        var best: FirstEditCrop?
        var sizes = Array(stride(from: 1.0, through: 0.4, by: -0.06))
        // The largest size of a levelled photo lies between two steps.
        if !turn.isNone { sizes.append(turn.largestCentered(width: widest, height: widest / shape)) }
        for size in sizes {
            let width = widest * size, height = width / shape
            guard width * height >= 0.15, width >= keep.width - 1e-6, height >= keep.height - 1e-6 else { continue }
            for lineX in positions.x {
                for lineY in positions.y {
                    var left = min(max(x - width * lineX, 0, keep.maxX - width), 1 - width, keep.minX)
                    var top = min(max(y - height * lineY, 0, keep.maxY - height), 1 - height, keep.minY)
                    if !turn.isNone {
                        // Towards the middle of the photo until no empty corner shows.
                        func place(_ share: Double) -> (left: Double, top: Double) {
                            let midLeft = (1 - width) / 2, midTop = (1 - height) / 2
                            return (midLeft + (left - midLeft) * share, midTop + (top - midTop) * share)
                        }
                        (left, top) = place(FirstEditTurn.largestShare {
                            let corner = place($0)
                            return turn.holds(
                                minX: corner.left, minY: corner.top, maxX: corner.left + width, maxY: corner.top + height,
                                slack: 0
                            )
                        })
                        guard turn.holds(minX: left, minY: top, maxX: left + width, maxY: top + height),
                              left <= keep.minX + 1e-6, left + width >= keep.maxX - 1e-6,
                              top <= keep.minY + 1e-6, top + height >= keep.maxY - 1e-6 else { continue }
                    }
                    let candidate = FirstEditBox(minX: left, minY: top, maxX: left + width, maxY: top + height)
                    let miss = hypot((x - left) / width - lineX, (y - top) / height - lineY)
                    var crop = scored(
                        candidate, box: box, others: others, isGroup: subjects.count > 1, composition, ratio,
                        ideal: subject.head == nil ? nil : 0.62
                    )
                    crop.score -= 1.2 * miss
                    if subject.head != nil {
                        // A tight crop of a close-up loses the hands.
                        if isCloseUp {
                            crop.score += 0.5 * (min(1, candidate.area / 0.85) - min(1, candidate.area / 0.6))
                        }
                        // A portrait is about the person, not the space.
                        if composition == .space { crop.score -= 0.15 }
                    }
                    if best == nil || crop.score > best!.score { best = crop }
                }
            }
        }
        return best
    }

    /// A long row of people may be cut; keeping all of it rarely makes a picture.
    private func isCrowd(_ box: FirstEditBox) -> Bool { box.width >= 4 * box.height * frameAspect }

    private static func positions(for composition: FirstEditComposition) -> (x: [Double], y: [Double]) {
        switch composition {
        case .golden: return ([0.382, 0.618], [0.382, 0.618])
        case .thirds: return ([0.3333, 0.6667], [0.3333, 0.6667])
        case .centered: return ([0.5], [0.5])
        case .space: return ([0.3333, 0.5, 0.6667], [0.74])
        }
    }

    private func scored(
        _ candidate: FirstEditBox, box: FirstEditBox, others: [FirstEditThing], isGroup: Bool,
        _ composition: FirstEditComposition, _ ratio: FirstEditRatio, ideal: Double? = nil
    ) -> FirstEditCrop {
        // Keep the picture, up to a point.
        var score = 0.5 * min(1, candidate.area / 0.6)
        let size = max(box.width / candidate.width, box.height / candidate.height)
        let ideal = ideal ?? (composition == .space && !isGroup ? 0.12 : 0.32)
        score -= 0.35 * min(1.5, abs(log(max(size, 0.01) / ideal)))
        var cutsPerson = false, cutsVehicle = false
        for thing in others {
            let inside = candidate.overlap(thing.box) / max(thing.box.area, 1e-9)
            if inside <= 0.02 { continue }
            if inside < 0.95 {
                score -= 0.35
                if thing.isPerson { cutsPerson = true } else { cutsVehicle = true }
            } else if !thing.isPerson {
                score -= 0.25 + 2 * thing.box.area / candidate.area
            }
        }
        // Half a face spoils any picture.
        for head in heads {
            let inside = candidate.overlap(head) / max(head.area, 1e-9)
            if inside > 0.02, inside < 0.98 {
                score -= 0.7
                cutsPerson = true
            }
        }
        switch composition {
        case .space where isGroup: score += 0.1
        case .centered: score -= 0.08
        case .thirds: score -= 0.03
        default: break
        }
        return FirstEditCrop(
            composition: composition, ratio: ratio,
            rect: NormalizedCropRect(x: candidate.minX, y: candidate.minY, width: candidate.width, height: candidate.height),
            cutsPerson: cutsPerson, cutsVehicle: cutsVehicle, score: score
        )
    }
}
