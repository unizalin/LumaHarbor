import Foundation

public struct StarStackOptions: Equatable, Sendable {
    public enum Product: Equatable, Sendable {
        /// Stars are points and the noise is low.
        case milkyWay
        /// The way of the stars is one line.
        case trails
    }

    public var product: Product
    /// The ground stays sharp instead of following the stars.
    public var keepsGround: Bool
    /// Leaves out satellites, planes and hot pixels.
    public var cleans: Bool

    public init(product: Product = .milkyWay, keepsGround: Bool = true, cleans: Bool = true) {
        self.product = product
        self.keepsGround = keepsGround
        self.cleans = cleans
    }
}

public struct StarStackOutcome: Equatable, Sendable {
    public let url: URL
    public let frameCount: Int
}

/// A finished stack that is not in a file yet.
public final class StarStackResult: Sendable {
    public let picture: StarStackPicture
    public let frameCount: Int
    let origin: LinearDNG.Origin

    init(_ image: StackImage, origin: LinearDNG.Origin, frameCount: Int) {
        picture = StarStackPicture(image)
        self.origin = origin
        self.frameCount = frameCount
    }
}

/// Makes one photo out of a series of the night sky. The photos themselves are
/// only read. Memory does not grow with their number.
public struct StarStacker: Sendable {
    /// Done and all steps.
    public typealias Progress = @Sendable (Int, Int) -> Void

    private let reader: any StackFrameReading
    private let freeBytes: @Sendable (URL) -> Int64?

    public init() { self.init(reader: RawStackFrameReader()) }

    package init(reader: any StackFrameReading, freeBytes: @escaping @Sendable (URL) -> Int64? = Self.freeBytes) {
        self.reader = reader
        self.freeBytes = freeBytes
    }

    /// - Parameter previewBytes: Memory for `preview`, 0 when nobody looks.
    public func plan(_ urls: [URL], previewBytes: Int = 0, progress: @escaping Progress = { _, _ in }) async throws -> StarStackPlan {
        let reader = self.reader
        return try await runOffActor(priority: .userInitiated) {
            try await StarStackPlanner(reader: reader, smallBytes: previewBytes).plan(urls, progress: progress)
        }
    }

    // MARK: - Looking at it

    /// A small version of the result, made from what the analysis kept.
    public func preview(_ plan: StarStackPlan, options: StarStackOptions, photos: Set<URL>? = nil) async throws -> StarStackPicture? {
        guard let small = plan.small, let plan = plan.shrunk else { return nil }
        let frames = try enough(plan.frames(using: photos))
        return try await runOffActor(priority: .userInitiated) {
            let job = StarStackJob(plan: plan, frames: frames, options: options, progress: { _, _ in }) { url in
                guard let image = small.images[url] else { throw StarStackError.unreadable(path: url.path) }
                // The trails take the hot pixels out of what they get.
                return image.copy()
            }
            return StarStackPicture(try job.run())
        }
    }

    /// One tone for all pictures of this plan.
    public func tone(of plan: StarStackPlan) -> StarStackTone? {
        smallReference(plan).map { StarStackTone(reference: $0.image) }
    }

    /// The photo that the others are aligned to, as small as the preview.
    public func smallReference(_ plan: StarStackPlan, photos: Set<URL>? = nil) -> StarStackPicture? {
        plan.reference(using: photos).flatMap { plan.small?.images[$0] }.map(StarStackPicture.init)
    }

    /// The same photo at its full size.
    public func reference(_ plan: StarStackPlan, photos: Set<URL>? = nil) async throws -> StarStackPicture {
        guard let url = plan.reference(using: photos) else { throw StarStackError.tooFewPhotos(usable: 0) }
        let reader = self.reader
        return try await runOffActor(priority: .userInitiated) {
            StarStackPicture(try StarStackJob.read(url) { try reader.frame(at: $0, halfSize: false) }.cropped(width: plan.width, height: plan.height))
        }
    }

    // MARK: - Stacking

