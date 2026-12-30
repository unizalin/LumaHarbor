#if os(iOS)
import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

public struct TouchSkyColorWindow: View {
    @ObservedObject private var session: SkyColorSession
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @AppStorage(SkyChartParts.namesKey) private var showsNames = true
    @AppStorage(SkyChartParts.figuresKey) private var showsFigures = true
    @AppStorage(SkyChartParts.milkyWayKey) private var showsMilkyWay = true
    @State private var isHoldingBefore = false
    @State private var switchesToBefore = false
    private let save: () -> Void
    private let close: () -> Void
    private let restorePreviews: (() -> Void)?
    private let notice: String?
    private let isWriting: Bool

    public init(
        session: SkyColorSession, save: @escaping () -> Void, close: @escaping () -> Void,
        restorePreviews: (() -> Void)?, notice: String?, isWriting: Bool
    ) {
        self.session = session
        self.save = save
        self.close = close
        self.restorePreviews = restorePreviews
        self.notice = notice
        self.isWriting = isWriting
    }

    public var body: some View {
        TouchWindow(
            L10n.t("Sky Colors and Star Map"), leading: TouchWindowAction(leaveTitle, run: close),
            trailing: session.phase == .saving ? TouchWindowAction(L10n.t("Stop"), run: session.stopSaving) : nil,
            main: main, picture: session.phase == .ready ? AnyView(photo) : nil
        ) {
            if let notice { nightSkyWarning(notice) }
            switch session.phase {
            case .reading:
                ProgressView(L10n.t("Looking for stars that are known…")).progressViewStyle(.linear).touchWindowRow()
            case .failed(let problem):
                nightSkyWarning(SkyText.problem(problem))
            case .ready:
                ready
            case .saving, .finished:
                ProgressView(L10n.t("Saving…")).touchWindowRow()
                nightSkyNote(L10n.t("Keep LumaHarbor open until the work finishes."))
            }
        }
        .interactiveDismissDisabled()
        .onChange(of: session.before == nil) { _, missing in
            if missing { (isHoldingBefore, switchesToBefore) = (false, false) }
        }
        .onChange(of: cannotHold) { _, _ in switchesToBefore = false }
    }

    private var leaveTitle: String {
        switch session.phase {
        case .reading, .ready: return L10n.t("Cancel")
        default: return L10n.t("Close")
        }
    }

