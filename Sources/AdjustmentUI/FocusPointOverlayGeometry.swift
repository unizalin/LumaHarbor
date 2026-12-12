import CoreGraphics
import Foundation
import Localization
import RawProcessingCore

/// Projects a `SonyFocusLocation` from sensor coordinates into the displayed
/// preview frame, applying EXIF orientation (1...8), user geometry adjustments
/// (rotation, flip, straighten, perspective, crop), and polygon clipping.
///
/// Clean-room note (D-019): operates strictly on normalized coordinates from
/// `SonyFocusLocation` and `BrushCoordinateMapping`.
public enum FocusPointOverlayGeometry {
    public enum Marker: Equatable, Sendable {
        /// A clipped polygon in view coordinates (the `imageFrame` space).
        case frame([CGPoint])
        /// A fixed-size marker centered on `layout.center`, used when the
        /// camera body does not record `FocusFrameSize` (e.g. ILCE-6400) or
        /// records a zero-sized frame.
        case fixedMarker
    }

    public struct Layout: Equatable, Sendable {
        /// Focus center in view coordinates (`imageFrame` space).
        public let center: CGPoint
        /// Focus center in normalized displayed coordinates (`[0, 1]²`).
        public let normalizedCenter: CGPoint
        public let marker: Marker

        public init(center: CGPoint, normalizedCenter: CGPoint, marker: Marker) {
            self.center = center
            self.normalizedCenter = normalizedCenter
            self.marker = marker
        }

