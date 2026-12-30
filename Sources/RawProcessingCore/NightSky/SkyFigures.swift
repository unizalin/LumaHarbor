import Foundation
import simd

/// The lines that people draw between the stars.
public enum SkyFigures {
    /// Every line as the directions of its stars.
    public static let lines: [[SIMD3<Double>]] = read(NightSkyResources.text("figures") ?? "", catalog: .shared).lines

    /// - Returns: The lines, and the names of the stars that the table does not have.
    static func read(_ text: String, catalog: StarCatalog) -> (lines: [[SIMD3<Double>]], missing: [String]) {
        var byName: [String: SIMD3<Double>] = [:]
        // The brightest one of several with the same letter comes first.
        for star in catalog.stars where !star.letter.isEmpty {
            let plain = star.letter.first!.isNumber ? star.letter : String(star.letter.prefix(1))
            for letter in [star.letter, plain] where byName["\(star.constellation).\(letter)"] == nil {
                byName["\(star.constellation).\(letter)"] = star.direction
            }
        }
        var lines: [[SIMD3<Double>]] = [], missing: [String] = []
        for figure in text.split(separator: "\n") where !figure.hasPrefix("#") {
            guard let comma = figure.firstIndex(of: ",") else { continue }
            let constellation = figure[..<comma]
            for part in figure[figure.index(after: comma)...].split(separator: ";") {
                var line: [SIMD3<Double>] = []
                for star in part.split(separator: " ") {
                    let name = star.contains(".") ? String(star) : "\(constellation).\(star)"
                    // "ε1" and "ε2" are one point of light in the table, but
                    // "13" and "1" are two stars.
                    let isNumber = star.split(separator: ".").last?.first?.isNumber == true
                    if let direction = byName[name] ?? (!isNumber ? byName[String(name.dropLast())] : nil) { line.append(direction) } else { missing.append(name) }
                }
                if line.count > 1 { lines.append(line) }
            }
        }
        return (lines, missing)
    }
}
