import Foundation

/// The two ways a clean sky can start. Each is a set of values that the user
/// can change one by one. Neither adds a colour that the photo does not have.
public enum SkyVersion: String, CaseIterable, Codable, Sendable {
    /// Much contrast and few stars, so that the Milky Way stands out.
    case ultimate
    /// Close to the automatic brightness and curve.
    case natural

    /// How much of the light of the air is taken away.
    public var skyLight: Double { self == .ultimate ? 0.98 : 0.92 }
    public var faintStars: Double { self == .ultimate ? 0.05 : 0.3 }
    public var starLight: Double { self == .ultimate ? 0.4 : 1 }

    /// What the new file starts with, from the automatic settings.
    public func adjustments(_ automatic: PhotoAdjustments, hasAurora: Bool) -> PhotoAdjustments {
        var result = automatic
        switch self {
        case .natural:
            result.presence.texture = -10
        case .ultimate:
            // The slider ends at 5.
            result.exposure = min(5, automatic.exposure + 0.5)
            result.contrast = 6
            result.presence = PresenceAdjustments(texture: -35, clarity: 7, dehaze: 3)
            if hasAurora {
                // With more, green would become a neon light and change its hue.
                (result.highlights, result.vibrance, result.saturation) = (-30, 4, 0)
            } else {
                (result.highlights, result.vibrance) = (-40, 14)
            }
        }
        return result
    }
}