    /// - Parameters:
    ///   - photos: What the user chose, `nil` for all good ones.
    ///   - name: File name without extension. A number follows if it is taken.
    public func stack(
        _ plan: StarStackPlan, options: StarStackOptions, photos: Set<URL>? = nil,
        in folder: URL, name: String, progress: @escaping Progress = { _, _ in }
    ) async throws -> StarStackOutcome {
        try enough(plan.frames(using: photos))
        try check(folder, for: plan)
        return try await save(try await render(plan, options: options, photos: photos, progress: progress), in: folder, name: name)
    }

    /// The full size, without writing anything.
    public func render(
        _ plan: StarStackPlan, options: StarStackOptions, photos: Set<URL>? = nil, progress: @escaping Progress = { _, _ in }
    ) async throws -> StarStackResult {
        let frames = try enough(plan.frames(using: photos)), reader = self.reader
        return try await runOffActor(priority: .userInitiated) {
            let origin = try StarStackJob.read(frames[plan.middle(of: frames)].url) { try reader.origin(of: $0) }
            let job = StarStackJob(plan: plan, frames: frames, options: options, progress: progress) { url in
                let image = try reader.frame(at: url, halfSize: false)
                // An odd size loses its last row or column when it is halved.
                guard abs(image.width - plan.width) <= 1, abs(image.height - plan.height) <= 1 else {
                    throw StarStackError.unreadable(path: url.path)
                }
                return image.cropped(width: plan.width, height: plan.height)
            }
            return StarStackResult(try job.run(), origin: origin, frameCount: frames.count)
        }
    }

    public func save(_ result: StarStackResult, in folder: URL, name: String) async throws -> StarStackOutcome {
        try await runOffActor(priority: .userInitiated) {
            let url = try save(result.picture.image, result.origin, result.frameCount, folder, name)
            return StarStackOutcome(url: url, frameCount: result.frameCount)
        }
    }

    @discardableResult
    private func enough(_ frames: [StarStackPlan.Frame]) throws -> [StarStackPlan.Frame] {
        guard frames.count >= StarStackPlan.minimumCount else { throw StarStackError.tooFewPhotos(usable: frames.count) }
        return frames
    }

    /// Whether the file can be written there, before the work starts.
    public func check(_ folder: URL, for plan: StarStackPlan) throws { try checkFolder(folder, needed: plan.fileByteCount) }

    // MARK: - Files

    private func checkFolder(_ folder: URL, needed: Int64) throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw StarStackError.folderUnavailable(path: folder.path)
        }
        guard FileManager.default.isWritableFile(atPath: folder.path) else { throw StarStackError.folderNotWritable(path: folder.path) }
        // Some room stays free for the rest of the computer.
        let wanted = needed + 200_000_000
        if let free = freeBytes(folder), free < wanted { throw StarStackError.notEnoughSpace(neededBytes: wanted) }
    }

    @Sendable package static func freeBytes(_ folder: URL) -> Int64? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, free > 0 { return free }
        // Network and memory cards only answer the simple question.
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// Writes a hidden file and renames it at the end, so that nothing half
    /// finished stays behind.
    private func save(_ image: StackImage, _ origin: LinearDNG.Origin, _ count: Int, _ folder: URL, _ name: String) throws -> URL {
        let files = FileManager.default
        let hidden = folder.appendingPathComponent(".lumaharbor-stack-\(UUID().uuidString).tmp")
        do {
            try LinearDNG.write(image, origin: origin, frameCount: count, to: hidden) { Task.isCancelled }
            var taken: Set<URL> = []
            while let target = UniqueFilenameResolver.resolve(baseName: name, fileExtension: "dng", in: folder, exists: {
                taken.contains($0) || files.fileExists(atPath: $0.path)
            }) {
                try Task.checkCancellation()
                do {
                    try files.moveItem(at: hidden, to: target)
                    return target
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    taken.insert(target)
                }
            }
            throw StarStackError.noFreeName
        } catch {
            try? files.removeItem(at: hidden)
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace || (error as NSError).code == Int(ENOSPC) {
                throw StarStackError.notEnoughSpace(neededBytes: Int64(LinearDNG.byteCount(width: image.width, height: image.height)))
            }
            throw error
        }
    }
}

