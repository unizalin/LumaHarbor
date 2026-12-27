import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// What each section of the Geometry tab resets.
enum GeometrySection: CaseIterable {
    case rotateAndFlip, straighten, perspective, crop, lensCorrection

    func reset(_ adjustments: inout PhotoAdjustments) {
        let geometry = adjustments.geometry
        switch self {
        case .rotateAndFlip:
            adjustments.geometry = geometry.resettingRotation()
            adjustments.geometry.flipHorizontal = false
            adjustments.geometry.flipVertical = false
        case .straighten: adjustments.geometry = geometry.resettingStraighten()
        case .perspective: adjustments.geometry = geometry.resettingPerspective()
        case .crop: adjustments.geometry = geometry.resettingCrop()
        case .lensCorrection: adjustments.lensCorrection = .neutral
        }
    }

    func isNeutral(in adjustments: PhotoAdjustments) -> Bool {
        var neutral = adjustments
        reset(&neutral)
        return neutral == adjustments
    }
}

/// Crop, rotate, flip, straighten (design spec §6.5, "Geometry" — new for
/// Phase 2, not one of §6.3's Basic/Color/Curve/Detail/Effects groups).
/// Rotate/flip/straighten write straight through `EditorSession
/// .updateAdjustments(_:)`, the same undo/autosave path every other
/// adjustment uses; "Edit Crop" instead flips `EditorSession.toolMode` to
/// `.crop`, which arms `CropOverlayView` on the photo itself -- dragging the
/// crop rect is a canvas gesture, not a slider, so it has no row here of its
/// own.
public struct GeometryAdjustmentPanel: View {
    @ObservedObject private var editor: EditorSession
    private let opensSections: Bool

