import Foundation
import simd

/// Where a point of one frame lies in another one, in pixels of the full-size
/// picture. All frames share the lens, so a point is first freed from what the
/// lens bends, then projected, then bent again.
package struct StackTransform: Equatable, Sendable {
    /// Points are moved and scaled to about -1...1 first, which keeps the
    /// equations well-behaved.
    var center: SIMD2<Double>
    var scale: Double
    var projection: simd_double3x3
    var lens = StackLens()

    static func identity(width: Int, height: Int, lens: StackLens = StackLens()) -> StackTransform {
        StackTransform(
            center: SIMD2(Double(width - 1) / 2, Double(height - 1) / 2),
            scale: Double(max(width, height)) / 2, projection: matrix_identity_double3x3, lens: lens
        )
    }

    package func callAsFunction(_ point: SIMD2<Double>) -> SIMD2<Double> {
        let p = straight(point)
        let q = projection * SIMD3(p.x, p.y, 1)
        // Behind the camera: far outside every picture.
        guard q.z > 1e-6 else { return SIMD2(-1e6, -1e6) }
        return lens.bent(SIMD2(q.x, q.y) / q.z) * scale + center
    }

    /// The point without the lens, in the scaled coordinates.
    func straight(_ point: SIMD2<Double>) -> SIMD2<Double> { lens.straight((point - center) / scale) }

    /// First this map, then the other one.
    package func followed(by next: StackTransform) -> StackTransform {
        var result = self
        result.projection = next.projection * projection
        return result
    }

    /// The same way in a picture of half the size.
    var halfSize: StackTransform { shrunk(by: 2) }

    /// The same way in a picture in which one pixel stands for this many in a row.
    func shrunk(by factor: Int) -> StackTransform {
        var result = self
        result.center = (center - Double(factor - 1) / 2) / Double(factor)
        result.scale = scale / Double(factor)
        return result
    }

    package var inverse: StackTransform {
        var result = self
        result.projection = projection.inverse
        return result
    }
}

/// What the lens still bends after its correction, the same for all frames.
package struct StackLens: Equatable, Sendable {
    var second = 0.0
    var fourth = 0.0

    func bent(_ p: SIMD2<Double>) -> SIMD2<Double> {
        let r = simd_length_squared(p)
        // The terms only hold inside the picture.
        guard r < 9 else { return p * 10 }
        return p * (1 + second * r + fourth * r * r)
    }

    func straight(_ bent: SIMD2<Double>) -> SIMD2<Double> {
        guard second != 0 || fourth != 0 else { return bent }
        var p = bent
        for _ in 0..<8 {
            let r = simd_length_squared(p)
            p = bent / (1 + second * r + fourth * r * r)
        }
        return p
    }
}

/// A transform sampled every few pixels, which is fast to read and exact to
/// far less than a hundredth of a pixel for these smooth maps.
package struct StackWarpGrid: Sendable {
    static let step = 16
    let columns: Int
    let nodes: [SIMD2<Float>]

    /// - Parameter share: 0 leaves every point where it is, 1 is the whole way.
    package init(_ transform: StackTransform, width: Int, height: Int, share: Double = 1) {
        columns = width / Self.step + 2
        let rows = height / Self.step + 2
        var nodes: [SIMD2<Float>] = []
        nodes.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let point = SIMD2(Double(column * Self.step), Double(row * Self.step))
                nodes.append(SIMD2<Float>(point + (transform(point) - point) * share))
            }
        }
        self.nodes = nodes
    }

    /// Calls `body` with every x of a row and the point it maps to.
    @inline(__always)
    func forEach(row y: Int, width: Int, _ body: (Int, SIMD2<Float>) -> Void) {
        nodes.withUnsafeBufferPointer { nodes in
            let top = nodes.baseAddress! + (y / Self.step) * columns
            let bottom = top + columns
            let t = Float(y % Self.step) / Float(Self.step)
            var x = 0, column = 0
            while x < width {
                let left = top[column] + (bottom[column] - top[column]) * t
                let right = top[column + 1] + (bottom[column + 1] - top[column + 1]) * t
                let slope = (right - left) / Float(Self.step)
                for k in 0..<min(Self.step, width - x) { body(x + k, left + slope * Float(k)) }
                x += Self.step
                column += 1
            }
        }
    }
}
