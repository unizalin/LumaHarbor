import Foundation
import simd

/// The light of one star in a photo.
package struct StarLight: Sendable {
    /// Red, green and blue without the sky around it.
    package var light: SIMD3<Double>
    /// The brightest pixel, above black.
    package var peak: SIMD3<Double>
    /// How much the sky around it varies, for the whole star.
    package var noise: SIMD3<Double>
}

extension NightSkyPhoto {
    /// Adds up the light within `radius` pixels.
    package func starLight(at place: SIMD2<Double>, radius: Int = 7) -> StarLight? {
        let reach = radius + 12, side = 2 * reach + 1, x = Int(place.x.rounded()), y = Int(place.y.rounded())
        guard x >= reach, y >= reach, x + reach < width, y + reach < height else { return nil }
        var values = [UInt16](repeating: 0, count: side * side * 3)
        guard values.withUnsafeMutableBufferPointer({ file.read(x: x - reach, y: y - reach, width: side, height: side, into: $0.baseAddress!) }) else { return nil }
        var ring: [[Float]] = [[], [], []], sum = SIMD3<Double>.zero, peak = SIMD3<Double>.zero, count = 0.0
        for v in -reach...reach {
            for u in -reach...reach {
                let distance = u * u + v * v, i = 3 * ((v + reach) * side + u + reach)
                if distance <= radius * radius {
                    let pixel = SIMD3(Double(values[i]), Double(values[i + 1]), Double(values[i + 2])) - Double(LinearDNG.black)
                    sum += pixel
                    peak = simd_max(peak, pixel)
                    count += 1
                } else if distance >= (radius + 4) * (radius + 4), distance <= reach * reach {
                    for channel in 0..<3 { ring[channel].append(Float(values[i + channel]) - LinearDNG.black) }
                }
            }
        }
        var result = StarLight(light: sum, peak: peak, noise: .zero)
        for channel in 0..<3 {
            let sky = stackMedian(ring[channel]), spread = 1.4826 * stackMedian(ring[channel].map { abs($0 - sky) })
            result.light[channel] -= count * Double(sky)
            result.noise[channel] = Double(spread) * count.squareRoot()
        }
        return result
    }
}

/// What makes the stars of a photo as white as they are.
public struct StarWhite: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// Stars whose colour is in the table.
        case knownStars(count: Int)
        /// The typical colour of all stars, when too few of them are known.
        case allStars(count: Int)
    }

    /// What red, green and blue have to be multiplied by.
    public let factors: SIMD3<Float>
    public let source: Source

    package init(factors: SIMD3<Float>, source: Source) {
        self.factors = factors
        self.source = source
    }
}

