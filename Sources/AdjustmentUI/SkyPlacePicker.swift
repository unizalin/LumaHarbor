import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// The words for time and place, the same on the Mac and the iPad.
enum SkyText {
    /// All cities in the language of the app, sorted by name. Asking the system
    /// for them takes a moment.
    static let cities: [(place: SkyPlace, name: String)] = {
        let locale = Locale(identifier: L10n.languageCode)
        return SkyPlace.all.map { ($0, $0.name(in: locale)) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }()

    static func name(_ place: SkyPlace) -> String { place.name(in: Locale(identifier: L10n.languageCode)) }

    /// "UTC+8", or "UTC+5:30".
    static func offset(_ seconds: Int) -> String {
        let minutes = abs(seconds) / 60 % 60
        return "UTC\(seconds < 0 ? "−" : "+")\(abs(seconds) / 3600)" + (minutes == 0 ? "" : String(format: ":%02d", minutes))
    }

    static func zone(_ zone: SkyColorSession.CameraZone, at date: Date) -> String {
        guard let timeZone = zone.timeZone else { return "" }
        let offset = offset(timeZone.secondsFromGMT(for: date))
        guard case .zone(let name) = zone else { return String(format: L10n.t("From the photo, %@"), offset) }
        let city = SkyPlace.all.first { $0.id == name }.map(Self.name) ?? timeZone.localizedName(for: .generic, locale: .current) ?? name
        return "\(city) (\(offset))"
    }

    static func time(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .numeric, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }

    static func version(_ version: SkyVersion) -> String { version == .ultimate ? L10n.t("Ultimate look") : L10n.t("Natural look") }

    static func note(_ version: SkyVersion, hasAurora: Bool) -> String {
        switch version {
        case .natural: return L10n.t("Closer to the stack, with more faint stars.")
        case .ultimate where hasAurora: return L10n.t("More contrast, so that the Milky Way stands out. There is an aurora, so its colors are only made a little stronger.")
        case .ultimate: return L10n.t("More contrast, so that the Milky Way stands out.")
        }
    }

    static func milkyWay(_ center: SkyColorSession.MilkyWayCenter) -> String {
        switch center {
        case .neverHere:
            return L10n.t("The bright center of the Milky Way never rises here, so it looks gray and has no golden core.")
        case .notNow:
            return L10n.t("The bright center of the Milky Way was below the horizon, so there is no golden core.")
        case .up(let degrees):
            return String(format: L10n.t("The bright center of the Milky Way was up, %d degrees above the horizon."), degrees)
        }
    }

    static func problem(_ problem: SkyColorSession.Problem) -> String {
        switch problem {
        case .trails: return L10n.t("Star trails have no single stars any more, so their colors cannot be measured. Choose a stack of the Milky Way.")
        case .alreadyClean: return L10n.t("This photo already has a clean sky. To change it, choose the stack that it was made from.")
        case .notAStack: return L10n.t("This is not a stack of the night sky. Stack three or more photos first.")
        case .file(let problem): return Self.problem(problem)
        }
    }

    /// The new file always goes beside the stack, so there is no other folder
    /// to choose.
    static func problem(_ problem: StarStackError) -> String {
        switch problem {
        case .folderUnavailable(let path):
            return String(format: L10n.t("The folder “%@” is not available. Check the drive."), (path as NSString).lastPathComponent)
        case .folderNotWritable(let path):
            return String(format: L10n.t("Nothing can be saved in the folder “%@”. Copy the stack to another folder first."), (path as NSString).lastPathComponent)
        default: return StarStackText.problem(problem)
        }
    }
}

/// Finds one of 418 cities by its name.
struct SkyPlacePicker: View {
    /// What comes before the cities, like "Not set".
    struct Special: Identifiable {
        let title: String
        let choose: () -> Void
        var id: String { title }
    }

    let label: String
    let value: String
    let special: [Special]
    let choose: (SkyPlace) -> Void
    @State private var isOpen = false
    @State private var search = ""
    @State private var cities: [(place: SkyPlace, name: String)] = []

    var body: some View {
        Button { isOpen = true } label: {
            #if os(iOS)
            // Like the other menus of an iPad window.
            HStack(spacing: 6) {
                Text(value).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .foregroundStyle(Color.accentColor)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
            #else
            HStack(spacing: 6) {
                Text(value).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            #endif
        }
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { list }
    }

    private var found: [(place: SkyPlace, name: String)] {
        let words = search.split(separator: " ")
        guard !words.isEmpty else { return cities }
        // The names of the time zones are English and help with a keyboard for it.
        return cities.filter { city in
            words.allSatisfy { city.name.localizedStandardContains($0) || city.place.id.replacingOccurrences(of: "_", with: " ").localizedStandardContains($0) }
        }
    }

    private var list: some View {
        VStack(spacing: 8) {
            EditorTextField(L10n.t("Search for a city"), text: $search, prompt: L10n.t("Search for a city"))
                .onSubmit {
                    guard !search.isEmpty, let city = found.first else { return }
                    choose(city.place)
                    isOpen = false
                }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if search.isEmpty {
                        ForEach(special) { choice in row(choice.title, choice.choose) }
                        if !special.isEmpty { Divider().padding(.vertical, 4) }
                    }
                    ForEach(found, id: \.place) { city in row(city.name) { choose(city.place) } }
                    if found.isEmpty, !cities.isEmpty {
                        Text(L10n.t("No city with this name. Choose a big city nearby, that is close enough."))
                            .starStackNote()
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(6)
                    }
                }
            }
        }
        .padding(12)
        #if os(iOS)
        .frame(idealWidth: 300, idealHeight: 340)
        #else
        .frame(width: 300, height: 340)
        #endif
        .task { cities = await Task.detached { SkyText.cities }.value }
        .onDisappear { search = "" }
    }

    private func row(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            isOpen = false
        } label: {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(SkyPlaceRowStyle())
    }
}

private struct SkyPlaceRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @State private var isUnder = false

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(configuration.isPressed ? 0.45 : isUnder ? 0.25 : 0)))
                .onHover { isUnder = $0 }
        }
    }
}
