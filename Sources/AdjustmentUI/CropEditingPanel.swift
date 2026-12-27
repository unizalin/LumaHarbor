import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// The ratios that the crop page offers, all standing the same way.
enum CropRatioChoices {
    /// A ratio with a fixed shape decides. Otherwise the photo does.
    static func isPortrait(_ ratio: CropAspectRatio, frameSize: CGSize) -> Bool {
        if case .custom(let width, let height) = ratio, width != height { return height > width }
        return frameSize.height > frameSize.width
    }

    static func all(for ratio: CropAspectRatio, frameSize: CGSize) -> [CropAspectRatio] {
        let fixed = isPortrait(ratio, frameSize: frameSize) ? CropAspectRatio.portraitRatios : CropAspectRatio.landscapeRatios
        let choices = [.freeform, .original, .square] + fixed
        // An imported edit can hold a ratio that is not in the list.
        return choices.contains(ratio) ? choices : choices + [ratio]
    }

    /// The same ratio lying down or standing up. `nil` when it has no other side.
    static func turned(_ ratio: CropAspectRatio) -> CropAspectRatio? {
        guard case .custom(let width, let height) = ratio, width != height else { return nil }
        return .custom(width: height, height: width)
    }

    static func title(of ratio: CropAspectRatio) -> String {
        switch ratio {
        case .freeform: return L10n.t("Freeform")
        case .original: return L10n.t("Original")
        case .square: return "1:1"
        case .custom(let width, let height): return "\(width.formatted()):\(height.formatted())"
        }
    }
}

/// The iPad page while the crop frame is on the photo: the ratio, and one way
/// out for each answer.
public struct CropEditingPanel: View {
    @ObservedObject private var editor: EditorSession
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(editor: EditorSession) {
        self.editor = editor
    }

    private var ratio: CropAspectRatio { editor.adjustments.geometry.cropAspectRatio }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                ratioMenu
            } else {
                ViewThatFits(in: .horizontal) {
                    ratioPicker.pickerStyle(.segmented).frame(minHeight: 44)
                    ratioMenu
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions(wraps: false) }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    actions(wraps: true)
                }
            }
        }
    }

    private var ratioMenu: some View {
        ratioPicker.pickerStyle(.menu).adjustmentMenuRow(L10n.t("Aspect Ratio"))
    }

    private var ratioPicker: some View {
        Picker(L10n.t("Aspect Ratio"), selection: Binding(get: { ratio }, set: hold)) {
            ForEach(CropRatioChoices.all(for: ratio, frameSize: editor.uncroppedFrameSize), id: \.self) { ratio in
                Text(verbatim: CropRatioChoices.title(of: ratio)).fixedSize().tag(ratio)
            }
        }
    }

    private func hold(_ ratio: CropAspectRatio) {
        let frameSize = editor.uncroppedFrameSize
        editor.updateAdjustments { $0.geometry = $0.geometry.holdingCrop(to: ratio, frameSize: frameSize) }
    }

    /// In one row the names keep one line. In two rows they may wrap.
    @ViewBuilder private func actions(wraps: Bool) -> some View {
        let turned = CropRatioChoices.turned(ratio)
        Button {
            if let turned { hold(turned) }
        } label: {
            Label(L10n.t("Turn"), systemImage: "rotate.right").fixedSize(horizontal: !wraps, vertical: true)
        }
        .buttonStyle(PanelButtonStyle())
        .disabled(turned == nil)
        .accessibilityHint(Text(L10n.t("Swaps the width and the height of the crop.")))

        Button {
            editor.updateAdjustments { $0.geometry = $0.geometry.resettingCrop() }
        } label: {
            Text(L10n.t("Reset")).fixedSize(horizontal: !wraps, vertical: true)
        }
        .buttonStyle(PanelButtonStyle())
        .disabled(editor.adjustments.geometry.crop == nil)
        .accessibilityLabel(Text(L10n.t("Reset Crop")))

        Button {
            editor.cancelCrop()
        } label: {
            Text(L10n.t("Cancel")).fixedSize(horizontal: !wraps, vertical: true)
        }
        .buttonStyle(PanelButtonStyle())

        Button {
            editor.setToolMode(.adjust)
        } label: {
            Text(L10n.t("Done")).fixedSize(horizontal: !wraps, vertical: true)
        }
        .buttonStyle(PanelButtonStyle(isProminent: true))
        .accessibilityIdentifier("crop-done")
    }
}
