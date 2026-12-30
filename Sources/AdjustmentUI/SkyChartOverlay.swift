import Localization
import RawProcessingCore
import SwiftUI
import simd

/// What the map of the stars shows.
public struct SkyChartParts: Equatable, Sendable {
    /// What the user wants to see is the same everywhere.
    public static let namesKey = "skyChartShowsNames"
    public static let figuresKey = "skyChartShowsFigures"
    public static let milkyWayKey = "skyChartShowsMilkyWay"

    public var names: Bool
    public var figures: Bool
    public var milkyWay: Bool

    public init(names: Bool = true, figures: Bool = true, milkyWay: Bool = true) {
        self.names = names
        self.figures = figures
        self.milkyWay = milkyWay
    }

    /// The editor has only one switch, so a map that is on always shows
    /// something there.
    var orAll: SkyChartParts { names || figures || milkyWay ? self : SkyChartParts() }
}

/// Moves the map with everything that moves the photo below it.
enum SkyChartLayout {
    static let circle: CGFloat = 18

    struct Drawing: Equatable {
        var marks: [(place: CGPoint, name: String)] = []
        var figures: [[CGPoint]] = []
        var milkyWay: [[CGPoint]] = []

        static func == (a: Self, b: Self) -> Bool {
            a.marks.elementsEqual(b.marks) { $0 == $1 } && a.figures == b.figures && a.milkyWay == b.milkyWay
        }
    }

    /// - Parameters:
    ///   - sourceSize: Of the photo before any crop.
    ///   - frame: Where the photo is on the screen.
    static func drawing(
        _ chart: SkyChart, sourceSize: CGSize, geometry: GeometryAdjustments, lens: LensCorrectionAdjustments, in frame: CGRect
    ) -> Drawing {
        guard frame.width > 0, frame.height > 0, let mapping = try? BrushCoordinateMapping(sourceSize: sourceSize, geometry: geometry) else { return Drawing() }
        let shift = LensShift(lens, width: sourceSize.width, height: sourceSize.height)
        func place(_ point: SIMD2<Double>) -> CGPoint? {
            let moved = shift?(point) ?? point
            return mapping.projectSourceToNormalizedDisplay(CGPoint(x: moved.x, y: moved.y)).map {
                CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height)
            }
        }
        func lines(_ all: [[SIMD2<Double>]]) -> [[CGPoint]] {
            all.flatMap { line -> [[CGPoint]] in
                // Tilting the picture can move a part behind the camera.
                line.map(place).split(separator: nil).map { $0.compactMap { $0 } }.filter { $0.count > 1 }
            }
        }
        var result = Drawing()
        result.marks = chart.marks.compactMap { mark in place(mark.place).flatMap { frame.contains($0) ? ($0, mark.name) : nil } }
        result.figures = lines(chart.figures)
        result.milkyWay = lines(chart.milkyWay)
        return result
    }

    /// Where a picture is that is as large as the place allows.
    static func fitted(_ image: CGSize, in size: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        let scale = min(size.width / image.width, size.height / image.height), width = image.width * scale, height = image.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    /// Puts every name beside its circle, where no other name and no edge is in
    /// the way. A name without such a place stays away.
    static func labels(_ places: [CGPoint], sizes: [CGSize], in frame: CGRect) -> [CGRect?] {
        var taken: [CGRect] = []
        let gap = circle / 2 + 3
        return zip(places, sizes).map { place, size in
            let middle = place.y - size.height / 2, center = place.x - size.width / 2
            let ways = [
                CGPoint(x: place.x + gap, y: middle), CGPoint(x: place.x - gap - size.width, y: middle),
                CGPoint(x: center, y: place.y + gap), CGPoint(x: center, y: place.y - gap - size.height)
            ].map { CGRect(origin: $0, size: size) }
            let found = ways.first { way in
                frame.contains(way) && !taken.contains { $0.intersects(way) }
                    && !places.contains { $0 != place && way.insetBy(dx: -circle / 2, dy: -circle / 2).contains($0) }
            }
            if let found { taken.append(found) }
            return found
        }
    }
}

/// The map of the stars over a photo. It lies over the zoomed photo and is not
/// zoomed itself, so names stay small and sharp. Exports never have it.
public struct SkyChartOverlay: View {
    private let chart: SkyChart
    private let parts: SkyChartParts
    private let sourceSize: CGSize
    private let geometry: GeometryAdjustments
    private let lens: LensCorrectionAdjustments
    private let imageFrame: CGRect

    /// - Parameters:
    ///   - sourceSize: Of the photo before any crop.
    ///   - imageFrame: Where the photo is now, zoomed and moved.
    public init(
        chart: SkyChart, parts: SkyChartParts = SkyChartParts(), sourceSize: CGSize, geometry: GeometryAdjustments = .neutral,
        lens: LensCorrectionAdjustments = .neutral, imageFrame: CGRect
    ) {
        self.chart = chart
        self.parts = parts
        self.sourceSize = sourceSize
        self.geometry = geometry
        self.lens = lens
        self.imageFrame = imageFrame
    }

    public var body: some View {
        Canvas { context, size in
            let visible = imageFrame.intersection(CGRect(origin: .zero, size: size))
            guard !visible.isEmpty else { return }
            let drawing = SkyChartLayout.drawing(chart, sourceSize: sourceSize, geometry: geometry, lens: lens, in: imageFrame)
            context.clip(to: Path(visible))
            func draw(_ lines: [[CGPoint]], _ color: Color, _ style: StrokeStyle) {
                var path = Path()
                for line in lines { path.addLines(line) }
                context.stroke(path, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: style.lineWidth + 1.5, lineCap: style.lineCap, dash: style.dash))
                context.stroke(path, with: .color(color), style: style)
            }
            if parts.milkyWay { draw(drawing.milkyWay, .white.opacity(0.75), StrokeStyle(lineWidth: 1.6, dash: [7, 6])) }
            if parts.figures { draw(drawing.figures, Color(red: 0.49, green: 0.72, blue: 1).opacity(0.75), StrokeStyle(lineWidth: 1.6, lineCap: .round)) }
            guard parts.names else { return }
            let marks = drawing.marks.filter { visible.contains($0.place) }
            let names = marks.map { context.resolve(Text(verbatim: $0.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)) }
            let places = SkyChartLayout.labels(marks.map(\.place), sizes: names.map { $0.measure(in: size) }, in: visible)
            var shadowed = context
            shadowed.addFilter(.shadow(color: .black, radius: 1.5))
            for (i, mark) in marks.enumerated() {
                guard let place = places[i] else { continue }
                let side = SkyChartLayout.circle
                let circle = Path(ellipseIn: CGRect(x: mark.place.x - side / 2, y: mark.place.y - side / 2, width: side, height: side))
                shadowed.stroke(circle, with: .color(Color(red: 1, green: 0.85, blue: 0.3)), lineWidth: 1.6)
                shadowed.draw(names[i], in: place)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L10n.t("Star Map")))
        .accessibilityValue(Text(parts.names ? chart.marks.map(\.name).formatted(.list(type: .and, width: .narrow)) : ""))
        .accessibilityIdentifier("sky-chart-overlay")
    }
}
