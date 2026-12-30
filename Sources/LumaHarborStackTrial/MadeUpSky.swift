import Foundation
import RawProcessingCore
import simd

/// The stars of a photo in any direction, as untidy as real ones: some are
/// missing, some lights are no stars, and the lens bends.
package struct MadeUpSky {
    package let view: SkyView
    package let lights: [SkyLight]
    package let focals: [Double]
    package let starCount: Int

    /// - Parameter isInvented: No light is a real star.
    package init(catalog: StarCatalog, seed: UInt64, millimeters: Double, width: Int = 7008, height: Int = 4672, isInvented: Bool = false) {
        var random = Numbers(state: seed &* 7919 &+ 17)
        let axis = simd_normalize(SIMD3(random.bell(), random.bell(), random.bell()))
        let turn = simd_double3x3(simd_quatd(angle: random.even(0, 2 * .pi), axis: axis))
        let tall = random.even(0, 1) < 0.3, w = tall ? height : width, h = tall ? width : height
        let nominal = millimeters / 43.267 * Double(w * w + h * h).squareRoot()
        view = SkyView(width: w, height: h, turn: turn, focal: nominal * random.even(0.955, 1.045), second: random.even(-0.05, 0.02), fourth: random.even(-0.004, 0.004))
        focals = [nominal]
        // Dark ground at the lower edge, with a few lamps on it.
        let ground = Double(h) * (1 - random.even(0, 0.35))
        var lights: [SkyLight] = [], count = 0
        if !isInvented {
            for star in catalog.stars {
                guard let place = view.place(of: star.direction), view.contains(place), place.y < ground else { continue }
                // Thin clouds and twinkling change the light, and some stars are lost.
                guard random.even(0, 1) > 0.12 else { continue }
                count += 1
                let light = pow(10, -0.4 * (max(star.magnitude, 0.6) + 0.3 * random.bell()))
                lights.append(SkyLight(place: place + SIMD2(random.bell(), random.bell()) * 1.2, light: light))
            }
        }
        starCount = count
        let faint = isInvented ? 900 : 500
        for _ in 0..<faint {
            let place = SIMD2(random.even(0, Double(w)), random.even(0, ground))
            // As many of each brightness as in a real sky.
            let magnitude = min(7.5, 7.5 + log10(max(1e-6, random.even(0, 1))) / 0.5)
            lights.append(SkyLight(place: place, light: pow(10, -0.4 * (isInvented ? magnitude : max(5.5, magnitude)))))
        }
        // Planets, planes and lamps.
        for i in 0..<5 {
            let place = SIMD2(random.even(0, Double(w)), i < 3 ? random.even(0, ground) : random.even(ground, Double(h)))
            lights.append(SkyLight(place: place, light: pow(10, -0.4 * random.even(-1, 3))))
        }
        self.lights = lights
    }

    /// A finished stack of this part of the sky, small enough for a test. A star
    /// like the Sun has the colour `sun`, and the others follow from the table.
    package static func stack(_ view: SkyView, catalog: StarCatalog, sun: SIMD3<Double>, slope: SIMD2<Double> = SIMD2(-0.24, 0.63)) -> StackImage {
        var random = Numbers(state: 5)
        let image = StackImage(width: view.width, height: view.height)
        var values = (0..<view.width * view.height).map { _ in
            SIMD3(0.012 + 0.0004 * random.bell(), 0.014 + 0.0004 * random.bell(), 0.011 + 0.0004 * random.bell())
        }
        for star in catalog.stars {
            guard let place = view.place(of: star.direction), view.contains(place) else { continue }
            let color = (star.color ?? 0.65) - 0.65
            let light = 1.1 * pow(10, -0.4 * (star.magnitude - 2)) * sun * SIMD3(exp(-slope.x * color), 1, exp(-slope.y * color))
            for y in max(0, Int(place.y) - 7)...min(view.height - 1, Int(place.y) + 7) {
                for x in max(0, Int(place.x) - 7)...min(view.width - 1, Int(place.x) + 7) {
                    values[y * view.width + x] += light * exp(-simd_distance_squared(SIMD2(Double(x), Double(y)), place) / (2 * 1.3 * 1.3))
                }
            }
        }
        // The camera cannot tell more light than this.
        for (i, value) in values.enumerated() { image.pixels[i] = narrow(SIMD4(SIMD3<Float>(simd_min(value, SIMD3(repeating: 1.6))), 0)) }
        return image
    }

    /// The largest distance, in degrees, between where both views show the
    /// middle and the corners of the picture.
    package func error(of other: SkyView) -> Double {
        let w = Double(view.width), h = Double(view.height)
        return [SIMD2(w / 2, h / 2), SIMD2(0, 0), SIMD2(w, 0), SIMD2(0, h), SIMD2(w, h)].map {
            acos(min(1, simd_dot(view.direction(at: $0), other.direction(at: $0)))) * 180 / .pi
        }.max()!
    }

    private struct Numbers {
        var state: UInt64
        private mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func even(_ low: Double, _ high: Double) -> Double { low + (high - low) * Double(next() >> 11) / Double(1 << 53) }
        mutating func bell() -> Double { (-2 * log(max(1e-300, even(0, 1)))).squareRoot() * cos(2 * .pi * even(0, 1)) }
    }
}
