import CoreGraphics
import Foundation

/// A long, straight, nearly level edge, such as the sea or a far shore.
public struct FirstEditHorizon: Hashable, Sendable {
    /// Clockwise: positive when the right side is lower.
    public var degrees: Double
    /// The height in the middle of the frame, as a share from the top.
    public var y: Double

    public init(degrees: Double, y: Double) {
        self.degrees = degrees
        self.y = y
    }

    /// The smallest tilt that is worth a turn. Every turn costs some picture.
    public static let smallestTilt = 0.55
    public var isLevel: Bool { abs(degrees) < Self.smallestTilt }
}

/// Finds the horizon, or nothing when it is not sure. Constants come from the
/// offline trial (spec section 12). Vision's own horizon request reported 5 to
/// 8 degrees on portraits that were level, so it is not used.
enum FirstEditHorizonFinder {
    static let dimension = 1100
    /// The share of all columns that must lie on the same line.
    static let neededShare = 0.48
    /// The answer must follow known turns of the same picture this closely.
    static let allowedError = 0.35
    static let checkTurns = [-3.0, -1.5, 1.5, 3]
    private static let reach = 9.0
    private static let step = 0.1

    static func horizon(in image: CGImage, isCancelled: () -> Bool = { Task.isCancelled }) throws -> FirstEditHorizon? {
        func line(turnedBy degrees: Double, keeping share: Double) throws -> Line? {
            if isCancelled() { throw CancellationError() }
            return Gray(image, turnedBy: degrees, keeping: share).flatMap(longestLine)
        }
        guard let found = try line(turnedBy: 0, keeping: 1), found.share >= neededShare else { return nil }
        // An edge that only looks like a line does not turn with the picture.
        for turn in checkTurns {
            guard let turned = try line(turnedBy: turn, keeping: 0.88),
                  abs(turned.degrees - found.degrees - turn) <= allowedError else { return nil }
        }
        return FirstEditHorizon(degrees: found.degrees, y: found.y)
    }

    struct Line {
        var degrees: Double
        var y: Double
        var share: Double
    }

    /// The brightness of the picture, turned clockwise around its middle.
    struct Gray {
        let width: Int
        let height: Int
        let values: [UInt8]

        init?(_ image: CGImage, turnedBy degrees: Double, keeping share: Double) {
            let scale = Double(dimension) / Double(max(image.width, image.height, 1))
            let fullWidth = Double(image.width) * scale, fullHeight = Double(image.height) * scale
            let width = Int(fullWidth * share), height = Int(fullHeight * share)
            guard width >= 32, height >= 32 else { return nil }
            var values = [UInt8](repeating: 0, count: width * height)
            let isDrawn = values.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
                ) else { return false }
                context.interpolationQuality = .high
                context.translateBy(x: Double(width) / 2, y: Double(height) / 2)
                context.rotate(by: -degrees * .pi / 180)
                context.draw(image, in: CGRect(
                    x: -fullWidth / 2, y: -fullHeight / 2, width: fullWidth, height: fullHeight
                ))
                return true
            }
            guard isDrawn else { return nil }
            self.width = width
            self.height = height
            self.values = values
        }
    }

    /// Every column votes for the lines that its edges can lie on.
    static func longestLine(in gray: Gray) -> Line? {
        let width = gray.width, height = gray.height, columns = Array(stride(from: 6, to: width - 6, by: 3))
        // Edges to brighter and to darker are kept apart: a line is one of them.
        var edges: [[(x: Double, y: Double, column: Int32)]] = [[], []]
        var level = [Double](repeating: 0, count: height), slope = level
        gray.values.withUnsafeBufferPointer { values in
            for (index, x) in columns.enumerated() {
                var strongest = 0.0
                for y in 0..<height {
                    var sum = 0
                    for offset in -5...5 { sum += Int(values[y * width + x + offset]) }
                    level[y] = Double(sum) / 11
                }
                for y in 4..<(height - 4) {
                    let below = level[y + 1] + level[y + 2] + level[y + 3], above = level[y - 1] + level[y - 2] + level[y - 3]
                    slope[y] = (below - above) / 3
                    strongest = max(strongest, abs(slope[y]))
                }
                let floor = max(4, strongest * 0.22)
                for y in Int(0.08 * Double(height))..<Int(0.92 * Double(height)) {
                    let size = abs(slope[y])
                    guard size > floor, size >= abs(slope[y - 1]), size > abs(slope[y + 1]) else { continue }
                    edges[slope[y] > 0 ? 1 : 0].append((Double(x), Double(y), Int32(index)))
                }
            }
        }
        let middle = Double(width) / 2
        var votes = [Int32](repeating: 0, count: height), last = votes
        var best: (angle: Double, y: Int, votes: Int32) = (0, 0, 0)
        for tick in -Int(reach / step)...Int(reach / step) {
            let angle = Double(tick) * step, rise = tan(angle * .pi / 180)
            for side in edges {
                votes.withUnsafeMutableBufferPointer { votes in
                    last.withUnsafeMutableBufferPointer { last in
                        for y in 0..<height {
                            votes[y] = 0
                            last[y] = -1
                        }
                        side.withUnsafeBufferPointer { side in
                            for edge in side {
                                let y = Int((edge.y - rise * (edge.x - middle)).rounded())
                                guard y >= -1, y <= height else { continue }
                                for row in max(0, y - 1)...min(height - 1, y + 1) where last[row] != edge.column {
                                    last[row] = edge.column
                                    votes[row] += 1
                                }
                            }
                        }
                        for y in 0..<height where votes[y] > best.votes { best = (angle, y, votes[y]) }
                    }
                }
            }
        }
        guard best.votes > 0 else { return nil }
        return Line(
            degrees: best.angle, y: Double(best.y) / Double(height), share: Double(best.votes) / Double(columns.count)
        )
    }
}
