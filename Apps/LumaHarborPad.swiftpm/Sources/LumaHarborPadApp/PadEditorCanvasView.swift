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
    @ObservedObject var library: PadLibraryModel
    let services: PadAppServices
    @Binding var canvasViewport: PadCanvasViewport
    let size: CGSize
    let filmstripPhotos: [PhotoAsset]
    let showsFilmstrip: Bool
    let onSelectFilmstripPhoto: (PhotoAsset) -> Void
    var focusZoomTrigger: Int = 0

    @AppStorage(FocusPointOverlayPolicy.storageKey) private var showFocusPoint = false
    @GestureState private var navigationValue: NavigationGesture.Value?
    @State private var wipeDragStartPosition: CGFloat?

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
                    currentPhotoID: editor.photo?.id,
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
        .onChange(of: focusZoomTrigger) { _, _ in
            guard editor.toolMode == .adjust,
                  editor.compareMode == .single,
                  !editor.isShowingOriginal,
                  let location = editor.focusLocation,
                  let imageFrame,
                  let layout = FocusPointOverlayGeometry.layout(
                      for: location,
                      orientation: editor.photo?.metadata.orientation,
                      geometry: editor.displayedAdjustments.geometry,
                      imageFrame: imageFrame
                  ) else { return }
            let targetScale = FocusPointOverlayPolicy.padZoomScale(current: canvasViewport.scale)
            canvasViewport = PadCanvasViewport.centered(
                on: layout.center,
                scale: targetScale,
                fittedContentSize: imageFrame.size,
                viewportSize: viewportSize
            )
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
        .coordinateSpace(name: CanvasSpace.viewport)
        .overlay(alignment: .topLeading) {
            if navigationValue?.first != nil {
                let zoom = Double(visibleViewport.scale).formatted(.number.precision(.fractionLength(0...2)))
                Text(verbatim: "\(zoom)×")
                    .font(.caption.monospacedDigit())
                    .padding(8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func comparisonCanvas(
        image: CGImage?,
        imageFrame: CGRect?,
        viewportScale: CGFloat,
        in viewportSize: CGSize
    ) -> some View {
        switch editor.compareMode {
        case .single:
            if let image, let imageFrame {
                canvasImageWithOverlays(image, imageFrame: imageFrame, viewportScale: viewportScale)
                    .frame(width: viewportSize.width, height: viewportSize.height)
            }
        case .sideBySide:
            HStack(spacing: 1) {
                if let original = editor.originalImage {
                    canvasImage(original)
                        .frame(maxWidth: .infinity)
                }
                if let edited = editor.previewImage {
                    canvasImage(edited)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding()
        case .verticalWipe:
            verticalWipeCanvas
        }
    }

    /// The wipe viewport keeps the divider, clip, and 44pt gesture strip in
    /// the same coordinate system in portrait, landscape, and Split View.
    private var verticalWipeCanvas: some View {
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
                if let original = editor.originalImage {
                    canvasImage(original)
                        .frame(width: wipeProxy.size.width, height: wipeProxy.size.height)
                        .mask(alignment: .leading) {
                            Rectangle()
                                .frame(width: max(dividerX, 0))
                        }
                }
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
