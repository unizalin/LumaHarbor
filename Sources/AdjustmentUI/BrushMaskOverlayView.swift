import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

private let brushGestureCoordinateSpace = "adjustment-brush-overlay"

/// Shared canvas overlay for the source-coordinate adjustment brush.
///
/// This view deliberately has no legacy `LocalAdjustment` access.  Both Mac
/// and iPad feed the same `EditorSession` gesture API, while the mapper is
/// built from the geometry renderer's authoritative transform so the cursor,
/// saved paths, preview and export stay in the same coordinate space.
public struct BrushMaskOverlayView: View {
    @ObservedObject private var editor: EditorSession
    @ObservedObject private var brushDisplayState: EditorBrushDisplayState
    private let imageFrame: CGRect
    private let showsCoveragePreview: Bool

    @State private var gestureContext: BrushMaskGestureContext?
    @State private var performanceGestureID: UUID?
    @State private var cursorLocation: CGPoint?
    @State private var coverageTask: Task<CGImage?, Never>?

    public init(editor: EditorSession, imageFrame: CGRect, showsCoveragePreview: Bool = false) {
        self.editor = editor
        self.brushDisplayState = editor.brushDisplayState
        self.imageFrame = imageFrame
        self.showsCoveragePreview = showsCoveragePreview
    }

    private var masks: [BrushMask] {
        editor.adjustments.brushMasks
    }

    private var selectedMaskID: UUID? {
        editor.selectedBrushMaskID
    }

    /// Reverse the final displayed extent into the source extent expected by
    /// `BrushCoordinateMapping`.  GeometryRenderer applies quarter-turns
    /// before crop, so undo those size changes in reverse order.
    private var mapping: BrushCoordinateMapping? {
        guard imageFrame.width > 0, imageFrame.height > 0 else { return nil }
        var sourceSize = imageFrame.size
        if let crop = editor.adjustments.geometry.crop, !crop.isFull,
           crop.width > 0, crop.height > 0 {
            sourceSize = CGSize(width: sourceSize.width / crop.width,
                                height: sourceSize.height / crop.height)
        }
        if editor.adjustments.geometry.rotationDegrees == 90 ||
            editor.adjustments.geometry.rotationDegrees == 270 {
            sourceSize = CGSize(width: sourceSize.height, height: sourceSize.width)
        }
        return try? BrushCoordinateMapping(
            sourceExtent: CGRect(origin: imageFrame.origin, size: sourceSize),
            geometry: editor.adjustments.geometry
        )
    }

