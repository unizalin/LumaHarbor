import AdjustmentUI
import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// iPad's crop overlay uses the same normalized crop model as the Mac editor.
/// The view is kept in this target because the iPad app intentionally does
/// not depend on the Mac-only `LumaHarborApp` target. The drag math is the
/// shared `AdjustmentUI.CropDragMath` (W2-3), so both devices resize an
/// aspect-locked crop the same way.
struct PadCropOverlayView: View {
    @ObservedObject private var editor: EditorSession
    let imageFrame: CGRect

    /// The white corner dot stays visually small, but its transparent gesture
    /// surface must meet the iPad touch-target minimum so crop handles remain
    /// usable in portrait and Split View layouts.
    private static let handleHitAreaSize: CGFloat = 44

    @State private var dragBaseCrop: NormalizedCropRect?

    init(editor: EditorSession, imageFrame: CGRect) {
        self.editor = editor
        self.imageFrame = imageFrame
    }

    private var currentAdjustments: PhotoAdjustments {
        editor.adjustments
    }

    private var aspectRatio: Double? {
        switch currentAdjustments.geometry.cropAspectRatio {
        case .freeform: return nil
        case .original: return 1
        case .square: return imageFrame.height / imageFrame.width
        case .custom(let width, let height):
            guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
            return (width / height) * imageFrame.height / imageFrame.width
        }
    }

    private var crop: NormalizedCropRect {
        let base = currentAdjustments.geometry.crop ?? .full
        return aspectRatio.map { base.fitting(aspectRatio: $0) } ?? base
    }

    private var cropFrame: CGRect {
        CGRect(
            x: imageFrame.minX + crop.x * imageFrame.width,
            y: imageFrame.minY + crop.y * imageFrame.height,
            width: crop.width * imageFrame.width,
            height: crop.height * imageFrame.height
        )
    }

    var body: some View {
        ZStack {
            Path { path in
                path.addRect(imageFrame)
                path.addRect(cropFrame)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .frame(width: cropFrame.width, height: cropFrame.height)
                .position(x: cropFrame.midX, y: cropFrame.midY)
                .allowsHitTesting(false)

            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .frame(width: cropFrame.width, height: cropFrame.height)
                .position(x: cropFrame.midX, y: cropFrame.midY)
                .gesture(dragGesture(for: .move))

            ForEach(CropHandle.padCorners, id: \.self) { handle in
                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .shadow(radius: 1)
                    .frame(width: Self.handleHitAreaSize, height: Self.handleHitAreaSize)
                    .contentShape(Circle())
                    .position(handlePosition(handle))
                    .gesture(dragGesture(for: handle))
                    .accessibilityLabel(Text(handle.padAccessibilityLabel))
            }
        }
    }

    private func handlePosition(_ handle: CropHandle) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: cropFrame.minX, y: cropFrame.minY)
        case .topRight: return CGPoint(x: cropFrame.maxX, y: cropFrame.minY)
        case .bottomLeft: return CGPoint(x: cropFrame.minX, y: cropFrame.maxY)
        case .bottomRight: return CGPoint(x: cropFrame.maxX, y: cropFrame.maxY)
        case .move: return CGPoint(x: cropFrame.midX, y: cropFrame.midY)
        }
    }

    private func dragGesture(for handle: CropHandle) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let base = dragBaseCrop ?? crop
                if dragBaseCrop == nil { dragBaseCrop = base }
                let updated = CropDragMath.updatedCrop(
                    base: base,
                    handle: handle,
                    translation: value.translation,
                    imageFrameSize: imageFrame.size,
                    normalizedAspectRatio: aspectRatio
                )
                editor.updateAdjustments { $0.geometry.crop = updated.isFull ? nil : updated }
            }
            .onEnded { _ in dragBaseCrop = nil }
    }
}

private extension CropHandle {
    static let padCorners: [CropHandle] = [.topLeft, .topRight, .bottomLeft, .bottomRight]

    var padAccessibilityLabel: String {
        switch self {
        case .topLeft: return L10n.t("Crop top left")
        case .topRight: return L10n.t("Crop top right")
        case .bottomLeft: return L10n.t("Crop bottom left")
        case .bottomRight: return L10n.t("Crop bottom right")
        case .move: return L10n.t("Move crop")
        }
    }
}
