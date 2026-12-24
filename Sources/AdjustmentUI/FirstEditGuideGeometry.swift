import CoreGraphics
import EditorCore
import SwiftUI

/// The guide lines in a unit square, from the top left.
public enum FirstEditGuideGeometry {
    static let golden = 0.381966011250105

    public static func lines(for guide: FirstEditGuide, isTall: Bool, spiralTurn: Int, horizonHeight: Double? = nil) -> [[CGPoint]] {
        func grid(_ positions: [Double]) -> [[CGPoint]] {
            positions.flatMap { position in [
                [CGPoint(x: position, y: 0), CGPoint(x: position, y: 1)],
                [CGPoint(x: 0, y: position), CGPoint(x: 1, y: position)]
            ] }
        }
        switch guide {
        case .off: return []
        case .horizon:
            guard let height = horizonHeight else { return levelLines(6) }
            return (0...1).contains(height) ? [[CGPoint(x: 0, y: height), CGPoint(x: 1, y: height)]] : []
        case .golden: return grid([golden, 1 - golden])
        case .thirds: return grid([1.0 / 3, 2.0 / 3])
        case .centered: return grid([0.5])
        case .spiral: return [spiral(isTall: isTall, turn: spiralTurn)]
        }
    }

    /// Level lines at equal distances, to compare the picture with.
    static func levelLines(_ parts: Int) -> [[CGPoint]] {
        (1..<parts).map { [CGPoint(x: 0, y: Double($0) / Double(parts)), CGPoint(x: 1, y: Double($0) / Double(parts))] }
    }

    /// Quarter circles in ever smaller squares of a golden rectangle, stretched
    /// to the frame. `turn` picks one of the four corners it can wind into.
    static func spiral(isTall: Bool, turn: Int) -> [CGPoint] {
        let ratio = (1 + 5.0.squareRoot()) / 2
        var x = 0.0, y = 0.0, width = ratio, height = 1.0, points: [CGPoint] = []
        for step in 0..<9 {
            let side = min(width, height)
            let start: CGPoint, end: CGPoint, center: CGPoint
            switch step % 4 {
            case 0:
                start = CGPoint(x: x, y: y + side); end = CGPoint(x: x + side, y: y)
                center = CGPoint(x: x + side, y: y + side)
                x += side; width -= side
            case 1:
                start = CGPoint(x: x, y: y); end = CGPoint(x: x + side, y: y + side)
                center = CGPoint(x: x, y: y + side)
                y += side; height -= side
            case 2:
                start = CGPoint(x: x + width, y: y); end = CGPoint(x: x + width - side, y: y + side)
                center = CGPoint(x: x + width - side, y: y)
                width -= side
            default:
                start = CGPoint(x: x + width, y: y + height); end = CGPoint(x: x, y: y + height - side)
                center = CGPoint(x: x + width, y: y + height - side)
                height -= side
            }
            for part in 0...16 {
                let angle = Double(part) / 16 * .pi / 2, across = cos(angle), along = sin(angle)
                points.append(CGPoint(
                    x: center.x + (start.x - center.x) * across + (end.x - center.x) * along,
                    y: center.y + (start.y - center.y) * across + (end.y - center.y) * along
                ))
            }
        }
        return points.map { point in
            var unit = CGPoint(x: point.x / ratio, y: point.y)
            if isTall { unit = CGPoint(x: unit.y, y: unit.x) }
            return CGPoint(x: turn & 1 == 1 ? 1 - unit.x : unit.x, y: turn & 2 == 2 ? 1 - unit.y : unit.y)
        }
    }

    static func path(
        for guide: FirstEditGuide, in frame: CGRect, spiralTurn: Int, horizonHeight: Double? = nil
    ) -> Path {
        path(of: lines(
            for: guide, isTall: frame.height > frame.width, spiralTurn: spiralTurn, horizonHeight: horizonHeight
        ), in: frame)
    }

    static func path(of lines: [[CGPoint]], in frame: CGRect) -> Path {
        Path { path in
            for line in lines {
                path.addLines(line.map {
                    CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height)
                })
            }
        }
    }
}
