import AdjustmentUI
import AppKit
import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// The white balance eyedropper's on-canvas hit area, drawn on top of the
/// photo while `EditorSession.toolMode == .whiteBalance` (design spec
/// §6.4). A press-and-hold previews the sampled point live
/// (`EditorSession.previewEyedropper(sample:)`, which never touches
/// `history`/`saveState`); releasing commits it
/// (`EditorSession.finishEyedropper(at:in:context:)`) and returns to `.adjust`. The ring
/// marker is purely visual feedback for where the last sample was taken --
/// it carries no state of its own that affects the actual white balance.
struct EyedropperOverlayView: View {
    @ObservedObject var editor: EditorSession
    /// The fitted image rect from `AspectFitRect.fitting(...)` -- the same
    /// rectangle `CropOverlayView` (Task 2.3) draws and hit-tests against,
    /// so a click here lines up with the photo pixel for pixel regardless
    /// of window size or aspect ratio.
    let imageFrame: CGRect
    /// The currently displayed `CGImage` -- what the sample actually reads,
    /// via `PixelSampler`. Passed in rather than read from `editor
    /// .displayedImage` at gesture time, so what's sampled during a drag is
    /// always the frame the overlay itself was laid out against.
    let image: CGImage

    @State private var lastSampleLocation: CGPoint?
    @State private var samplingSnapshot: SamplingSnapshot?
    @State private var samplingAttempted = false
    @State private var isPointerOverPhoto = false
    private enum CanvasSpace: Hashable { case photo }

    private struct SamplingSnapshot {
        let image: CGImage
        let imageFrame: CGRect
        let context: EditorSession.EyedropperSamplingContext
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .frame(width: imageFrame.width, height: imageFrame.height)
                .onContinuousHover { phase in
                    switch phase {
                    case .active:
                        isPointerOverPhoto = true
                        NSCursor.crosshair.set()
                    case .ended:
                        restoreCursor()
                    }
                }
                .position(x: imageFrame.midX, y: imageFrame.midY)
                .gesture(sampleGesture)

            if let lastSampleLocation {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 1.5)
                    .frame(width: 20, height: 20)
                    .shadow(radius: 1)
                    .position(lastSampleLocation)
                    .allowsHitTesting(false)
            }
            if let issue = editor.eyedropperIssue {
                WhiteBalanceEyedropperIssueLabel(issue: issue)
            }
        }
        .coordinateSpace(.named(CanvasSpace.photo))
        .onDisappear(perform: restoreCursor)
        .help(L10n.t("Click a point that should be neutral gray"))
    }

    private func restoreCursor() {
        guard isPointerOverPhoto else { return }
        isPointerOverPhoto = false
        // Leave a cursor already set by the view the pointer entered alone.
        if NSCursor.current == .crosshair {
            NSCursor.arrow.set()
        }
    }

    private var sampleGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(CanvasSpace.photo))
            .onChanged { value in
                sample(at: value.location, commit: false)
            }
            .onEnded { value in
                sample(at: value.location, commit: true)
                samplingSnapshot = nil
                samplingAttempted = false
            }
    }

    private func sample(at location: CGPoint, commit: Bool) {
        if !samplingAttempted {
            samplingAttempted = true
            guard imageFrame.width > 0, imageFrame.height > 0,
                  let context = editor.beginEyedropperSampling(sourceImage: image) else {
                editor.rejectEyedropperSample(editor.whiteBalanceCapability == .valid ? .staleFrame : .unavailableBaseline)
                return
            }
            samplingSnapshot = SamplingSnapshot(image: image, imageFrame: imageFrame, context: context)
        }
        guard let snapshot = samplingSnapshot else { return }
        guard snapshot.imageFrame.contains(location) else {
            editor.rejectEyedropperSample(.outOfRange, context: snapshot.context)
            return
        }
        let pixel = AspectFitRect.imagePixel(
            at: location,
            imageFrame: snapshot.imageFrame,
            imageSize: CGSize(width: snapshot.image.width, height: snapshot.image.height)
        )
        guard let rgb = PixelSampler.sample(at: pixel, in: snapshot.image) else {
            editor.rejectEyedropperSample(.outOfRange, context: snapshot.context)
            return
        }
        lastSampleLocation = location
        editor.previewEyedropper(sample: WhiteBalanceEyedropper.Sample(red: rgb.red, green: rgb.green, blue: rgb.blue),
                                 context: snapshot.context)
        if commit {
            editor.finishEyedropper(at: pixel, in: snapshot.image, context: snapshot.context)
        }
    }
}
