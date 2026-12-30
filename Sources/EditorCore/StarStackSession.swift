import CoreGraphics
import Foundation
import Localization
import PhotoLibraryCore
import RawProcessingCore

/// Stacks the chosen photos of the night sky: it looks at them first, shows
/// every choice before anything is written, and goes on without its window.
@MainActor
public final class StarStackSession: ObservableObject, Identifiable {
    public struct Item: Identifiable, Sendable {
        public let photo: PhotoAsset
        public let url: URL
        /// Why it was left out at first.
        public fileprivate(set) var skipReason: StarStackPlan.SkipReason?
        /// The user cannot add a photo whose place in the sky is unknown.
        public fileprivate(set) var canBeStacked = true
        public var id: PhotoID { photo.id }
    }

    public enum Phase: Equatable, Sendable {
        case analysing(done: Int, total: Int)
        case failed(StarStackError)
        case ready
        case stacking
        case finished(StarStackOutcome)
    }

    /// One photo and the stack, both in the same size.
    public struct Pictures: Sendable {
        public fileprivate(set) var single: StarStackPicture?
        public fileprivate(set) var stacked: StarStackPicture?
    }

    public struct Progress: Equatable, Sendable {
        public enum Step: Sendable { case stars, background, lines, saving }
        public let step: Step
        /// The photo at work, from 1.
        public let photo: Int
        public let count: Int
        public let fraction: Double
    }

    private struct Choice: Equatable {
        var options: StarStackOptions
        var photos: Set<URL>
    }

    public nonisolated let id = UUID()
    @Published public private(set) var phase: Phase
    /// In the order they were taken.
    @Published public private(set) var items: [Item]
    /// The photos with a tick.
    @Published public private(set) var chosen: Set<URL> = []
    @Published public var product = StarStackOptions.Product.milkyWay { didSet { if product != oldValue { refresh() } } }
    @Published public var keepsGround = true { didSet { if keepsGround != oldValue { refresh() } } }
    @Published public var cleans = true { didSet { if cleans != oldValue { refresh() } } }
    /// Shows every pixel. The real stack is made for it, not only a small one.
    @Published public var showsFullSize = false { didSet { if showsFullSize != oldValue { refresh() } } }
    /// Small enough to follow every choice at once.
    @Published public private(set) var small = Pictures()
    @Published public private(set) var full = Pictures()
    /// How far the full size is.
    @Published public private(set) var progress: Progress?
    /// Cancel was pressed, and the photo in work has to end first.
    @Published public private(set) var isStopping = false
    /// What went wrong at the last try. The user can change something and try again.
    @Published public private(set) var problem: StarStackError?
    /// Why the file cannot go into `folder`.
    @Published public private(set) var folderProblem: StarStackError?
    @Published public private(set) var folder: URL
    /// What the user typed, `nil` for the suggested name.
    @Published public var typedName: String?
    public private(set) var tone: StarStackTone?
    /// Runs once, when the file is there.
    public var didFinish: (StarStackOutcome) -> Void = { _ in }

    private let stacker: StarStacker
    private let previewBytes: Int
    private var plan: StarStackPlan?
    private var looking: Task<Void, Never>?
    private var stacking: Task<Void, Never>?
    /// The stack of a choice, in work or done.
    private var running: (choice: Choice, task: Task<StarStackResult, any Error>)?
    /// Ends when the stacks that nobody wants any more have stopped.
    private var ending: Task<Void, Never>?
    private var folderCheck: Task<Void, Never>?
    private var fullSingleURL: URL?
    private var isClosed = false
    private var previewsAreSuspended = false

    /// - Parameters:
    ///   - photos: Photos of one folder and where their files are.
    ///   - previewBytes: Memory for the small pictures.
    public init(photos: [(photo: PhotoAsset, url: URL)], stacker: StarStacker = StarStacker(), previewBytes: Int = 300_000_000) {
        // A virtual copy is the same file again.
        var known: Set<URL> = []
        let items = photos.filter { !$0.photo.isVirtualCopy && known.insert($0.url).inserted }.map { Item(photo: $0.photo, url: $0.url) }
        self.items = items
        phase = .analysing(done: 0, total: items.count)
        folder = photos.first?.url.deletingLastPathComponent() ?? FileManager.default.temporaryDirectory
        self.stacker = stacker
        self.previewBytes = previewBytes
    }

    // MARK: - Looking at the photos

    /// Finds out which photos fit together. Cancelling the task stops it.
    public func analyse() async {
        guard case .analysing = phase, plan == nil, !isClosed else { return }
        do {
            let plan = try await stacker.plan(items.map(\.url), previewBytes: previewBytes) { [weak self] done, total in
                Task { @MainActor in self?.showAnalysis(done, total) }
            }
            guard !isClosed, !Task.isCancelled else { return }
            use(plan)
        } catch is CancellationError {
            return
        } catch {
            guard !isClosed else { return }
            phase = .failed(Self.known(error))
        }
    }

    private func showAnalysis(_ done: Int, _ total: Int) {
        guard !isClosed, case .analysing(let last, _) = phase, done > last else { return }
        phase = .analysing(done: done, total: total)
    }

