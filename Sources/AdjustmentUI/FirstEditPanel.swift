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
        #if os(macOS)
        // The row of the window already carries the name.
        VStack(alignment: .leading, spacing: 4) {
            Toggle(L10n.t("Show One-Tap Edit (Trial)"), isOn: $isOn)
            Text(Self.note).editorSupportingText()
        }
        #else
        Toggle(isOn: $isOn) {
            Text(L10n.t("One-Tap Edit (Trial)"))
            Text(Self.note)
                .panelNoteFont()
                // The toggle already dims its second line. The style `.secondary`
                // would dim it again, the color does not.
                .foregroundStyle(Color.secondary)
        }
        #endif
    }

    private static var note: String {
        L10n.t("Suggests a level horizon, clouds, subject emphasis and crops for one photo at a time. Everything runs on this device.")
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
                    Button(L10n.t("Cancel")) { editor.cancelFirstEdit() }.panelLink(alignment: .trailing)
                }
                .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
            } else if let summary = editor.appliedFirstEdit {
                applied(summary)
            } else {
                Button { editor.startFirstEdit() } label: {
                    Label(L10n.t("Start Analysis"), systemImage: FirstEditPreference.symbol)
                }
                .buttonStyle(PanelButtonStyle(isProminent: true))
                .disabled(!editor.canStartFirstEdit)
                #if os(iOS)
                ForEach(Self.touchNotes, id: \.self) { key in
                    Text(L10n.t(key))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                #else
                note(L10n.t("Analyzes this photo and shows suggestions first. Nothing changes until you apply them."))
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). " + L10n.t(step)).panelSettingFont().fixedSize(horizontal: false, vertical: true)
                }
                #endif
            }
            FirstEditAngleNotice(editor: editor)
        }
    }

    #if os(iOS)
    private static let touchNotes = [
        "You see suggestions first. Nothing changes until you tap Apply.",
        "Tap the subject in the photo, turn on what you want, then pick a crop.",
    ]
    #endif
    private static let steps = ["Select the main subject in the photo.", "Turn on what you want and choose a crop.", "Apply, or cancel."]

    private func applied(_ summary: FirstEditSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L10n.t("Applied"), systemImage: "checkmark.circle.fill").panelTitle(.group)
            if summary.degrees != 0 { Text(L10n.t("Level Horizon") + "  " + signed(summary.degrees)) }
            if summary.hasClouds {
                Text(L10n.t("Bring Out Clouds") + "  \(Int(summary.strength.rounded()))")
            }
            if summary.removesClouds { Text(L10n.t("Remove Earlier Clouds")) }
            if let strength = summary.emphasisStrength {
                Text(L10n.t("Subject Emphasis") + "  \(Int(strength.rounded()))")
            }
            if summary.removesEmphasis { Text(L10n.t("Remove Earlier Emphasis")) }
            if let composition = summary.composition, let ratio = summary.ratio {
                Text(composition.title + "  " + ratio.title + (summary.isCropMoved ? "  " + L10n.t("(fine-tuned)") : ""))
            }
            note(L10n.t("Your RAW original was not changed."))
            HStack {
                Button { editor.undo() } label: { Text(L10n.t("Undo")).frame(maxWidth: .infinity) }
                Button { editor.startFirstEdit() } label: { Text(L10n.t("Adjust Again")).frame(maxWidth: .infinity) }
            }
            .buttonStyle(PanelButtonStyle())
        }
    }
}

/// Also shown with the tone sliders, where the user works after a rotation.
public struct FirstEditAngleNotice: View {
    @ObservedObject private var editor: EditorSession

    public init(editor: EditorSession) { self.editor = editor }

    public var body: some View {
        if editor.firstEdit == nil {
            if editor.needsNewCloudsForAngle {
                notice("The picture angle has changed. Bring out the clouds again.")
            }
            if editor.needsNewEmphasisForAngle {
                notice("The picture angle has changed. Emphasize the subject again.")
            }
        }
    }

