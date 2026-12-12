import CoreGraphics

/// The iPad canvas transform, in multiples of fit and offsets in viewport points.
public struct PadCanvasViewport: Equatable, Sendable {
    public let scale: CGFloat
    public let offset: CGSize

    public static let fit = PadCanvasViewport(scale: 1, offset: .zero)
    public static let maximumScale: CGFloat = 5

    #if DEBUG
    /// Reads the simulator QA launch argument without consulting process state.
    public static func debugInitialViewport(arguments: [String]) -> Self {
        guard let flag = arguments.firstIndex(of: "-LumaHarborCanvasScale"),
              arguments.indices.contains(flag + 1),
              let value = Double(arguments[flag + 1]), value.isFinite else {
            return .fit
        }
        let scale = min(max(CGFloat(value), Self.fit.scale), Self.maximumScale)
        return Self(scale: scale, offset: .zero)
    }
    #endif

    public func applying(
        magnification: CGFloat? = nil,
        translation: CGSize = .zero,
        fittedContentSize: CGSize,
        viewportSize: CGSize
    ) -> Self {
        let nextScale = min(max(scale * (magnification ?? 1), Self.fit.scale), Self.maximumScale)
        guard nextScale > Self.fit.scale else { return .fit }

        // A resize can make the stored offset larger than the visible offset.
        let start = Self.clampedOffset(
            offset,
            scale: scale,
            fittedContentSize: fittedContentSize,
            viewportSize: viewportSize
        )
        let proposed: CGSize
        if magnification != nil {
            // Keep the content under the viewport center when pinching.
            let ratio = nextScale / scale
            proposed = CGSize(width: start.width * ratio, height: start.height * ratio)
        } else {
            proposed = CGSize(width: start.width + translation.width, height: start.height + translation.height)
        }
        return Self(
            scale: nextScale,
            offset: Self.clampedOffset(
                proposed,
                scale: nextScale,
                fittedContentSize: fittedContentSize,
                viewportSize: viewportSize
            )
        )
    }

    /// Centers the viewport on `point` (in `viewportSize` coordinates) at
    /// `scale`, clamping the resulting offset to the photo edges.
    public static func centered(
        on point: CGPoint,
        scale: CGFloat,
        fittedContentSize: CGSize,
        viewportSize: CGSize
    ) -> Self {
        guard scale.isFinite else { return .fit }
        let nextScale = min(max(scale, Self.fit.scale), Self.maximumScale)
        guard nextScale > Self.fit.scale else { return .fit }
        let proposed = FocusPointOverlayPolicy.centeringOffset(
            for: point,
            scale: nextScale,
            canvasSize: viewportSize
        )
        return Self(
            scale: nextScale,
            offset: clampedOffset(
                proposed,
                scale: nextScale,
                fittedContentSize: fittedContentSize,
                viewportSize: viewportSize
            )
        )
    }

    private static func clampedOffset(
        _ proposed: CGSize,
        scale: CGFloat,
        fittedContentSize: CGSize,
        viewportSize: CGSize
    ) -> CGSize {
        let limitX = max(0, (fittedContentSize.width * scale - viewportSize.width) / 2)
        let limitY = max(0, (fittedContentSize.height * scale - viewportSize.height) / 2)
        return CGSize(
            width: min(max(proposed.width, -limitX), limitX),
            height: min(max(proposed.height, -limitY), limitY)
        )
    }
}