    private func use(_ plan: StarStackPlan) {
        self.plan = plan
        let byURL = Dictionary(uniqueKeysWithValues: items.map { ($0.url, $0) })
        items = plan.frames.compactMap { frame in
            var item = byURL[frame.url]
            item?.skipReason = frame.skipReason
            item?.canBeStacked = frame.canBeStacked
            return item
        }
        chosen = Set(plan.frames.filter { $0.skipReason == nil }.map(\.url))
        tone = stacker.tone(of: plan)
        if let reference = plan.reference() { folder = reference.deletingLastPathComponent() }
        phase = .ready
        checkFolder()
        refresh()
    }

    public var findsGround: Bool { plan?.findsGround ?? true }
    public var fileByteCount: Int64 { plan?.fileByteCount ?? 0 }
    /// The photo that all others are aligned to.
    public var reference: URL? { plan?.reference(using: chosen) }

    /// A value that all chosen photos share.
    public func shared<Value: Equatable>(_ value: (RawMetadata) -> Value?) -> Value? {
        let values = (plan?.frames ?? []).filter { chosen.contains($0.url) }.map { $0.metadata.flatMap(value) }
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    // MARK: - Choices

    public func setChosen(_ isChosen: Bool, _ item: Item) {
        guard phase == .ready, item.canBeStacked, chosen.contains(item.url) != isChosen else { return }
        if isChosen { chosen.insert(item.url) } else { chosen.remove(item.url) }
        refresh()
    }

    public var hasEnoughPhotos: Bool { chosen.count >= StarStackPlan.minimumCount }

    public var suggestedName: String {
        let base = (reference ?? items.first?.url)?.deletingPathExtension().lastPathComponent ?? ""
        return base + (product == .trails ? L10n.t("-trails") : L10n.t("-stack"))
    }

    public var fileName: String { Self.usableName(typedName ?? suggestedName) }

    /// Without what a file name cannot have.
    nonisolated static func usableName(_ typed: String) -> String {
        var name = typed.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespaces)
        if name.lowercased().hasSuffix(".dng") { name = String(name.dropLast(4)) }
        // A name with a dot in front would hide the file.
        while let first = name.first, first == "." || first.isWhitespace { name.removeFirst() }
        return String(name.prefix(180)).trimmingCharacters(in: .whitespaces)
    }

    public func useFolder(_ folder: URL) {
        self.folder = folder
        problem = nil
        checkFolder()
        // The last problem may have stopped the picture at 100%.
        refresh()
    }

    /// Whether the file goes beside the photos.
    public var isBesidePhotos: Bool { reference?.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL }

    private func checkFolder() {
        guard let plan else { return }
        // Not the plan: its pictures must not wait for a slow drive.
        let folder = folder, stacker = stacker, needed = plan.fileByteCount
        folderCheck?.cancel()
        folderCheck = Task { [weak self] in
            // A drive that fell asleep must not hold up the window.
            let found: StarStackError? = await Task.detached {
                do { try stacker.check(folder, byteCount: needed); return nil } catch { return Self.known(error) }
            }.value
            // A late answer must not take the place of a newer one.
            guard let self, !self.isClosed, !Task.isCancelled else { return }
            folderProblem = found
        }
    }

    public var canStart: Bool { phase == .ready && hasEnoughPhotos && folderProblem == nil && !fileName.isEmpty }

    // MARK: - Pictures

    private var choice: Choice {
        // The ground of star trails never moves.
        let ground = product == .trails || !findsGround || keepsGround
        return Choice(options: StarStackOptions(product: product, keepsGround: ground, cleans: cleans), photos: chosen)
    }

    private func refresh() {
        guard phase == .ready, !previewsAreSuspended, let plan else { return }
        let choice = choice
        problem = nil
        if let running, running.choice != choice { forgetRunning() }
        looking?.cancel()
        #if os(iOS)
        let previous = looking
        looking = Task { [weak self] in
            await previous?.value
            await self?.look(plan, choice)
        }
        #else
        looking = Task { [weak self] in await self?.look(plan, choice) }
        #endif
    }

    private func look(_ plan: StarStackPlan, _ choice: Choice) async {
        guard !Task.isCancelled else { return }
        small.single = stacker.smallReference(plan, photos: choice.photos)
        let url = plan.reference(using: choice.photos)
        if fullSingleURL != url { full.single = nil }
        guard choice.photos.count >= StarStackPlan.minimumCount else {
            small.stacked = nil
            return
        }
        if let picture = try? await stacker.preview(plan, options: choice.options, photos: choice.photos), !Task.isCancelled {
            small.stacked = picture
        }
        guard showsFullSize, !Task.isCancelled else { return }
        do {
            if full.single == nil {
                let single = try await stacker.reference(plan, photos: choice.photos)
                try Task.checkCancellation()
                full.single = single
                fullSingleURL = url
            }
            let result = try await fullSize(plan, choice).value
            try Task.checkCancellation()
            full.stacked = result.picture
            progress = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            forgetRunning()
            problem = Self.known(error)
        }
    }

