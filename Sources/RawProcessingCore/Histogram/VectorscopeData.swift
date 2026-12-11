import Foundation

/// A Cb/Cr density map of an image's rendered pixels, using BT.709 Y'CbCr
/// on gamma-encoded sRGB values. Each axis spans `-chromaExtent...chromaExtent`;
/// the grid is square, `gridSize` bins per side, stored row-major with row 0
/// at `Cr = -chromaExtent` and column 0 at `Cb = -chromaExtent`.
///
/// Fully saturated BT.709 colors reach a chroma radius of about 0.6 (green
/// and magenta), past the ±0.5 range of each single axis, so the extent is
/// 0.625 to keep the whole sRGB gamut on the plot.
///
/// The vectorscope convention puts Cb on the horizontal axis and Cr on the
/// vertical axis (Cr up), so a hue's angle is `atan2(Cr, Cb)`.
public struct VectorscopeData: Equatable, Sendable {
    /// Odd, so the neutral point `(0, 0)` sits at the center of one cell.
    public static let defaultGridSize = 129
    public static let chromaExtent = 0.625

    public let gridSize: Int
    public let counts: [Int]
    /// The number of pixels that contributed to `counts`.
    public let sampleCount: Int

    public init(gridSize: Int, counts: [Int], sampleCount: Int) {
        precondition(gridSize > 0 && counts.count == gridSize * gridSize)
        self.gridSize = gridSize
        self.counts = counts
        self.sampleCount = sampleCount
    }

    public static func empty(gridSize: Int = defaultGridSize) -> VectorscopeData {
        VectorscopeData(
            gridSize: gridSize,
            counts: Array(repeating: 0, count: gridSize * gridSize),
            sampleCount: 0
        )
    }

    public func count(column: Int, row: Int) -> Int {
        counts[(row * gridSize) + column]
    }

    /// The grid cell that holds the given chroma coordinates.
    public static func bin(cb: Double, cr: Double, gridSize: Int) -> (column: Int, row: Int) {
        func index(_ value: Double) -> Int {
            let normalized = (value + chromaExtent) / (2 * chromaExtent)
            let scaled = Int((normalized * Double(gridSize)).rounded(.down))
            return min(max(scaled, 0), gridSize - 1)
        }
        return (index(cb), index(cr))
    }

    /// The chroma coordinates at the center of a grid cell.
    public static func chroma(column: Int, row: Int, gridSize: Int) -> (cb: Double, cr: Double) {
        let step = (2 * chromaExtent) / Double(gridSize)
        return (
            (Double(column) + 0.5) * step - chromaExtent,
            (Double(row) + 0.5) * step - chromaExtent
        )
    }
}

/// BT.709 Y'CbCr math and the reference geometry a vectorscope draws.
public enum VectorscopeMath {
    public static let lumaRed = 0.2126
    public static let lumaGreen = 0.7152
    public static let lumaBlue = 0.0722

    /// Converts gamma-encoded RGB in `0...1` to BT.709 chroma in `-0.5...0.5`.
    public static func chroma(red: Double, green: Double, blue: Double) -> (cb: Double, cr: Double) {
        let luma = (lumaRed * red) + (lumaGreen * green) + (lumaBlue * blue)
        let cb = (blue - luma) / (2 * (1 - lumaBlue))
        let cr = (red - luma) / (2 * (1 - lumaRed))
        return (cb, cr)
    }

    /// The hue angle in degrees, `0..<360`, counter-clockwise from +Cb.
    public static func angleDegrees(cb: Double, cr: Double) -> Double {
        let degrees = atan2(cr, cb) * 180 / .pi
        let wrapped = degrees < 0 ? degrees + 360 : degrees
        // A tiny negative angle can round up to exactly 360 after wrapping.
        return wrapped >= 360 ? 0 : wrapped
    }

    /// The conventional skin-tone line: about 123° counter-clockwise from +Cb
    /// (between the red and yellow targets). Most skin tones, regardless of
    /// complexion, fall close to this line.
    public static let skinToneAngleDegrees = 123.0

    public struct Target: Equatable, Sendable {
        /// A stable identifier (R, Mg, B, Cy, G, Yl); not shown in the UI.
        public let label: String
        public let cb: Double
        public let cr: Double
    }

    /// The six primary/secondary targets at the given signal level (`0.75`
    /// for the common 75% color bars).
    public static func targets(level: Double = 0.75) -> [Target] {
        let colors: [(String, Double, Double, Double)] = [
            ("R", 1, 0, 0),
            ("Mg", 1, 0, 1),
            ("B", 0, 0, 1),
            ("Cy", 0, 1, 1),
            ("G", 0, 1, 0),
            ("Yl", 1, 1, 0),
        ]
        return colors.map { label, red, green, blue in
            let point = chroma(red: red * level, green: green * level, blue: blue * level)
            return Target(label: label, cb: point.cb, cr: point.cr)
        }
    }
}
