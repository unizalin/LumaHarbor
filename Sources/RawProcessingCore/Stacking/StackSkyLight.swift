import Foundation

/// How bright the sky of the reference is, so that the other frames can be
/// matched to it. A car, thin clouds or the dawn light some frames more than
/// others, and a frame that ends inside the picture would leave a line there
/// that shows as soon as somebody edits the photo.
package final class StackSkyLight: Sendable {
    /// What a frame lacks at every place of a coarse grid.
    package struct Difference: Sendable {
        fileprivate let cell: Int
        fileprivate let columns: Int
        fileprivate let rows: Int
        /// Red, green and blue, and how far the frame can be used there, from 0 to 1.
        fileprivate let values: [SIMD4<Float>]
        /// The cells that cannot be matched: a lamp shines in only one of the two.
        package let unlike: Set<Int>
        /// Whether one of them is far brighter than the sky. A piece of the
        /// ridge at a rough border is not.
        package let hasLamp: Bool

        /// One row of the grid, stretched smoothly over the picture.
        func row(_ y: Int) -> Row {
            let fy = min(Float(rows - 1), max(0, (Float(y) + 0.5) / Float(cell) - 0.5))
            let y0 = Int(fy), y1 = min(rows - 1, y0 + 1), t = fy - Float(y0)
            return Row(cell: Float(cell), values: (0..<columns).map { x in
                values[y0 * columns + x] * (1 - t) + values[y1 * columns + x] * t
            })
        }

        struct Row {
            fileprivate let cell: Float
            fileprivate let values: [SIMD4<Float>]

            @inline(__always)
            subscript(_ x: Int) -> SIMD4<Float> {
                let fx = min(Float(values.count - 1), max(0, (Float(x) + 0.5) / cell - 0.5))
                let x0 = Int(fx), x1 = min(values.count - 1, x0 + 1)
                return values[x0] + (values[x1] - values[x0]) * (fx - Float(x0))
            }
        }
    }

    private let width: Int
    private let height: Int
    private let cell: Int
    private let step: Int
    private let openSky: StackPlane?
    /// The reference at every `step` pixels, not a number on the ground.
    private let samples: [SIMD4<Float>]
    private var sampleColumns: Int { (width + step - 1) / step }
    /// How bright the sky of the reference typically is.
    private let skyLight: Float

    /// - Parameter sky: The ground does not move with the stars and does not
    ///   count. `nil` is all sky.
    package init(reference: StackImage, sky: StackPlane?) {
        width = reference.width
        height = reference.height
        openSky = sky?.openSky(margin: 2)
        cell = max(32, max(width, height) / 64)
        step = max(1, cell / 20)
        let step = step, width = width, height = height, open = openSky
        samples = stride(from: 0, to: height, by: step).flatMap { y in
            stride(from: 0, to: width, by: step).map { x in
                let isSky = open.map { $0.value(at: SIMD2(Double(x), Double(y)), width: width, height: height) > 0 } ?? true
                return isSky ? wide(reference.pixels[y * width + x]) : SIMD4(repeating: .nan)
            }
        }
        skyLight = stackMedian(samples.lazy.filter { !$0.x.isNaN }.map { ($0.x + $0.y + $0.z) / 3 })
    }

    /// - Parameter grid: Where each pixel of the reference lies in the frame.
    package func difference(to frame: StackImage, grid: StackWarpGrid) -> Difference {
        let columns = (width + cell - 1) / cell, rows = (height + cell - 1) / cell, sampleColumns = self.sampleColumns
        let found = StackCollector<Cell>()
        stackRows(rows, chunk: 1) { part in
            for row in part {
                var cells = [[SIMD3<Float>]](repeating: [], count: columns), quarters = [[Float]](repeating: [], count: columns * 4)
                let first = (row * self.cell + self.step - 1) / self.step * self.step
                for y in stride(from: first, to: min(self.height, (row + 1) * self.cell), by: self.step) {
                    grid.forEach(row: y, width: self.width) { x, point in
                        guard x % self.step == 0 else { return }
                        let here = self.samples[y / self.step * sampleColumns + x / self.step]
                        guard !here.x.isNaN,
                              self.openSky.map({ $0.value(at: SIMD2<Double>(point), width: self.width, height: self.height) > 0 }) ?? true,
                              let there = frame.sample(point.x, point.y) else { return }
                        // The same stars are in both, so only the light of the sky is left.
                        let lack = here - there
                        let column = x / self.cell
                        cells[column].append(SIMD3(lack.x, lack.y, lack.z))
                        quarters[column * 4 + (y % self.cell * 2 / self.cell) * 2 + x % self.cell * 2 / self.cell].append((lack.x + lack.y + lack.z) / 3)
                    }
                }
                let enough = self.cell / self.step * (self.cell / self.step) / 5
                found.append(cells.enumerated().compactMap { column, cell in
                    let parts = quarters[column * 4..<column * 4 + 4]
                    guard cell.count >= enough || parts.contains(where: { $0.count * 4 >= enough }) else { return nil }
                    let red = stackMedian(cell.map(\.x)), green = stackMedian(cell.map(\.y)), blue = stackMedian(cell.map(\.z))
                    let light = parts.flatMap { $0 }, middle = stackMedian(light)
                    return Cell(
                        index: row * columns + column, lack: cell.count >= enough ? SIMD4(red, green, blue, 0) : nil,
                        quarters: parts.map { $0.count * 4 >= enough ? stackMedian($0) : nil },
                        noise: 1.4826 * stackMedian(light.map { abs($0 - middle) })
                    )
                })
            }
        }
        return match(found.all, columns, rows)
    }

    private struct Cell {
        let index: Int
        let lack: SIMD4<Float>?
        /// The brightness that lacks in each quarter.
        let quarters: [Float?]
        let noise: Float
    }

    /// The light of a sky changes slowly from place to place. The glow of a
    /// lamp does not, so a coarse grid would leave dark and bright patches.
    private func match(_ cells: [Cell], _ columns: Int, _ rows: Int) -> Difference {
        // In a sky without lamps, also with northern lights, no quarter is
        // further off than 2.5 times the noise. A lamp reaches 10 and more.
        let limit = max(3 * stackMedian(cells.map(\.noise)), 0.5 * skyLight)
        var values = [SIMD4<Float>?](repeating: nil, count: columns * rows), unlike: Set<Int> = []
        for cell in cells { values[cell.index] = cell.lack }
        var strongest: Float = 0
        while true {
            let smooth = Self.smooth(values, columns, rows)
            let grid = Difference(cell: cell, columns: columns, rows: rows, values: smooth, unlike: unlike, hasLamp: false)
            // Far from the lamp the light fits only after it is out of the grid.
            let more = cells.filter { cell in
                guard !unlike.contains(cell.index) else { return false }
                let most = (0..<4).reduce(Float(0)) { most, quarter in
                    guard let lack = cell.quarters[quarter] else { return most }
                    let row = grid.row(cell.index / columns * self.cell + (quarter / 2 * 2 + 1) * self.cell / 4)
                    let there = row[cell.index % columns * self.cell + (quarter % 2 * 2 + 1) * self.cell / 4]
                    return max(most, abs(lack - (there.x + there.y + there.z) / 3))
                }
                strongest = max(strongest, most)
                return most > limit
            }
            if more.isEmpty {
                return Difference(
                    cell: self.cell, columns: columns, rows: rows, values: Self.fading(smooth, unlike, columns), unlike: unlike,
                    hasLamp: strongest > max(limit, 3 * skyLight)
                )
            }
            for cell in more {
                values[cell.index] = nil
                unlike.insert(cell.index)
            }
        }
    }

    /// The cells of a photo where a lamp shines.
    package struct Lamps: Sendable {
        private let cell: Int
        private let columns: Int
        private let isLit: [Bool]

        /// - Parameter difference: Where the numbers of the cells come from.
        package init(_ cells: Set<Int>, of difference: Difference) {
            cell = difference.cell
            columns = difference.columns
            isLit = StackSkyLight.fading(difference.values, cells, difference.columns).map { $0.w == 0 }
        }

        @inline(__always)
        func contains(_ x: Int, _ y: Int) -> Bool { isLit[y / cell * columns + x / cell] }
    }

    /// The glow ends beside the cells where it is strong.
    private static func fading(_ cells: [SIMD4<Float>], _ unlike: Set<Int>, _ columns: Int) -> [SIMD4<Float>] {
        cells.enumerated().map { index, cell in
            let isNear = unlike.contains { abs($0 / columns - index / columns) <= 1 && abs($0 % columns - index % columns) <= 1 }
            return SIMD4(cell.x, cell.y, cell.z, isNear ? 0 : 1)
        }
    }

    /// Fills the gaps from the cells around them and takes the noise out.
    private static func smooth(_ cells: [SIMD4<Float>?], _ columns: Int, _ rows: Int) -> [SIMD4<Float>] {
        var cells = cells
        func around(_ i: Int) -> SIMD4<Float>? {
            var sum = SIMD4<Float>.zero, count: Float = 0
            for y in max(0, i / columns - 1)...min(rows - 1, i / columns + 1) {
                for x in max(0, i % columns - 1)...min(columns - 1, i % columns + 1) {
                    if let value = cells[y * columns + x] { sum += value; count += 1 }
                }
            }
            return count > 0 ? sum / count : nil
        }
        guard cells.contains(where: { $0 != nil }) else { return [SIMD4<Float>](repeating: .zero, count: cells.count) }
        while cells.contains(where: { $0 == nil }) {
            let next = cells.indices.map { cells[$0] ?? around($0) }
            cells = next
        }
        return cells.indices.map { around($0)! }
    }
}
