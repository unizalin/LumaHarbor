import CoreGraphics
import EditorCore
import Foundation
import Localization
import RawProcessingCore

/// Shared UI policy for the focus-point overlay across Mac and iPad:
/// toggle availability, app-preference storage, visibility gating, stroke
/// width compensation under `.scaleEffect`, and preview-resolution zoom math.
public enum FocusPointOverlayPolicy {
    /// `UserDefaults` / `@AppStorage` key. UI-only preference; never persisted
    /// to a sidecar or XMP.
    public static let storageKey = "editorShowFocusPoint"

    /// Default magnification factor (relative to fit) when zooming to the
    /// focus point at preview resolution.
    public static let focusZoomMultiplier: CGFloat = 3

    public enum Strings {
        public static var noFocusData: String {
            L10n.t("This photo has no focus point data")
        }

        public static var showFocusPointHelp: String {
            L10n.t("Show or hide the camera's chosen focus point")
        }

        public static var zoomToFocusPointHelp: String {
            L10n.t("Zoom to the camera's chosen focus point")
        }

        public static var focusPointOutsideCrop: String {
            L10n.t("Focus point is outside the current crop")
        }
    }

    public static func isToggleAvailable(focusLocation: SonyFocusLocation?) -> Bool {
        focusLocation != nil
    }

    public static func toggleHelp(focusLocation: SonyFocusLocation?) -> String {
        focusLocation == nil ? Strings.noFocusData : Strings.showFocusPointHelp
    }

    public static func zoomHelp(
        focusLocation: SonyFocusLocation?,
        orientation: Int?,
        geometry: GeometryAdjustments
    ) -> String {
        guard let focusLocation else {
            return Strings.noFocusData
        }
        guard FocusPointOverlayGeometry.isCenterVisible(
            for: focusLocation,
            orientation: orientation,
            geometry: geometry
        ) else {
            return Strings.focusPointOutsideCrop
        }
        return Strings.zoomToFocusPointHelp
    }

    public static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: storageKey)
    }

    /// Draws only in the plain single-photo adjust view when enabled and the
    /// photo carries a valid focus location. Hides whenever an editing tool
    /// owns the canvas, during side-by-side / wipe comparison, or while
    /// peeking at the unedited original.
    public static func shouldDraw(
        isEnabled: Bool,
        hasLocation: Bool,
        toolMode: EditorToolMode,
        compareMode: EditorSession.CompareMode,
        isShowingOriginal: Bool
    ) -> Bool {
        isEnabled
            && hasLocation
            && toolMode == .adjust
            && compareMode == .single
            && !isShowingOriginal
    }

    /// Whether "Zoom to Focus Point" can currently act on the displayed photo.
    public static func canZoomToFocusPoint(
        focusLocation: SonyFocusLocation?,
        orientation: Int?,
        geometry: GeometryAdjustments,
        toolMode: EditorToolMode,
        compareMode: EditorSession.CompareMode,
        isShowingOriginal: Bool
    ) -> Bool {
        guard let focusLocation,
              toolMode == .adjust,
              compareMode == .single,
              !isShowingOriginal else {
            return false
        }
        return FocusPointOverlayGeometry.isCenterVisible(
            for: focusLocation,
            orientation: orientation,
            geometry: geometry
        )
    }

    /// Compensates a screen-space stroke width or marker dimension for an
    /// enclosing `.scaleEffect(viewportScale)`, so the overlay stays crisp and
    /// constant thickness while zoomed. Invalid scales fall back to `width`.
    public static func compensated(_ width: CGFloat, viewportScale: CGFloat) -> CGFloat {
        guard viewportScale.isFinite, viewportScale > 0 else { return width }
        return width / viewportScale
    }

    /// Computes the `.offset` that places `point` at the center of `canvasSize`
    /// under SwiftUI's center-anchored `.scaleEffect(scale).offset(offset)`:
    /// `center + (point - center) * scale + offset == center`.
    public static func centeringOffset(
        for point: CGPoint,
        scale: CGFloat,
        canvasSize: CGSize
    ) -> CGSize {
        guard point.x.isFinite, point.y.isFinite,
              scale.isFinite, scale > 0,
              canvasSize.width.isFinite, canvasSize.height.isFinite else {
            return .zero
        }
        return CGSize(
            width: (canvasSize.width / 2 - point.x) * scale,
            height: (canvasSize.height / 2 - point.y) * scale
        )
    }

    /// Target scale for "Zoom to Focus Point" on iPad: at least 3× fit, never
    /// zooming out if already deeper, clamped to `PadCanvasViewport.maximumScale`.
    public static func padZoomScale(current: CGFloat) -> CGFloat {
        let base = current.isFinite ? current : PadCanvasViewport.fit.scale
        return min(max(base, focusZoomMultiplier), PadCanvasViewport.maximumScale)
    }

    /// Executes "Zoom to Focus Point" on the iPad canvas viewport. Enables the
    /// focus point overlay automatically if it was off when the zoom succeeds.
    @discardableResult
    public static func applyPadFocusZoom(
        location: SonyFocusLocation?,
        orientation: Int?,
        geometry: GeometryAdjustments,
        toolMode: EditorToolMode,
        compareMode: EditorSession.CompareMode,
        isShowingOriginal: Bool,
        imageFrame: CGRect?,
        viewportSize: CGSize,
        viewport: inout PadCanvasViewport,
        showFocusPoint: inout Bool
    ) -> Bool {
        guard toolMode == .adjust,
              compareMode == .single,
              !isShowingOriginal,
              let location,
              let imageFrame,
              let layout = FocusPointOverlayGeometry.layout(
                  for: location,
                  orientation: orientation,
                  geometry: geometry,
                  imageFrame: imageFrame
              ) else {
            return false
        }
        if !showFocusPoint {
            showFocusPoint = true
        }
        let targetScale = padZoomScale(current: viewport.scale)
        viewport = PadCanvasViewport.centered(
            on: layout.center,
            scale: targetScale,
            fittedContentSize: imageFrame.size,
            viewportSize: viewportSize
        )
        return true
    }
}
