import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// Marks subjects on the photo, moves the suggested crop and draws the guide
/// lines while the user looks at the one-tap suggestions.
public struct FirstEditOverlayView: View {
    @ObservedObject private var editor: EditorSession
    private let imageFrame: CGRect
    private let viewportScale: CGFloat
    private let isPanning: () -> Bool
    private let isDragged: () -> Bool
    /// Touch allows a tap to travel a little; a drag must not mark a subject too.
    @State private var touch = Touch()

    private final class Touch { var isDrag = false }

    /// `isPanning` is `true` while a drag moves the zoomed photo, so it moves no
    /// crop. `isDragged` only tells that the finger travelled, so its end is no tap.
    public init(
        editor: EditorSession, imageFrame: CGRect, viewportScale: CGFloat = 1,
        isPanning: @escaping () -> Bool = { false }, isDragged: @escaping () -> Bool = { false }
    ) {
        self.editor = editor
        self.imageFrame = imageFrame
        self.viewportScale = max(viewportScale, 0.01)
        self.isPanning = isPanning
        self.isDragged = isDragged
    }

    public var body: some View {
        if let state = editor.firstEdit, state.isReviewing, editor.isShowingOriginal {
            // The line stays, so the tilt of the original shows against it, or
            // the level lines when no horizon was found. The original is drawn
            // without any turn or crop of the photo.
            if state.guide == .horizon, editor.adjustments.geometry.isIdentity {
                lines(FirstEditGuideGeometry.path(
                    for: .horizon, in: imageFrame, spiralTurn: 0, horizonHeight: state.horizon?.y
                ))
            }
        } else if let state = editor.firstEdit, state.isReviewing, !state.isShowingEmphasisRange {
            ZStack {
                if state.isTurning {
                    FirstEditGuideGeometry.path(of: FirstEditGuideGeometry.levelLines(12), in: imageFrame)
                        .stroke(.white.opacity(0.4), lineWidth: 1 / viewportScale)
                }
                lines(FirstEditGuideGeometry.path(
                    for: state.guide, in: imageFrame, spiralTurn: state.spiralTurn, horizonHeight: state.horizonHeight
                ))

                surface(movesCrop: state.crop != nil)
                    .simultaneousGesture(SpatialTapGesture().onEnded { value in
                        guard !touch.isDrag, !isPanning(), !isDragged(),
                              imageFrame.width > 0, imageFrame.height > 0 else { return }
                        editor.tapFirstEditSubject(
                            x: value.location.x / imageFrame.width, y: value.location.y / imageFrame.height
                        )
                    })
                    .position(x: imageFrame.midX, y: imageFrame.midY)
                    .accessibilityLabel(Text(L10n.t("Photo. Select its subjects.")))

                ForEach(Array(state.subjects.enumerated()), id: \.element.id) { index, subject in
                    let (x, y) = state.shownPlace(x: subject.x, y: subject.y)
                    if (0...1).contains(x), (0...1).contains(y) {
                        Text("\(index + 1)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.accentColor, in: Circle())
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                            .scaleEffect(1 / viewportScale)
                            .position(x: imageFrame.minX + x * imageFrame.width, y: imageFrame.minY + y * imageFrame.height)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private func lines(_ path: Path) -> some View {
        ZStack {
            path.stroke(.black.opacity(0.45), lineWidth: 3 / viewportScale)
            path.stroke(.white.opacity(0.9), lineWidth: 1.2 / viewportScale)
        }
        .allowsHitTesting(false)
    }

    /// Without a suggested crop a drag stays free, so it can move the zoomed photo.
    @ViewBuilder private func surface(movesCrop: Bool) -> some View {
        let area = Rectangle()
            .fill(Color.clear)
            .contentShape(Rectangle())
            .frame(width: imageFrame.width, height: imageFrame.height)
        if movesCrop {
            area.modifier(CanvasDrag(onPress: { touch.isDrag = false }, base: { editor.firstEdit?.crop }) { base, value, _ in
                guard let base, !isPanning(), hypot(value.translation.width, value.translation.height) >= 5,
                      imageFrame.width > 0, imageFrame.height > 0 else { return }
                touch.isDrag = true
                editor.moveFirstEditCrop(
                    from: base, x: value.translation.width / imageFrame.width,
                    y: value.translation.height / imageFrame.height
                )
            })
        } else {
            area.onAppear { touch.isDrag = false }
        }
    }
}

/// The short instruction on top of the photo. It stays outside the zoomed area.
public struct FirstEditHintView: View {
    @ObservedObject private var editor: EditorSession

    public init(editor: EditorSession) { self.editor = editor }

    public var body: some View {
        hint.onChange(of: editor.firstEdit.flatMap(text(for:))) { _, text in
            // The hint is not in the focus order, so VoiceOver must be told.
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
    }

    @ViewBuilder private var hint: some View {
        if let state = editor.firstEdit, !editor.isShowingOriginal, let text = text(for: state) {
            HStack(spacing: 6) {
                if !state.isReviewing || state.isFindingSubject { ProgressView().controlSize(.small) }
                Text(text)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
        }
    }

    private func text(for state: FirstEditState) -> String? {
        guard state.isReviewing else { return L10n.t("Analyzing…") }
        if state.isShowingEmphasisRange {
            return state.emphasis == .suggested(hasOutline: true)
                ? L10n.t("Orange gets lighter, blue gets darker") : L10n.t("Blue gets darker")
        }
        if state.isFindingSubject { return L10n.t("Finding the subject…") }
        switch state.notice {
        case .tapSubjectFirst: return L10n.t("Select a subject in the photo first. Then choose a composition.")
        case .choiceImpossible:
            return L10n.t("This combination cuts a subject or removes too much. Try another one.")
        case .subjectFailed: return L10n.t("The subject could not be found. Try again.")
        case .previewFailed: return L10n.t("The suggestions could not be shown.")
        case nil:
            return state.subjects.isEmpty
                ? L10n.t("Select a subject in the photo. You can select several, or skip this step.") : nil
        }
    }
}
