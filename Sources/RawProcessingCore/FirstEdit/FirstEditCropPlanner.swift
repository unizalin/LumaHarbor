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

    public init(box: FirstEditBox, centerX: Double? = nil, centerY: Double? = nil, kind: Kind) {
        self.box = box
        self.centerX = centerX ?? box.midX
        self.centerY = centerY ?? box.midY
        self.kind = kind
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
    /// Frame height divided by frame width, without a crop.
    public let frameAspect: Double

    public init(subjects: [FirstEditSubject], things: [FirstEditThing], frameSize: CGSize) {
        self.subjects = subjects
        self.things = things
        frameAspect = frameSize.width > 0 && frameSize.height > 0 ? Double(frameSize.height / frameSize.width) : 1
    }

    /// Several subjects count as one box and are placed by its centre (D-055).
    private var target: FirstEditSubject? {
        guard let first = subjects.first else { return nil }
        guard subjects.count > 1 else { return first }
        return FirstEditSubject(box: subjects.dropFirst().reduce(first.box) { $0.union($1.box) }, kind: .place)
    }

    /// At most three different crops. Empty when nothing keeps the subjects whole.
    public func recommendations() -> [FirstEditCrop] {
        let portrait = frameAspect > 1
        let titles = portrait ? ["2:3", "4:5", "1:1", "5:4", "3:2"] : ["3:2", "5:4", "16:9", "1:1", "4:5"]
        let ratios = titles.compactMap { title in FirstEditRatio.all.first { $0.title == title } }
        let all = ratios.flatMap { ratio in
            FirstEditComposition.allCases.compactMap { crop(composition: $0, ratio: ratio) }
        }.filter { $0.rect.width * $0.rect.height < 0.97 } // Nearly the whole photo is no crop.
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
        let box = subject.box, isGroup = subjects.count > 1
        let keep = FirstEditBox(
            minX: max(0, box.minX - box.width * 0.12), minY: max(0, box.minY - box.height * 0.12),
            maxX: min(1, box.maxX + box.width * 0.12), maxY: min(1, box.maxY + box.height * 0.12)
        )
        let others = things.filter { thing in
            thing.box.overlap(box) < 0.5 * thing.box.area && thing.box.area < 0.6 && !(thing.isPerson && isCrowd(thing.box))
        }
        let positions = Self.positions(for: composition)
        let shape = ratio.value * frameAspect
        var best: FirstEditCrop?
        for x in positions.x {
            for y in positions.y {
                let tallest = min(subject.centerY / y, (1 - subject.centerY) / (1 - y))
                let widest = min(subject.centerX / x, (1 - subject.centerX) / (1 - x), tallest * shape)
                for size in [1.0, 0.85, 0.7, 0.55] {
                    let width = widest * size, height = widest / shape * size
                    let candidate = FirstEditBox(
                        minX: subject.centerX - width * x, minY: subject.centerY - height * y,
                        maxX: subject.centerX + width * (1 - x), maxY: subject.centerY + height * (1 - y)
                    )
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
        _ composition: FirstEditComposition, _ ratio: FirstEditRatio
    ) -> FirstEditCrop {
        // Keep the picture, up to a point.
        var score = 0.5 * min(1, candidate.area / 0.6)
        let size = max(box.width / candidate.width, box.height / candidate.height)
        let ideal = composition == .space && !isGroup ? 0.12 : 0.32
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
