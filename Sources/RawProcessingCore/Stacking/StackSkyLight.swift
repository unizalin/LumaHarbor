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
        fileprivate let values: [SIMD4<Float>]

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
    }

    /// - Parameter grid: Where each pixel of the reference lies in the frame.
    package func difference(to frame: StackImage, grid: StackWarpGrid) -> Difference {
        let columns = (width + cell - 1) / cell, rows = (height + cell - 1) / cell, sampleColumns = self.sampleColumns
        let found = StackCollector<(index: Int, lack: SIMD4<Float>)>()
        stackRows(rows, chunk: 1) { part in
            for row in part {
                var cells = [[SIMD3<Float>]](repeating: [], count: columns)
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
                        cells[x / self.cell].append(SIMD3(lack.x, lack.y, lack.z))
                    }
                }
                let enough = self.cell / self.step * (self.cell / self.step) / 5
                found.append(cells.enumerated().filter { $0.element.count >= enough }.map { column, cell in
                    let red = stackMedian(cell.map(\.x)), green = stackMedian(cell.map(\.y)), blue = stackMedian(cell.map(\.z))
                    return (row * columns + column, SIMD4(red, green, blue, 0))
                })
            }
        }
        var values = [SIMD4<Float>?](repeating: nil, count: columns * rows)
        for (index, lack) in found.all { values[index] = lack }
        return Difference(cell: cell, columns: columns, rows: rows, values: Self.smooth(values, columns, rows))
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
