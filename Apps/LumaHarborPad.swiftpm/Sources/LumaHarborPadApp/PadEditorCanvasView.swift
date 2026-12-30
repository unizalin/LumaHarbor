import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

/// Owns the image canvas, comparison modes, crop/mask overlays, zoom and pan,
/// and the optional filmstrip. Editing state remains in the shared session.
struct PadEditorCanvasView: View {
    #if DEBUG
    static let debugInitialViewport = PadCanvasViewport.debugInitialViewport(
        arguments: ProcessInfo.processInfo.arguments
    )
    #endif

    @ObservedObject var editor: EditorSession
    @ObservedObject var skyMap: SkyMapState
    @ObservedObject var library: PadLibraryModel
    let services: PadAppServices
    @Binding var canvasViewport: PadCanvasViewport
    let size: CGSize
    let filmstripPhotos: [PhotoAsset]
    /// The open photo's ID in the library. `editor.photo` has the ID of its document.
    let filmstripCurrentPhotoID: PhotoID?
    let showsFilmstrip: Bool
    let onSelectFilmstripPhoto: (PhotoAsset) -> Void
    var focusZoomTrigger: Int = 0

    @AppStorage(FocusPointOverlayPolicy.storageKey) private var showFocusPoint = false
    @GestureState private var navigationValue: NavigationGesture.Value?
    @State private var wipeDragStartPosition: CGFloat?
    /// A SwiftUI tap may travel about 40 points, so a short drag would also count as one.
    @State private var fingerTravel = FingerTravel()

    private final class FingerTravel { var isDrag = false }

    private typealias NavigationGesture = SimultaneousGesture<MagnificationGesture, DragGesture>

    private enum CanvasSpace: Hashable {
        case viewport
    }

    var body: some View {
        EditorRenderObservedContent(renderState: editor.renderState) {
            canvasBody
        }
    }