    public var body: some View {
        ZStack {
            coveragePreview

            if !showsCoveragePreview {
                ForEach(masks) { mask in
                    maskOverlay(mask)
                }
            }

            if editor.toolMode == .brushMask {
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .frame(width: imageFrame.width, height: imageFrame.height)
                    .position(x: imageFrame.midX, y: imageFrame.midY)
                    .gesture(paintGesture)
                    .accessibilityLabel(Text(L10n.t("Adjustment Brush")))
                    .accessibilityIdentifier("adjustment-brush-canvas")
            }

            if let cursorLocation, let mapping {
                Circle()
                    .stroke(Color.accentColor, lineWidth: 1.5)
                    .frame(width: cursorDiameter(mapping: mapping), height: cursorDiameter(mapping: mapping))
                    .position(cursorLocation)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .coordinateSpace(name: brushGestureCoordinateSpace)
        .onAppear {
            BrushUIPerformanceProbe.shared.activate()
        }
        .onReceive(editor.renderState.$previewImage) { image in
            if image != nil {
                BrushUIPerformanceProbe.shared.previewFrameBecameVisible()
            }
        }
        .onDisappear {
            BrushUIPerformanceProbe.shared.cancelGesture(
                id: performanceGestureID,
                reason: .viewDisappeared
            )
            editor.cancelBrushMaskGesture()
            gestureContext = nil
            performanceGestureID = nil
            cursorLocation = nil
            coverageTask?.cancel()
            coverageTask = nil
            if showsCoveragePreview {
                editor.setBrushMaskPreviewVisible(false)
            }
        }
        .onAppear { refreshCoveragePreview() }
        .onChange(of: editor.selectedBrushMaskID) { _, _ in refreshCoveragePreview() }
        .onChange(of: editor.isBrushMaskPreviewVisible) { _, _ in refreshCoveragePreview() }
        .onChange(of: editor.adjustmentRevision) { _, _ in refreshCoveragePreview() }
        .onChange(of: brushDisplayState.revision) { _, _ in refreshCoveragePreview() }
        .onChange(of: imageFrame.size) { _, _ in refreshCoveragePreview() }
    }

    @ViewBuilder
    private var coveragePreview: some View {
        if showsCoveragePreview,
           editor.isBrushMaskPreviewVisible,
           let image = editor.brushMaskPreviewImage {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .frame(width: imageFrame.width, height: imageFrame.height)
                .position(x: imageFrame.midX, y: imageFrame.midY)
                .opacity(0.48)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func refreshCoveragePreview() {
        coverageTask?.cancel()
        coverageTask = nil
        guard showsCoveragePreview,
              editor.isBrushMaskPreviewVisible,
              let selectedID = editor.selectedBrushMaskID,
              let mask = masks.first(where: { $0.id == selectedID }),
              let mapping,
              let request = editor.makeBrushMaskPreviewRequest(frameSize: imageFrame.size) else {
            return
        }
        let sourceExtent = mapping.sourceExtent
        let worker = Task.detached(priority: .userInitiated) {
            try? BrushMaskRenderer.renderCoveragePreview(
                mask,
                sourceExtent: sourceExtent,
                mapping: mapping,
                maxDimension: BrushMaskRenderer.maximumCoveragePreviewDimension
            )
        }
        coverageTask = worker
        Task { @MainActor in
            let result = await worker.value
            guard !Task.isCancelled, let result else { return }
            _ = editor.setBrushMaskPreviewImage(result, for: request)
        }
    }

    private func maskOverlay(_ mask: BrushMask) -> some View {
        let selected = mask.id == selectedMaskID
        return Canvas { context, _ in
            guard let mapping else { return }
            for stroke in mask.strokes where !stroke.points.isEmpty {
                let points = stroke.points.compactMap { try? mapping.sourceToDisplay($0) }
                guard let first = points.first else { continue }
                let width = max(displayDiameter(stroke: stroke, mapping: mapping), 2)
                let color: Color = stroke.mode == .erase ? .orange : .accentColor
                var path = Path()
                path.move(to: first)
                for point in points.dropFirst() {
                    path.addLine(to: point)
                }
                context.stroke(
                    path,
                    with: .color(color.opacity(selected ? 0.75 : 0.35)),
                    style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var paintGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(brushGestureCoordinateSpace))
            .onChanged { value in
                cursorLocation = value.location
                guard let mapping else { return }
                if gestureContext == nil {
                    performanceGestureID = BrushUIPerformanceProbe.shared.beginGesture(
                        kind: editor.brushMaskGestureSettings.mode.rawValue
                    )
                    gestureContext = editor.beginBrushMaskGesture(
                        at: value.startLocation,
                        mapping: mapping,
                        settings: editor.brushMaskGestureSettings
                    )
                    if gestureContext == nil {
                        BrushUIPerformanceProbe.shared.cancelGesture(
                            id: performanceGestureID,
                            reason: .gestureCancelled
                        )
                        performanceGestureID = nil
                    }
                }
                guard let context = gestureContext else { return }
                _ = editor.appendBrushMaskPoint(at: value.location, context: context)
            }
            .onEnded { value in
                defer {
                    gestureContext = nil
                    performanceGestureID = nil
                    cursorLocation = nil
                }
                guard let context = gestureContext else { return }
                if editor.endBrushMaskGesture(at: value.location, context: context) {
                    BrushUIPerformanceProbe.shared.requestGestureEnd(id: performanceGestureID)
                } else {
                    BrushUIPerformanceProbe.shared.cancelGesture(
                        id: performanceGestureID,
                        reason: .gestureCancelled
                    )
                    editor.cancelBrushMaskGesture()
                }
            }
    }

    private func displayDiameter(stroke: BrushMaskStroke, mapping: BrushCoordinateMapping) -> CGFloat {
        // `size` is defined against the source image's short side.  The
        // display scale below is derived from the same authoritative extent,
        // rather than from the SwiftUI frame independently.
        let sourceShortSide = min(mapping.sourceExtent.width, mapping.sourceExtent.height)
        let sourceRadius = stroke.size * sourceShortSide / 2
        let displayScale = min(
            mapping.displayExtent.width / max(mapping.sourceExtent.width, 1),
            mapping.displayExtent.height / max(mapping.sourceExtent.height, 1)
        )
        return CGFloat(max(sourceRadius * displayScale * 2 * (1 + stroke.feather), 1))
    }

    private func cursorDiameter(mapping: BrushCoordinateMapping) -> CGFloat {
        let settings = editor.brushMaskGestureSettings
        let sourceShortSide = min(mapping.sourceExtent.width, mapping.sourceExtent.height)
        let sourceRadius = settings.size * sourceShortSide / 2
        let displayScale = min(
            mapping.displayExtent.width / max(mapping.sourceExtent.width, 1),
            mapping.displayExtent.height / max(mapping.sourceExtent.height, 1)
        )
        return CGFloat(max(sourceRadius * displayScale * 2 * (1 + settings.feather), 2))
    }
}
