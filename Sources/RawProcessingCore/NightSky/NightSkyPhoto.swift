import Foundation
import simd

/// What a finished stack shows.
public enum StackKind: Sendable {
    case stars, trails
    /// Stars without the light of the sky, see `CleanSky`.
    case clean

    /// Reads only the beginning of the file. `nil` for photos and for files
    /// that cannot be read.
    public init?(_ url: URL) {
        switch (try? StackedFile(url))?.layout.kind {
        case .stars: self = .stars
        case .trails: self = .trails
        case .clean: self = .clean
        case nil: return nil
        }
    }
}

/// A finished stack of the night sky, read for its stars. It is only read.
public final class NightSkyPhoto: Sendable {
    let file: StackedFile
    /// Everything that could be a star, the brightest one first.
    public let lights: [SkyLight]
    public var width: Int { file.layout.width }
    public var height: Int { file.layout.height }

    /// - Throws: `CleanSkyError.notAStackOfStars` for photos and star trails.
    public init(_ url: URL) throws {
        file = try StackedFile(url)
        guard file.layout.kind != .trails else { throw CleanSkyError.notAStackOfStars(path: url.path) }
        guard let light = Self.halfSizeLight(file) else { throw StarStackError.unreadable(path: url.path) }
        lights = Self.lights(in: light, isClean: file.layout.kind == .clean)
    }

    /// The brightness at half the size.
    private static func halfSizeLight(_ file: StackedFile) -> StackPlane? {
        let width = file.layout.width / 2, height = file.layout.height / 2, rowsAtOnce = 32
        guard width > 0, height > 0 else { return nil }
        var result = [Float](repeating: 0, count: width * height)
        let failed = StackCollector<Bool>()
        result.withUnsafeMutableBufferPointer { result in
            let out = StackMutablePointer(result.baseAddress!)
            stackRows(height, chunk: rowsAtOnce) { rows in
                withUnsafeTemporaryAllocation(of: UInt16.self, capacity: 12 * width * rowsAtOnce) { memory in
                    let values = memory.baseAddress!
                    guard file.read(x: 0, y: 2 * rows.lowerBound, width: 2 * width, height: 2 * rows.count, into: values) else { return failed.append([true]) }
                    for y in rows {
                        let top = values + 12 * width * (y - rows.lowerBound), bottom = top + 6 * width
                        for x in 0..<width {
                            var sum: Int32 = 0
                            for i in 6 * x..<6 * x + 6 { sum += Int32(top[i]) + Int32(bottom[i]) }
                            out.address[y * width + x] = Float(sum) / 12 - LinearDNG.black
                        }
                    }
                }
            }
        }
        return failed.all.isEmpty ? StackPlane(width: width, height: height, pixels: result) : nil
    }

    private static func lights(in plane: StackPlane, isClean: Bool) -> [SkyLight] {
        StarFinder.stars(in: plane, scale: 2).map { star in
            // The finder looks through a small window. Bright stars, which are
            // cut off in the middle, are told apart by the light around it.
            let x = Int((star.position.x / 2).rounded()), y = Int((star.position.y / 2).rounded()), reach = 7
            guard x >= reach, y >= reach, x < plane.width - reach, y < plane.height - reach else {
                return SkyLight(place: star.position, light: Double(star.brightness))
            }
            var ring: [Float] = [], light: Float = 0, count: Float = 0, peak: Float = 0
            for v in -reach...reach {
                for u in -reach...reach {
                    let value = plane.pixels[(y + v) * plane.width + x + u], distance = u * u + v * v
                    if distance <= 16 { light += value; count += 1; peak = max(peak, value) } else if distance >= 36, distance <= 49 { ring.append(value) }
                }
            }
            let sky = stackMedian(ring)
            // In a finished sky the bright stars are almost alike, and which one
            // is the brightest would be chance.
            let lost = isClean ? CleanSkyPainter.lost(peak - sky) : 1
            return SkyLight(place: star.position, light: Double((light - count * sky) * lost))
        }.sorted { ($0.light, $0.place.x, $0.place.y) > ($1.light, $1.place.x, $1.place.y) }
    }

    /// The part of the sky in this photo, `nil` when nobody can tell.
    /// - Parameters:
    ///   - focalLength: In millimetres, as the camera wrote it down.
    ///   - fullFrameFocalLength: What a camera with a sensor of 36 mm would need
    ///     for the same view, if the camera wrote that down as well.
    public func recognize(
        focalLength: Double?, fullFrameFocalLength: Double? = nil, zenith: SIMD3<Double>? = nil, with recognizer: SkyRecognizer = SkyRecognizer()
    ) -> RecognizedSky? {
        recognizer.recognize(lights, width: width, height: height, focals: Self.focals(focalLength, fullFrameFocalLength, width: width, height: height), zenith: zenith)
    }

    public func recognize(_ notes: SkyNotes, zenith: SIMD3<Double>? = nil, with recognizer: SkyRecognizer = SkyRecognizer()) -> RecognizedSky? {
        recognize(focalLength: notes.focalLength, fullFrameFocalLength: notes.fullFrameFocalLength, zenith: zenith, with: recognizer)
    }

    /// Sizes of sensors against one of 36 mm: full frame, APS-C, APS-C of
    /// Canon, Four Thirds, and medium format.
    static let sensors = [1, 1.53, 1.61, 2, 0.79]

    static func focals(_ focalLength: Double?, _ fullFrame: Double?, width: Int, height: Int) -> [Double] {
        // The long side of 3:2 is 36 mm, and other shapes have the same diagonal.
        let perMillimeter = (Double(width * width + height * height)).squareRoot() / (36.0 * 36 + 24 * 24).squareRoot()
        if let fullFrame, fullFrame > 0 { return [fullFrame * perMillimeter] }
        guard let focalLength, focalLength > 0 else { return [] }
        return sensors.map { focalLength * $0 * perMillimeter }
    }
}
