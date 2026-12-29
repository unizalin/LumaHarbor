import Foundation
import simd

/// What the sky looked like over one place on Earth at one moment.
public struct SkyClock: Sendable {
    /// Straight up, in the directions of the table of stars.
    public let zenith: SIMD3<Double>
    private let latitude: Double

    /// - Parameters: Latitude and longitude in degrees, north and east are positive.
    public init(date: Date, latitude: Double, longitude: Double) {
        self.latitude = latitude
        let days = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545
        let turn = (280.46061837 + 360.98564736629 * days + longitude).truncatingRemainder(dividingBy: 360)
        // The axis of the Earth moves a little every year.
        let centuries = days / 36525, second = Double.pi / 180 / 3600
        let zeta = (2306.2181 * centuries + 0.30188 * centuries * centuries) * second
        let z = (2306.2181 * centuries + 1.09468 * centuries * centuries) * second
        let theta = (2004.3109 * centuries - 0.42665 * centuries * centuries) * second
        func around(_ angle: Double, _ axis: SIMD3<Double>) -> simd_double3x3 { simd_double3x3(simd_quatd(angle: angle, axis: axis)) }
        let since2000 = around(z, SIMD3(0, 0, 1)) * around(-theta, SIMD3(0, 1, 0)) * around(zeta, SIMD3(0, 0, 1))
        zenith = since2000.transpose * StarCatalog.direction(ascension: turn, declination: latitude)
    }

    /// How far above the horizon, in degrees.
    public func height(of direction: SIMD3<Double>) -> Double { asin(max(-1, min(1, simd_dot(zenith, direction)))) * 180 / .pi }

    /// How much the horizon would slope in this picture, in degrees. `nil` when
    /// the camera looked almost straight up or down, where it has no slope.
    public func slope(of view: SkyView) -> Double? {
        let up = view.turn * zenith
        guard abs(up.z) < 0.9 else { return nil }
        return atan2(up.x, -up.y) * 180 / .pi
    }

    /// The highest point that the centre of the Milky Way ever reaches here.
    public var highestCenterOfMilkyWay: Double { 90 - abs(latitude - asin(MilkyWay.center.z) * 180 / .pi) }
}

public enum MilkyWay {
    public static let center = direction(longitude: 0, latitude: 0)

    /// - Parameters: Galactic longitude and latitude in degrees.
    public static func direction(longitude: Double, latitude: Double) -> SIMD3<Double> {
        let l = longitude * .pi / 180, b = latitude * .pi / 180
        let toStars = simd_double3x3(rows: [
            SIMD3(-0.0548755604, 0.4941094279, -0.8676661490),
            SIMD3(-0.8734370902, -0.4448296300, -0.1980763734),
            SIMD3(-0.4838350155, 0.7469822445, 0.4559837762)
        ])
        return toStars * SIMD3(cos(b) * cos(l), cos(b) * sin(l), sin(b))
    }
}

/// The time that a camera wrote down, without a time zone.
public struct CameraTime: Equatable, Sendable {
    private let components: DateComponents

    /// - Parameter date: As `RawMetadata` has it, read in the current time zone.
    public init(_ date: Date, readIn timeZone: TimeZone = .current) {
        components = Self.calendar(timeZone).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    }

    /// "2026:11:04 04:34:00" as cameras write it.
    init?(_ text: String) {
        let parts = text.split { $0 == ":" || $0 == " " }.map { Int($0) }
        guard parts.count == 6, let year = parts[0], let month = parts[1], let day = parts[2], let hour = parts[3], let minute = parts[4], let second = parts[5] else { return nil }
        components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        let calendar = Self.calendar(TimeZone(secondsFromGMT: 0)!)
        guard year > 0, let date = calendar.date(from: components), CameraTime(date, readIn: calendar.timeZone) == self else { return nil }
    }

    /// The way a camera writes it.
    var text: String {
        let c = components
        return String(format: "%04d:%02d:%02d %02d:%02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// The moments when a clock in this zone showed this time. There are two
    /// in the hour that repeats when daylight saving ends, and none in the one
    /// that is left out when it begins.
    public func moments(in timeZone: TimeZone) -> [Date] {
        guard let wall = Self.calendar(TimeZone(secondsFromGMT: 0)!).date(from: components) else { return [] }
        let offsets = Set([-86400.0, 0, 86400].map { timeZone.secondsFromGMT(for: wall.addingTimeInterval($0)) })
        return offsets.map { wall.addingTimeInterval(-Double($0)) }
            .filter { timeZone.secondsFromGMT(for: $0) == Int(wall.timeIntervalSince($0).rounded()) }.sorted()
    }

    /// The same numbers in the zone that shows them unchanged.
    public var date: Date? { Self.calendar(TimeZone(secondsFromGMT: 0)!).date(from: components) }
}
