import Foundation
import simd

/// A city of the time zone database, which is in the public domain.
public struct SkyPlace: Identifiable, Hashable, Sendable {
    /// The name of its time zone, for example "Asia/Taipei".
    public let id: String
    /// In degrees, north and east are positive.
    public let latitude: Double
    public let longitude: Double
    let region: String

    public var timeZone: TimeZone? { TimeZone(identifier: id) }

    /// "Taipei, Taiwan" in the language of the app.
    public func name(in locale: Locale) -> String {
        let country = locale.localizedString(forRegionCode: region)
        guard let city = Self.city(id, in: locale) else { return country ?? id }
        guard let country, country != city else { return city }
        return "\(city), \(country)"
    }

    /// The system knows the cities of all time zones in every language.
    private static func city(_ id: String, in locale: Locale) -> String? {
        guard let zone = TimeZone(identifier: id) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        formatter.dateFormat = "VVV"
        let name = formatter.string(from: Date(timeIntervalSince1970: 0))
        return name.isEmpty ? nil : name
    }

    /// The closest city, `nil` when there are no cities at all.
    public static func nearest(latitude: Double, longitude: Double) -> SkyPlace? {
        let here = StarCatalog.direction(ascension: longitude, declination: latitude)
        return all.max { simd_dot(here, $0.direction) < simd_dot(here, $1.direction) }
    }

    private var direction: SIMD3<Double> { StarCatalog.direction(ascension: longitude, declination: latitude) }

    public static let all: [SkyPlace] = (NightSkyResources.text("places") ?? "").split(separator: "\n").compactMap { line in
        let parts = line.split(separator: ",").map(String.init)
        guard !line.hasPrefix("#"), parts.count == 4, let latitude = Double(parts[2]), let longitude = Double(parts[3]) else { return nil }
        return SkyPlace(id: parts[1], latitude: latitude, longitude: longitude, region: parts[0])
    }
}
