import Foundation
import simd

/// The stars that the eye can see, from a table that comes with the app. It is
/// made from Wikidata (CC0) with `Scripts/make-star-table.py`.
public struct StarCatalog: Sendable {
    public struct Star: Equatable, Sendable {
        /// Where the star is, as of the year 2000. The way it moved since then
        /// is too small to see.
        public let direction: SIMD3<Double>
        /// Smaller is brighter. 6.5 is the limit of the eye.
        public let magnitude: Double
        /// How much redder than blue the star is, known as B-V. The Sun has 0.65.
        public let color: Double?
        /// The constellation and the Greek letter, for example "Lyr" and "α".
        public let constellation: String
        public let letter: String

        public init(direction: SIMD3<Double>, magnitude: Double, color: Double?, constellation: String = "", letter: String = "") {
            self.direction = direction
            self.magnitude = magnitude
            self.color = color
            self.constellation = constellation
            self.letter = letter
        }
    }

    /// The brightest one first.
    public let stars: [Star]

    public init(stars: [Star]) { self.stars = stars.sorted { $0.magnitude < $1.magnitude } }

    /// - Parameter table: Lines with right ascension and declination in degrees,
    ///   magnitude, colour, constellation and letter. Lines with a "#" are notes.
    init(table: String) {
        var stars: [Star] = []
        for line in table.utf8.split(separator: UInt8(ascii: "\n")) where line.first != UInt8(ascii: "#") {
            let parts = line.split(separator: UInt8(ascii: ","), omittingEmptySubsequences: false).map { String(Substring($0)) }
            // "nan" and "inf" are numbers for Swift.
            let numbers = parts.prefix(4).map { Double($0).flatMap { $0.isFinite ? $0 : nil } }
            guard parts.count >= 6, let ascension = numbers[0], let declination = numbers[1], let magnitude = numbers[2] else { continue }
            stars.append(Star(
                direction: Self.direction(ascension: ascension, declination: declination), magnitude: magnitude,
                color: numbers[3], constellation: parts[4], letter: parts[5]
            ))
        }
        self.init(stars: stars)
    }

    /// - Parameters: Both in degrees.
    public static func direction(ascension: Double, declination: Double) -> SIMD3<Double> {
        let a = ascension * .pi / 180, d = declination * .pi / 180
        return SIMD3(cos(d) * cos(a), cos(d) * sin(a), sin(d))
    }

    /// Empty when the table is missing, and then no star is recognised.
    public static let shared = StarCatalog(table: NightSkyResources.text("stars") ?? "")
}

enum NightSkyResources {
    static func text(_ name: String) -> String? {
        guard let url = AdjustmentPipeline.resourceBundle?.url(forResource: name, withExtension: "csv") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
