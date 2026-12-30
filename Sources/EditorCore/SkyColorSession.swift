import CoreGraphics
import Foundation
import Localization
import RawProcessingCore
import simd

/// Takes the colours of a stack of the night sky from its stars, compares it
/// with the map of the stars, and makes a new file with a clean sky. The stack
/// itself is only read.
@MainActor
public final class SkyColorSession: ObservableObject, Identifiable {
    public enum Problem: Error, Equatable, Sendable {
        /// Star trails have no stars any more that could be recognised.
        case trails
        case alreadyClean
        /// A photo, or a file that something else has made.
        case notAStack
        case file(StarStackError)
    }

    public enum Phase: Equatable, Sendable {
        case reading
        case failed(Problem)
        case ready
        case saving
        case finished(URL)
    }

    /// Where the clock of the camera was set to.
    public enum CameraZone: Hashable, Sendable {
        /// The camera wrote it down, in seconds ahead of GMT.
        case written(Int)
        /// Like "Asia/Taipei".
        case zone(String)

        public var timeZone: TimeZone? {
            switch self {
            case .written(let seconds): return TimeZone(secondsFromGMT: seconds)
            case .zone(let name): return TimeZone(identifier: name)
            }
        }
    }

    public enum Place: Hashable, Sendable {
        case unknown
        case city(SkyPlace)
        /// `latitude` and `longitude` say where.
        case coordinates
    }

    /// What the user chose for the last stack. The next one is often from the
    /// same night.
    public struct Journey: Equatable, Sendable {
        public var zone: CameraZone
        public var place: Place
        public var latitude: String
        public var longitude: String
    }

    /// Whether the bright middle of the Milky Way can be seen.
    public enum MilkyWayCenter: Equatable, Sendable {
        case neverHere
        /// Below the horizon at the time of the photo.
        case notNow
        case up(degrees: Int)
    }

    /// How the user likes the sky. The next stack starts with it.
    public struct Taste: Codable, Equatable, Sendable {
        public static let storageKey = "skyTaste"
        public let version: SkyVersion
        public let skyLight: Double?
        public let faintStars: Double
        public let starLight: Double

        public init(_ version: SkyVersion = .ultimate, skyLight: Double? = nil, faintStars: Double? = nil, starLight: Double? = nil) {
            self.version = version
            func usable(_ value: Double?, _ usual: Double, _ least: Double) -> Double {
                guard let value, value.isFinite else { return usual }
                return min(1, max(least, value))
            }
            self.skyLight = skyLight.map { usable($0, version.skyLight, 0) }
            self.faintStars = usable(faintStars, version.faintStars, 0)
            self.starLight = usable(starLight, version.starLight, SkyColorSession.dimmestStars)
        }

