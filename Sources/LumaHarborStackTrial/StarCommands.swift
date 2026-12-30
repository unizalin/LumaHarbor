import Foundation
import RawProcessingCore
import simd

/// Measures how well stars are recognised.
enum StarCommands {
    static func recognize(_ url: URL, focalLength: Double?, catalog: StarCatalog, dump: URL?, radius: Int) throws {
        let clock = ContinuousClock()
        var photo: NightSkyPhoto!, found: RecognizedSky?
        let reading = try clock.measure { photo = try NightSkyPhoto(url) }
        let written = try? CoreImageRawDecoder().readMetadata(at: url).focalLengthMillimeters
        let solving = clock.measure { found = photo.recognize(focalLength: focalLength ?? written, with: SkyRecognizer(catalog: catalog)) }
        print(url.lastPathComponent, photo.width, "x", photo.height, "lights", photo.lights.count, "read", reading, "solved", solving, "table", catalog.stars.count)
        guard let found else { return print("NOT RECOGNISED") }
        let view = found.view, middle = view.middle
        for (name, white) in [("known stars", photo.white(found, catalog: catalog)), ("all stars", photo.white(nil, catalog: catalog))] {
            if let white { print("white from \(name):", white.factors, white.source) }
        }
        print(String(
            format: "RECOGNISED middle RA %.3f Dec %.3f, focal %.1f px, bend %.4f %.4f, %d of %d stars, typical miss %.2f px, accident 1e%.0f",
            (atan2(middle.y, middle.x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360), asin(middle.z) * 180 / .pi,
            view.focal, view.bend.x, view.bend.y, found.matches.count, found.expectedCount, found.typicalMiss, found.accident
        ))
        if let dump {
            var text = "number,letter,v,bv,x,y,miss,red,green,blue,peakRed,peakGreen,peakBlue,noiseRed,noiseGreen,noiseBlue\n"
            for sample in photo.samples(found, catalog: catalog, radius: radius) {
                let star = catalog.stars[sample.star], light = sample.sample.light
                let values = [light.light, light.peak, light.noise].flatMap { [$0.x, $0.y, $0.z] }.map { String(format: "%.1f", $0) }.joined(separator: ",")
                let miss = found.view.place(of: star.direction).map { simd_distance($0, sample.place) } ?? 0
                text += "\(sample.star),\(star.letter) \(star.constellation),\(star.magnitude),\(star.color.map { "\($0)" } ?? ""),\(sample.place.x),\(sample.place.y),\(miss),\(values)\n"
            }
            try text.write(to: dump, atomically: true, encoding: .utf8)
        }
        for match in found.matches.prefix(12) {
            let star = catalog.stars[match.star]
            print(String(format: "  %@ %@ V %.2f at %.0f %.0f, miss %.1f", star.letter, star.constellation, star.magnitude, match.place.x, match.place.y, match.miss))
        }
    }

    /// Made-up photos of the whole sky, and as many without any real star.
    static func directions(_ count: Int, catalog: StarCatalog, millimeters: Double) -> Bool {
        var right = 0, wrong = 0, unknown = 0, invented = 0, slowest = Duration.zero, worst = 0.0
        let recognizer = SkyRecognizer(catalog: catalog), clock = ContinuousClock()
        for i in 0..<count {
            let made = MadeUpSky(catalog: catalog, seed: UInt64(i), millimeters: millimeters)
            var found: RecognizedSky?
            slowest = max(slowest, clock.measure { found = recognizer.recognize(made.lights, width: made.view.width, height: made.view.height, focals: made.focals) })
            if let found {
                let off = made.error(of: found.view)
                worst = max(worst, off)
                if off < 1 { right += 1 } else { wrong += 1; print("WRONG", i, off) }
            } else { unknown += 1; print("unknown", i, "stars", made.starCount) }
            let nothing = MadeUpSky(catalog: catalog, seed: UInt64(i), millimeters: millimeters, isInvented: true)
            slowest = max(slowest, clock.measure {
                if recognizer.recognize(nothing.lights, width: nothing.view.width, height: nothing.view.height, focals: nothing.focals) != nil { invented += 1 }
            })
        }
        print("\(millimeters) mm:", right, "right,", wrong, "wrong,", unknown, "unknown,", invented, "of", count, "without real stars recognised, worst", String(format: "%.3f degrees", worst), "slowest", slowest)
        return wrong == 0 && invented == 0 && right * 100 >= count * 95
    }
}