    private func notice(_ text: String) -> some View {
        Label(L10n.t(text), systemImage: "exclamationmark.triangle").font(.callout)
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
    /// The user sets the angle, so its slider stays, also at 0 degrees.
    @State private var setsAngle = false
    @State private var showsOwnChoice = false
    @Environment(\.colorScheme) private var colorScheme

    public init(editor: EditorSession) { self.editor = editor }

    public var body: some View {
        if let state = editor.firstEdit {
            VStack(alignment: .leading, spacing: 12) {
                card("Light and Angle", hint: "Can be combined") { corrections(state) }
                card("Composition", hint: "Choose one") { composition(state) }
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

    private func card<Content: View>(_ title: String, hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.t(title)).panelTitle(.group).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(L10n.t(hint)).font(.callout)
                    // Plain yellow cannot be read on a light panel.
                    .foregroundStyle(colorScheme == .dark ? Color.yellow : Color(red: 0.55, green: 0.36, blue: 0))
            }
            content()
        }
        #if os(iOS)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        #else
        .padding(.vertical, 12)
        .panelBox()
        #endif
    }

    /// The name on the left and the switch on the right, on the Mac too.
    private func item(_ title: String, isOn: Binding<Bool>, isAvailable: Bool = true) -> some View {
        Toggle(isOn: isAvailable ? isOn : .constant(false)) {
            Text(L10n.t(title)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        #if os(macOS)
        .controlSize(.small)
        #endif
        .disabled(!isAvailable)
    }

    private func strength(_ value: Double, reset: Double, set: @escaping (Double) -> Void) -> some View {
        AdjustmentSliderRow(
            label: L10n.t("Strength"), value: value, range: 0...100, neutral: reset, fractionDigits: 0,
            step: 1, // The row's tenth steps would round back to the same whole number.
            onChange: set, onReset: { set(reset) }
        )
    }

    // MARK: - Light and angle

    private enum Correction { case level, clouds, emphasis }

    /// What this photo can use gets a switch. The rest is listed with a reason,
    /// except clouds for a photo without a sky.
    @ViewBuilder private func corrections(_ state: FirstEditState) -> some View {
        let showsLevel = state.level != .keptOwn && (state.level == .suggested || state.levelDegrees != 0 || setsAngle)
        let shown = [
            showsLevel ? Correction.level : nil, state.cloudRefusal == nil ? .clouds : nil,
            state.emphasisRefusal == nil ? .emphasis : nil
        ].compactMap { $0 }
        ForEach(Array(shown.enumerated()), id: \.element) { index, correction in
            if index > 0 { Divider() }
            switch correction {
            case .level: level(state)
            case .clouds: clouds(state)
            case .emphasis: emphasis(state)
            }
        }
        let cloudReason = state.hasNoSky ? nil : state.cloudRefusal
        if !showsLevel || cloudReason != nil || state.emphasisRefusal != nil {
            if !shown.isEmpty { Divider() }
            Text(L10n.t("Not Needed for This Photo")).panelTitle(.subgroup)
            if !showsLevel {
                skipped("Level Horizon", state.levelExplanation)
                if state.level != .keptOwn {
                    smallButton(L10n.t("Set the Angle Yourself")) { setsAngle = true }
                }
            }
            if let cloudReason { skipped("Bring Out Clouds", cloudReason.explanation) }
            if let reason = state.emphasisRefusal { skipped("Subject Emphasis", reason.explanation) }
        }
    }

    private func skipped(_ title: String, _ reason: String) -> some View {
        note(String(format: L10n.t("%@: %@"), L10n.t(title), reason))
    }

    // MARK: - Level

    @ViewBuilder private func level(_ state: FirstEditState) -> some View {
        item("Level Horizon", isOn: Binding(
            get: { state.isLevelOn },
            set: { isOn in
                if !isOn { setsAngle = false }
                editor.setFirstEditLevel(isOn)
            }
        ), isAvailable: state.levelDegrees != 0 || state.suggestedDegrees != 0)
        note(state.levelExplanation)
        if state.isLevelOn || setsAngle {
            AdjustmentSliderRow(
                label: L10n.t("Angle"), value: state.turn.degrees, range: EditorSession.firstEditLevelRange,
                neutral: state.suggestedDegrees, fractionDigits: 1,
                onChange: {
                    setsAngle = true
                    editor.setFirstEditAngle($0)
                },
                onReset: { editor.resetFirstEditAngle() }
            )
            if state.canReturnToSuggestedAngle {
                smallButton(L10n.t("Use Suggested Angle")) { editor.resetFirstEditAngle() }
            }
        }
    }

    // MARK: - Clouds

    @ViewBuilder private func clouds(_ state: FirstEditState) -> some View {
        let isOn = Binding(get: { state.isCloudsOn }, set: { editor.setFirstEditClouds($0) })
        let isAvailable = state.canUseClouds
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
            item("Bring Out Clouds", isOn: isOn, isAvailable: isAvailable)
        }
        switch state.clouds {
        case .analyzing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                note(L10n.t("Analyzing…"))
            }
        case .suggested: note(L10n.t("The sky has cloud texture. This darkens the sky and adds contrast."))
        case .notMeasured, .leftAlone: EmptyView()
        case .failed:
            note(L10n.t("The sky could not be analyzed. Try again."))
            Button(L10n.t("Try Again")) { editor.retryFirstEditClouds() }
                .panelLink()
        }
        if state.isCloudsOn, isAvailable {
            strength(state.strength, reset: 100) { editor.setFirstEditStrength($0) }
        }
    }

    // MARK: - Emphasis

    @ViewBuilder private func emphasis(_ state: FirstEditState) -> some View {
        let isOn = Binding(get: { state.isEmphasisOn }, set: { editor.setFirstEditEmphasis($0) })
        let isAvailable = state.canUseEmphasis
        if state.hasEarlierEmphasis {
            Text(L10n.t("Subject Emphasis"))
            if isAvailable {
                note(L10n.t("This photo already has a subject emphasis. Keep it, or replace it with a new one?"))
                Picker(L10n.t("Subject Emphasis"), selection: isOn) {
                    Text(L10n.t("Keep")).tag(false)
                    Text(L10n.t("Replace")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        } else {
            item("Subject Emphasis", isOn: isOn, isAvailable: isAvailable)
        }
        switch state.emphasis {
        case .needsSubject: note(L10n.t("Select a subject in the photo to use this."))
        case .analyzing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                note(L10n.t("Analyzing…"))
            }
        case .suggested(let hasOutline):
            note(hasOutline
                ? L10n.t("The subject gets lighter and its surroundings darker. The sky and white areas stay.")
                : L10n.t("The edge of the subject is not clear, so only its surroundings get darker."))
        case .leftAlone: EmptyView()
        case .failed:
            note(L10n.t("The subject could not be analyzed. Try again."))
            Button(L10n.t("Try Again")) { editor.retryFirstEditEmphasis() }
                .panelLink()
        }
        if state.isEmphasisOn, isAvailable {
            strength(state.emphasisStrength, reset: FirstEditState.defaultEmphasisStrength) {
                editor.setFirstEditEmphasisStrength($0)
            }
            Button {} label: { Text(L10n.t("Hold to See the Range")).padding(.horizontal, 12) }
                .buttonStyle(HoldButtonStyle { editor.showFirstEditEmphasisRange($0) })
                .disabled(state.emphasisStrength == 0)
                // VoiceOver and Switch Control cannot hold, so they switch it.
                .accessibilityAction { editor.showFirstEditEmphasisRange(!state.isShowingEmphasisRange) }
                .accessibilityAddTraits(state.isShowingEmphasisRange ? .isSelected : [])
                .onDisappear { editor.showFirstEditEmphasisRange(false) }
        }
    }

    // MARK: - Composition

    @ViewBuilder private func composition(_ state: FirstEditState) -> some View {
        ForEach(Array(state.subjects.enumerated()), id: \.element.id) { index, subject in
            HStack {
                Text(String(format: L10n.t("Subject %lld"), index + 1))
                Spacer()
                smallButton(L10n.t("Remove")) { editor.removeFirstEditSubject(subject.id) }
                    .accessibilityLabel(Text(L10n.t("Remove") + " " + String(format: L10n.t("Subject %lld"), index + 1)))
            }
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6, alignment: .top)], spacing: 6) {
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
        Button { showsOwnChoice.toggle() } label: {
            HStack {
                Text(L10n.t("Choose Composition and Ratio Yourself"))
                Spacer()
                Image(systemName: "chevron.down").rotationEffect(.degrees(showsOwnChoice ? 180 : 0))
            }
            .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(L10n.t(showsOwnChoice ? "Expanded" : "Collapsed")))
        if showsOwnChoice {
            ownChoice(state)
            guides(state)
        }
    }

    @ViewBuilder private func ownChoice(_ state: FirstEditState) -> some View {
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

    private func menu<Value: Hashable, Choices: View>(
        _ name: String, selection: Binding<Value>, @ViewBuilder choices: () -> Choices
    ) -> some View {
        Picker(L10n.t(name), selection: selection, content: choices)
            .pickerStyle(.menu)
            .adjustmentMenuRow(L10n.t(name))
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
                .frame(height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .topLeading) {
                    if isBest {
                        Text(L10n.t("Best"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .background(Color.accentFill, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(title).panelNoteFont().multilineTextAlignment(.center)
                if !detail.isEmpty { Text(detail).panelNoteFont() }
                if let warning { Text(warning).panelNoteFont().foregroundStyle(.orange).multilineTextAlignment(.center) }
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
            if let state = editor.firstEdit {
                Text(state.applySummary)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
                    .tint(Color.accentFill)
                    .disabled(!editor.canApplyFirstEdit)
            }
            .controlSize(.large)
        }
        #if os(iOS)
        .padding(.vertical, 12)
        .panelContentInsets()
        #else
        .padding(12)
        #endif
    }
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

    fileprivate var plainTitle: String { L10n.t(earlierCrop == nil ? "Original Framing" : "Keep Current Crop") }

    fileprivate var cloudRefusal: FirstEditCloudRefusal? {
        if case .leftAlone(let reason) = clouds { reason } else { nil }
    }

    fileprivate var emphasisRefusal: FirstEditEmphasisRefusal? {
        if case .leftAlone(let reason) = emphasis { reason } else { nil }
    }

    /// Everything that Apply would do, in one line.
    var applySummary: String {
        var parts: [String] = []
        if !turn.isNone { parts.append(L10n.t("Level Horizon")) }
        if isCloudsOn, canUseClouds, strength > 0 {
            parts.append(L10n.t("Bring Out Clouds") + " \(Int(strength.rounded()))")
        }
        if removesClouds { parts.append(L10n.t("Remove Earlier Clouds")) }
        if addsEmphasis { parts.append(L10n.t("Subject Emphasis") + " \(Int(emphasisStrength.rounded()))") }
        if removesEmphasis { parts.append(L10n.t("Remove Earlier Emphasis")) }
        if let selection { parts.append(selection.composition.title + " " + selection.ratio.title) }
        guard !parts.isEmpty else { return L10n.t("Nothing is selected yet.") }
        return String(format: L10n.t("Will apply: %@"), parts.joined(separator: L10n.t(", ")))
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

extension FirstEditEmphasisRefusal {
    fileprivate var explanation: String {
        switch self {
        case .tooSmall: L10n.t("The subject is too small. Cropping first works better.")
        case .alreadyClear: L10n.t("The subject already stands out.")
        }
    }
}
