import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI

/// Linear gradients (design spec §6.6, roadmap Phase 4 Task 4.3 -- first
/// Mac UI). "Add Gradient" appends a new centered `LocalAdjustment` and
/// enters `.linearGradient` tool mode, which arms `LinearGradientOverlayView`
/// on the photo itself for dragging its position/angle/range -- the same
/// "list row here, canvas gesture there" split `GeometryAdjustmentPanel`
/// already established for crop. Every list row's own controls (exposure,
/// delete) write straight through `EditorSession.updateAdjustments(_:)`,
/// the same undo/autosave path every other adjustment uses.
///
/// Spot heal (Task 4.5) is the second section below, mirroring this same
/// panel's own "add / list / select / delete, plus the selected entry's own
/// controls" structure.
public struct LocalAdjustmentsPanel: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @ObservedObject private var editor: EditorSession
    @State private var brushMaskRename: BrushMaskRenameRequest?
    @State private var renameFocusReturn: BrushMaskRenameFocusReturn?
    @AccessibilityFocusState(for: .voiceOver) private var focusedBrushID: UUID?
    @State private var pendingBrushModeFocus: BrushMaskStrokeMode?
    @AccessibilityFocusState(for: .voiceOver) private var focusedBrushMode: BrushMaskStrokeMode?
    #if os(macOS)
    @State private var pendingSkyControlsID: UUID?
    #endif
    private let showsBrushMaskPreview: Bool

    public init(editor: EditorSession, showsBrushMaskPreview: Bool = false) {
        self.editor = editor
        self.showsBrushMaskPreview = showsBrushMaskPreview
    }

    private var masks: [LocalAdjustment] {
        editor.adjustments.localAdjustments.filter { $0.kind != .spotHeal }
    }

    private var spotHeals: [LocalAdjustment] {
        editor.adjustments.localAdjustments.filter { $0.kind == .spotHeal }
    }

    private var selectedMaskToolMode: EditorToolMode? {
        guard let selectedID = editor.selectedLocalAdjustmentID,
              let selectedMask = masks.first(where: { $0.id == selectedID }) else {
            return nil
        }
        return canvasToolMode(for: editor.activeLocalMask(in: selectedMask).kind)
    }

    // Kept as a named predicate for the linear-gradient affordance and for
    // source-level UI contracts; radial and brush masks use the same button
    // through `selectedMaskToolMode` below.
    private var selectedMaskIsLinear: Bool {
        selectedMaskToolMode == .linearGradient
    }

    private var isLinearGradientToolActive: Bool {
        editor.toolMode == .linearGradient
    }

    #if os(iOS)
    private static let maskRowSpacing: CGFloat = 0
    #else
    private static let maskRowSpacing: CGFloat = 12
    #endif

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            maskToolbar

            if masks.isEmpty {
                Text(L10n.t("No masks yet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: Self.maskRowSpacing) {
                    ForEach(masks) { mask in
                        maskRow(for: mask)
                    }
                }
            }

            Divider()
            adjustmentBrushSection

            Divider()

            spotHealToolbar

            if spotHeals.isEmpty {
                Text(L10n.t("No spot heals yet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: Self.maskRowSpacing) {
                    ForEach(spotHeals) { heal in
                        spotHealRow(for: heal)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("Local adjustments are non-destructive."))
                Text(L10n.t("Your RAW original was not changed."))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .onChange(of: selectedMaskToolMode) { _, mode in
            if canvasToolMode(for: editor.toolMode) != nil {
                editor.setToolMode(mode ?? .adjust)
            }
        }
        #if os(macOS)
        .onChange(of: editor.isResolvingSkyMask) { _, isResolving in
            if isResolving { pendingSkyControlsID = nil }
        }
        .onChange(of: editor.isPreparingSkyModel) { _, isPreparing in
            if !isPreparing { pendingSkyControlsID = nil }
        }
        #endif
        .sheet(item: $brushMaskRename, onDismiss: restoreBrushMaskFocus) { request in
            BrushMaskRenameSheet(request: request)
        }
    }

    private func restoreBrushMaskFocus() {
        guard let destination = renameFocusReturn else { return }
        renameFocusReturn = nil
        guard isVoiceOverEnabled, editor.photo?.id == destination.photoID,
              editor.selectedBrushMaskID == destination.brushID,
              editor.adjustments.brushMasks.contains(where: { $0.id == destination.brushID }) else { return }
        focusedBrushID = destination.brushID
    }

    private var maskToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                addMaskButton
                Spacer(minLength: 8)
                editMasksButton
            }

            VStack(alignment: .leading, spacing: 8) {
                addMaskButton
                editMasksButton
            }
        }
    }

    private var addMaskButton: some View {
        Menu {
            Button(L10n.t("Linear Gradient")) { addMask(kind: .linearGradient) }
            Button(L10n.t("Radial Gradient")) { addMask(kind: .radialGradient) }
            Button(L10n.t("Brush")) { addMask(kind: .brush) }
            Button(L10n.t("Luminance Range")) { addMask(kind: .luminanceRange) }
            Button(L10n.t("Color Range")) { addMask(kind: .colorRange) }
            Button(L10n.t("Subject")) { addMask(kind: .subject) }
            Button(L10n.t("Background")) { addMask(kind: .background) }
            Button(L10n.t("Sky")) { addMask(kind: .sky) }
        } label: {
            Label(L10n.t("Add Mask"), systemImage: "plus")
        }
        .disabled(editor.photo == nil)
        .panelLink()
    }

    private var editMasksButton: some View {
        Button {
            if let selectedMaskToolMode,
               editor.toolMode == selectedMaskToolMode {
                editor.setToolMode(.adjust)
            } else if let selectedMaskToolMode {
                editor.setToolMode(selectedMaskToolMode)
            }
        } label: {
            Text(editor.toolMode == selectedMaskToolMode ? L10n.t("Done") : L10n.t("Edit Masks"))
        }
        .disabled(
            editor.photo == nil
                || masks.isEmpty
                || (!selectedMaskIsLinear && selectedMaskToolMode == nil)
        )
        .panelLink(alignment: .trailing)
    }

    private var spotHealToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                addSpotHealButton
                Spacer(minLength: 8)
                editSpotHealsButton
            }

            VStack(alignment: .leading, spacing: 8) {
                addSpotHealButton
                editSpotHealsButton
            }
        }
    }

    private var addSpotHealButton: some View {
        Button {
            let newHeal = LocalAdjustment(kind: .spotHeal)
            editor.updateAdjustments { $0.localAdjustments.append(newHeal) }
            editor.selectedLocalAdjustmentID = newHeal.id
            editor.setToolMode(.spotHeal)
        } label: {
            Label(L10n.t("Add Spot Heal"), systemImage: "bandage")
        }
        .disabled(editor.photo == nil)
        .panelLink()
    }

    private var editSpotHealsButton: some View {
        Button {
            editor.setToolMode(editor.toolMode == .spotHeal ? .adjust : .spotHeal)
        } label: {
            Text(editor.toolMode == .spotHeal ? L10n.t("Done") : L10n.t("Edit Spot Heals"))
        }
        .disabled(editor.photo == nil || spotHeals.isEmpty)
        .panelLink(alignment: .trailing)
    }

    private func addMask(kind: LocalAdjustmentKind) {
        if kind == .sky {
            #if os(macOS)
            let existingSkyIDs = Set(editor.adjustments.localAdjustments.filter { $0.kind == .sky }.map(\.id))
            #endif
            editor.addSkyMaskIfNeeded()
            #if os(macOS)
            if editor.isPreparingSkyModel,
               let newSkyID = editor.adjustments.localAdjustments.last(where: {
                   $0.kind == .sky && !existingSkyIDs.contains($0.id)
               })?.id {
                pendingSkyControlsID = newSkyID
            }
            #endif
            return
        }
        let defaultPatch: LocalAdjustmentPatch
        switch kind {
        case .linearGradient, .radialGradient, .brush:
            defaultPatch = LocalAdjustmentPatch(exposure: 0.5)
        case .luminanceRange, .colorRange, .subject, .background:
            defaultPatch = LocalAdjustmentPatch(exposure: 0.3, contrast: 5)
        case .spotHeal:
            defaultPatch = LocalAdjustmentPatch()
        case .sky:
            defaultPatch = LocalAdjustmentPatch(exposure: -0.3)
        }

        let newMask = LocalAdjustment(
            kind: kind,
            adjustments: defaultPatch
        )
        editor.updateAdjustments { $0.localAdjustments.append(newMask) }
        editor.selectedLocalAdjustmentID = newMask.id
        if let mode = canvasToolMode(for: kind) {
            editor.setToolMode(mode)
        } else if canvasToolMode(for: editor.toolMode) != nil {
            editor.setToolMode(.adjust)
        }
    }

    private func maskRow(for mask: LocalAdjustment) -> some View {
        let isSelected = editor.selectedLocalAdjustmentID == mask.id
        let title = FirstEditCloudLayer.isAutomatic(mask) ? L10n.t("Automatic Clouds")
            : FirstEditEmphasisLayer.isAutomatic(mask)
            ? L10n.t(FirstEditEmphasisLayer.isSurroundings(mask) ? "Emphasis: Surroundings" : "Emphasis: Subject")
            : mask.name.isEmpty ? maskKindTitle(mask.kind) : mask.name
        #if os(macOS)
        let isPendingSkyControls = mask.kind == .sky
            && pendingSkyControlsID == mask.id
            && editor.isPreparingSkyModel
            && !editor.isResolvingSkyMask
        #else
        let isPendingSkyControls = false
        #endif

        let symbol: String = {
            switch mask.kind {
            case .linearGradient: return "rectangle.lefthalf.filled"
            case .radialGradient: return "circle.circle"
            case .brush: return "paintbrush"
            case .luminanceRange: return "sun.max"
            case .colorRange: return "paintpalette"
            case .subject: return "person.crop.circle"
            case .background: return "photo"
            case .spotHeal: return "bandage"
            case .sky: return "cloud.sun"
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    maskSelectionButton(mask, title: title, symbol: symbol, isSelected: isSelected)
                    Spacer(minLength: 8)
                    maskActions(mask)
                }

                VStack(alignment: .leading, spacing: 6) {
                    maskSelectionButton(mask, title: title, symbol: symbol, isSelected: isSelected)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Spacer(minLength: 0)
                        maskActions(mask)
                    }
                }
            }
            .touchMaskRow(isSelected: isSelected)

            if isSelected {
                SkyMaskControlsGate(isPending: isPendingSkyControls) {
                    VStack(spacing: 8) {
                    maskComponents(for: mask)
                    localPresetMenu(for: mask.id)

                    AdjustmentRowGrid {
                        AdjustmentSliderRow(
                            label: L10n.t("Opacity"),
                            value: mask.opacity,
                            range: 0...100,
                            neutral: 100,
                            fractionDigits: 1,
                            onChange: { newValue in
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                                    adjustments.localAdjustments[index].opacity = newValue
                                }
                            },
                            onReset: {
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                                    adjustments.localAdjustments[index].opacity = 100
                                }
                            },
                            onPreview: { newValue in
                                previewLocalAdjustment(mask.id) { $0.opacity = newValue }
                            },
                            onCommitPreview: { editor.commitContinuousEdit() }
                        )
                        .spansAdjustmentColumns()

                        AdjustmentSliderRow(
                            label: L10n.t("Exposure"),
                            value: mask.adjustments.exposure ?? 0,
                            range: -5...5,
                            neutral: 0,
                            fractionDigits: 1,
                            onChange: { newValue in
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                                    adjustments.localAdjustments[index].adjustments.exposure = newValue
                                }
                            },
                            onReset: {
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                                    adjustments.localAdjustments[index].adjustments.exposure = nil
                                }
                            },
                            onPreview: { newValue in
                                previewLocalAdjustment(mask.id) { $0.adjustments.exposure = newValue }
                            },
                            onCommitPreview: { editor.commitContinuousEdit() }
                        )

                        AdjustmentSliderRow(
                            label: L10n.t("Contrast"),
                            value: mask.adjustments.contrast ?? 0,
                            range: -100...100,
                            neutral: 0,
                            fractionDigits: 1,
                            onChange: { newValue in
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                                    adjustments.localAdjustments[index].adjustments.contrast = newValue
                                }
                            },
                            onReset: {
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                                    adjustments.localAdjustments[index].adjustments.contrast = nil
                                }
                            },
                            onPreview: { newValue in
                                previewLocalAdjustment(mask.id) { $0.adjustments.contrast = newValue }
                            },
                            onCommitPreview: { editor.commitContinuousEdit() }
                        )

                        #if os(iOS)
                        localEffectSlider(L10n.t("Highlights"), patch: mask.adjustments, field: \.highlights, range: -100...100, id: mask.id)
                        localEffectSlider(L10n.t("Shadows"), patch: mask.adjustments, field: \.shadows, range: -100...100, id: mask.id)
                        localEffectSlider(L10n.t("Whites"), patch: mask.adjustments, field: \.whites, range: -100...100, id: mask.id)
                        localEffectSlider(L10n.t("Blacks"), patch: mask.adjustments, field: \.blacks, range: -100...100, id: mask.id)
                        #endif

                        AdjustmentSliderRow(
                            label: L10n.t("Saturation"),
                            value: mask.adjustments.saturation ?? 0,
                            range: -100...100,
                            neutral: 0,
                            fractionDigits: 1,
                            onChange: { newValue in
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                                    adjustments.localAdjustments[index].adjustments.saturation = newValue
                                }
                            },
                            onReset: {
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                                    adjustments.localAdjustments[index].adjustments.saturation = nil
                                }
                            },
                            onPreview: { newValue in
                                previewLocalAdjustment(mask.id) { $0.adjustments.saturation = newValue }
                            },
                            onCommitPreview: { editor.commitContinuousEdit() }
                        )
                    }

                    localEffectControls(for: mask)
                    }
                }
            }
        }
        .pointerMaskRow(isSelected: isSelected)
    }

    private func localPresetMenu(for id: UUID) -> some View {
        Menu {
            ForEach(BuiltInLocalPreset.allCases) { preset in
                Button(PresetDisplayText(preset).name) {
                    updateLocalPatch(id) { $0 = preset.patch }
                }
            }
        } label: {
            Label(L10n.t("Presets"), systemImage: "slider.horizontal.3")
        }
        .panelLink()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func localEffectControls(for mask: LocalAdjustment) -> some View {
        let patch = editor.displayedAdjustments.localAdjustments.selecting(mask.id)?.adjustments ?? mask.adjustments
        return VStack(alignment: .leading, spacing: 8) {
            colorSwatch(L10n.t("Color"), color: patch.colorOverlay, for: mask.id,
                        read: { $0.colorOverlay }, write: { $0.colorOverlay = $1 })
            if mask.kind == .linearGradient {
                DisclosureGroup {
                    gradientColorSwatch(L10n.t("Start Color"), field: \.start, colors: patch.gradientColors, for: mask.id)
                    gradientColorSwatch(L10n.t("End Color"), field: \.end, colors: patch.gradientColors, for: mask.id)
                } label: {
                    maskSectionLabel(L10n.t("Gradient Colors"))
                }
            }
            splitToningControls(patch.splitToning ?? .neutral, for: mask.id)
            AdjustmentRowGrid {
                localEffectSlider(L10n.t("Clarity"), patch: patch, field: \.clarity, range: -100...100, id: mask.id)
                localEffectSlider(L10n.t("Dehaze"), patch: patch, field: \.dehaze, range: -100...100, id: mask.id)
                localEffectSlider(L10n.t("Sharpening"), patch: patch, field: \.sharpness, range: 0...150, id: mask.id)
                localEffectSlider(L10n.t("Noise Reduction"), patch: patch, field: \.noiseReduction, range: 0...100, id: mask.id)
            }
        }
    }

    private func localEffectSlider(
        _ label: String, patch: LocalAdjustmentPatch, field: WritableKeyPath<LocalAdjustmentPatch, Double?>,
        range: ClosedRange<Double>, id: UUID
    ) -> some View {
        AdjustmentSliderRow(
            label: label,
            value: patch[keyPath: field] ?? 0,
            range: range,
            neutral: 0,
            fractionDigits: 1,
            onChange: { value in updateLocalPatch(id) { $0[keyPath: field] = value } },
            onReset: { updateLocalPatch(id) { $0[keyPath: field] = nil } },
            onPreview: { value in previewLocalAdjustment(id) { $0.adjustments[keyPath: field] = value } },
            onCommitPreview: { editor.commitContinuousEdit() },
            expandsSliderAtAccessibilitySize: true
        )
    }

    private func gradientColorSwatch(
        _ label: String, field: WritableKeyPath<LinearGradientColors, LocalColorOverlay?>,
        colors: LinearGradientColors?, for id: UUID
    ) -> some View {
        colorSwatch(label, isSetting: true, color: colors?[keyPath: field], for: id, read: { $0.gradientColors?[keyPath: field] }) { patch, swatch in
            var colors = patch.gradientColors ?? LinearGradientColors()
            colors[keyPath: field] = swatch
            patch.gradientColors = colors.start == nil && colors.end == nil ? nil : colors
        }
    }

    private func splitToningControls(_ tone: SplitToning, for id: UUID) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                AdjustmentRowGrid {
                    splitToningHeading(L10n.t("Shadows"))
                    splitToningSlider(L10n.t("Hue"), section: L10n.t("Shadows"), tone: tone, field: \.shadowHue, range: 0...360, for: id)
                    splitToningSlider(L10n.t("Color Saturation"), section: L10n.t("Shadows"), tone: tone, field: \.shadowSaturation, range: 0...100, for: id)
                    splitToningHeading(L10n.t("Highlights"))
                    splitToningSlider(L10n.t("Hue"), section: L10n.t("Highlights"), tone: tone, field: \.highlightHue, range: 0...360, for: id)
                    splitToningSlider(L10n.t("Color Saturation"), section: L10n.t("Highlights"), tone: tone, field: \.highlightSaturation, range: 0...100, for: id)
                    splitToningSlider(L10n.t("Balance"), tone: tone, field: \.balance, range: -100...100, for: id)
                }
            }
        } label: {
            maskSectionLabel(L10n.t("Split Toning"))
        }
    }

    /// iPadOS adds 12 points to the row of a part that opens, so that the row
    /// can be tapped over 44 points.
    private var maskSectionLabelHeight: CGFloat {
        #if os(iOS)
        32
        #else
        44
        #endif
    }

    /// The name of a part of a mask that opens. A plain label would take the
    /// accent color on iPad and look like a button.
    @ViewBuilder
    private func maskSectionLabel(_ title: String) -> some View {
        #if os(iOS)
        Text(title).panelTitle(.subgroup).frame(minHeight: maskSectionLabelHeight)
        #else
        Text(title)
        #endif
    }

    /// Lighter than the "Split Toning" title above it, which is one level up.
    private func splitToningHeading(_ title: String) -> some View {
        Text(title)
            .fontWeight(.regular)
            .panelTitle(.subgroup, macFont: .subheadline)
            .accessibilityAddTraits(.isHeader)
            .spansAdjustmentColumns()
    }

    private func splitToningSlider(
        _ label: String, section: String? = nil, tone: SplitToning, field: WritableKeyPath<SplitToning, Double>,
        range: ClosedRange<Double>, for id: UUID
    ) -> some View {
        func set(_ value: Double, in patch: inout LocalAdjustmentPatch) {
            var tone = patch.splitToning ?? .neutral
            tone[keyPath: field] = value
            patch.splitToning = tone == .neutral ? nil : tone
        }

        return AdjustmentSliderRow(
            label: label, value: tone[keyPath: field], range: range, neutral: 0, fractionDigits: 0, step: 1,
            onChange: { value in updateLocalPatch(id) { set(value, in: &$0) } },
            onReset: { updateLocalPatch(id) { set(0, in: &$0) } },
            onPreview: { value in previewLocalAdjustment(id) { set(value, in: &$0.adjustments) } },
            onCommitPreview: { editor.commitContinuousEdit() },
            expandsSliderAtAccessibilitySize: true,
            accessibilityName: section.map { "\($0) \(label)" }
        )
    }

    /// - Parameter isSetting: `true` for a color inside another part, whose
    ///   name then looks like the name of a setting.
    private func colorSwatch(
        _ label: String, isSetting: Bool = false, color: LocalColorOverlay?, for id: UUID,
        read: @escaping (LocalAdjustmentPatch) -> LocalColorOverlay?,
        write: @escaping (inout LocalAdjustmentPatch, LocalColorOverlay?) -> Void
    ) -> some View {
        func setHue(_ hue: Double, in patch: inout LocalAdjustmentPatch) {
            let swatch = LocalColorOverlay(hue: hue, saturation: read(patch)?.saturation ?? 0.25)
            write(&patch, swatch)
        }

        func setSaturation(_ amount: Double, in patch: inout LocalAdjustmentPatch) {
            let swatch = LocalColorOverlay(hue: read(patch)?.hue ?? 0, saturation: amount / 100)
            write(&patch, swatch)
        }

        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                AdjustmentRowGrid {
                    AdjustmentSliderRow(
                        label: L10n.t("Hue"), value: color?.hue ?? 0,
                        range: 0...360, neutral: 0, fractionDigits: 0, step: 1,
                        onChange: { hue in updateLocalPatch(id) { setHue(hue, in: &$0) } },
                        onReset: {
                            updateLocalPatch(id) {
                                guard read($0) != nil else { return }
                                setHue(0, in: &$0)
                            }
                        },
                        onPreview: { hue in previewLocalAdjustment(id) { setHue(hue, in: &$0.adjustments) } },
                        onCommitPreview: { editor.commitContinuousEdit() },
                        expandsSliderAtAccessibilitySize: true
                    )
                    AdjustmentSliderRow(
                        label: L10n.t("Color Saturation"), value: (color?.saturation ?? 0) * 100,
                        range: 0...100, neutral: 0, fractionDigits: 0, step: 1,
                        onChange: { amount in updateLocalPatch(id) { setSaturation(amount, in: &$0) } },
                        onReset: { updateLocalPatch(id) { write(&$0, nil) } },
                        onPreview: { amount in previewLocalAdjustment(id) { setSaturation(amount, in: &$0.adjustments) } },
                        onCommitPreview: { editor.commitContinuousEdit() },
                        expandsSliderAtAccessibilitySize: true
                    )
                }
                Button(L10n.t("Clear Color")) { updateLocalPatch(id) { write(&$0, nil) } }
                    .disabled(color == nil)
                    .panelLink()
            }
        } label: {
            HStack {
                if isSetting {
                    #if os(iOS)
                    Text(label).font(.callout).foregroundStyle(Color.primary)
                    #else
                    Text(label)
                    #endif
                } else {
                    maskSectionLabel(label)
                }
                Spacer(minLength: 8)
                if let color {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(hue: color.hue / 360, saturation: color.saturation, brightness: 1))
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary) }
                        .frame(width: 32, height: 20)
                        .accessibilityHidden(true)
                } else {
                    Text(L10n.t("Off")).foregroundStyle(Color.secondary)
                }
            }
            .frame(minHeight: maskSectionLabelHeight)
        }
    }

    private func updateLocalPatch(_ id: UUID, _ change: (inout LocalAdjustmentPatch) -> Void) {
        editor.updateAdjustments { adjustments in
            guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == id }) else { return }
            change(&adjustments.localAdjustments[index].adjustments)
        }
    }

    private func maskSelectionButton(
        _ mask: LocalAdjustment,
        title: String,
        symbol: String,
        isSelected: Bool
    ) -> some View {
        Button {
            selectMask(LocalMaskEditTarget(mask, component: mask.components?.first))
        } label: {
            Label(
                mask.isEnabled ? title : "\(title) (\(L10n.t("Off")))",
                systemImage: symbol
            )
            .fontWeight(isSelected ? .semibold : .regular)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44, alignment: .leading)
        // Keep the complete wrapped mask label row tappable in narrow iPad
        // drawers, not only the glyphs and text bounds.
        .contentShape(Rectangle())
    }

    private func maskActions(_ mask: LocalAdjustment) -> some View {
        HStack(spacing: 4) {
            Toggle(L10n.t("Enabled"), isOn: Binding(
                get: { mask.isEnabled },
                set: { newValue in
                    editor.updateAdjustments { adjustments in
                        if let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) {
                            adjustments.localAdjustments[index].isEnabled = newValue
                        }
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .frame(minWidth: 44, minHeight: 44)

            Button {
                editor.updateAdjustments { $0.localAdjustments = $0.localAdjustments.duplicating(mask.id) }
            } label: {
                Image(systemName: "plus.square.on.square").rowActionTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L10n.t("Duplicate Mask")))
            .help(L10n.t("Duplicate Mask"))

            Button(role: .destructive) {
                editor.updateAdjustments { $0.localAdjustments = $0.localAdjustments.removing(mask.id) }
                if editor.selectedLocalAdjustmentID == mask.id {
                    editor.selectedLocalAdjustmentID = nil
                    if canvasToolMode(for: editor.toolMode) != nil {
                        editor.setToolMode(.adjust)
                    }
                }
            } label: {
                Image(systemName: "trash").rowActionTarget()
            }
            .buttonStyle(.plain)
            .deleteActionStyle()
            .accessibilityLabel(Text(L10n.t("Delete Mask")))
            .help(L10n.t("Delete Mask"))
        }
    }

    private func maskKindTitle(_ kind: LocalAdjustmentKind) -> String {
        switch kind {
        case .linearGradient: return L10n.t("Linear Gradient")
        case .radialGradient: return L10n.t("Radial Gradient")
        case .brush: return L10n.t("Brush")
        case .luminanceRange: return L10n.t("Luminance Range")
        case .colorRange: return L10n.t("Color Range")
        case .subject: return L10n.t("Subject")
        case .background: return L10n.t("Background")
        case .spotHeal: return L10n.t("Spot Heal")
        case .sky: return L10n.t("Sky")
        }
    }

    private func operationTitle(_ operation: LocalMaskOperation) -> String {
        switch operation {
        case .add: return L10n.t("Add")
        case .subtract: return L10n.t("Subtract")
        case .intersect: return L10n.t("Intersect")
        }
    }

    private func selectMask(_ mask: LocalMaskEditTarget) {
        editor.selectLocalMask(adjustmentID: mask.adjustmentID, componentID: mask.componentID)
        if mask.kind == .linearGradient {
            editor.setToolMode(.linearGradient)
        } else if let mode = canvasToolMode(for: mask.kind) {
            editor.setToolMode(mode)
        } else if canvasToolMode(for: editor.toolMode) != nil {
            editor.setToolMode(.adjust)
        }
    }

    private func maskComponents(for mask: LocalAdjustment) -> some View {
        let active = editor.activeLocalMask(in: mask)
        return VStack(alignment: .leading, spacing: 6) {
            if let components = mask.components, let base = components.first {
                Text(L10n.t("Mask Components"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(components) { component in
                    componentRow(component, in: mask, isBase: component.id == base.id, selected: component.id == active.componentID)
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack { maskOperationMenus(for: mask) }
                VStack(alignment: .leading) { maskOperationMenus(for: mask) }
            }

            if active.componentID == nil {
                Toggle(L10n.t("Invert Mask"), isOn: Binding(
                    get: { mask.isInverted },
                    set: { setMaskInverted($0, target: active) }
                ))
#if os(macOS)
                .toggleStyle(.checkbox)
#endif
            }

            AdjustmentRowGrid { maskGeometryControls(for: active) }
        }
    }

    private func componentRow(
        _ component: LocalMaskComponent, in mask: LocalAdjustment, isBase: Bool, selected: Bool
    ) -> some View {
        let target = LocalMaskEditTarget(mask, component: component)
        let operation = isBase ? L10n.t("Base Mask") : operationTitle(component.operation)
        let title = "\(operation) · \(maskKindTitle(target.kind))"
        return HStack(spacing: 4) {
            Button {
                selectMask(target)
            } label: {
                Label(title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                    .fontWeight(selected ? .semibold : .regular)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            Menu {
                Toggle(L10n.t("Invert Mask"), isOn: Binding(
                    get: { component.isInverted },
                    set: { setMaskInverted($0, target: target) }
                ))
                Button(L10n.t("Remove Mask Component"), role: .destructive) {
                    removeComponent(component.id, from: mask.id)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(component.isInverted ? L10n.t("Inverted") : ""))
        }
    }

    private func maskOperationMenus(for mask: LocalAdjustment) -> some View {
        ForEach(LocalMaskOperation.allCases, id: \.self) { operation in
            Menu(operationTitle(operation)) {
                ForEach(LocalMaskKind.allCases, id: \.self) { kind in
                    Button(maskKindTitle(kind.adjustmentKind)) {
                        let component = LocalMaskComponent(kind: kind, operation: operation)
                        editor.updateAdjustments { adjustments in
                            guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == mask.id }) else { return }
                            adjustments.localAdjustments[index].appendComponent(component)
                        }
                        selectMask(LocalMaskEditTarget(mask, component: component))
                    }
                }
            }
            .panelLink()
        }
    }

    private func setMaskInverted(_ inverted: Bool, target: LocalMaskEditTarget) {
        editor.updateAdjustments { adjustments in
            guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == target.adjustmentID }) else { return }
            if let id = target.componentID {
                guard let componentIndex = adjustments.localAdjustments[index].components?.firstIndex(where: { $0.id == id }) else { return }
                adjustments.localAdjustments[index].components?[componentIndex].isInverted = inverted
            } else if adjustments.localAdjustments[index].components?.isEmpty != false {
                adjustments.localAdjustments[index].isInverted = inverted
            }
        }
    }

    private func removeComponent(_ id: UUID, from adjustmentID: UUID) {
        editor.updateAdjustments {
            $0.localAdjustments = $0.localAdjustments.removingMaskComponent(id, from: adjustmentID)
        }
        guard editor.selectedLocalAdjustmentID == adjustmentID else { return }
        if let adjustment = editor.adjustments.localAdjustments.selecting(adjustmentID) {
            selectMask(editor.activeLocalMask(in: adjustment))
        } else {
            editor.selectedLocalAdjustmentID = nil
            if canvasToolMode(for: editor.toolMode) != nil { editor.setToolMode(.adjust) }
        }
    }

    @ViewBuilder
    private func maskGeometryControls(for mask: LocalMaskEditTarget) -> some View {
        switch mask.kind {
        case .linearGradient:
            maskPositionControls(for: mask)

            AdjustmentSliderRow(
                label: L10n.t("Angle"),
                value: mask.geometry.linearGradientLineAngle,
                range: -180...180,
                neutral: LocalAdjustmentGeometry.defaultLinearGradient.linearGradientLineAngle,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.linearGradientLineAngle = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.angleDegrees = LocalAdjustmentGeometry.defaultLinearGradient.angleDegrees }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.linearGradientLineAngle = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )

            AdjustmentSliderRow(
                label: L10n.t("Range"),
                value: mask.geometry.range,
                range: 0.01...1,
                neutral: LocalAdjustmentGeometry.neutral.range,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.range = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.range = LocalAdjustmentGeometry.neutral.range }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.range = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )

        case .radialGradient:
            maskPositionControls(for: mask)

            AdjustmentSliderRow(
                label: L10n.t("Radius"),
                value: mask.geometry.radius,
                range: 0.01...1,
                neutral: LocalAdjustmentGeometry.neutral.radius,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.radius = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.radius = LocalAdjustmentGeometry.neutral.radius }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.radius = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )

            AdjustmentSliderRow(
                label: L10n.t("Vertical Radius"),
                value: mask.geometry.radialRadiusY ?? mask.geometry.radius,
                range: 0.01...1,
                neutral: mask.geometry.radius,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.radialRadiusY = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.radialRadiusY = nil }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.radialRadiusY = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )

        case .brush:
            maskPositionControls(for: mask)
            AdjustmentSliderRow(
                label: L10n.t("Size"),
                value: mask.geometry.radius,
                range: 0.01...1,
                neutral: LocalAdjustmentGeometry.neutral.radius,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.radius = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.radius = LocalAdjustmentGeometry.neutral.radius }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.radius = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )
        case .luminanceRange:
            AdjustmentSliderRow(
                label: L10n.t("Minimum"),
                value: mask.geometry.luminanceMin ?? 0,
                range: 0...1,
                neutral: 0,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { geometry in
                        let maximum = geometry.luminanceMax ?? 1
                        geometry.luminanceMin = Swift.min(newValue, maximum)
                    }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.luminanceMin = nil }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { geometry in
                        let maximum = geometry.luminanceMax ?? 1
                        geometry.luminanceMin = Swift.min(newValue, maximum)
                    }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )

            AdjustmentSliderRow(
                label: L10n.t("Maximum"),
                value: mask.geometry.luminanceMax ?? 1,
                range: 0...1,
                neutral: 1,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { geometry in
                        let minimum = geometry.luminanceMin ?? 0
                        geometry.luminanceMax = Swift.max(newValue, minimum)
                    }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.luminanceMax = nil }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { geometry in
                        let minimum = geometry.luminanceMin ?? 0
                        geometry.luminanceMax = Swift.max(newValue, minimum)
                    }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )
        case .colorRange:
            AdjustmentSliderRow(
                label: L10n.t("Hue"),
                value: mask.geometry.colorTargetHue ?? 0,
                range: 0...360,
                neutral: 0,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.colorTargetHue = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.colorTargetHue = nil }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.colorTargetHue = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )

            AdjustmentSliderRow(
                label: L10n.t("Tolerance"),
                value: mask.geometry.colorHueTolerance ?? 30,
                range: 0...180,
                neutral: 30,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.colorHueTolerance = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.colorHueTolerance = nil }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.colorHueTolerance = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )
        case .subject, .background:
            Text(L10n.t("Automatic"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .spansAdjustmentColumns()

        case .sky:
            if LocalAdjustmentRenderer.usesSkyMask(editor.adjustments.localAdjustments) {
                SkyMaskStatusView(
                    url: editor.sourceURL,
                    isInverted: mask.isInverted,
                    availability: editor.skyMaskAvailability,
                    onRetry: editor.retrySkyMaskDetection,
                    retryEnabled: editor.canRetrySkyMaskDetection
                )
                .spansAdjustmentColumns()
            }

        case .spotHeal:
            EmptyView()
        }

        if Self.showsMaskFeather(for: mask) {
            featherControl(for: mask)
        }
        if mask.kind == .brush, mask.geometry.brushStrokes.isEmpty {
            Text(L10n.t("Brush uses a circular base until a stroke is drawn."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .spansAdjustmentColumns()
        }
    }

    nonisolated static func showsMaskFeather(for mask: LocalMaskEditTarget) -> Bool {
        switch mask.kind {
        case .linearGradient, .radialGradient, .brush, .luminanceRange, .colorRange: true
        case .sky, .subject, .background, .spotHeal: false
        }
    }

    private func maskPositionControls(for mask: LocalMaskEditTarget) -> some View {
        Group {
            AdjustmentSliderRow(
                label: L10n.t("Horizontal"),
                value: mask.geometry.x,
                range: 0...1,
                neutral: LocalAdjustmentGeometry.neutral.x,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.x = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.x = LocalAdjustmentGeometry.neutral.x }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.x = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )

            AdjustmentSliderRow(
                label: L10n.t("Vertical"),
                value: mask.geometry.y,
                range: 0...1,
                neutral: LocalAdjustmentGeometry.neutral.y,
                fractionDigits: 1,
                onChange: { newValue in
                    updateMaskGeometry(mask) { $0.y = newValue }
                },
                onReset: {
                    updateMaskGeometry(mask) { $0.y = LocalAdjustmentGeometry.neutral.y }
                },
                onPreview: { newValue in
                    previewMaskGeometry(mask) { $0.y = newValue }
                },
                onCommitPreview: { editor.commitContinuousEdit() }
            )
        }
    }

    private func featherControl(for mask: LocalMaskEditTarget) -> some View {
        AdjustmentSliderRow(
            label: L10n.t("Feather"),
            value: mask.geometry.feather,
            range: LocalAdjustmentGeometry.featherRange,
            neutral: LocalAdjustmentGeometry.neutral.feather,
            fractionDigits: 1,
            onChange: { newValue in
                updateMaskGeometry(mask) { $0.feather = newValue }
            },
            onReset: {
                updateMaskGeometry(mask) { $0.feather = LocalAdjustmentGeometry.neutral.feather }
            },
            onPreview: { newValue in
                previewMaskGeometry(mask) { $0.feather = newValue }
            },
            onCommitPreview: { editor.commitContinuousEdit() }
        )
    }

    private func updateMaskGeometry(_ target: LocalMaskEditTarget, _ change: (inout LocalAdjustmentGeometry) -> Void) {
        editor.updateAdjustments { adjustments in
            target.updateGeometry(in: &adjustments, change)
        }
    }

    private func previewMaskGeometry(_ target: LocalMaskEditTarget, _ change: (inout LocalAdjustmentGeometry) -> Void) {
        editor.previewContinuousEdit { adjustments in
            target.updateGeometry(in: &adjustments, change)
        }
    }

    private func previewLocalAdjustment(_ id: UUID, _ change: (inout LocalAdjustment) -> Void) {
        editor.previewContinuousEdit { adjustments in
            guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == id }) else { return }
            change(&adjustments.localAdjustments[index])
        }
    }

    private func canvasToolMode(for kind: LocalAdjustmentKind) -> EditorToolMode? {
        switch kind {
        case .linearGradient: return .linearGradient
        case .radialGradient: return .radialGradient
        case .brush: return .brush
        case .luminanceRange, .colorRange, .subject, .background, .spotHeal, .sky: return nil
        }
    }

    private func canvasToolMode(for mode: EditorToolMode) -> EditorToolMode? {
        switch mode {
        case .linearGradient, .radialGradient, .brush, .brushMask: return mode
        case .adjust, .crop, .whiteBalance, .spotHeal: return nil
        }
    }

    private func spotHealRow(for heal: LocalAdjustment) -> some View {
        let isSelected = editor.selectedLocalAdjustmentID == heal.id
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    spotHealSelectionButton(heal, isSelected: isSelected)
                    Spacer(minLength: 8)
                    spotHealActions(heal)
                }

                VStack(alignment: .leading, spacing: 6) {
                    spotHealSelectionButton(heal, isSelected: isSelected)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Spacer(minLength: 0)
                        spotHealActions(heal)
                    }
                }
            }
            .touchMaskRow(isSelected: isSelected)

            if isSelected {
                spotHealModePicker(for: heal)

                // Roadmap Task 4.5: "record quality limitations honestly" --
                // heal mode is a fixed, deterministic auto-sample (see
                // `LocalAdjustmentRenderer.autoSourcePoint`'s own doc
                // comment), not content-aware fill. Shown only for heal
                // mode -- clone with an explicit source point is the
                // reliable path this caption points the user toward.
                if heal.geometry.healMode == .heal {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("Heal samples nearby texture automatically."))
                        Text(L10n.t("For reliable results on busy backgrounds, use Clone instead."))
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                AdjustmentRowGrid {
                    AdjustmentSliderRow(
                        label: L10n.t("Radius"),
                        value: heal.geometry.radius,
                        range: 0.01...0.3,
                        neutral: LocalAdjustmentGeometry.neutral.radius,
                        fractionDigits: 1,
                        onChange: { newValue in
                            editor.updateAdjustments { adjustments in
                                guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == heal.id }) else { return }
                                adjustments.localAdjustments[index].geometry.radius = newValue
                            }
                        },
                        onReset: {
                            editor.updateAdjustments { adjustments in
                                guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == heal.id }) else { return }
                                adjustments.localAdjustments[index].geometry.radius = LocalAdjustmentGeometry.neutral.radius
                            }
                        },
                        onPreview: { newValue in
                            previewMaskGeometry(LocalMaskEditTarget(heal)) { $0.radius = newValue }
                        },
                        onCommitPreview: { editor.commitContinuousEdit() }
                    )

                    AdjustmentSliderRow(
                        label: L10n.t("Feather"),
                        value: heal.geometry.feather,
                        range: LocalAdjustmentGeometry.featherRange,
                        neutral: LocalAdjustmentGeometry.neutral.feather,
                        fractionDigits: 1,
                        onChange: { newValue in
                            editor.updateAdjustments { adjustments in
                                guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == heal.id }) else { return }
                                adjustments.localAdjustments[index].geometry.feather = newValue
                            }
                        },
                        onReset: {
                            editor.updateAdjustments { adjustments in
                                guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == heal.id }) else { return }
                                adjustments.localAdjustments[index].geometry.feather = LocalAdjustmentGeometry.neutral.feather
                            }
                        },
                        onPreview: { newValue in
                            previewMaskGeometry(LocalMaskEditTarget(heal)) { $0.feather = newValue }
                        },
                        onCommitPreview: { editor.commitContinuousEdit() }
                    )

                    if heal.geometry.healMode == .redEye {
                        AdjustmentSliderRow(
                            label: L10n.t("Pupil Radius"),
                            value: heal.geometry.redEyePupilRadius ?? heal.geometry.radius,
                            range: 0.01...0.3,
                            neutral: heal.geometry.radius,
                            fractionDigits: 1,
                            onChange: { newValue in
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == heal.id }) else { return }
                                    adjustments.localAdjustments[index].geometry.redEyePupilRadius = newValue
                                }
                            },
                            onReset: {
                                editor.updateAdjustments { adjustments in
                                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == heal.id }) else { return }
                                    adjustments.localAdjustments[index].geometry.redEyePupilRadius = nil
                                }
                            },
                            onPreview: { newValue in
                                previewMaskGeometry(LocalMaskEditTarget(heal)) { $0.redEyePupilRadius = newValue }
                            },
                            onCommitPreview: { editor.commitContinuousEdit() }
                        )
                    }
                }
            }
        }
        .pointerMaskRow(isSelected: isSelected)
    }

    private func spotHealModePicker(for heal: LocalAdjustment) -> some View {
        ViewThatFits(in: .horizontal) {
            spotHealModeSegmentedPicker(for: heal)
            spotHealModeMenu(for: heal)
        }
        .labelsHidden()
        .accessibilityLabel(Text(L10n.t("Mode")))
    }

    private func spotHealModeSegmentedPicker(for heal: LocalAdjustment) -> some View {
        Picker(L10n.t("Mode"), selection: spotHealModeBinding(for: heal)) {
            Text(L10n.t("Heal")).tag(SpotHealMode.heal)
            Text(L10n.t("Clone")).tag(SpotHealMode.clone)
            Text(L10n.t("Red-Eye")).tag(SpotHealMode.redEye)
        }
        .pickerStyle(.segmented)
        .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
    }

    private func spotHealModeMenu(for heal: LocalAdjustment) -> some View {
        Picker(L10n.t("Mode"), selection: spotHealModeBinding(for: heal)) {
            Text(L10n.t("Heal")).tag(SpotHealMode.heal)
            Text(L10n.t("Clone")).tag(SpotHealMode.clone)
            Text(L10n.t("Red-Eye")).tag(SpotHealMode.redEye)
        }
        .pickerStyle(.menu)
        .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight, alignment: .leading)
    }

    private func spotHealModeBinding(for heal: LocalAdjustment) -> Binding<SpotHealMode> {
        Binding(
            get: { heal.geometry.healMode },
            set: { newValue in
                editor.updateAdjustments { adjustments in
                    guard let index = adjustments.localAdjustments.firstIndex(where: { $0.id == heal.id }) else { return }
                    adjustments.localAdjustments[index].geometry.healMode = newValue
                }
            }
        )
    }

    private func spotHealSelectionButton(_ heal: LocalAdjustment, isSelected: Bool) -> some View {
        Button {
            editor.selectedLocalAdjustmentID = heal.id
            editor.setToolMode(.spotHeal)
        } label: {
            Label(
                heal.isEnabled ? (heal.geometry.healMode == .redEye ? L10n.t("Red-Eye") : L10n.t("Spot Heal")) : L10n.t("Spot Heal (Off)"),
                systemImage: heal.geometry.healMode == .redEye ? "eye" : "bandage"
            )
            .fontWeight(isSelected ? .semibold : .regular)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44, alignment: .leading)
        // Match mask selection: the full wrapped Spot Heal row is a stable
        // touch target when the inspector switches to stacked layout.
        .contentShape(Rectangle())
    }

    private func spotHealActions(_ heal: LocalAdjustment) -> some View {
        HStack(spacing: 4) {
            Toggle(L10n.t("Enabled"), isOn: Binding(
                get: { heal.isEnabled },
                set: { newValue in
                    editor.updateAdjustments { adjustments in
                        if let index = adjustments.localAdjustments.firstIndex(where: { $0.id == heal.id }) {
                            adjustments.localAdjustments[index].isEnabled = newValue
                        }
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .frame(minWidth: 44, minHeight: 44)

            Button(role: .destructive) {
                editor.updateAdjustments { $0.localAdjustments = $0.localAdjustments.removing(heal.id) }
                if editor.selectedLocalAdjustmentID == heal.id {
                    editor.selectedLocalAdjustmentID = nil
                    if editor.toolMode == .spotHeal {
                        editor.setToolMode(.adjust)
                    }
                }
            } label: {
                Image(systemName: "trash").rowActionTarget()
            }
            .buttonStyle(.plain)
            .deleteActionStyle()
            .accessibilityLabel(Text(L10n.t("Delete Spot Heal")))
        }
    }

    // MARK: - Independent source-coordinate adjustment brush

    private var adjustmentBrushes: [BrushMask] {
        editor.adjustments.brushMasks
    }

    private var selectedAdjustmentBrush: BrushMask? {
        guard let id = editor.selectedBrushMaskID else { return nil }
        return adjustmentBrushes.first(where: { $0.id == id })
    }

    private var adjustmentBrushSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                #if os(iOS)
                TouchSectionHeader(title: L10n.t("Adjustment Brush"), isExpanded: nil)
                #else
                Text(L10n.t("Adjustment Brush")).font(.headline)
                #endif
            }
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("adjustment-brush-section")

            Button {
                _ = editor.addBrushMask(
                    name: L10n.t("Adjustment Brush"),
                    adjustments: BrushMaskPatch(exposure: editor.brushMaskGestureSettings.adjustments.exposure)
                )
                editor.setToolMode(.brushMask)
            } label: {
                Label(L10n.t("Add Adjustment Brush"), systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .panelLink()
            .accessibilityIdentifier("add-adjustment-brush")

            if adjustmentBrushes.isEmpty {
                Text(L10n.t("No adjustment brushes yet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(adjustmentBrushes) { brush in
                    adjustmentBrushRow(brush)
                }
            }

            if let brush = selectedAdjustmentBrush {
                adjustmentBrushControls(for: brush)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func adjustmentBrushRow(_ brush: BrushMask) -> some View {
        let selected = brush.id == editor.selectedBrushMaskID
        let name = brush.name.isEmpty ? L10n.t("Adjustment Brush") : brush.name
        let stacksControls = showsBrushMaskPreview && dynamicTypeSize.isAccessibilitySize
        let rowLayout = stacksControls
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))

        return VStack(alignment: .leading, spacing: 4) {
            rowLayout {
                Button {
                    editor.selectBrushMask(id: brush.id)
                    editor.setToolMode(.brushMask)
                } label: {
                    Group {
                        if stacksControls {
                            Text(name)
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Label(name, systemImage: "paintbrush.pointed")
                                .lineLimit(2)
                        }
                    }
                    .fontWeight(selected ? .semibold : .regular)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(name))
                .accessibilityIdentifier("adjustment-brush-\(brush.id.uuidString)")
                .accessibilityFocused($focusedBrushID, equals: brush.id)

                HStack(spacing: 4) {
                    Toggle(L10n.t("Enabled"), isOn: Binding(
                        get: { brush.isEnabled },
                        set: { value in
                            editor.updateAdjustments { adjustments in
                                guard let index = adjustments.brushMasks.firstIndex(where: { $0.id == brush.id }) else { return }
                                adjustments.brushMasks[index].isEnabled = value
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("adjustment-brush-enabled-\(brush.id.uuidString)")

                    if showsBrushMaskPreview, selected {
                        Button {
                            let photoID = editor.photo?.id
                            if isVoiceOverEnabled {
                                focusedBrushID = nil
                                renameFocusReturn = BrushMaskRenameFocusReturn(photoID: photoID, brushID: brush.id)
                            }
                            brushMaskRename = BrushMaskRenameRequest(id: brush.id, name: brush.name) { [weak editor] name in
                                guard let editor, editor.photo?.id == photoID else { return }
                                editor.renameBrushMask(id: brush.id, newName: name)
                            }
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 20))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(L10n.t("Rename")))
                        .accessibilityIdentifier("brush-mask-rename")
                    }

                    Button(role: .destructive) {
                        _ = editor.deleteBrushMask(id: brush.id)
                        if editor.toolMode == .brushMask, editor.selectedBrushMaskID == nil {
                            editor.setToolMode(.adjust)
                        }
                    } label: {
                        Image(systemName: "trash").rowActionTarget()
                    }
                    .buttonStyle(.plain)
                    .deleteActionStyle()
                    .accessibilityLabel(Text(L10n.t("Delete Adjustment Brush")))
                    .accessibilityIdentifier("delete-adjustment-brush-\(brush.id.uuidString)")
                }
            }

            if showsBrushMaskPreview, selected, editor.canShowBrushMaskPreview {
                let visible = editor.isBrushMaskPreviewVisible
                let title = L10n.t(visible ? "Hide Mask" : "Show Mask")
                Button {
                    editor.setBrushMaskPreviewVisible(!visible)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: visible ? "eye.slash" : "eye")
                            .font(.system(size: 22))
                            .accessibilityHidden(true)
                        Text(title)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("brush-mask-preview-toggle")
                .accessibilityLabel(Text(title))
            }
        }
        .padding(4)
        .background(selected ? Color.accentColor.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }

    private func adjustmentBrushControls(for brush: BrushMask) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            brushModeControl

            AdjustmentRowGrid {
                brushSlider(label: "Size", keyPath: \.size, range: 0.005...1, value: editor.brushMaskGestureSettings.size)
                brushSlider(label: "Feather", keyPath: \.feather, range: 0...1, value: editor.brushMaskGestureSettings.feather)
                brushSlider(label: "Flow", keyPath: \.flow, range: 0...1, value: editor.brushMaskGestureSettings.flow)
                brushSlider(label: "Density", keyPath: \.density, range: 0...1, value: editor.brushMaskGestureSettings.density)

                AdjustmentSliderRow(
                    label: L10n.t("Exposure"),
                    value: brush.adjustments.exposure ?? 0,
                    range: -5...5,
                    neutral: 0,
                    fractionDigits: 1,
                    onChange: { value in
                        editor.updateAdjustments { adjustments in
                            guard let index = adjustments.brushMasks.firstIndex(where: { $0.id == brush.id }) else { return }
                            adjustments.brushMasks[index].adjustments.exposure = value
                        }
                    },
                    onReset: {
                        editor.updateAdjustments { adjustments in
                            guard let index = adjustments.brushMasks.firstIndex(where: { $0.id == brush.id }) else { return }
                            adjustments.brushMasks[index].adjustments.exposure = nil
                        }
                    },
                    onPreview: { value in
                        editor.previewContinuousEdit { adjustments in
                            guard let index = adjustments.brushMasks.firstIndex(where: { $0.id == brush.id }) else { return }
                            adjustments.brushMasks[index].adjustments.exposure = value
                        }
                    },
                    onCommitPreview: { editor.commitContinuousEdit() }
                )
            }
        }
        #if os(macOS)
        .padding(.leading, 8)
        #endif
    }

    @ViewBuilder
    private var brushModeControl: some View {
        #if os(iOS)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 4) {
                brushModeButton("Paint", mode: .paint)
                brushModeButton("Erase", mode: .erase)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(L10n.t("Brush Mode")))
            .accessibilityIdentifier("adjustment-brush-mode")
            .task(id: pendingBrushModeFocus) {
                guard let mode = pendingBrushModeFocus else { return }
                // Wait for the selected trait to reach VoiceOver before restoring focus.
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, pendingBrushModeFocus == mode,
                      editor.brushMaskGestureSettings.mode == mode, isVoiceOverEnabled else { return }
                focusedBrushMode = mode
                pendingBrushModeFocus = nil
            }
        } else {
            segmentedBrushMode
        }
        #else
        segmentedBrushMode
        #endif
    }

    private var segmentedBrushMode: some View {
        Picker(L10n.t("Mode"), selection: brushModeBinding) {
            Text(L10n.t("Paint")).tag(BrushMaskStrokeMode.paint)
            Text(L10n.t("Erase")).tag(BrushMaskStrokeMode.erase)
        }
        .pickerStyle(.segmented)
        .frame(minHeight: 44)
        .accessibilityLabel(Text(L10n.t("Brush Mode")))
        .accessibilityIdentifier("adjustment-brush-mode")
    }

    #if os(iOS)
    private func brushModeButton(_ titleKey: String, mode: BrushMaskStrokeMode) -> some View {
        let selected = editor.brushMaskGestureSettings.mode == mode
        return Button {
            guard !selected else { return }
            if isVoiceOverEnabled {
                focusedBrushMode = nil
                pendingBrushModeFocus = mode
            }
            editor.brushMaskGestureSettings.mode = mode
        } label: {
            HStack(spacing: 8) {
                Text(L10n.t(titleKey))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
            .background(
                selected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("adjustment-brush-mode-\(mode.rawValue)")
        .accessibilityFocused($focusedBrushMode, equals: mode)
    }
    #endif

    private var brushModeBinding: Binding<BrushMaskStrokeMode> {
        Binding(
            get: { editor.brushMaskGestureSettings.mode },
            set: { editor.brushMaskGestureSettings.mode = $0 }
        )
    }

    private func brushSlider(
        label: String,
        keyPath: WritableKeyPath<BrushMaskGestureSettings, Double>,
        range: ClosedRange<Double>,
        value: Double
    ) -> some View {
        AdjustmentSliderRow(
            label: L10n.t(label),
            value: value,
            range: range,
            neutral: BrushMaskGestureSettings()[keyPath: keyPath],
            fractionDigits: 2,
            onChange: { value in editor.brushMaskGestureSettings[keyPath: keyPath] = value },
            onReset: { editor.brushMaskGestureSettings[keyPath: keyPath] = BrushMaskGestureSettings()[keyPath: keyPath] },
            onPreview: { value in editor.brushMaskGestureSettings[keyPath: keyPath] = value },
            onCommitPreview: { },
            expandsSliderAtAccessibilitySize: true
        )
    }
}

private struct SkyMaskControlsGate<Content: View>: View {
    let isPending: Bool
    private let content: () -> Content

    init(isPending: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.isPending = isPending
        self.content = content
    }

    var body: some View {
        #if os(macOS)
        if isPending {
            Text(L10n.t("Preparing the sky model…"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}


private struct BrushMaskRenameRequest: Identifiable {
    let id: UUID
    let name: String
    let save: (String) -> Void
}

private struct BrushMaskRenameFocusReturn {
    let photoID: PhotoID?
    let brushID: UUID
}

private struct BrushMaskRenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @AccessibilityFocusState(for: .voiceOver) private var isNameFocused: Bool
    @State private var name: String
    let request: BrushMaskRenameRequest

    init(request: BrushMaskRenameRequest) {
        self.request = request
        _name = State(initialValue: request.name)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.t("Rename"))
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                TextField(L10n.t("Name"), text: $name)
                    .font(.body)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityLabel(Text(L10n.t("Name")))
                    .accessibilityIdentifier("brush-mask-name")
                    .accessibilityFocused($isNameFocused)

                Button(action: save) {
                    Text(L10n.t("Save"))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(trimmedName.isEmpty)
                .accessibilityIdentifier("brush-mask-rename-save")

                Button {
                    dismiss()
                } label: {
                    Text(L10n.t("Cancel"))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("brush-mask-rename-cancel")
            }
            .padding(20)
        }
        .task {
            await Task.yield()
            guard !Task.isCancelled, isVoiceOverEnabled else { return }
            isNameFocused = true
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        request.save(trimmedName)
        dismiss()
    }
}

private extension View {
    /// iPad: only the line with the mask's name is highlighted. The controls
    /// below it keep the panel's margins.
    @ViewBuilder func touchMaskRow(isSelected: Bool) -> some View {
        #if os(iOS)
        frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 8)
            .background(isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, -8)
        #else
        self
        #endif
    }

    /// Mac: the highlight holds the whole mask.
    @ViewBuilder func pointerMaskRow(isSelected: Bool) -> some View {
        #if os(macOS)
        padding(6)
            .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        #else
        self
        #endif
    }

    /// iPad: red, and a finger's width away from the action beside it.
    @ViewBuilder func deleteActionStyle() -> some View {
        #if os(iOS)
        foregroundStyle(Color.red).padding(.leading, 12)
        #else
        self
        #endif
    }
}
