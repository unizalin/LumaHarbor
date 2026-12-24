import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// The entry has its own inspector tab. The switch in Settings hides the tab.
public enum FirstEditPreference {
    public static let storageKey = "firstEditTrialEnabled"
    public static let defaultValue = true
    public static let symbol = "wand.and.stars"

    /// A running analysis keeps the tab, so its Cancel button stays in reach.
    public static func showsTab(isOn: Bool, isRunning: Bool) -> Bool { isOn || isRunning }
}

/// The switch in Settings, shared by Mac and iPad.
public struct FirstEditPreferenceToggle: View {
    @Binding private var isOn: Bool

    public init(isOn: Binding<Bool>) { _isOn = isOn }

    public var body: some View {
        Toggle(isOn: $isOn) {
            Text(L10n.t("One-Tap Edit (Trial)"))
            Text(L10n.t("Suggests a level horizon, clouds and crops for one photo at a time. Everything runs on this device."))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// The page of the One-Tap Edit tab: the start button, and the short confirmation.
public struct FirstEditStartPanel: View {
    @ObservedObject private var editor: EditorSession

    public init(editor: EditorSession) { self.editor = editor }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editor.firstEdit != nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("Analyzing…"))
                    Spacer()
                    Button(L10n.t("Cancel")) { editor.cancelFirstEdit() }
                }
                .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
            } else if let summary = editor.appliedFirstEdit {
                applied(summary)
            } else {
                Button { editor.startFirstEdit() } label: {
                    Label(L10n.t("Start Analysis"), systemImage: FirstEditPreference.symbol).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!editor.canStartFirstEdit)
                note(L10n.t("Analyzes this photo and shows suggestions first. Nothing changes until you apply them."))
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). " + L10n.t(step)).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            FirstEditAngleNotice(editor: editor)
        }
    }

    private static let steps = ["Select the main subject in the photo.", "Choose a crop.", "Apply, or cancel."]

    private func applied(_ summary: FirstEditSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L10n.t("Applied"), systemImage: "checkmark.circle.fill").font(.headline)
            if summary.degrees != 0 { Text(L10n.t("Level Horizon") + "  " + signed(summary.degrees)) }
            if summary.hasClouds {
                Text(L10n.t("Bring Out Clouds") + "  \(Int(summary.strength.rounded()))")
            }
            if let composition = summary.composition, let ratio = summary.ratio {
                Text(composition.title + "  " + ratio.title + (summary.isCropMoved ? "  " + L10n.t("(fine-tuned)") : ""))
            }
            note(L10n.t("Your RAW original was not changed."))
            HStack {
                Button { editor.undo() } label: { Text(L10n.t("Undo")).frame(maxWidth: .infinity) }
                Button { editor.startFirstEdit() } label: { Text(L10n.t("Adjust Again")).frame(maxWidth: .infinity) }
            }
            .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
        }
    }
}

/// Also shown with the tone sliders, where the user works after a rotation.
public struct FirstEditAngleNotice: View {
    @ObservedObject private var editor: EditorSession

    public init(editor: EditorSession) { self.editor = editor }

    public var body: some View {
        if editor.firstEdit == nil, editor.needsNewCloudsForAngle {
            Label(L10n.t("The picture angle has changed. Bring out the clouds again."), systemImage: "exclamationmark.triangle")
                .font(.callout)
        }
    }
}

private func number(_ degrees: Double) -> String { abs(degrees).formatted(.number.precision(.fractionLength(1))) }

private func signed(_ degrees: Double) -> String { (degrees < 0 ? "−" : "+") + number(degrees) + "°" }

