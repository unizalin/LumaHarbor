import Foundation
import simd

/// Names of stars, constellations and nebulae in the languages of the app.
public struct SkyNames: Sendable {
    public struct Nebula: Sendable {
        public let direction: SIMD3<Double>
        public let name: String
    }

    /// Clusters and galaxies as well, everything that is not one star.
    public let nebulae: [Nebula]
    private let names: [String: String]

    /// - Parameter language: Like "zh-Hant". English for one that is missing.
    public init(language: String) { self.init(language: language, text: NightSkyResources.text("names") ?? "") }

    init(language: String, text: String) {
        var names: [String: String] = [:], nebulae: [Nebula] = [], column = 1
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if parts[0] == "key" {
                column = parts.firstIndex { $0.caseInsensitiveCompare(language) == .orderedSame } ?? 1
                continue
            }
            guard parts.count > column, !parts[column].isEmpty else { continue }
            let place = parts[0].split(separator: " ").compactMap { Double($0) }
            if place.count == 2 {
                nebulae.append(Nebula(direction: StarCatalog.direction(ascension: place[0], declination: place[1]), name: parts[column]))
            } else {
                names[parts[0]] = parts[column]
            }
        }
        (self.names, self.nebulae) = (names, nebulae)
    }

    /// The name that this star has of its own, like "Vega".
    public func ownName(of star: StarCatalog.Star) -> String? { names["\(star.constellation) \(star.letter)"] }

    /// Its own name, or the letter that it has in its constellation. `nil` for
    /// stars that have neither.
    public func name(of star: StarCatalog.Star) -> String? {
        if let name = ownName(of: star) { return name }
        guard let first = star.letter.first, !first.isNumber else { return nil }
        // Neighbours share a letter and have small numbers, as in "α²".
        let letter = String(star.letter.map { $0.wholeNumberValue.flatMap { (0...9).contains($0) ? Array("⁰¹²³⁴⁵⁶⁷⁸⁹")[$0] : nil } ?? $0 })
        guard let constellation = names[star.constellation] else { return "\(letter) \(star.constellation)" }
        return "\(constellation) \(letter)"
    }
}
