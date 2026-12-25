import Foundation
import Localization
import PhotoLibraryCore
import RawProcessingCore

/// Points out photos of a burst that may not be good. It never picks or
/// rejects a photo.
public struct PhotoBurstHint: Equatable, Sendable {
    public var closedEyes = 0
    public var people = 0
    public var isBlurred = false

    public init(closedEyes: Int = 0, people: Int = 0, isBlurred: Bool = false) {
        self.closedEyes = closedEyes
        self.people = people
        self.isBlurred = isBlurred
    }

    public var text: String {
        var parts: [String] = []
        if closedEyes > 0 {
            parts.append(
                people == 1 ? L10n.t("Eyes may be closed")
                    : closedEyes == 1 ? L10n.t("1 person may have closed eyes")
                    : String(format: L10n.t("%d people may have closed eyes"), closedEyes)
            )
        }
        if isBlurred { parts.append(L10n.t("May be blurred")) }
        return parts.joined(separator: " · ")
    }

    /// For a small tile.
    public var shortText: String {
        var parts: [String] = []
        if closedEyes > 0 {
            parts.append(
                people == 1 ? L10n.t("Eyes closed") : String(format: L10n.t("Eyes closed: %d"), closedEyes)
            )
        }
        if isBlurred { parts.append(L10n.t("Blurred")) }
        return parts.joined(separator: " · ")
    }

    /// A photo counts as blurred only next to a much sharper one of the same
    /// burst: a scene without fine detail looks blurred by itself.
    public static func hints(for checks: [PhotoID: FaceCheck]) -> [PhotoID: PhotoBurstHint] {
        // People far away are too small to compare.
        let comparesFaces = checks.values.contains { $0.faces.first?.sharpness != nil }
        func sharpness(_ check: FaceCheck) -> Double? {
            comparesFaces ? check.faces.first?.sharpness : check.sharpness
        }
        let best = checks.values.compactMap(sharpness).max() ?? 0
        return checks.compactMapValues { check in
            let hint = PhotoBurstHint(
                closedEyes: check.faces.count(where: \.hasClosedEyes),
                people: check.faces.count,
                isBlurred: best >= 0.3 && sharpness(check).map { $0 < best / 2 } ?? false
            )
            return hint.closedEyes > 0 || hint.isBlurred ? hint : nil
        }
    }
}