        /// Axis-aligned bounding rectangle of `.frame(polygon)` in view
        /// coordinates, or `.zero` for `.fixedMarker` / empty polygons.
        public var polygonBounds: CGRect {
            guard case let .frame(polygon) = marker, let first = polygon.first else {
                return .zero
            }
            var minX = first.x
            var maxX = first.x
            var minY = first.y
            var maxY = first.y
            for point in polygon.dropFirst() {
                minX = min(minX, point.x)
                maxX = max(maxX, point.x)
                minY = min(minY, point.y)
                maxY = max(maxY, point.y)
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
    }

    /// Coarse 3×3 description of where the focus point lands inside the
    /// displayed photo, used for VoiceOver announcements.
    public enum Region: Equatable, CaseIterable, Sendable {
        case topLeading
        case top
        case topTrailing
        case leading
        case center
        case trailing
        case bottomLeading
        case bottom
        case bottomTrailing

        public var localizedDescription: String {
            switch self {
            case .topLeading: return L10n.t("Top Left")
            case .top: return L10n.t("Top")
            case .topTrailing: return L10n.t("Top Right")
            case .leading: return L10n.t("Left")
            case .center: return L10n.t("Center")
            case .trailing: return L10n.t("Right")
            case .bottomLeading: return L10n.t("Bottom Left")
            case .bottom: return L10n.t("Bottom")
            case .bottomTrailing: return L10n.t("Bottom Right")
            }
        }
    }

    private static let boundaryEpsilon: CGFloat = 1e-9

    /// Computes the focus overlay layout inside `imageFrame`, or `nil` when
    /// the frame is empty, the mapping cannot be built, or the focus center
    /// falls outside the visible crop.
    public static func layout(
        for location: SonyFocusLocation,
        orientation: Int?,
        geometry: GeometryAdjustments,
        imageFrame: CGRect
    ) -> Layout? {
        guard location.imageWidth > 0, location.imageHeight > 0,
              (0...location.imageWidth).contains(location.x),
              (0...location.imageHeight).contains(location.y),
              imageFrame.origin.x.isFinite, imageFrame.origin.y.isFinite,
              imageFrame.width.isFinite, imageFrame.height.isFinite,
              imageFrame.width > 0, imageFrame.height > 0 else {
            return nil
        }

        let resolvedOrientation = orientation.flatMap { (1...8).contains($0) ? $0 : nil } ?? 1
        let uprightSourceSize = (5...8).contains(resolvedOrientation)
            ? CGSize(width: location.imageHeight, height: location.imageWidth)
            : CGSize(width: location.imageWidth, height: location.imageHeight)

        guard let mapping = try? BrushCoordinateMapping(
            sourceSize: uprightSourceSize,
            geometry: geometry
        ) else {
            return nil
        }

        let sensorCenter = location.normalizedCenter
        guard let orientedCenter = SonyFocusLocation.orientedNormalizedPoint(
            sensorCenter,
            orientation: resolvedOrientation
        ),
              let projectedCenter = mapping.projectSourceToNormalizedDisplay(orientedCenter),
              projectedCenter.x >= -boundaryEpsilon, projectedCenter.x <= 1 + boundaryEpsilon,
              projectedCenter.y >= -boundaryEpsilon, projectedCenter.y <= 1 + boundaryEpsilon else {
            return nil
        }

        let normalizedCenter = CGPoint(
            x: min(max(projectedCenter.x, 0), 1),
            y: min(max(projectedCenter.y, 0), 1)
        )
        let viewCenter = viewPoint(for: normalizedCenter, in: imageFrame)

        let marker: Marker
        if let halfExtent = location.normalizedFrameHalfExtent {
            let u = sensorCenter.x
            let v = sensorCenter.y
            let du = halfExtent.width
            let dv = halfExtent.height
            // Corner order: top-left, top-right, bottom-right, bottom-left.
            let sensorCorners = [
                CGPoint(x: u - du, y: v - dv),
                CGPoint(x: u + du, y: v - dv),
                CGPoint(x: u + du, y: v + dv),
                CGPoint(x: u - du, y: v + dv),
            ]
            var projectedCorners: [CGPoint] = []
            projectedCorners.reserveCapacity(4)
            for corner in sensorCorners {
                guard let oriented = SonyFocusLocation.orientedNormalizedPoint(
                    corner,
                    orientation: resolvedOrientation
                ) else {
                    projectedCorners.removeAll()
                    break
                }
                let clamped = CGPoint(
                    x: min(max(oriented.x, 0), 1),
                    y: min(max(oriented.y, 0), 1)
                )
                guard let projected = mapping.projectSourceToNormalizedDisplay(clamped) else {
                    projectedCorners.removeAll()
                    break
                }
                projectedCorners.append(projected)
            }
            if projectedCorners.count == 4 {
                let clipped = clipToUnitSquare(projectedCorners)
                if clipped.count >= 3 {
                    marker = .frame(clipped.map { viewPoint(for: $0, in: imageFrame) })
                } else {
                    marker = .fixedMarker
                }
            } else {
                marker = .fixedMarker
            }
        } else {
            marker = .fixedMarker
        }

        return Layout(
            center: viewCenter,
            normalizedCenter: normalizedCenter,
            marker: marker
        )
    }

    /// Returns `true` when the focus center falls inside the displayed crop.
    public static func isCenterVisible(
        for location: SonyFocusLocation,
        orientation: Int?,
        geometry: GeometryAdjustments
    ) -> Bool {
        layout(
            for: location,
            orientation: orientation,
            geometry: geometry,
            imageFrame: CGRect(x: 0, y: 0, width: 1, height: 1)
        ) != nil
    }

    /// Clips a convex or simple polygon against `[0, 1] × [0, 1]` using the
    /// Sutherland-Hodgman algorithm. Winding-independent (works for both CW
    /// and CCW polygons, including mirrored EXIF orientations and user flips).
    public static func clipToUnitSquare(_ polygon: [CGPoint]) -> [CGPoint] {
        guard polygon.count >= 3 else { return [] }

        var output = polygon
        output = clip(output, isInside: { $0.x >= 0 }) { a, b in
            intersectVertical(a, b, x: 0)
        }
        output = clip(output, isInside: { $0.x <= 1 }) { a, b in
            intersectVertical(a, b, x: 1)
        }
        output = clip(output, isInside: { $0.y >= 0 }) { a, b in
            intersectHorizontal(a, b, y: 0)
        }
        output = clip(output, isInside: { $0.y <= 1 }) { a, b in
            intersectHorizontal(a, b, y: 1)
        }

        let cleaned = deduplicatingAdjacent(output)
        return cleaned.count >= 3 ? cleaned : []
    }

    /// Maps a normalized `[0, 1]²` point to a 3×3 region for VoiceOver.
    public static func region(for normalizedPoint: CGPoint) -> Region {
        let third: CGFloat = 1.0 / 3.0
        let twoThirds: CGFloat = 2.0 / 3.0
        let column = normalizedPoint.x < third ? 0 : (normalizedPoint.x < twoThirds ? 1 : 2)
        let row = normalizedPoint.y < third ? 0 : (normalizedPoint.y < twoThirds ? 1 : 2)
        switch (row, column) {
        case (0, 0): return .topLeading
        case (0, 1): return .top
        case (0, 2): return .topTrailing
        case (1, 0): return .leading
        case (1, 1): return .center
        case (1, 2): return .trailing
        case (2, 0): return .bottomLeading
        case (2, 1): return .bottom
        default:     return .bottomTrailing
        }
    }

    /// Localized VoiceOver label combining "Focus Point" and the coarse region.
    public static func accessibilityLabel(for layout: Layout) -> String {
        let regionText = region(for: layout.normalizedCenter).localizedDescription
        return String(format: L10n.t("Focus Point, %@"), regionText)
    }

    // MARK: - Private helpers

    private static func viewPoint(for normalized: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(
            x: frame.minX + normalized.x * frame.width,
            y: frame.minY + normalized.y * frame.height
        )
    }

    private static func clip(
        _ input: [CGPoint],
        isInside: (CGPoint) -> Bool,
        intersect: (CGPoint, CGPoint) -> CGPoint
    ) -> [CGPoint] {
        guard !input.isEmpty else { return [] }
        var output: [CGPoint] = []
        output.reserveCapacity(input.count + 2)
        var previous = input[input.count - 1]
        var previousInside = isInside(previous)

        for current in input {
            let currentInside = isInside(current)
            if currentInside {
                if !previousInside {
                    output.append(intersect(previous, current))
                }
                output.append(current)
            } else if previousInside {
                output.append(intersect(previous, current))
            }
            previous = current
            previousInside = currentInside
        }
        return output
    }

    private static func intersectVertical(_ a: CGPoint, _ b: CGPoint, x: CGFloat) -> CGPoint {
        let dx = b.x - a.x
        guard abs(dx) > 1e-12 else { return CGPoint(x: x, y: a.y) }
        let t = (x - a.x) / dx
        return CGPoint(x: x, y: a.y + t * (b.y - a.y))
    }

    private static func intersectHorizontal(_ a: CGPoint, _ b: CGPoint, y: CGFloat) -> CGPoint {
        let dy = b.y - a.y
        guard abs(dy) > 1e-12 else { return CGPoint(x: a.x, y: y) }
        let t = (y - a.y) / dy
        return CGPoint(x: a.x + t * (b.x - a.x), y: y)
    }

    private static func deduplicatingAdjacent(_ points: [CGPoint]) -> [CGPoint] {
        guard !points.isEmpty else { return [] }
        let tolerance: CGFloat = 1e-12
        var result: [CGPoint] = []
        result.reserveCapacity(points.count)
        for point in points {
            if let last = result.last,
               abs(last.x - point.x) <= tolerance,
               abs(last.y - point.y) <= tolerance {
                continue
            }
            result.append(point)
        }
        if result.count > 1,
           let first = result.first,
           let last = result.last,
           abs(first.x - last.x) <= tolerance,
           abs(first.y - last.y) <= tolerance {
            result.removeLast()
        }
        return result
    }
}