private func note(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

/// The suggestions. The host replaces its other tools with it, so nothing else
/// can change the photo while the user decides.
public struct FirstEditReviewPanel: View {
    @ObservedObject private var editor: EditorSession

    public init(editor: EditorSession) { self.editor = editor }

    public var body: some View {
        if let state = editor.firstEdit {
            VStack(alignment: .leading, spacing: 12) {
                card(L10n.t("Suggestions for This Photo")) {
                    level(state)
                    Divider()
                    clouds(state)
                }
                card(L10n.t("Composition")) { composition(state) }
                card(nil) { guides(state) }
                card(nil) {
                    AdjustmentSliderRow(
                        label: L10n.t("Overall Strength"), value: state.strength, range: 0...100, fractionDigits: 0,
                        step: 1, // The row's tenth steps would round back to the same whole number.
                        onChange: { editor.setFirstEditStrength($0) }, onReset: { editor.setFirstEditStrength(100) }
                    )
                    .disabled(!(state.isCloudsOn && state.clouds == .suggested))
                }
            }
        }
    }

    /// Touch needs the full target height; the Mac keeps its compact button.
    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            #if os(iOS)
            Text(title)
                .frame(minWidth: AdjustmentControlMetrics.actionMinimumHeight, minHeight: AdjustmentControlMetrics.actionMinimumHeight)
                .contentShape(Rectangle())
            #else
            Text(title)
            #endif
        }
    }

    private func card<Content: View>(_ title: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Level

    @ViewBuilder private func level(_ state: FirstEditState) -> some View {
        let canTurn = state.level != .keptOwn && (state.levelDegrees != 0 || state.suggestedDegrees != 0)
        Toggle(L10n.t("Level Horizon"), isOn: Binding(
            get: { state.isLevelOn }, set: { editor.setFirstEditLevel($0) }
        ))
        .disabled(!canTurn)
        note(state.levelExplanation)
        if state.level != .keptOwn {
            AdjustmentSliderRow(
                label: L10n.t("Angle"), value: state.turn.degrees, range: EditorSession.firstEditLevelRange,
                fractionDigits: 1, onChange: { editor.setFirstEditAngle($0) }, onReset: { editor.resetFirstEditAngle() }
            )
            if state.turn.degrees != state.suggestedDegrees {
                smallButton(L10n.t("Use Suggested Angle")) { editor.resetFirstEditAngle() }.controlSize(.small)
            }
        }
    }

    // MARK: - Clouds

    @ViewBuilder private func clouds(_ state: FirstEditState) -> some View {
        let isOn = Binding(get: { state.isCloudsOn }, set: { editor.setFirstEditClouds($0) })
        let isAvailable = [.suggested, .notMeasured].contains(state.clouds) || (state.clouds == .analyzing && state.isCloudsOn)
        if state.hasEarlierClouds {
            Text(L10n.t("Bring Out Clouds"))
            if isAvailable {
                note(L10n.t("This photo already has automatic clouds. Keep them, or replace them with new ones?"))
                Picker(L10n.t("Bring Out Clouds"), selection: isOn) {
                    Text(L10n.t("Keep")).tag(false)
                    Text(L10n.t("Replace")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        } else {
            Toggle(L10n.t("Bring Out Clouds"), isOn: isAvailable ? isOn : .constant(false)).disabled(!isAvailable)
        }
        switch state.clouds {
        case .analyzing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                note(L10n.t("Analyzing…"))
            }
        case .suggested: note(L10n.t("The sky has cloud texture. This darkens the sky and adds contrast."))
        case .notMeasured: EmptyView()
        case .leftAlone(let reason): note(reason.explanation)
        case .failed:
            note(L10n.t("The sky could not be analyzed. Try again."))
            Button(L10n.t("Try Again")) { editor.retryFirstEditClouds() }
                .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
        }
    }

    // MARK: - Composition

    @ViewBuilder private func composition(_ state: FirstEditState) -> some View {
        ForEach(Array(state.subjects.enumerated()), id: \.element.id) { index, subject in
            HStack {
                Text(String(format: L10n.t("Subject %lld"), index + 1))
                Spacer()
                smallButton(L10n.t("Remove")) { editor.removeFirstEditSubject(subject.id) }
                    .controlSize(.small)
                    .accessibilityLabel(Text(L10n.t("Remove") + " " + String(format: L10n.t("Subject %lld"), index + 1)))
            }
        }
        Text(L10n.t("Recommended (choose one)")).font(.subheadline.weight(.semibold))
        HStack(alignment: .top, spacing: 6) {
            ForEach(Array(state.recommendations.enumerated()), id: \.element.composition) { index, crop in
                let choice = FirstEditState.Choice.recommended(crop.composition)
                thumbnail(
                    crop.rect, title: crop.composition.title, detail: crop.ratio.title, warning: crop.warning,
                    isBest: index == 0, isSelected: state.choice == choice
                ) { editor.chooseFirstEditCrop(choice) }
            }
            if !state.subjects.isEmpty {
                thumbnail(
                    state.plainCrop, title: state.plainTitle, detail: "",
                    warning: nil, isBest: false, isSelected: state.choice == .none
                ) { editor.chooseFirstEditCrop(.none) }
            }
        }
        note(reason(state))
        HStack {
            VStack { Divider() }
            note(L10n.t("or"))
            VStack { Divider() }
        }
        Text(L10n.t("Choose Your Own")).font(.subheadline.weight(.semibold))
        note(L10n.t("Composition and ratio together decide the crop. Choose either one first."))
        menu("Composition", selection: Binding(
            get: { state.choice == .own ? state.ownComposition : nil },
            set: { if let value = $0 { editor.chooseOwnFirstEditCrop(composition: value) } }
        )) {
            Text(L10n.t("Choose…")).tag(FirstEditComposition?.none)
            ForEach(FirstEditComposition.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
        }
        menu("Ratio", selection: Binding(
            get: { state.ratio }, set: { editor.chooseOwnFirstEditCrop(ratio: $0) }
        )) {
            ForEach(FirstEditRatio.all, id: \.self) { Text($0.title).tag($0) }
        }
    }

    /// iPad hides the label of a menu outside a form, so the name is written out.
    private func menu<Value: Hashable, Choices: View>(
        _ name: String, selection: Binding<Value>, @ViewBuilder choices: () -> Choices
    ) -> some View {
        HStack {
            Text(L10n.t(name)).accessibilityHidden(true)
            Picker(L10n.t(name), selection: selection, content: choices).pickerStyle(.menu).labelsHidden()
        }
    }

    private func thumbnail(
        _ crop: NormalizedCropRect?, title: String, detail: String, warning: String?, isBest: Bool, isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    Color.black.opacity(0.35)
                    if let image = editor.firstEditThumbnail(of: crop) {
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    }
                }
                .frame(height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .topLeading) {
                    if isBest {
                        Text(L10n.t("Best"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(title).font(.caption).multilineTextAlignment(.center)
                if !detail.isEmpty { Text(detail).font(.caption) }
                if let warning { Text(warning).font(.caption2).foregroundStyle(.orange).multilineTextAlignment(.center) }
            }
            .padding(3)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isSelected ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5))
        .accessibilityLabel(Text([title, detail, isBest ? L10n.t("Best") : nil, warning].compactMap { $0 }.joined(separator: " ")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func reason(_ state: FirstEditState) -> String {
        if state.subjects.isEmpty { return L10n.t("Select a subject in the photo to get crop suggestions.") }
        guard let composition = state.selection?.composition else {
            return state.recommendations.isEmpty
                ? L10n.t("The subjects are too far apart. Cropping is not recommended.")
                : L10n.t("Choose a small picture, or decide yourself below.")
        }
        return composition.explanation + " " + L10n.t("Drag the photo to fine-tune.")
    }

    // MARK: - Guides

    @ViewBuilder private func guides(_ state: FirstEditState) -> some View {
        HStack {
            menu("Guide Lines", selection: Binding(
                get: { state.guide }, set: { editor.setFirstEditGuide($0) }
            )) {
                ForEach(FirstEditGuide.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if state.guide == .spiral {
                smallButton(L10n.t("Turn")) { editor.turnFirstEditSpiral() }
            }
        }
        note(L10n.t("Guides only help you line things up. They do not change the crop and never appear in the photo."))
    }
}

/// Stays below the scrolling suggestions.
public struct FirstEditActionBar: View {
    @ObservedObject private var editor: EditorSession

    public init(editor: EditorSession) { self.editor = editor }

    public var body: some View {
        VStack(spacing: 8) {
            Button {} label: { Text(L10n.t("Hold to See the Original")).frame(maxWidth: .infinity) }
                .buttonStyle(HoldButtonStyle { editor.isShowingOriginal = $0 })
                // VoiceOver and Switch Control cannot hold, so they switch it.
                .accessibilityAction { editor.isShowingOriginal.toggle() }
                .accessibilityAddTraits(editor.isShowingOriginal ? .isSelected : [])
                .onDisappear { if editor.isShowingOriginal { editor.isShowingOriginal = false } }
            HStack(spacing: 8) {
                Button { editor.cancelFirstEdit() } label: { Text(L10n.t("Cancel")).frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button { editor.applyFirstEdit() } label: { Text(L10n.t("Apply")).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!editor.canApplyFirstEdit)
            }
            .controlSize(.large)
        }
        .padding(12)
    }

    private struct HoldButtonStyle: ButtonStyle {
        let onChange: (Bool) -> Void

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
                .background(Color.primary.opacity(configuration.isPressed ? 0.2 : 0.08), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
                .onChange(of: configuration.isPressed) { _, isPressed in onChange(isPressed) }
        }
    }
}

// MARK: - Text

extension FirstEditComposition {
    var title: String {
        switch self {
        case .golden: L10n.t("Golden Ratio")
        case .thirds: L10n.t("Rule of Thirds")
        case .centered: L10n.t("Centered")
        case .space: L10n.t("Open Space")
        }
    }

    fileprivate var explanation: String {
        switch self {
        case .golden: L10n.t("The subject sits on a golden line.")
        case .thirds: L10n.t("The subject sits on a line of thirds.")
        case .centered: L10n.t("The subject is in the middle, the most direct view.")
        case .space: L10n.t("The subject sits low and leaves room above.")
        }
    }
}

extension FirstEditState {
    /// Why the photo is turned or not, and what the turn costs.
    var levelExplanation: String {
        guard !turn.isNone else {
            switch level {
            case .keptOwn:
                return L10n.t("This photo already has a crop, an angle or masks, so its angle stays. Use Straighten to change it.")
            case .unclear:
                return L10n.t("No clear horizon was found, so the photo is not turned. You can set the angle yourself.")
            case .alreadyLevel: return L10n.t("The horizon is already level.")
            case .suggested: return L10n.t("The photo keeps its angle.")
            }
        }
        let reason: String
        if level == .suggested, turn.degrees == suggestedDegrees {
            reason = turn.degrees > 0
                ? L10n.t("The horizon was %@° too high on the right. It is level now.")
                : L10n.t("The horizon was %@° too high on the left. It is level now.")
        } else {
            reason = turn.degrees > 0
                ? L10n.t("You turned the photo %@° clockwise.") : L10n.t("You turned the photo %@° counterclockwise.")
        }
        let cost = crop == nil
            ? String(format: L10n.t("Width and height lose about %lld%% each, so no empty corners show."), Int((lostShare * 100).rounded()))
            : L10n.t("The crop leaves out the empty corners.")
        return String(format: reason, number(turn.degrees)) + " " + cost
    }

    fileprivate var plainTitle: String {
        L10n.t(!turn.isNone ? "Level Only" : earlierCrop == nil ? "No Crop" : "Keep Current Crop")
    }
}

extension FirstEditGuide {
    var title: String {
        switch self {
        case .off: L10n.t("Off")
        case .horizon: L10n.t("Horizon")
        case .golden: L10n.t("Golden Ratio")
        case .spiral: L10n.t("Golden Spiral")
        case .thirds: L10n.t("Rule of Thirds")
        case .centered: L10n.t("Centered")
        }
    }
}

extension FirstEditCrop {
    fileprivate var warning: String? {
        cutsPerson ? L10n.t("Cuts a person") : cutsVehicle ? L10n.t("Cuts a vehicle") : nil
    }
}

extension FirstEditCloudRefusal {
    var explanation: String {
        switch self {
        case .noSky: L10n.t("No sky large enough was found.")
        case .tooDark: L10n.t("The sky is too dark. Bringing it out would only show noise.")
        case .noClouds: L10n.t("The sky is flat. There are no clouds to bring out.")
        case .tooWeak: L10n.t("The clouds would hardly change, so nothing is adjusted.")
        case .falseBands: L10n.t("The sky is too flat. Forcing it would create false gray bands, so nothing is adjusted.")
        case .noise: L10n.t("The sky would become too noisy, so nothing is adjusted.")
        case .brightEdges: L10n.t("Bright edges would appear along the skyline, so nothing is adjusted.")
        case .darkGround: L10n.t("People or the ground would become too dark, so nothing is adjusted.")
        }
    }
}