/// Finds out what a star like the Sun looks like in this photo, and makes that
/// one white. Blue and red stars are used as well, because it is known how much
/// bluer or redder they have to be.
package struct StarColorFit: Sendable {
    package struct Sample: Sendable {
        /// Known as B-V, `nil` for a star that is not in the table.
        package var color: Double?
        package var light: StarLight

        package init(color: Double?, light: StarLight) {
            self.color = color
            self.light = light
        }

        /// How much red and blue lack against green, as logarithms.
        var lack: SIMD2<Double> { SIMD2(log(light.light.y / light.light.x), log(light.light.y / light.light.z)) }

        /// Whether all three colours can be trusted. Pixels that are too bright
        /// lost some light, and not the same share of every colour.
        var isUsable: Bool {
            let brightest = Double(65535 - LinearDNG.black) / Double(LinearDNG.headroom)
            return all(light.light .> 8 * light.noise) && all(light.light .> 0) && light.peak.max() < 0.7 * brightest
        }
    }

    /// The Sun.
    static let white = 0.65
    /// How fast red gains on green and blue loses, for one step of B-V. Measured
    /// in three series of photos, where it was -0.20 to -0.27 and 0.50 to 0.72.
    static let usualSlope = SIMD2(-0.24, 0.63)
    /// Fewer stars than this say little.
    static let fewest = 8

    /// What a white star lacks, and how that changes with the colour.
    package let lack: SIMD2<Double>
    package let slope: SIMD2<Double>
    package let count: Int

    package init?(_ samples: [Sample]) {
        let known = samples.filter { $0.color != nil && $0.isUsable }
        guard known.count >= Self.fewest else { return nil }
        var lack = SIMD2<Double>.zero, slope = Self.usualSlope
        for channel in 0..<2 {
            var line = SIMD2(Double(stackMedian(known.map { Float($0.lack[channel] - Self.usualSlope[channel] * ($0.color! - Self.white)) })), Self.usualSlope[channel])
            for _ in 0..<30 {
                var equations = LeastSquares(size: 2)
                for sample in known {
                    let x = sample.color! - Self.white, away = (sample.lack[channel] - line.x - line.y * x) / 0.05
                    equations.add([1, x], sample.lack[channel], weight: 1 / (1 + away * away))
                }
                // With few stars, or all of one colour, the slope stays usual.
                equations.add([0, 1], Self.usualSlope[channel], weight: 2)
                guard let next = equations.solve() else { return nil }
                line = SIMD2(next[0], next[1])
            }
            lack[channel] = line.x
            slope[channel] = line.y
        }
        (self.lack, self.slope, count) = (lack, slope, known.count)
    }

    package var factors: SIMD3<Double> { SIMD3(exp(lack.x), 1, exp(lack.y)) }
}

extension NightSkyPhoto {
    /// All stars of the table in this photo, with their light. Most of them are
    /// fainter than the ones that the photo was recognised by, and those are the
    /// ones that are not too bright to be measured.
    package func samples(_ sky: RecognizedSky, catalog: StarCatalog = .shared, radius: Int = 7) -> [(star: Int, place: SIMD2<Double>, sample: StarColorFit.Sample)] {
        let near = max(4, 2.5 * sky.typicalMiss)
        var lightsByRow = lights.map(\.place)
        lightsByRow.sort { $0.y < $1.y }
        func light(at place: SIMD2<Double>) -> SIMD2<Double>? {
            var low = 0, high = lightsByRow.count
            while low < high {
                let middle = (low + high) / 2
                if lightsByRow[middle].y < place.y - near { low = middle + 1 } else { high = middle }
            }
            var best = near, found: SIMD2<Double>?
            for other in lightsByRow[low...] {
                if other.y > place.y + near { break }
                let distance = simd_distance(other, place)
                if distance < best { (best, found) = (distance, other) }
            }
            return found
        }
        return catalog.stars.enumerated().compactMap { i, star in
            guard star.color != nil, let expected = sky.view.place(of: star.direction), sky.view.contains(expected),
                  let place = light(at: expected), let light = starLight(at: place, radius: radius) else { return nil }
            return (i, place, StarColorFit.Sample(color: star.color, light: light))
        }
    }

    /// `nil` when there are not even enough stars for a guess.
    /// - Parameter sky: What was recognised, `nil` if nothing was.
    public func white(_ sky: RecognizedSky?, catalog: StarCatalog = .shared) -> StarWhite? {
        if let sky, let fit = StarColorFit(samples(sky, catalog: catalog).map(\.sample)) {
            return StarWhite(factors: SIMD3<Float>(fit.factors), source: .knownStars(count: fit.count))
        }
        let all = lights.compactMap { light in starLight(at: light.place).map { StarColorFit.Sample(color: nil, light: $0) } }.filter(\.isUsable)
        guard all.count >= 20 else { return nil }
        let lack = SIMD2(stackMedian(all.map { Float($0.lack.x) }), stackMedian(all.map { Float($0.lack.y) }))
        return StarWhite(factors: SIMD3(exp(lack.x), 1, exp(lack.y)), source: .allStars(count: all.count))
    }
}