        /// What was stored may be older or damaged.
        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                try values.decode(SkyVersion.self, forKey: .version), skyLight: try values.decodeIfPresent(Double.self, forKey: .skyLight),
                faintStars: try values.decodeIfPresent(Double.self, forKey: .faintStars),
                starLight: try values.decodeIfPresent(Double.self, forKey: .starLight)
            )
        }
    }

    /// Everything that changes the pixels or how they look.
    private struct Choice: Equatable {
        var version: SkyVersion
        var calibrates: Bool
        var skyLight: Double
        var faintStars: Double
        var starLight: Double
        var white: StarWhite?

        var options: CleanSkyOptions {
            CleanSkyOptions(
                faintStars: faintStars, starLight: starLight, skyLight: skyLight, white: calibrates ? white?.factors ?? SIMD3(1, 1, 1) : SIMD3(1, 1, 1)
            )
        }
    }

    /// Below this the stars would be gone.
    public nonisolated static let dimmestStars = 0.1

    public nonisolated let id = UUID()
    public let url: URL
    @Published public private(set) var phase = Phase.reading

    // What the photo says.
    @Published public private(set) var notes = SkyNotes()
    /// `nil` when nobody could tell which stars these are.
    @Published public private(set) var sky: RecognizedSky?
    @Published public private(set) var white: StarWhite?
    @Published public private(set) var chart: SkyChart?

    // What the user says about time and place.
    @Published public var zone: CameraZone { didSet { if zone != oldValue { timeChanged() } } }
    @Published public var place = Place.unknown { didSet { if place != oldValue { timeChanged() } } }
    @Published public var latitude = "" { didSet { if latitude != oldValue { timeChanged() } } }
    @Published public var longitude = "" { didSet { if longitude != oldValue { timeChanged() } } }
    /// In the hour that repeats when daylight saving ends.
    @Published public var usesSecondMoment = false { didSet { if usesSecondMoment != oldValue { timeChanged() } } }

    // What the user says about the picture.
    @Published public var calibrates = true { didSet { if calibrates != oldValue { refresh() } } }
    /// Choosing one sets the three values below, and each can be changed after that.
    @Published public var version: SkyVersion {
        didSet {
            guard version != oldValue else { return }
            together { (skyLight, faintStars, starLight) = (version.skyLight, version.faintStars, version.starLight) }
        }
    }
    @Published public var skyLight: Double { didSet { if skyLight != oldValue { refresh() } } }
    @Published public var faintStars: Double { didSet { if faintStars != oldValue { refresh() } } }
    @Published public var starLight: Double { didSet { if starLight != oldValue { refresh() } } }
    @Published public var typedName: String? { didSet { if typedName != oldValue, made?.choice == choice { problem = nil } } }

    // The picture.
    @Published public private(set) var before: CGImage?
    @Published public private(set) var after: CGImage?
    /// Whether `after` does not show the choices yet.
    @Published public private(set) var isWorking = false
    @Published public private(set) var foundClearSky = true
    @Published public private(set) var hasAurora = false
    @Published public private(set) var problem: StarStackError?
    @Published public private(set) var folderProblem: StarStackError?
    /// The settings that the new file starts with. Runs once, when it is there.
    public var didFinish: (URL, PhotoAdjustments) -> Void = { _, _ in }

    private let cleaner: CleanSky
    private let renderer: any PreviewRendering
    /// Whether the stack was edited. The new file starts without those edits.
    public var hasEdits = false
    private let recognizer: SkyRecognizer
    private let names: SkyNames
    private let pause: Duration
    /// The pictures of the window are made from real files, so that the saved
    /// file is what the user saw.
    let workFolder: URL
    private var stars: NightSkyPhoto?
    private var made: (choice: Choice, outcome: CleanSkyOutcome)?
    private var opening: Task<Void, Never>?
    private var working: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    private var folderCheck: Task<Void, Never>?
    private var isClosed = false
    private var changesTogether = false
    private var previewsAreSuspended = false

    /// - Parameters:
    ///   - taste: What the user liked last time.
    ///   - pause: How long to wait while a slider still moves.
    public init(
        url: URL, renderer: any PreviewRendering, taste: Taste = Taste(), journey: Journey? = nil,
        cleaner: CleanSky = CleanSky(), recognizer: SkyRecognizer = SkyRecognizer(), pause: Duration = .milliseconds(300)
    ) {
        self.url = url
        self.renderer = renderer
        self.cleaner = cleaner
        self.recognizer = recognizer
        self.pause = pause
        (version, skyLight, faintStars, starLight) = (taste.version, taste.skyLight ?? taste.version.skyLight, taste.faintStars, taste.starLight)
        names = SkyNames(language: L10n.languageCode)
        workFolder = Self.workFolders.appendingPathComponent(UUID().uuidString)
        zone = journey?.zone ?? .zone(TimeZone.current.identifier)
        if let journey { (place, latitude, longitude) = (journey.place, journey.latitude, journey.longitude) }
    }

    public var journey: Journey { Journey(zone: zone, place: place, latitude: latitude, longitude: longitude) }

    /// Every star with all of its light.
    public var showsAllStars: Bool { faintStars == 1 && starLight == 1 }

    public func bringBackAllStars() { together { (faintStars, starLight) = (1, 1) } }

    /// Several changes that are one choice of the user.
    private func together(_ change: () -> Void) {
        changesTogether = true
        change()
        changesTogether = false
        refresh()
    }

    public var taste: Taste { Taste(version, faintStars: faintStars, starLight: starLight) }

    public var tasteIncludingSkyLight: Taste { Taste(version, skyLight: skyLight, faintStars: faintStars, starLight: starLight) }

    // MARK: - Reading

    private struct Reading: Sendable {
        let stars: NightSkyPhoto
        let notes: SkyNotes
        let sky: RecognizedSky?
        let white: StarWhite?
    }

    /// Reads the stack and recognises its stars. Cancelling the task stops it.
    public func open() async {
        guard phase == .reading, opening == nil, !isClosed else { return }
        let task = Task { await read() }
        opening = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        // It was stopped, so it can begin again.
        if phase == .reading { opening = nil }
    }

    private func read() async {
        let url = url, recognizer = recognizer, workFolder = workFolder
        do {
            let reading = try await runOffActor(priority: .userInitiated) {
                Self.removeOldWorkFolders()
                switch StackKind(url) {
                case .trails: throw Problem.trails
                case .clean: throw Problem.alreadyClean
                // Reading it finds out whether it is a photo or damaged.
                case .stars, nil: break
                }
                let stars = try NightSkyPhoto(url), notes = SkyNotes(url)
                try Task.checkCancellation()
                let sky = stars.recognize(notes, with: recognizer)
                try Task.checkCancellation()
                try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
                return Reading(stars: stars, notes: notes, sky: sky, white: stars.white(sky, catalog: recognizer.catalog))
            }
            guard !isClosed, !Task.isCancelled else { return }
            use(reading)
        } catch {
            guard !isClosed, !Task.isCancelled else { return }
            phase = .failed(error is CleanSkyError ? .notAStack : error as? Problem ?? .file(Self.known(error)))
        }
    }

    private func use(_ reading: Reading) {
        (stars, notes) = (reading.stars, reading.notes)
        // What the camera wrote down is better than what fitted another photo.
        if let offset = notes.offset { zone = .written(offset) } else if case .written = zone { zone = .zone(TimeZone.current.identifier) }
        if let known = notes.place {
            place = .coordinates
            latitude = Self.degrees(known.x)
            longitude = Self.degrees(known.y)
        }
        phase = .ready
        use(reading.sky, reading.white)
        checkFolder()
        if sky == nil { timeChanged() }
    }

    private func use(_ sky: RecognizedSky?, _ white: StarWhite?) {
        self.sky = sky
        self.white = white
        chart = sky.map { SkyChart($0.view, names: names, catalog: recognizer.catalog) }
        refresh()
    }

    /// With digits that `number` reads, in every language.
    private static func degrees(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...4)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) }

    /// What the user typed, also with a comma. `nil` when it is no place on Earth.
    public var coordinates: SIMD2<Double>? {
        guard let latitude = Self.number(latitude), let longitude = Self.number(longitude), abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        return SIMD2(latitude, longitude)
    }

    private static func number(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        return Double(text).flatMap { $0.isFinite ? $0 : nil }
    }

    // MARK: - Time and place

    /// Latitude and longitude in degrees.
    public var whereabouts: SIMD2<Double>? {
        switch place {
        case .unknown: return nil
        case .city(let city): return SIMD2(city.latitude, city.longitude)
        case .coordinates: return coordinates
        }
    }

    /// The moments that the clock of the camera could mean: two in the hour
    /// that repeats, none in the one that is left out.
    public var moments: [Date] {
        guard let time = notes.time, let zone = zone.timeZone else { return [] }
        return time.moments(in: zone)
    }

    public var moment: Date? { usesSecondMoment && moments.count > 1 ? moments[1] : moments.first }

    /// The city whose clock the place goes by. Beside a border that may be the
    /// wrong one, so it is shown with the time.
    public var clockCity: SkyPlace? {
        if case .city(let city) = place { return city }
        return whereabouts.flatMap { SkyPlace.nearest(latitude: $0.x, longitude: $0.y) }
    }

    private var clock: SkyClock? {
        guard let moment, let whereabouts else { return nil }
        return SkyClock(date: moment, latitude: whereabouts.x, longitude: whereabouts.y)
    }

    /// How far the horizon would slope, in degrees, if time and place were
    /// right. `nil` when it slopes no more than in many photos.
    public var strangeSlope: Int? {
        guard let clock, let sky, let slope = clock.slope(of: sky.view), abs(slope) > 12 else { return nil }
        return Int(abs(slope).rounded())
    }

    /// The photo shows stars that were below the horizon.
    public var isBelowHorizon: Bool {
        guard let clock, let sky else { return false }
        return clock.height(of: sky.view.middle) < -5
    }

    public var milkyWayCenter: MilkyWayCenter? {
        guard let clock else { return nil }
        // The haze at the horizon hides it below about five degrees.
        guard clock.highestCenterOfMilkyWay > 5 else { return .neverHere }
        let height = clock.height(of: MilkyWay.center)
        return height > 5 ? .up(degrees: Int(height.rounded())) : .notNow
    }

    /// With time and place there are fewer stars to choose from, so a sky that
    /// was not recognised gets another try.
    private func timeChanged() {
        if moments.count < 2, usesSecondMoment { usesSecondMoment = false }
        looking?.cancel()
        guard phase == .ready, sky == nil, let stars, let zenith = clock?.zenith else { return }
        let notes = notes, recognizer = recognizer
        looking = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            let found = try? await runOffActor(priority: .userInitiated) { () -> (RecognizedSky, StarWhite?)? in
                stars.recognize(notes, zenith: zenith, with: recognizer).map { ($0, stars.white($0, catalog: recognizer.catalog)) }
            }
            guard let self, !Task.isCancelled, !self.isClosed, self.phase == .ready, let found else { return }
            self.use(found.0, found.1)
        }
    }

    // MARK: - The picture

    private var choice: Choice {
        Choice(version: version, calibrates: calibrates, skyLight: skyLight, faintStars: faintStars, starLight: starLight, white: white)
    }

    /// What the new file starts with.
    private static func adjustments(_ choice: Choice, _ outcome: CleanSkyOutcome) -> PhotoAdjustments {
        choice.version.adjustments(outcome.adjustments, hasAurora: outcome.hasAurora)
    }

    private func refresh() {
        guard phase == .ready, !isClosed, !changesTogether else { return }
        working?.cancel()
        problem = nil
        guard !previewsAreSuspended else { return }
        guard made?.choice != choice else {
            isWorking = false
            if before == nil || after == nil { restorePictures() }
            return
        }
        isWorking = true
        let choice = choice, last = working, isFirst = made == nil
        working = Task { [weak self, pause] in
            // Two at a time would need twice the memory.
            await last?.value
            if !isFirst { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            await self?.make(choice)
        }
    }

    private func make(_ choice: Choice) async {
        do {
            let outcome = try await cleaner.clean(url, options: choice.options, in: workFolder, name: "sky")
            guard !isClosed, !Task.isCancelled else { return Self.remove(outcome.url) }
            do {
                let picture = previewsAreSuspended ? nil : try await render(outcome.url, Self.adjustments(choice, outcome))
                if before == nil, !previewsAreSuspended {
                    let original = try await render(url, outcome.stackAdjustments)
                    if !previewsAreSuspended, !Task.isCancelled { before = original }
                }
                try Task.checkCancellation()
                let old = made?.outcome.url
                made = (choice, outcome)
                (after, foundClearSky, hasAurora, isWorking) = (previewsAreSuspended ? nil : picture, outcome.foundClearSky, outcome.hasAurora, false)
                old.map(Self.remove)
            } catch {
                Self.remove(outcome.url)
                throw error
            }
        } catch {
            guard !isClosed, !Task.isCancelled, !(error is CancellationError) else { return }
            isWorking = false
            problem = Self.known(error)
        }
    }

    /// The prepared DNG stays available for saving, even without display images.
    public func discardPreviews() {
        guard !isClosed else { return }
        previewsAreSuspended = true
        if phase == .ready { working?.cancel() }
        (before, after) = (nil, nil)
        isWorking = false
    }

    public func restorePreviews() {
        guard previewsAreSuspended, !isClosed else { return }
        previewsAreSuspended = false
        refresh()
    }

    private func restorePictures() {
        guard let made else { return }
        let previous = working
        isWorking = true
        working = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            do {
                let original = try await render(url, made.outcome.stackAdjustments)
                try Task.checkCancellation()
                let picture = try await render(made.outcome.url, Self.adjustments(made.choice, made.outcome))
                guard !Task.isCancelled, !previewsAreSuspended, !isClosed else { return }
                (before, after) = (original, picture)
                isWorking = false
            } catch {
                guard !Task.isCancelled, !isClosed else { return }
                isWorking = false
                problem = Self.known(error)
            }
        }
    }

    private func render(_ url: URL, _ adjustments: PhotoAdjustments) async throws -> CGImage {
        try await renderer.renderEdited(subject: PreviewSubject(UUID()), url: url, adjustments: adjustments, targetPixelDimension: 1600).cgImage
    }

    // MARK: - Saving

    public var suggestedName: String {
        var name = url.deletingPathExtension().lastPathComponent
        // "A-stack" becomes "A-sky" and not "A-stack-sky".
        for ending in [L10n.t("-stack"), "-stack"] where name.hasSuffix(ending) && name.count > ending.count {
            name = String(name.dropLast(ending.count))
            break
        }
        return name + L10n.t("-sky")
    }

    public var fileName: String { StarStackSession.usableName(typedName ?? suggestedName) }

    /// After the user was somewhere else, maybe to make room.
    public func checkFolderAgain() {
        guard phase == .ready, !isClosed else { return }
        switch problem {
        case .folderUnavailable, .folderNotWritable, .notEnoughSpace:
            // The check says it again when it is still so. A picture that could
            // not be made gets another try.
            if made?.choice == choice { problem = nil } else { refresh() }
        default: break
        }
        checkFolder()
    }

    private func checkFolder() {
        let folder = url.deletingLastPathComponent(), cleaner = cleaner, url = url
        folderCheck?.cancel()
        folderCheck = Task { [weak self] in
            // A drive that fell asleep must not hold up the window.
            let found: StarStackError? = await Task.detached {
                do { try cleaner.check(folder, for: url); return nil } catch { return Self.known(error) }
            }.value
            // A late answer must not take the place of a newer one.
            guard let self, !self.isClosed, !Task.isCancelled else { return }
            self.folderProblem = found
        }
    }

    /// After a problem with the new file the picture is still there, so the
    /// user can try again.
    public var canSave: Bool {
        phase == .ready && !isClosed && folderProblem == nil && !fileName.isEmpty
            && (problem == nil || made?.choice == choice) && (!previewsAreSuspended || made?.choice == choice)
    }

    /// Waits for the picture of the last choice, then puts it beside the stack.
    public func save() {
        guard canSave else { return }
        phase = .saving
        problem = nil
        let choice = choice, folder = url.deletingLastPathComponent(), name = fileName, working = working, last = saving
        saving = Task { [weak self, cleaner] in
            // One that was stopped may still be at work.
            await last?.value
            await working?.value
            guard let self, !Task.isCancelled else { return }
            do {
                guard let made = self.made, made.choice == choice else {
                    if let problem = self.problem { throw problem }
                    throw CancellationError()
                }
                let url = try await cleaner.copy(made.outcome, to: folder, name: name)
                // Stopped in the last moment.
                guard !Task.isCancelled else { return await Task.detached { Self.remove(url) }.value }
                self.finish(url, Self.adjustments(choice, made.outcome))
            } catch {
                guard !Task.isCancelled else { return }
                self.stopped(by: error)
            }
        }
    }

    private func finish(_ url: URL, _ adjustments: PhotoAdjustments) {
        phase = .finished(url)
        didFinish(url, adjustments)
        close()
    }

    private func stopped(by error: any Error) {
        phase = .ready
        if error is CancellationError { refresh() } else { problem = Self.known(error) }
        checkFolder()
    }

    /// Goes back to the choices. No file stays behind.
    public func stopSaving() {
        guard phase == .saving, !isClosed else { return }
        saving?.cancel()
        phase = .ready
        if made?.choice != choice { refresh() }
    }

    public func waitForSaving() async { await saving?.value }

    /// Ends everything and gives memory and disk back.
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        for task in [opening, looking, working, saving, folderCheck] { task?.cancel() }
        stars = nil
        let opening = opening, working = working, saving = saving, folder = workFolder
        closing = Task {
            await opening?.value
            await working?.value
            // Its end calls this function, so it must not be waited for then.
            if case .finished = self.phase {} else { await saving?.value }
            await Task.detached { Self.remove(folder) }.value
        }
    }

    private var closing: Task<Void, Never>?

    /// Also waits until nothing is written any more.
    public func closeAndWait() async {
        close()
        await closing?.value
        #if os(iOS)
        await looking?.value
        await folderCheck?.value
        #endif
    }

    // MARK: - Files in between

    private nonisolated static var workFolders: URL { FileManager.default.temporaryDirectory.appendingPathComponent("LumaHarbor-sky") }

    /// A crash leaves up to 200 MB behind. Another copy of the app may be at
    /// work, so new ones stay.
    private nonisolated static func removeOldWorkFolders() {
        let files = FileManager.default
        let found = (try? files.contentsOfDirectory(at: workFolders, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in found {
            let date = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, date.timeIntervalSinceNow < -86400 { remove(folder) }
        }
    }

    private nonisolated static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    private nonisolated static func known(_ error: any Error) -> StarStackError { error as? StarStackError ?? .writeFailed }

    /// Ends when nothing is left to do.
    func waitUntilIdle() async {
        await looking?.value
        await working?.value
        await saving?.value
        await closing?.value
    }
}