    private var main: TouchWindowAction? {
        guard session.phase == .ready else { return nil }
        return TouchWindowAction(L10n.t("Save and Start Editing"), isEnabled: session.canSave && !isWriting, run: save)
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 0) {
            settings
            nightSkyNote(L10n.t("Saved as a new file, and the stack stays as it is. Brightness and curve are normal adjustments that you can change or reset later. The star map is only on the screen, never in the photo."))
        }
    }

    /// VoiceOver and Switch Control activate a button without holding it down.
    private var cannotHold: Bool { voiceOver || switchControl }

    private var showsBefore: Bool { isHoldingBefore || switchesToBefore }

    private var photo: some View {
        VStack(spacing: 8) {
            if let restorePreviews {
                Button(action: restorePreviews) {
                    Text(L10n.t("Reload Preview")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .frame(maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    ZStack {
                        Color.black
                        if let image = showsBefore ? session.before : session.after {
                            Image(image, scale: 1, label: Text(L10n.t(showsBefore ? "Before" : "Sky Colors and Star Map")))
                                .resizable().scaledToFit()
                                .accessibilityHidden(session.chart != nil && !showsBefore)
                            if let chart = session.chart, !showsBefore {
                                let size = CGSize(width: image.width, height: image.height)
                                SkyChartOverlay(
                                    chart: chart,
                                    parts: SkyChartParts(names: showsNames, figures: showsFigures, milkyWay: showsMilkyWay),
                                    sourceSize: size, imageFrame: SkyChartLayout.fitted(size, in: proxy.size)
                                )
                            }
                        }
                        if session.isWorking {
                            ProgressView().tint(.white).accessibilityLabel(L10n.t("Working on the picture…"))
                                .padding(8).background(.black.opacity(0.65), in: Capsule())
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                Button {
                    if cannotHold { switchesToBefore.toggle() }
                } label: {
                    Text(L10n.t("Before"))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SkyBeforeButtonStyle(isHolding: $isHoldingBefore, isOff: cannotHold))
                .disabled(session.before == nil)
                .accessibilityAddTraits(showsBefore ? .isSelected : [])
                .accessibilityHint(L10n.t("Hold the button to see the stack as it was."))
                Text(L10n.t("Hold the button to see the stack as it was."))
                    .panelNoteFont().foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(L10n.t("Time and Place"))
            timeRows
            heading(L10n.t("Star Map"))
            mapRows
            heading(L10n.t("Colors"))
            colorRows
            TouchWindowField(L10n.t("Filename"), text: Binding(
                get: { session.typedName ?? session.suggestedName }, set: { session.typedName = $0 }
            ), prompt: session.suggestedName)
            if session.hasEdits { nightSkyNote(L10n.t("Your edits of the stack are not carried over to the new file.")) }
            if let problem = session.folderProblem ?? session.problem { nightSkyWarning(SkyText.problem(problem)) }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).panelTitle(.subgroup).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader).padding(.top, 12)
    }

    @ViewBuilder
    private var timeRows: some View {
        let wall = session.notes.time?.date
        textRow(L10n.t("Photo time"), wall.map { SkyText.time($0, in: TimeZone(secondsFromGMT: 0)!) } ?? L10n.t("Not in the photo"))
        if let wall {
            TouchWindowRow(L10n.t("Camera time zone")) {
                SkyPlacePicker(
                    label: L10n.t("Camera time zone"), value: SkyText.zone(session.zone, at: session.moment ?? wall),
                    special: session.notes.offset.map { offset in
                        [.init(title: SkyText.zone(.written(offset), at: wall)) { session.zone = .written(offset) }]
                    } ?? [],
                    choose: { session.zone = .zone($0.id) }
                )
            }
            let moments = session.moments
            if moments.isEmpty {
                nightSkyWarning(L10n.t("Clocks in this time zone were moved forward and never showed this time."))
            } else if moments.count > 1 {
                TouchWindowPicker(
                    L10n.t("This time came twice"),
                    note: L10n.t("Clocks were set back that night, so this time came twice. Choose which one it was."),
                    selection: $session.usesSecondMoment,
                    options: moments.enumerated().map { index, moment in
                        (index == 1, SkyText.offset(session.zone.timeZone?.secondsFromGMT(for: moment) ?? 0))
                    }
                )
            }
        }
        TouchWindowRow(L10n.t("Place")) {
            SkyPlacePicker(
                label: L10n.t("Place"), value: placeName,
                special: [
                    .init(title: L10n.t("Not set")) { session.place = .unknown },
                    .init(title: L10n.t("Enter Latitude and Longitude…")) { session.place = .coordinates }
                ],
                choose: { session.place = .city($0) }
            )
        }
        if session.place == .coordinates {
            TouchWindowField(L10n.t("Latitude"), text: $session.latitude, prompt: L10n.t("Latitude"))
            TouchWindowField(L10n.t("Longitude"), text: $session.longitude, prompt: L10n.t("Longitude"))
            if session.coordinates == nil {
                nightSkyNote(L10n.t("In degrees, for example 25.03 and 121.56. South and west are negative."))
            }
        } else {
            nightSkyNote(L10n.t("A big city nearby is close enough. Nothing is sent over the network."))
        }
        if let moment = session.moment, let city = session.clockCity, let zone = city.timeZone {
            textRow(L10n.t("Local time"), SkyText.time(moment, in: zone))
            if session.place == .coordinates {
                nightSkyNote(String(format: L10n.t("As the clocks in %@ show it."), SkyText.name(city)))
            }
            if let center = session.milkyWayCenter { nightSkyNote(SkyText.milkyWay(center)) }
        }
        if let slope = session.strangeSlope {
            nightSkyWarning(String(format: L10n.t("With this time and place the horizon would slope by %d degrees. Check the time zone of the camera and the place."), slope))
        } else if session.isBelowHorizon {
            nightSkyWarning(L10n.t("With this time and place these stars would be below the horizon. Check the time zone of the camera and the place."))
        }
    }

    private var placeName: String {
        switch session.place {
        case .unknown: return L10n.t("Not set")
        case .city(let city): return SkyText.name(city)
        case .coordinates: return L10n.t("Latitude and Longitude")
        }
    }

    @ViewBuilder
    private var mapRows: some View {
        if let sky = session.sky {
            textRow(L10n.t("Result"), String(format: L10n.t("%d known stars recognized"), sky.matches.count))
            if session.chart != nil {
                toggle(L10n.t("Star names"), isOn: $showsNames)
                toggle(L10n.t("Constellation lines"), isOn: $showsFigures)
                toggle(L10n.t("Middle of the Milky Way"), isOn: $showsMilkyWay)
            }
        } else {
            nightSkyWarning(L10n.t("These stars could not be recognized, so there is no star map."))
            nightSkyNote(session.notes.time == nil
                ? L10n.t("Clouds, few stars or a missing focal length can be the reason.")
                : L10n.t("Clouds, few stars or a missing focal length can be the reason. With time and place there is another try."))
        }
    }

    @ViewBuilder
    private var colorRows: some View {
        TouchWindowPicker(
            L10n.t("Version of the look"), note: SkyText.note(session.version, hasAurora: session.hasAurora),
            selection: $session.version, options: SkyVersion.allCases.map { ($0, SkyText.version($0)) }
        )
        toggle(L10n.t("Use the real colors of the stars"), isOn: Binding(
            get: { session.white != nil && session.calibrates }, set: { session.calibrates = $0 }
        ), note: calibration).disabled(session.white == nil)

        slider(L10n.t("Remove sky light"), value: $session.skyLight, usual: session.version.skyLight)
        if !session.foundClearSky {
            nightSkyWarning(L10n.t("No clear sky was found, so only a little sky light is removed. Move the slider yourself."))
        }
        slider(L10n.t("Keep faint stars"), value: $session.faintStars, usual: session.version.faintStars)
        nightSkyNote(L10n.t("Fewer faint stars let the clouds of the Milky Way stand out. No star is removed or invented."))
        slider(L10n.t("Star brightness"), value: $session.starLight, usual: session.version.starLight, minimum: SkyColorSession.dimmestStars)
        nightSkyNote(L10n.t("Dims all stars alike. The Milky Way, the sky and an aurora stay as they are."))
        nightSkyButton(L10n.t("Bring Back All Stars"), action: session.bringBackAllStars).disabled(session.showsAllStars)
    }

    private var calibration: String {
        switch session.white?.source {
        case .knownStars(let count)?: return String(format: L10n.t("A star like the Sun becomes white. Measured from %d known stars."), count)
        case .allStars?: return L10n.t("Too few known stars, so the usual color of all stars is used. That is less exact.")
        case nil: return L10n.t("Too few stars to measure a color, so the photo keeps its own.")
        }
    }

    private func toggle(_ title: String, isOn: Binding<Bool>, note: String? = nil) -> some View {
        TouchWindowRow(title, note: note) {
            Toggle(title, isOn: isOn).labelsHidden().accessibilityLabel(title).accessibilityHint(note ?? "")
                .frame(minWidth: 44, minHeight: 44)
        }
    }

    private func textRow(_ title: String, _ value: String) -> some View {
        TouchWindowRow(title) {
            Text(value).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(title).accessibilityValue(value)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, usual: Double, minimum: Double = 0) -> some View {
        AdjustmentSliderRow(
            label: title, value: value.wrappedValue * 100, range: (minimum * 100)...100, neutral: usual * 100,
            fractionDigits: 0, step: 1, onChange: { value.wrappedValue = $0 / 100 },
            onReset: { value.wrappedValue = usual }, expandsSliderAtAccessibilitySize: true
        )
        .touchWindowRow()
    }
}

private struct SkyBeforeButtonStyle: ButtonStyle {
    @Binding var isHolding: Bool
    let isOff: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.accentColor)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .onChange(of: configuration.isPressed) { _, pressed in
                if !isOff { isHolding = pressed }
            }
            .onDisappear { isHolding = false }
    }
}
#endif
