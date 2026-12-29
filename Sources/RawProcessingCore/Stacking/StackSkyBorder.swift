import Foundation

/// The sky model sees a small, dark photo, so its border may lie many pixels
/// beside the ridge. The brightness on both sides shows where it really is.
package enum StackSkyBorder {
    /// - Parameters:
    ///   - model: 1 is sky, 0 is ground, of any size.
    ///   - light: The brightness of photos that show the ground sharply.
    /// - Returns: The border at the size of `light`. Where sky and ground look
    ///   the same it stays as it was.
    package static func snapped(_ model: StackPlane, to light: StackPlane) -> StackPlane {
        let width = light.width, height = light.height
        var stretched: [Float] = []
        stretched.reserveCapacity(width * height)
        for y in 0..<height {
            let row = StackPlaneRow(model, y: y, height: height, width: width)
            for x in 0..<width { stretched.append(row[x]) }
        }
        let start = StackPlane(width: width, height: height, pixels: stretched)
        // How far the model may be wrong.
        let reach = max(4, max(width, height) * 15 / 1000)
        let calm = light.boxBlurred(radius: 1)
        let ground = StackPlane(width: width, height: height, pixels: stretched.map { 1 - $0 })
        guard let above = Side(start.openSky(margin: reach), calm, radius: 3 * reach),
              let below = Side(ground.openSky(margin: reach), calm, radius: 3 * reach) else { return start }
        for i in stretched.indices where above.sure[i] == 0 && below.sure[i] == 0 {
            let (sky, skySpread) = above.look(i)
            // What is near may be wrong itself, then all of the ground counts.
            guard let dark = [below.look(i), below.all].first(where: { abs(sky - $0.mean) > 2.5 * (skySpread + $0.spread) })?.mean else { continue }
            let t = min(1, max(0, ((calm.pixels[i] - dark) / (sky - dark) - 0.3) / 0.4))
            stretched[i] = t * t * (3 - 2 * t)
        }
        return StackPlane(width: width, height: height, pixels: stretched)
    }

    /// How sky or ground looks around every pixel.
    private struct Side {
        let sure: [Float]
        private let weights: [Float]
        private let sums: [Float]
        private let squares: [Float]
        let all: (mean: Float, spread: Float)

        init?(_ sure: StackPlane, _ light: StackPlane, radius: Int) {
            var count = 0.0, sum = 0.0, square = 0.0
            for i in sure.pixels.indices where sure.pixels[i] > 0 {
                let value = Double(light.pixels[i])
                count += 1
                sum += value
                square += value * value
            }
            guard count > 0 else { return nil }
            all = (Float(sum / count), Float(max(0, square / count - sum / count * sum / count).squareRoot()))
            func around(_ value: (Int) -> Float) -> [Float] {
                StackPlane(width: light.width, height: light.height, pixels: light.pixels.indices.map(value)).boxBlurred(radius: radius).pixels
            }
            self.sure = sure.pixels
            weights = around { sure.pixels[$0] }
            sums = around { sure.pixels[$0] * light.pixels[$0] }
            squares = around { sure.pixels[$0] * light.pixels[$0] * light.pixels[$0] }
        }

        func look(_ i: Int) -> (mean: Float, spread: Float) {
            // Too little of it is near.
            guard weights[i] > 0.02 else { return all }
            let mean = sums[i] / weights[i]
            return (mean, max(0, squares[i] / weights[i] - mean * mean).squareRoot())
        }
    }
}
