import Foundation
import simd

/// What the map of the stars shows over one photo. Places go from 0 to 1, from
/// the top left of the whole photo as the camera took it.
public struct SkyChart: Equatable, Sendable {
    public struct Mark: Equatable, Sendable {
        public let place: SIMD2<Double>
        public let name: String
    }

    /// The most important one first, so that others can give way.
    public let marks: [Mark]
    /// The lines of the constellations. They go a little beyond the photo.
    public let figures: [[SIMD2<Double>]]
    /// The middle of the Milky Way.
    public let milkyWay: [[SIMD2<Double>]]

    public init(_ view: SkyView, names: SkyNames, catalog: StarCatalog = .shared) {
        self.init(view, names: names, catalog: catalog, lines: SkyFigures.lines)
    }

    init(_ view: SkyView, names: SkyNames, catalog: StarCatalog, lines: [[SIMD3<Double>]]) {
        let size = SIMD2(Double(max(1, view.width - 1)), Double(max(1, view.height - 1)))
        func inside(_ direction: SIMD3<Double>) -> SIMD2<Double>? { view.place(of: direction).flatMap { view.contains($0) ? $0 / size : nil } }

        var marks: [Mark] = [], named: Set<String> = []
        let nebulae = names.nebulae.compactMap { nebula in inside(nebula.direction).map { Mark(place: $0, name: nebula.name) } }
        let bright = catalog.stars.prefix { $0.magnitude < 3.5 }
        for star in bright {
            guard let name = names.ownName(of: star), let place = inside(star.direction) else { continue }
            marks.append(Mark(place: place, name: name))
            named.insert(star.constellation)
        }
        marks += nebulae
        // One star of every other constellation tells which one it is.
        for star in bright where !named.contains(star.constellation) {
            guard let name = names.name(of: star), let place = inside(star.direction) else { continue }
            marks.append(Mark(place: place, name: name))
            named.insert(star.constellation)
        }
        self.marks = marks

        func drawn(_ line: [SIMD3<Double>]) -> [[SIMD2<Double>]] {
            var parts: [[SIMD2<Double>]] = [], part: [SIMD2<Double>] = []
            func end() {
                // Far beside the photo there is nothing to draw.
                if part.count > 1, part.contains(where: { all($0 .>= 0) && all($0 .<= 1) }) { parts.append(part) }
                part = []
            }
            for direction in line {
                guard let place = view.place(of: direction).map({ $0 / size }), all(place .> -0.5), all(place .< 1.5) else { end(); continue }
                part.append(place)
            }
            end()
            return parts
        }
        figures = lines.flatMap { drawn(Self.fine($0)) }
        milkyWay = drawn(stride(from: 0.0, through: 360, by: 0.5).map { MilkyWay.direction(longitude: $0, latitude: 0) })
    }

    /// Straight lines of the sky are bent in a photo, so they need points in between.
    private static func fine(_ line: [SIMD3<Double>]) -> [SIMD3<Double>] {
        guard var last = line.first else { return [] }
        var result = [last]
        for next in line.dropFirst() {
            let steps = max(1, Int((acos(max(-1, min(1, simd_dot(last, next)))) * 180 / .pi).rounded(.up)))
            result += (1...steps).map { simd_normalize(simd_mix(last, next, SIMD3(repeating: Double($0) / Double(steps)))) }
            last = next
        }
        return result
    }
}