    /// What the window shows at 100% is also what goes into the file, so it is
    /// made only once.
    private func fullSize(_ plan: StarStackPlan, _ choice: Choice) -> Task<StarStackResult, any Error> {
        if let running, running.choice == choice { return running.task }
        forgetRunning()
        let task = Task { [stacker, ending, weak self] in
            // Two at a time would need twice the memory.
            await ending?.value
            try Task.checkCancellation()
            return try await stacker.render(plan, options: choice.options, photos: choice.photos) { done, total in
                Task { @MainActor in self?.showProgress(done, total, of: choice) }
            }
        }
        running = (choice, task)
        return task
    }

    /// The picture at 100% always belongs to the running choice.
    private func forgetRunning() {
        if let task = running?.task {
            task.cancel()
            // It waits for the ones before it on its own.
            ending = Task { _ = await task.result }
        }
        running = nil
        full.stacked = nil
        progress = nil
    }

    /// Releases pictures that can be made again after a memory warning.
    /// A stack being saved owns its render until it has finished or stopped.
    public func discardPreviews() {
        guard !isClosed else { return }
        previewsAreSuspended = true
        if phase == .ready {
            looking?.cancel()
            forgetRunning()
        }
        small = Pictures()
        full = Pictures()
        fullSingleURL = nil
    }

    /// Restores the current choice when the window can show pictures again.
    public func restorePreviews() {
        guard previewsAreSuspended, !isClosed else { return }
        previewsAreSuspended = false
        refresh()
    }

    public func checkFolderAgain() {
        guard phase == .ready, !isClosed else { return }
        checkFolder()
    }

    private func showProgress(_ done: Int, _ total: Int, of choice: Choice) {
        guard running?.choice == choice, full.stacked == nil else { return }
        let count = choice.photos.count, fraction = Double(done) / Double(max(1, total))
        guard fraction > progress?.fraction ?? 0 else { return }
        let step: Progress.Step = choice.options.product == .milkyWay ? .stars : done < count ? .background : .lines
        progress = Progress(step: step, photo: min(count, done - (step == .lines ? count : 0) + 1), count: count, fraction: fraction)
    }

    // MARK: - Stacking

    public func start() {
        guard canStart, let needed = plan?.fileByteCount else { return }
        phase = .stacking
        problem = nil
        looking?.cancel()
        let choice = choice, folder = folder, name = fileName
        #if os(iOS)
        let preview = looking
        #endif
        stacking = Task { [weak self, stacker] in
            do {
                try await Task.detached { try stacker.check(folder, byteCount: needed) }.value
                // The drive may have needed a while, and the work has a task of its own.
                try Task.checkCancellation()
                #if os(iOS)
                // Do not decode or render a second frame beside the preview.
                await preview?.value
                try Task.checkCancellation()
                #endif
                guard let plan = self?.plan, let task = self?.fullSize(plan, choice) else { return }
                let result = try await task.value
                try Task.checkCancellation()
                self?.showSaving(result.frameCount)
                let outcome = try await stacker.save(result, in: folder, name: name)
                self?.finish(outcome)
            } catch {
                self?.stopped(by: error)
            }
        }
    }

    private func showSaving(_ count: Int) { progress = Progress(step: .saving, photo: count, count: count, fraction: 1) }

    private func finish(_ outcome: StarStackOutcome) {
        // The file is there, also when the user pressed Cancel just now.
        release()
        isStopping = false
        phase = .finished(outcome)
        didFinish(outcome)
    }

    private func stopped(by error: any Error) {
        guard !isClosed else { return }
        isStopping = false
        progress = nil
        phase = .ready
        if error is CancellationError {
            // Otherwise the work would begin again for the picture.
            showsFullSize = false
            refresh()
        } else {
            // A finished picture is still good when only the folder was not.
            if full.stacked == nil { forgetRunning() }
            problem = Self.known(error)
            checkFolder()
        }
    }

    /// Goes back to the choices. No file stays behind.
    public func stop() {
        guard phase == .stacking else { return }
        isStopping = true
        stacking?.cancel()
        // The bar stays where it is until the photo in work has ended.
        let shown = progress
        forgetRunning()
        progress = shown
    }

    public func waitForStacking() async { await stacking?.value }

    /// Ends everything and gives the memory back.
    public func close() {
        isClosed = true
        stacking?.cancel()
        release()
    }

    /// Also waits until nothing is written any more.
    public func closeAndWait() async {
        close()
        await stacking?.value
        #if os(iOS)
        await looking?.value
        await ending?.value
        await folderCheck?.value
        #endif
    }

    private func release() {
        looking?.cancel()
        folderCheck?.cancel()
        forgetRunning()
        small = Pictures()
        full = Pictures()
        plan = nil
    }

    private nonisolated static func known(_ error: any Error) -> StarStackError {
        error as? StarStackError ?? .writeFailed
    }

    /// Ends when nothing is left to do.
    func waitUntilIdle() async {
        await looking?.value
        await stacking?.value
        await looking?.value
        await folderCheck?.value
    }
}