    private var canvasBody: some View {
        ZStack {
            Color.black
            if editor.previewImage != nil || editor.originalImage != nil {
                GeometryReader { proxy in
                    viewportContent(in: proxy.size)
                }
            } else if editor.decodeFailed {
                ContentUnavailableView(
                    L10n.t("Couldn't show this photo"),
                    systemImage: "exclamationmark.triangle"
                )
            } else {
                ProgressView(L10n.t("Decoding RAW…"))
                    .tint(.white)
                    .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showsFilmstrip {
                PadEditorFilmstrip(
                    photos: filmstripPhotos,
                    currentPhotoID: filmstripCurrentPhotoID,
                    library: library,
                    services: services,
                    onSelect: onSelectFilmstripPhoto
                )
            }
        }
    }

    private func viewportContent(in viewportSize: CGSize) -> some View {
        let image = editor.displayedImage
        let imageFrame = image.map {
            fittedImageFrame(imageSize: CGSize(width: $0.width, height: $0.height), in: viewportSize)
        }
        let fittedContentSize = editor.compareMode == .single ? imageFrame?.size ?? viewportSize : viewportSize

        func transformed(for value: NavigationGesture.Value?) -> PadCanvasViewport {
            canvasViewport.applying(
                magnification: value?.first,
                translation: value?.second?.translation ?? .zero,
                fittedContentSize: fittedContentSize,
                viewportSize: viewportSize
            )
        }
        let visibleViewport = transformed(for: navigationValue)

        // Transform the image and editing overlays together. Measure navigation
        // drags in the fixed viewport so moving the content cannot skew them.
        return ZStack(alignment: .topLeading) {
            comparisonCanvas(
                image: image,
                imageFrame: imageFrame,
                viewportScale: visibleViewport.scale,
                in: viewportSize
            )
                .frame(width: viewportSize.width, height: viewportSize.height, alignment: .topLeading)
                .scaleEffect(visibleViewport.scale)
                .offset(visibleViewport.offset)
        }
        .overlay {
            if let imageFrame, editor.compareMode == .single {
                let scale = visibleViewport.scale
                let frame = CGRect(
                    x: viewportSize.width / 2 + (imageFrame.minX - viewportSize.width / 2) * scale + visibleViewport.offset.width,
                    y: viewportSize.height / 2 + (imageFrame.minY - viewportSize.height / 2) * scale + visibleViewport.offset.height,
                    width: imageFrame.width * scale, height: imageFrame.height * scale
                )
                SkyMapLayer(map: skyMap, editor: editor, viewSize: viewportSize, imageFrame: frame)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: focusZoomTrigger) { _, _ in
            var enabled = showFocusPoint
            let zoomed = FocusPointOverlayPolicy.applyPadFocusZoom(
                location: editor.focusLocation,
                orientation: editor.photo?.metadata.orientation,
                geometry: editor.displayedAdjustments.geometry,
                toolMode: editor.toolMode,
                compareMode: editor.compareMode,
                isShowingOriginal: editor.isShowingOriginal,
                imageFrame: imageFrame,
                viewportSize: viewportSize,
                viewport: &canvasViewport,
                showFocusPoint: &enabled
            )
            if zoomed, enabled != showFocusPoint {
                showFocusPoint = enabled
            }
        }
        .clipped()
        .contentShape(Rectangle())
        // Tool gestures on subviews take precedence over canvas navigation.
        .gesture(
            MagnificationGesture()
                .simultaneously(with: DragGesture(minimumDistance: 8, coordinateSpace: .named(CanvasSpace.viewport)))
                .updating($navigationValue) { value, state, _ in state = value }
                .onEnded { canvasViewport = transformed(for: $0) }
        )
        // Only watches; it must not take the drag away from the navigation above.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(CanvasSpace.viewport)).onChanged {
                // A drag that comes back to its start is still a drag.
                fingerTravel.isDrag = $0.translation != .zero
                    && (fingerTravel.isDrag || hypot($0.translation.width, $0.translation.height) >= 8)
            },
            including: editor.firstEdit?.isReviewing == true ? .all : .subviews
        )
        .coordinateSpace(name: CanvasSpace.viewport)
        .overlay { FirstEditHintView(editor: editor) }
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 8) {
                if editor.compareMode == .single, editor.isShowingOriginal, editor.originalImage != nil {
                    canvasLabel(L10n.t("Original"))
                }
                if navigationValue?.first != nil {
                    let zoom = Double(visibleViewport.scale).formatted(.number.precision(.fractionLength(0...2)))
                    canvasLabel("\(zoom)×")
                }
            }
            .padding(12)
            .allowsHitTesting(false)
        }
    }

    private func canvasLabel(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
    }

    /// Names one half of a comparison. It moves with its half and keeps its
    /// size when the photo is enlarged.
    private func halfLabel(_ text: String, at corner: Alignment, viewportScale: CGFloat) -> some View {
        canvasLabel(text)
            .padding(8)
            .scaleEffect(1 / max(viewportScale, 0.01), anchor: corner == .topLeading ? .topLeading : .topTrailing)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func comparisonCanvas(
        image: CGImage?,
        imageFrame: CGRect?,
        viewportScale: CGFloat,
        in viewportSize: CGSize
    ) -> some View {
        // Keep displaying the edited photo while the original loads.
        switch editor.comparisonOriginalImage == nil ? .single : editor.compareMode {
        case .single:
            if let image, let imageFrame {
                canvasImageWithOverlays(image, imageFrame: imageFrame, viewportScale: viewportScale)
                    .frame(width: viewportSize.width, height: viewportSize.height)
            }
        case .sideBySide:
            HStack(spacing: 1) {
                if let original = editor.comparisonOriginalImage {
                    canvasImage(original)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            halfLabel(L10n.t("Original"), at: .topLeading, viewportScale: viewportScale)
                        }
                }
                if let edited = editor.previewImage {
                    canvasImage(edited)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            halfLabel(L10n.t("Edited"), at: .topLeading, viewportScale: viewportScale)
                        }
                }
            }
            .frame(maxHeight: .infinity)
            .padding()
        case .verticalWipe:
            verticalWipeCanvas(viewportScale: viewportScale)
        }
    }

    /// The wipe viewport keeps the divider, clip, and 44pt gesture strip in
    /// the same coordinate system in portrait, landscape, and Split View.
    private func verticalWipeCanvas(viewportScale: CGFloat) -> some View {
        GeometryReader { wipeProxy in
            let dividerX = wipeProxy.size.width * editor.wipePosition
            ZStack(alignment: .leading) {
                // Fit both images to the full viewport before masking (IPAD-F4).
                // The two masks let each image's letterbox margins show the canvas background.
                if let edited = editor.previewImage {
                    canvasImage(edited)
                        .frame(width: wipeProxy.size.width, height: wipeProxy.size.height)
                        .mask(alignment: .trailing) {
                            Rectangle()
                                .frame(width: max(wipeProxy.size.width - dividerX, 0))
                        }
                }
                if let original = editor.comparisonOriginalImage {
                    canvasImage(original)
                        .frame(width: wipeProxy.size.width, height: wipeProxy.size.height)
                        .mask(alignment: .leading) {
                            Rectangle()
                                .frame(width: max(dividerX, 0))
                        }
                }
                halfLabel(L10n.t("Original"), at: .topLeading, viewportScale: viewportScale)
                halfLabel(L10n.t("Edited"), at: .topTrailing, viewportScale: viewportScale)
                Rectangle()
                    .fill(.white.opacity(0.9))
                    .frame(width: 2)
                    .offset(x: dividerX - 1)

                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 44)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .offset(x: dividerX - 22)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard wipeProxy.size.width > 0 else { return }
                                let start = wipeDragStartPosition ?? editor.wipePosition
                                if wipeDragStartPosition == nil {
                                    wipeDragStartPosition = start
                                }
                                editor.setWipePosition(
                                    start + value.translation.width / wipeProxy.size.width
                                )
                            }
                            .onEnded { _ in
                                wipeDragStartPosition = nil
                            }
                    )
            }
            .frame(width: wipeProxy.size.width, height: wipeProxy.size.height)
        }
        .padding()
    }

    private func canvasImageWithOverlays(
        _ image: CGImage,
        imageFrame: CGRect,
        viewportScale: CGFloat
    ) -> some View {
        ZStack {
            canvasImage(image)

            if editor.toolMode == .crop {
                PadCropOverlayView(editor: editor, imageFrame: imageFrame)
            }
            if editor.toolMode == .radialGradient {
                RadialMaskOverlayView(editor: editor, imageFrame: imageFrame)
            }
            if editor.toolMode == .brush {
                LegacyBrushMaskOverlayView(editor: editor, imageFrame: imageFrame)
            }
            if editor.toolMode == .brushMask {
                BrushMaskOverlayView(
                    editor: editor,
                    imageFrame: imageFrame,
                    showsCoveragePreview: true
                )
            }
            if editor.toolMode == .linearGradient {
                LinearGradientMaskOverlayView(editor: editor, imageFrame: imageFrame)
            }
            if editor.toolMode == .spotHeal {
                SpotHealMaskOverlayView(editor: editor, imageFrame: imageFrame)
            }
            if editor.toolMode == .whiteBalance {
                WhiteBalanceEyedropperOverlay(editor: editor, imageFrame: imageFrame, image: image)
            }
            FirstEditOverlayView(
                editor: editor, imageFrame: imageFrame, viewportScale: viewportScale,
                isDragged: { fingerTravel.isDrag }
            )
            if FocusPointOverlayPolicy.shouldDraw(
                isEnabled: showFocusPoint,
                hasLocation: editor.focusLocation != nil,
                toolMode: editor.toolMode,
                compareMode: editor.compareMode,
                isShowingOriginal: editor.isShowingOriginal
            ), let focusLocation = editor.focusLocation {
                FocusPointOverlayView(
                    location: focusLocation,
                    orientation: editor.photo?.metadata.orientation,
                    geometry: editor.displayedAdjustments.geometry,
                    imageFrame: imageFrame,
                    viewportScale: viewportScale
                )
            }
        }
    }

    private func fittedImageFrame(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }

        let aspect = imageSize.width / imageSize.height
        let availableAspect = container.width / container.height
        let fittedSize: CGSize
        if aspect > availableAspect {
            fittedSize = CGSize(width: container.width, height: container.width / aspect)
        } else {
            fittedSize = CGSize(width: container.height * aspect, height: container.height)
        }
        return CGRect(
            x: (container.width - fittedSize.width) / 2,
            y: (container.height - fittedSize.height) / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }

    private func canvasImage(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFit()
    }
}
