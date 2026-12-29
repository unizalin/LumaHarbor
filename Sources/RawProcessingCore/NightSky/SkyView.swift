import Foundation
import simd

/// Which part of the sky a photo shows: where the camera looked, how it was
/// turned, and how the lens draws. Places are pixels from the top left.
public struct SkyView: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// Turns a direction in the sky to the camera: x to the right, y down and
    /// z into the picture.
    package var turn: simd_double3x3
    /// The focal length in pixels.
    package var focal: Double
    /// What the lens still bends after its correction.
    var lens = StackLens()

    init(width: Int, height: Int, turn: simd_double3x3, focal: Double, lens: StackLens = StackLens()) {
        self.width = width
        self.height = height
        self.turn = turn
        self.focal = focal
        self.lens = lens
    }

    package init(width: Int, height: Int, turn: simd_double3x3, focal: Double, second: Double, fourth: Double) {
        self.init(width: width, height: height, turn: turn, focal: focal, lens: StackLens(second: second, fourth: fourth))
    }

    /// What the lens still bends after its correction.
    package var bend: SIMD2<Double> { SIMD2(lens.second, lens.fourth) }

    private var center: SIMD2<Double> { SIMD2(Double(width - 1), Double(height - 1)) / 2 }

    /// `nil` behind the camera and far beside the picture, where no lens draws.
    public func place(of direction: SIMD3<Double>) -> SIMD2<Double>? {
        let p = turn * direction
        guard p.z > 0.12, !lens.folds(at: SIMD2(p.x, p.y) / p.z) else { return nil }
        return center + focal * lens.bent(SIMD2(p.x, p.y) / p.z)
    }

    public func direction(at place: SIMD2<Double>) -> SIMD3<Double> {
        let p = lens.straight((place - center) / focal)
        return turn.transpose * simd_normalize(SIMD3(p.x, p.y, 1))
    }

    public func contains(_ place: SIMD2<Double>) -> Bool {
        place.x >= 0 && place.y >= 0 && place.x <= Double(width - 1) && place.y <= Double(height - 1)
    }

    /// The direction in the middle of the picture.
    public var middle: SIMD3<Double> { SIMD3(turn[0].z, turn[1].z, turn[2].z) }

    /// From the middle to a corner, as an angle in radians.
    var reach: Double { atan(simd_length(center) / focal) }

    /// The same sky in a picture of another size with the same sides.
    public func scaled(toWidth width: Int, height: Int) -> SkyView {
        var result = SkyView(width: width, height: height, turn: turn, focal: focal, lens: lens)
        result.focal = focal * Double(max(width, height)) / Double(max(self.width, self.height))
        return result
    }
}

private extension StackLens {
    /// Whether the terms bend this place back over the picture. They only hold
    /// inside the picture and a little beyond.
    func folds(at p: SIMD2<Double>) -> Bool {
        let r = simd_length_squared(p)
        // Where the distances grow the least on the way there.
        let least = fourth > 0 ? min(r, max(0, -0.3 * second / fourth)) : r
        return 1 + 3 * second * least + 5 * fourth * least * least <= 0
    }
}
