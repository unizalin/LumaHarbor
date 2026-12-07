import CoreGraphics
import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// Cross-platform canvas eyedropper. It captures the displayed frame and
/// sampling context at press time so a later render cannot change the meaning
/// of the gesture.
public struct WhiteBalanceEyedropperOverlay: View {
    @ObservedObject private var editor: EditorSession
    private let imageFrame: CGRect
    private let image: CGImage
    @State private var snapshot: Snapshot?
    @State private var attempted = false
    #if os(iOS)
    @State private var pointerLocation: CGPoint?
    #endif
    private enum CanvasSpace: Hashable { case photo }

    private struct Snapshot {
        let image: CGImage
        let frame: CGRect
        let context: EditorSession.EyedropperSamplingContext
    }

    public init(editor: EditorSession, imageFrame: CGRect, image: CGImage) {
        self.editor = editor
        self.imageFrame = imageFrame
        self.image = image
    }

    public var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .frame(width: imageFrame.width, height: imageFrame.height)
                #if os(iOS)
                .onContinuousHover(coordinateSpace: .named(CanvasSpace.photo)) { phase in
                    switch phase {
                    case .active(let location): pointerLocation = location
                    case .ended: pointerLocation = nil
                    }
                }
                #endif
                .position(x: imageFrame.midX, y: imageFrame.midY)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(CanvasSpace.photo))
                        .onChanged { sample($0.location, commit: false) }
                        .onEnded {
                            sample($0.location, commit: true)
                            snapshot = nil
                            attempted = false
                        }
                )
                .accessibilityLabel(Text(L10n.t("White Balance Eyedropper")))
            #if os(iOS)
            if let pointerLocation {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 1)
                    .position(pointerLocation)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            #endif
            if let issue = editor.eyedropperIssue {
                WhiteBalanceEyedropperIssueLabel(issue: issue)
            }
        }
        .coordinateSpace(.named(CanvasSpace.photo))
    }

    private func sample(_ location: CGPoint, commit: Bool) {
        if !attempted {
            attempted = true
            guard imageFrame.width > 0, imageFrame.height > 0,
                  let context = editor.beginEyedropperSampling(sourceImage: image) else {
                editor.rejectEyedropperSample(editor.whiteBalanceCapability == .valid ? .staleFrame : .unavailableBaseline)
                return
            }
            snapshot = Snapshot(image: image, frame: imageFrame, context: context)
        }
        guard let snapshot else { return }
        guard snapshot.frame.contains(location) else {
            editor.rejectEyedropperSample(.outOfRange, context: snapshot.context)
            return
        }
        let fractionX = (location.x - snapshot.frame.minX) / snapshot.frame.width
        let fractionY = (location.y - snapshot.frame.minY) / snapshot.frame.height
        let pixel = CGPoint(
            x: min(max(fractionX, 0), 1) * CGFloat(snapshot.image.width),
            y: min(max(fractionY, 0), 1) * CGFloat(snapshot.image.height)
        )
        guard let rgb = PixelSampler.sample(at: pixel, in: snapshot.image) else {
            editor.rejectEyedropperSample(.outOfRange, context: snapshot.context)
            return
        }
        editor.previewEyedropper(sample: .init(red: rgb.red, green: rgb.green, blue: rgb.blue),
            context: snapshot.context)
        if commit {
            editor.finishEyedropper(at: pixel, in: snapshot.image, context: snapshot.context)
        }
    }
}

public struct WhiteBalanceEyedropperIssueLabel: View {
    private let issue: WhiteBalanceEyedropper.SampleIssue

    public init(issue: WhiteBalanceEyedropper.SampleIssue) {
        self.issue = issue
    }

    public var body: some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.black.opacity(0.72), in: Capsule())
            .allowsHitTesting(false)
    }

    private var message: String {
        switch issue {
        case .nonFinite: return L10n.t("The sampled color is unavailable.")
        case .outOfRange: return L10n.t("Choose a visible pixel inside the photo.")
        case .tooDark: return L10n.t("Choose a brighter neutral area.")
        case .clipped: return L10n.t("Choose a neutral area without clipped highlights.")
        case .tooSaturated: return L10n.t("Choose a less saturated neutral area.")
        case .unavailableBaseline: return L10n.t("White balance is unavailable for this photo.")
        case .staleFrame: return L10n.t("Wait for the current preview before sampling.")
        }
    }
}