/// One run over the frames.
private struct StarStackJob {
    let plan: StarStackPlan
    let frames: [StarStackPlan.Frame]
    let options: StarStackOptions
    let progress: StarStacker.Progress
    /// A photo in the size of the plan.
    let load: (URL) throws -> StackImage

    private var isTrails: Bool { options.product == .trails }
    private var steps: Int { frames.count * (isTrails ? 2 : 1) + 1 }

    func run() throws -> StackImage {
        let middle = plan.middle(of: frames)
        let toMiddle = frames[middle].transform!.inverse
        let transforms = frames.map { $0.transform!.followed(by: toMiddle) }
        let image = isTrails ? try trails(transforms) : try milkyWay(transforms, middle)
        try Task.checkCancellation()
        return image
    }

    private func milkyWay(_ transforms: [StackTransform], _ middle: Int) throws -> StackImage {
        let sky = options.keepsGround ? plan.sky : nil
        let stack = StackAccumulator(width: plan.width, height: plan.height, cleans: options.cleans, sky: sky)
        // The reference comes first, because the others take their light from it.
        var light: StackSkyLight?
        for (done, index) in ([middle] + frames.indices.filter { $0 != middle }).enumerated() {
            let image = try load(index)
            if index == middle {
                light = plan.sky.map { StackSkyLight(reference: image, sky: $0) }
                stack.add(image, grid: nil)
            } else {
                let grid = grid(transforms[index].inverse)
                stack.add(image, grid: grid, light: light?.difference(to: image, grid: grid))
            }
            progress(done + 1, steps)
        }
        let result = stack.result()
        if options.cleans, sky != nil { StackHotPixels.repair(result, exceptSky: sky) }
        return result
    }

    private func trails(_ transforms: [StackTransform]) throws -> StackImage {
        let (result, hotPixels) = try still()
        let trails = StarTrails(width: plan.width, height: plan.height, sky: plan.sky)
        // From the sky of one frame to the same sky in another one.
        func way(_ from: Int, _ to: Int) -> StackTransform { transforms[from].followed(by: transforms[to].inverse) }
        var window: [Int: StackImage] = [:]
        for index in frames.indices {
            let near = index == 0 ? [1, 2] : index == frames.count - 1 ? [index - 1, index - 2] : [index - 1, index + 1]
            // Never more than three at a time.
            window = window.filter { $0.key == index || near.contains($0.key) }
            for other in [index] + near where window[other] == nil {
                let image = try load(other)
                // Otherwise every frame draws a short line from them.
                StackHotPixels.subtract(hotPixels, from: image)
                window[other] = image
            }
            let next = index + 1 < frames.count ? way(index + 1, index) : nil
            trails.add(window[index]!, neighbors: options.cleans ? near.map { (window[$0]!, grid(way(index, $0))) } : [], next: next)
            progress(frames.count + index + 1, steps)
        }
        trails.draw(on: result)
        return result
    }

    /// The mean without moving anything, and the light of its hot pixels.
    private func still() throws -> (StackImage, hotPixels: [Int: SIMD4<Float>]) {
        let mean = StackAccumulator(width: plan.width, height: plan.height, cleans: options.cleans)
        for index in frames.indices {
            mean.add(try load(index), grid: nil)
            progress(index + 1, steps)
        }
        let result = mean.result()
        return (result, options.cleans ? StackHotPixels.repair(result, exceptSky: nil) : [:])
    }

    private func load(_ index: Int) throws -> StackImage { try Self.read(frames[index].url, load) }

    static func read<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        try Task.checkCancellation()
        do { return try body(url) } catch is CancellationError { throw CancellationError() } catch {
            throw StarStackError.unreadable(path: url.path)
        }
    }

    private func grid(_ transform: StackTransform) -> StackWarpGrid { StackWarpGrid(transform, width: plan.width, height: plan.height) }
}
