#if os(macOS)
import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// The Mac window that takes the colours of a stack from its stars and shows
/// the map of the stars over it.
public struct SkyColorWindow: View {
    @ObservedObject private var session: SkyColorSession
    private let close: () -> Void
    @AppStorage(SkyChartParts.namesKey) private var showsNames = true
    @AppStorage(SkyChartParts.figuresKey) private var showsFigures = true
    @AppStorage(SkyChartParts.milkyWayKey) private var showsMilkyWay = true
    @State private var showsBefore = false

    private static let photoSize = CGSize(width: 590, height: 560)

    public init(session: SkyColorSession, close: @escaping () -> Void) {
        self.session = session
        self.close = close
    }

    public var body: some View {
        SheetHost { window }
            .interactiveDismissDisabled()
            .task { await session.open() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in session.checkFolderAgain() }
    }

    private var isWide: Bool {
        switch session.phase {
        case .ready, .saving, .finished: return true
        case .reading, .failed: return false
        }
    }

    private var window: some View {
        SheetWindow(
            L10n.t("Sky Colors and Star Map"), width: isWide ? 1040 : 440, leave: leave, main: main,
            mainNote: isWide ? L10n.t("Saved as a new file, and the stack stays as it is. Brightness and curve are normal adjustments that you can change or reset later. The star map is only on the screen, never in the photo.") : nil
        ) {
            switch session.phase {
            case .reading:
                ProgressView { Text(L10n.t("Looking for stars that are known…")) }.progressViewStyle(.linear)
                Text(L10n.t("The photos stay as they are.")).starStackNote()
            case .failed(let problem):
                Text(SkyText.problem(problem)).fixedSize(horizontal: false, vertical: true)
            case .ready, .saving, .finished:
                HStack(alignment: .top, spacing: 20) {
                    photo
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) { choices }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            // The bar must not lie over the controls.
                            .padding(.trailing, 14)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: height + 34)
                    .disabled(session.phase != .ready)
                }
            }
        }
    }

    /// Leaves room for the title and the buttons, also on a small screen.
    private var height: CGFloat { max(300, min(Self.photoSize.height, (NSScreen.main?.visibleFrame.height ?? 900) - 240)) }

    // The Escape and Return keys keep the action that a button had at first, so
    // both actions look at the step when they run and not when they are made.

    var leave: SheetAction {
        var title = L10n.t("Cancel")
        if case .failed = session.phase { title = L10n.t("Close") }
        return SheetAction(title) { if session.phase == .saving { session.stopSaving() } else { close() } }
    }

    var main: SheetAction? {
        guard isWide else { return nil }
        return SheetAction(session.phase == .ready ? L10n.t("Save and Start Editing") : L10n.t("Saving…"), isEnabled: session.canSave) { session.save() }
    }

    // MARK: - Photo

    private var picture: CGImage? { showsBefore ? session.before : session.after }

    private var photo: some View {
        VStack(spacing: 8) {
            GeometryReader { place in
                ZStack {
                    Color.black
                    if let picture {
                        Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit)
                        if let chart = session.chart, !showsBefore {
                            let size = CGSize(width: picture.width, height: picture.height)
                            SkyChartOverlay(
                                chart: chart, parts: SkyChartParts(names: showsNames, figures: showsFigures, milkyWay: showsMilkyWay), sourceSize: size,
                                imageFrame: SkyChartLayout.fitted(size, in: place.size)
                            )
                        }
                    }
                    if session.isWorking {
                        ProgressView()
                            .controlSize(.small)
                            .padding(8)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: session.after == nil ? .center : .topTrailing)
                            .padding(10)
                            .accessibilityLabel(Text(L10n.t("Working on the picture…")))
                    }
                }
            }
            .frame(width: Self.photoSize.width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack {
                Text(L10n.t("Hold the button to see the stack as it was.")).starStackNote()
                Spacer(minLength: 12)
                before
            }
            .frame(width: Self.photoSize.width)
        }
    }

    private var before: some View {
        Button {
            // VoiceOver cannot hold a button down, so it switches.
            showsBefore.toggle()
        } label: { Text(L10n.t("Before")) }
            .buttonStyle(SkyHoldStyle(isHeld: $showsBefore))
            .disabled(session.before == nil)
            .accessibilityAddTraits(showsBefore ? .isSelected : [])
    }

    // MARK: - Choices

    @ViewBuilder
    private var choices: some View {
        title(L10n.t("Time and Place"))
        timeRows
        title(L10n.t("Star Map"))
        mapRows
        title(L10n.t("Colors"))
        colorRows
        SheetRow(L10n.t("Filename")) {
            HStack(spacing: 6) {
                EditorTextField(L10n.t("Filename"), text: Binding(
                    get: { session.typedName ?? session.suggestedName }, set: { session.typedName = $0 }
                ), prompt: session.suggestedName)
                Text(verbatim: ".dng").foregroundStyle(.secondary)
            }
            if session.hasEdits { note(L10n.t("Your edits of the stack are not carried over to the new file.")) }
            if let problem = session.folderProblem ?? session.problem { warning(SkyText.problem(problem)) }
        }
    }

    private func title(_ text: String) -> some View { Text(text).panelTitle(.subgroup).accessibilityAddTraits(.isHeader) }

    private func note(_ text: String) -> some View { Text(text).starStackNote().fixedSize(horizontal: false, vertical: true) }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var timeRows: some View {
        let wall = session.notes.time?.date
        SheetTextRow(L10n.t("Photo time"), value: wall.map { SkyText.time($0, in: TimeZone(secondsFromGMT: 0)!) } ?? L10n.t("Not in the photo"))
        if let wall {
            SheetRow(L10n.t("Camera time zone")) {
                SkyPlacePicker(
                    label: L10n.t("Camera time zone"), value: SkyText.zone(session.zone, at: session.moment ?? wall),
                    special: session.notes.offset.map { offset in
                        [.init(title: SkyText.zone(.written(offset), at: wall)) { session.zone = .written(offset) }]
                    } ?? [],
                    choose: { session.zone = .zone($0.id) }
                )
                if session.moments.isEmpty {
                    warning(L10n.t("Clocks in this time zone were moved forward and never showed this time."))
                } else if session.moments.count > 1 {
                    Picker(L10n.t("This time came twice"), selection: $session.usesSecondMoment) {
                        ForEach(0..<2, id: \.self) { i in
                            Text(verbatim: SkyText.offset(session.zone.timeZone?.secondsFromGMT(for: session.moments[i]) ?? 0)).tag(i == 1)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    note(L10n.t("Clocks were set back that night, so this time came twice. Choose which one it was."))
                }
            }
        }
        SheetRow(L10n.t("Place")) {
            SkyPlacePicker(
                label: L10n.t("Place"), value: placeName,
                special: [
                    .init(title: L10n.t("Not set")) { session.place = .unknown },
                    .init(title: L10n.t("Enter Latitude and Longitude…")) { session.place = .coordinates }
                ],
                choose: { session.place = .city($0) }
            )
            if session.place == .coordinates {
                HStack(spacing: 8) {
                    EditorTextField(L10n.t("Latitude"), text: $session.latitude, prompt: L10n.t("Latitude"))
                    EditorTextField(L10n.t("Longitude"), text: $session.longitude, prompt: L10n.t("Longitude"))
                }
                if session.coordinates == nil { note(L10n.t("In degrees, for example 25.03 and 121.56. South and west are negative.")) }
            } else {
                note(L10n.t("A big city nearby is close enough. Nothing is sent over the network."))
            }
        }
        if let moment = session.moment, let city = session.clockCity, let zone = city.timeZone {
            SheetRow(L10n.t("Local time")) {
                Text(SkyText.time(moment, in: zone))
                    .accessibilityLabel(Text(L10n.t("Local time")))
                    .accessibilityValue(Text(SkyText.time(moment, in: zone)))
                if session.place == .coordinates { note(String(format: L10n.t("As the clocks in %@ show it."), SkyText.name(city))) }
                if let center = session.milkyWayCenter { note(Self.text(center)) }
            }
        }
        if let slope = session.strangeSlope {
            warning(String(format: L10n.t("With this time and place the horizon would slope by %d degrees. Check the time zone of the camera and the place."), slope))
        } else if session.isBelowHorizon {
            warning(L10n.t("With this time and place these stars would be below the horizon. Check the time zone of the camera and the place."))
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
        SheetRow(L10n.t("Result")) {
            if let sky = session.sky {
                Text(String(format: L10n.t("%d known stars recognized"), sky.matches.count)).foregroundStyle(.green)
            } else {
                warning(L10n.t("These stars could not be recognized, so there is no star map."))
                note(session.notes.time == nil
                    ? L10n.t("Clouds, few stars or a missing focal length can be the reason.")
                    : L10n.t("Clouds, few stars or a missing focal length can be the reason. With time and place there is another try."))
            }
        }
        if session.chart != nil {
            SheetRow(L10n.t("Show"), showsControlLabel: true) {
                Toggle(L10n.t("Star names"), isOn: $showsNames)
                Toggle(L10n.t("Constellation lines"), isOn: $showsFigures)
                Toggle(L10n.t("Middle of the Milky Way"), isOn: $showsMilkyWay)
            }
        }
    }

    static func text(_ center: SkyColorSession.MilkyWayCenter) -> String {
        switch center {
        case .neverHere:
            return L10n.t("The bright center of the Milky Way never rises here, so it looks gray and has no golden core.")
        case .notNow:
            return L10n.t("The bright center of the Milky Way was below the horizon, so there is no golden core.")
        case .up(let degrees):
            return String(format: L10n.t("The bright center of the Milky Way was up, %d degrees above the horizon."), degrees)
        }
    }

    @ViewBuilder
    private var colorRows: some View {
        SheetRow(L10n.t("Version of the look")) {
            Picker(L10n.t("Version of the look"), selection: $session.version) {
                ForEach(SkyVersion.allCases, id: \.self) { Text(SkyText.version($0)).tag($0) }
            }
            .sheetChoices()
            note(SkyText.note(session.version, hasAurora: session.hasAurora))
        }
        SheetRow(L10n.t("Calibration"), showsControlLabel: true) {
            Toggle(L10n.t("Use the real colors of the stars"), isOn: Binding(
                get: { session.white != nil && session.calibrates }, set: { session.calibrates = $0 }
            ))
            .disabled(session.white == nil)
            switch session.white?.source {
            case .knownStars(let count)?: note(String(format: L10n.t("A star like the Sun becomes white. Measured from %d known stars."), count))
            case .allStars?: note(L10n.t("Too few known stars, so the usual color of all stars is used. That is less exact."))
            case nil: note(L10n.t("Too few stars to measure a color, so the photo keeps its own."))
            }
        }
        SheetRow(L10n.t("Remove sky light")) {
            SheetPercentSlider(label: L10n.t("Remove sky light"), value: $session.skyLight, range: 0...1, usual: session.version.skyLight)
            if !session.foundClearSky { warning(L10n.t("No clear sky was found, so only a little sky light is removed. Move the slider yourself.")) }
        }
        SheetRow(L10n.t("Keep faint stars")) {
            SheetPercentSlider(label: L10n.t("Keep faint stars"), value: $session.faintStars, range: 0...1, usual: session.version.faintStars)
            note(L10n.t("Fewer faint stars let the clouds of the Milky Way stand out. No star is removed or invented."))
        }
        SheetRow(L10n.t("Star brightness")) {
            SheetPercentSlider(
                label: L10n.t("Star brightness"), value: $session.starLight, range: SkyColorSession.dimmestStars...1, usual: session.version.starLight
            )
            note(L10n.t("Dims all stars alike. The Milky Way, the sky and an aurora stay as they are."))
            Button(L10n.t("Bring Back All Stars")) { session.bringBackAllStars() }.disabled(session.showsAllStars)
        }
    }
}

/// Shows something for as long as it is pressed, with the mouse or the space bar.
private struct SkyHoldStyle: PrimitiveButtonStyle {
    @Binding var isHeld: Bool

    func makeBody(configuration: Configuration) -> some View { SkyHoldButton(configuration: configuration, isHeld: $isHeld) }
}

private struct SkyHoldButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @Binding var isHeld: Bool
    @State private var isKeyDown = false
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .padding(.horizontal, 12)
            .frame(minHeight: SheetRowMetrics.controlHeight)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(isHeld ? 0.3 : 0.12)))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .focusable(isEnabled, interactions: .activate)
            .focused($isFocused)
            .onKeyPress(keys: [.space], phases: .all) { press in
                isKeyDown = press.phase != .up
                isHeld = isKeyDown
                return .handled
            }
            // Somebody else hears of the end then. VoiceOver switches without
            // the key, and that stays.
            .onChange(of: isFocused) { if !isFocused { releaseKey() } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in releaseKey() }
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in isHeld = true }.onEnded { _ in isHeld = false })
            .accessibilityAction { configuration.trigger() }
    }

    private func releaseKey() {
        guard isKeyDown else { return }
        (isKeyDown, isHeld) = (false, false)
    }
}
#endif
