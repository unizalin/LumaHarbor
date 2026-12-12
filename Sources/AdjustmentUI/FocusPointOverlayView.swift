import CoreGraphics
import RawProcessingCore
import SwiftUI

/// High-contrast, non-interactive overlay displaying the camera's chosen focus
/// point on top of the preview image. Shared by Mac (`EditorView`) and iPad
/// (`PadEditorCanvasView`).
///
/// Both canvases wrap the image and overlays in `.scaleEffect(viewportScale)`,
/// so stroke widths and fixed marker sizes are divided by `viewportScale` to
/// keep a steady 2 pt screen-space line width at every zoom level.
public struct FocusPointOverlayView: View {
    private static let innerStrokeWidth: CGFloat = 2
    private static let outerStrokeWidth: CGFloat = 4
    private static let fixedMarkerSide: CGFloat = 28
    private static let centerDotDiameter: CGFloat = 4
    private static let centerDotHaloDiameter: CGFloat = 6

    private let location: SonyFocusLocation
    private let orientation: Int?
    private let geometry: GeometryAdjustments
    private let imageFrame: CGRect
    private let viewportScale: CGFloat

    public init(
        location: SonyFocusLocation,
        orientation: Int?,
        geometry: GeometryAdjustments,
        imageFrame: CGRect,
        viewportScale: CGFloat
    ) {
        self.location = location
        self.orientation = orientation
        self.geometry = geometry
        self.imageFrame = imageFrame
        self.viewportScale = viewportScale
    }

    public var body: some View {
        if let layout = FocusPointOverlayGeometry.layout(
            for: location,
            orientation: orientation,
            geometry: geometry,
            imageFrame: imageFrame
        ) {
            overlayContent(for: layout)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(FocusPointOverlayGeometry.accessibilityLabel(for: layout)))
                .accessibilityIdentifier("focus-point-overlay")
        }
    }

    @ViewBuilder
    private func overlayContent(for layout: FocusPointOverlayGeometry.Layout) -> some View {
        let innerWidth = FocusPointOverlayPolicy.compensated(Self.innerStrokeWidth, viewportScale: viewportScale)
        let outerWidth = FocusPointOverlayPolicy.compensated(Self.outerStrokeWidth, viewportScale: viewportScale)

        switch layout.marker {
        case .frame(let polygon):
            let path = polygonPath(polygon)
            ZStack {
                path.stroke(
                    Color.black.opacity(0.85),
                    style: StrokeStyle(lineWidth: outerWidth, lineJoin: .round)
                )
                path.stroke(
                    Color.white,
                    style: StrokeStyle(lineWidth: innerWidth, lineJoin: .round)
                )
            }
            .mask {
                Path(imageFrame)
            }
        case .fixedMarker:
            let side = FocusPointOverlayPolicy.compensated(Self.fixedMarkerSide, viewportScale: viewportScale)
            let boxRect = CGRect(
                x: layout.center.x - side / 2,
                y: layout.center.y - side / 2,
                width: side,
                height: side
            )
            let boxPath = Path(boxRect)
            let dotSize = FocusPointOverlayPolicy.compensated(Self.centerDotDiameter, viewportScale: viewportScale)
            let haloSize = FocusPointOverlayPolicy.compensated(Self.centerDotHaloDiameter, viewportScale: viewportScale)
            let haloPath = Path(ellipseIn: CGRect(
                x: layout.center.x - haloSize / 2,
                y: layout.center.y - haloSize / 2,
                width: haloSize,
                height: haloSize
            ))
            let dotPath = Path(ellipseIn: CGRect(
                x: layout.center.x - dotSize / 2,
                y: layout.center.y - dotSize / 2,
                width: dotSize,
                height: dotSize
            ))
            ZStack {
                boxPath.stroke(
                    Color.black.opacity(0.85),
                    style: StrokeStyle(lineWidth: outerWidth, lineJoin: .round)
                )
                boxPath.stroke(
                    Color.white,
                    style: StrokeStyle(lineWidth: innerWidth, lineJoin: .round)
                )
                haloPath.fill(Color.black.opacity(0.85))
                dotPath.fill(Color.white)
            }
            .mask {
                Path(imageFrame)
            }
        }
    }

    private func polygonPath(_ polygon: [CGPoint]) -> Path {
        Path { path in
            guard let first = polygon.first else { return }
            path.move(to: first)
            for point in polygon.dropFirst() {
                path.addLine(to: point)
            }
            path.closeSubpath()
        }
    }
}