    /// - Parameter opensSections: The page of its own opens the sections most
    ///   used. In the Mac's "Adjustments" list they start closed.
    public init(editor: EditorSession, opensSections: Bool = InspectorSectionExpansionPolicy.opensPageSections) {
        self.editor = editor
        self.opensSections = opensSections
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: InspectorHierarchyMetrics.sectionSpacing) {
            #if os(iOS)
            crop
            straighten
            rotateAndFlip
            perspective
            #else
            rotateAndFlip
            straighten
            perspective
            crop
            #endif
            lensCorrection
        }
    }

    /// On the Mac each section resets itself in its own menu. The iPad has the
    /// reset of the page in the panel's header.
    private func section<Content: View>(
        _ section: GeometrySection, _ title: String, isOpen: Bool, isFirst: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        #if os(iOS)
        Level2DisclosureGroup(title, initiallyExpanded: isOpen, content: content)
        #else
        Level2DisclosureGroup(title, initiallyExpanded: isOpen, isFirst: isFirst, trailing: {
            PanelActionsMenu(title) {
                Button {
                    editor.updateAdjustmentsWithAutoSync(isReset: true, section.reset)
                } label: {
                    Label(L10n.t("Reset"), systemImage: "arrow.counterclockwise")
                }
                .disabled(section.isNeutral(in: editor.adjustments))
            }
        }, content: content)
        #endif
    }

    private var rotateAndFlip: some View {
        section(.rotateAndFlip, L10n.t("Rotate & Flip"), isOpen: opensSections, isFirst: true) {
            #if os(iOS)
            // Two by two in the side panel, one row in the wide portrait panel.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { rotateAndFlipButtons }
                rotateAndFlipGrid
            }
            .labelStyle(.titleAndIcon)
            #else
            rotateAndFlipGrid.labelStyle(.titleOnly)
            #endif
        }
    }

    private var rotateAndFlipGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
            rotateAndFlipButtons
        }
    }

    private var rotateAndFlipButtons: some View {
        Group {
            Button {
                editor.updateAdjustments { $0.geometry = $0.geometry.rotatedCounterclockwise() }
            } label: {
                Label(L10n.t("Rotate Left"), systemImage: "rotate.left")
            }
            .help(L10n.t("Rotate Left"))
            .frame(maxWidth: .infinity, minHeight: AdjustmentControlMetrics.actionMinimumHeight)

            Button {
                editor.updateAdjustments { $0.geometry = $0.geometry.rotatedClockwise() }
            } label: {
                Label(L10n.t("Rotate Right"), systemImage: "rotate.right")
            }
            .help(L10n.t("Rotate Right"))
            .frame(maxWidth: .infinity, minHeight: AdjustmentControlMetrics.actionMinimumHeight)

            Button {
                editor.updateAdjustments { $0.geometry = $0.geometry.flippingHorizontal() }
            } label: {
                Label(L10n.t("Flip Horizontal"), systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
            }
            .help(L10n.t("Flip Horizontal"))
            .frame(maxWidth: .infinity, minHeight: AdjustmentControlMetrics.actionMinimumHeight)

            Button {
                editor.updateAdjustments { $0.geometry = $0.geometry.flippingVertical() }
            } label: {
                Label(L10n.t("Flip Vertical"), systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
            }
            .help(L10n.t("Flip Vertical"))
            .frame(maxWidth: .infinity, minHeight: AdjustmentControlMetrics.actionMinimumHeight)
        }
        .buttonStyle(PanelButtonStyle())
    }

    private var straighten: some View {
        section(.straighten, L10n.t("Straighten"), isOpen: opensSections) {
            AdjustmentSliderRow(
                label: L10n.t("Angle"),
                value: editor.adjustments.geometry.straightenDegrees,
                range: GeometryAdjustments.straightenRange,
                neutral: 0,
                fractionDigits: 1,
                onChange: { newValue in editor.updateAdjustments { $0.geometry.straightenDegrees = newValue } },
                onReset: { editor.updateAdjustments { $0.geometry = $0.geometry.resettingStraighten() } },
                onPreview: { newValue in editor.previewContinuousEdit { $0.geometry.straightenDegrees = newValue } },
                onCommitPreview: { editor.commitContinuousEdit() }
            )
        }
    }

    private var perspective: some View {
        section(.perspective, L10n.t("Perspective"), isOpen: InspectorSectionExpansionPolicy.opensPageSections) {
            VStack(alignment: .leading, spacing: 8) {
                AdjustmentRowGrid {
                    AdjustmentSliderRow(
                        label: L10n.t("Vertical"),
                        value: editor.adjustments.geometry.perspectiveVertical,
                        range: GeometryAdjustments.perspectiveRange,
                        neutral: 0,
                        fractionDigits: 1,
                        onChange: { newValue in editor.updateAdjustments { $0.geometry.perspectiveVertical = newValue } },
                        onReset: { editor.updateAdjustments { $0.geometry.perspectiveVertical = 0 } },
                        onPreview: { newValue in editor.previewContinuousEdit { $0.geometry.perspectiveVertical = newValue } },
                        onCommitPreview: { editor.commitContinuousEdit() }
                    )
                    AdjustmentSliderRow(
                        label: L10n.t("Horizontal"),
                        value: editor.adjustments.geometry.perspectiveHorizontal,
                        range: GeometryAdjustments.perspectiveRange,
                        neutral: 0,
                        fractionDigits: 1,
                        onChange: { newValue in editor.updateAdjustments { $0.geometry.perspectiveHorizontal = newValue } },
                        onReset: { editor.updateAdjustments { $0.geometry.perspectiveHorizontal = 0 } },
                        onPreview: { newValue in editor.previewContinuousEdit { $0.geometry.perspectiveHorizontal = newValue } },
                        onCommitPreview: { editor.commitContinuousEdit() }
                    )
                }
                #if os(iOS)
                // Each row resets itself. Only imported corner pins have no row.
                if editor.adjustments.geometry.cornerPins != nil {
                    Button(L10n.t("Reset Perspective")) {
                        editor.updateAdjustments { $0.geometry = $0.geometry.resettingPerspective() }
                    }
                    .panelLink()
                }
                #endif
            }
        }
    }

    private var crop: some View {
        section(.crop, L10n.t("Crop"), isOpen: opensSections) {
            #if os(iOS)
            // `CropEditingPanel` takes over while the crop frame is on the photo.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { cropActions(wraps: false) }
                VStack(spacing: 8) { cropActions(wraps: true) }
            }
            .menuStyle(.button)
            .buttonStyle(PanelButtonStyle())
            #else
            Button {
                editor.setToolMode(editor.toolMode == .crop ? .adjust : .crop)
            } label: {
                Text(editor.toolMode == .crop ? L10n.t("Done") : L10n.t("Edit Crop"))
            }
            .buttonStyle(PanelButtonStyle(isProminent: editor.toolMode == .crop))
            aspectRatioPicker
                .pickerStyle(.menu)
                .adjustmentMenuRow(L10n.t("Aspect Ratio"))
            #endif
        }
    }

    #if os(iOS)
    /// Beside each other the names keep one line. Below each other they may wrap.
    @ViewBuilder private func cropActions(wraps: Bool) -> some View {
        Button {
            editor.setToolMode(.crop)
        } label: {
            Label(L10n.t("Edit Crop"), systemImage: "crop").fixedSize(horizontal: !wraps, vertical: true)
        }
        Menu {
            aspectRatioPicker.pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Text(L10n.t("Aspect Ratio")).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: !wraps, vertical: true)
                Spacer(minLength: 0)
                Text(verbatim: CropRatioChoices.title(of: editor.adjustments.geometry.cropAspectRatio))
                    .fixedSize(horizontal: !wraps, vertical: true)
                Image(systemName: "chevron.up.chevron.down").font(.footnote)
            }
        }
        .accessibilityLabel(Text(L10n.t("Aspect Ratio")))
        .accessibilityValue(Text(verbatim: CropRatioChoices.title(of: editor.adjustments.geometry.cropAspectRatio)))
    }
    #endif

    private var aspectRatioPicker: some View {
        Picker(L10n.t("Aspect Ratio"), selection: aspectRatioBinding) {
            Text(L10n.t("Freeform")).tag(CropAspectRatio.freeform)
            Text(L10n.t("Original")).tag(CropAspectRatio.original)
            Text(L10n.t("Square")).tag(CropAspectRatio.square)
            Section(L10n.t("Landscape Orientation")) { ratioChoices(CropAspectRatio.landscapeRatios) }
            Section(L10n.t("Portrait Orientation")) { ratioChoices(CropAspectRatio.portraitRatios) }
            // An imported edit can hold a ratio that is not in this list.
            let current = editor.adjustments.geometry.cropAspectRatio
            if case .custom = current,
               !(CropAspectRatio.landscapeRatios + CropAspectRatio.portraitRatios).contains(current) {
                ratioChoices([current])
            }
        }
    }

    private var lensCorrection: some View {
        section(.lensCorrection, L10n.t("Lens Correction"), isOpen: false) {
            VStack(alignment: .leading, spacing: 8) {
                Picker(L10n.t("Lens Correction"), selection: lensCorrectionModeBinding) {
                    Text(L10n.t("Off")).tag(LensCorrectionMode.off)
                    Text(L10n.t("Automatic")).tag(LensCorrectionMode.automatic)
                    Text(L10n.t("Manual")).tag(LensCorrectionMode.manual)
                    Text(L10n.t("Bundled Profile")).tag(LensCorrectionMode.bundledProfile)
                }
                .pickerStyle(.menu)
                .adjustmentMenuRow(L10n.t("Mode"))

                if editor.adjustments.lensCorrection.mode == .manual
                    || editor.adjustments.lensCorrection.mode == .bundledProfile {
                    AdjustmentRowGrid {
                        AdjustmentSliderRow(
                            label: L10n.t("Distortion"), value: editor.displayedAdjustments.lensCorrection.distortionAmount,
                            range: -100...100, neutral: 0, fractionDigits: 1,
                            onChange: { newValue in editor.updateAdjustments { $0.lensCorrection.distortionAmount = newValue } },
                            onReset: { editor.updateAdjustmentsWithAutoSync { $0.lensCorrection.distortionAmount = 0 } },
                            onEditingChanged: editor.adjustmentSliderEditingChanged,
                            onPreview: { newValue in editor.previewContinuousEdit { $0.lensCorrection.distortionAmount = newValue } },
                            onCommitPreview: { editor.commitContinuousEdit() }
                        )
                        AdjustmentSliderRow(
                            label: L10n.t("Vignetting"), value: editor.displayedAdjustments.lensCorrection.vignettingAmount,
                            range: -100...100, neutral: 0, fractionDigits: 1,
                            onChange: { newValue in editor.updateAdjustments { $0.lensCorrection.vignettingAmount = newValue } },
                            onReset: { editor.updateAdjustmentsWithAutoSync { $0.lensCorrection.vignettingAmount = 0 } },
                            onEditingChanged: editor.adjustmentSliderEditingChanged,
                            onPreview: { newValue in editor.previewContinuousEdit { $0.lensCorrection.vignettingAmount = newValue } },
                            onCommitPreview: { editor.commitContinuousEdit() }
                        )
                        AdjustmentSliderRow(
                            label: L10n.t("Chromatic Aberration"), value: editor.displayedAdjustments.lensCorrection.tcaAmount,
                            range: -100...100, neutral: 0, fractionDigits: 1,
                            onChange: { newValue in editor.updateAdjustments { $0.lensCorrection.tcaAmount = newValue } },
                            onReset: { editor.updateAdjustmentsWithAutoSync { $0.lensCorrection.tcaAmount = 0 } },
                            onEditingChanged: editor.adjustmentSliderEditingChanged,
                            onPreview: { newValue in editor.previewContinuousEdit { $0.lensCorrection.tcaAmount = newValue } },
                            onCommitPreview: { editor.commitContinuousEdit() }
                        )
                    }
                }
            }
        }
    }

    private var lensCorrectionModeBinding: Binding<LensCorrectionMode> {
        Binding(
            get: { editor.adjustments.lensCorrection.mode },
            set: { newValue in editor.updateAdjustmentsWithAutoSync { $0.lensCorrection.mode = newValue } }
        )
    }

    private func ratioChoices(_ ratios: [CropAspectRatio]) -> some View {
        ForEach(ratios, id: \.self) { ratio in
            if case .custom(let width, let height) = ratio {
                Text(verbatim: "\(width.formatted()):\(height.formatted())").tag(ratio)
            }
        }
    }

    private var aspectRatioBinding: Binding<CropAspectRatio> {
        Binding(
            get: { editor.adjustments.geometry.cropAspectRatio },
            set: { newValue in
                let frameSize = editor.uncroppedFrameSize
                editor.updateAdjustments { $0.geometry = $0.geometry.holdingCrop(to: newValue, frameSize: frameSize) }
            }
        )
    }
}
