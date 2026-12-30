import Darwin
import Foundation

public struct CleanSkyOptions: Equatable, Sendable {
    /// How much of the faint stars stays, from 0 to 1. Without them the clouds
    /// of the Milky Way are calm. At 1 no star is quieter than the others.
    public var faintStars: Double
    /// How much of their light all stars keep, from 0 to 1. The clouds, the sky
    /// and an aurora stay as they are.
    public var starLight: Double
    /// How much of the light that the air adds is taken away, from 0 to 1.
    public var skyLight: Double
    /// What a white star needs to become white.
    public var white: SIMD3<Float>

    public init(faintStars: Double = 0.5, starLight: Double = 1, skyLight: Double = 1, white: SIMD3<Float> = SIMD3(1, 1, 1)) {
        self.faintStars = min(1, max(0, faintStars))
        self.starLight = min(1, max(0, starLight))
        self.skyLight = min(1, max(0, skyLight))
        self.white = white.replacing(with: 1, where: .!(white .>= 0.001 .& white .<= 1000))
    }

    /// The same without values that make no sense.
    var usable: CleanSkyOptions { CleanSkyOptions(faintStars: faintStars, starLight: starLight, skyLight: skyLight, white: white) }
}

public struct CleanSkyOutcome: Equatable, Sendable {
    public let url: URL
    /// The new file is dark like every linear picture. With these settings it
    /// looks finished, and the user can change all of them.
    public let adjustments: PhotoAdjustments
    /// The same for the stack that it was made from, to compare the two.
    public let stackAdjustments: PhotoAdjustments
    /// `false` when aurora, ground or clouds are nearly everywhere. Then only
    /// a little of the light of the air could be told apart.
    public let foundClearSky: Bool
    /// Strong colours would turn an aurora into a neon light, so a version of
    /// the look goes easy on them.
    public let hasAurora: Bool
}

public enum CleanSkyError: Error, Equatable, Sendable {
    /// A single photo, star trails, or a sky that is clean already.
    case notAStackOfStars(path: String)
}

/// Takes the light of the air, the noise and the coloured spots out of a stack
/// of the Milky Way and quiets the faint stars. All of that happens in linear
/// light, before anything is brightened. The stack itself is only read, and
/// the result is a new file beside it.
public struct CleanSky: Sendable {
    private let reader: any StackFrameReading
    private let freeBytes: @Sendable (URL) -> Int64?
    private let sizes: CleanSkyPainter.PartSizes

    public init() { self.init(reader: RawStackFrameReader()) }

    package init(reader: any StackFrameReading) { self.init(reader: reader, freeBytes: StackFolder.freeBytes) }

    init(
        reader: any StackFrameReading, freeBytes: @escaping @Sendable (URL) -> Int64? = StackFolder.freeBytes,
        sizes: CleanSkyPainter.PartSizes = CleanSkyPainter.PartSizes()
    ) {
        self.reader = reader
        self.freeBytes = freeBytes
        self.sizes = sizes
    }

    /// Whether this is a stack that can become clean.
    public static func canClean(_ url: URL) -> Bool { (try? StackedFile(url))?.layout.kind == .stars }

    /// Whether a file made from this stack can be written there.
    public func check(_ folder: URL, for stack: URL) throws {
        let layout = try StackedFile(stack).layout
        try StackFolder(url: folder, freeBytes: freeBytes).check(byteCount: Int64(LinearDNG.byteCount(width: layout.width, height: layout.height)))
    }

    /// Puts a file that `clean` made in another folder. It has everything that
    /// the user saw, so nothing is worked out again.
    /// - Parameter name: File name without extension. A number follows if it is taken.
    public func copy(_ outcome: CleanSkyOutcome, to folder: URL, name: String) async throws -> URL {
        let target = StackFolder(url: folder, freeBytes: freeBytes), source = outcome.url
        return try await runOffActor(priority: .userInitiated) {
            guard let size = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw StarStackError.unreadable(path: source.path) }
            try target.check(byteCount: Int64(size))
            return try target.save(name: name, byteCount: Int64(size)) { try FileManager.default.copyItem(at: source, to: $0) }
        }
    }

    /// - Parameter name: File name without extension. A number follows if it is taken.
    public func clean(
        _ stack: URL, options: CleanSkyOptions = CleanSkyOptions(), in folder: URL, name: String,
        progress: @escaping StarStacker.Progress = { _, _ in }
    ) async throws -> CleanSkyOutcome {
        let reader = self.reader, sizes = self.sizes, target = StackFolder(url: folder, freeBytes: freeBytes)
        return try await runOffActor(priority: .userInitiated) {
            let file = try StackedFile(stack), layout = file.layout
            guard layout.kind == .stars else { throw CleanSkyError.notAStackOfStars(path: stack.path) }
            let byteCount = Int64(LinearDNG.byteCount(width: layout.width, height: layout.height))
            try target.check(byteCount: byteCount)
            // Without the model only dark ground is found, which is most of it.
            let sky: StackPlane?
            do { sky = try await reader.sky(in: stack) } catch is CancellationError { throw CancellationError() } catch { sky = nil }
            try Task.checkCancellation()
            let work = CleanSkyWork(progress: progress)
            var painted: CleanSkyPainter.Result!
            // The threads of the work do not know about the task.
            let url = try await withTaskCancellationHandler {
                try target.save(name: name, byteCount: byteCount) { hidden in
                    do {
                        painted = try CleanSkyPainter(file, sky: sky, options: options, work: work, sizes: sizes).paint(to: hidden)
                    } catch CleanSkyWork.Problem.unreadable {
                        throw StarStackError.unreadable(path: stack.path)
                    }
                }
            } onCancel: { work.stop() }
            return CleanSkyOutcome(
                url: url, adjustments: painted.adjustments, stackAdjustments: painted.stackAdjustments, foundClearSky: painted.foundClearSky,
                hasAurora: painted.hasAurora
            )
        }
    }
}

/// What all threads of one run share.
final class CleanSkyWork: @unchecked Sendable {
    enum Problem: Error { case unreadable }

    private let lock = NSLock()
    /// Another one for the progress, because who hears of it may cancel.
    private let steps = NSLock()
    private let progress: StarStacker.Progress
    private var done = 0
    private var total = 1
    private var problem: (any Error)?

    init(progress: @escaping StarStacker.Progress) { self.progress = progress }

    func stop() { fail(CancellationError()) }

    private func fail(_ error: any Error) { lock.withLock { problem = problem ?? error } }

    private var isGoingOn: Bool { lock.withLock { problem == nil } }

    func check() throws { if let problem = lock.withLock({ problem }) { throw problem } }

    func begin(steps count: Int) { steps.withLock { (done, total) = (0, max(1, count)) } }

    /// Inside the lock, so that the numbers only go up.
    private func advance(_ count: Int) {
        steps.withLock {
            done += count
            progress(min(done, total), total)
        }
    }

    /// Works on every part of the picture, one per core. Each core has its own
    /// planes and hands them on, so memory does not grow with the picture.
    func parts(_ count: Int, steps: Int, planes: Int, size: Int, _ body: @Sendable (Int, [CleanSkyPlane]) throws -> Void) throws {
        let free = StackCollector<[CleanSkyPlane]>()
        DispatchQueue.concurrentPerform(iterations: count) { part in
            guard isGoingOn else { return }
            let own = free.takeOne() ?? (0..<planes).map { _ in CleanSkyPlane(size, size) }
            do { try body(part, own) } catch { fail(error) }
            free.append([own])
            advance(steps)
        }
        try check()
    }
}

/// One run over one stack. Sizes come in three steps: the pixels of the file,
/// half of them for the clouds, and a quarter for colours and slow changes.
final class CleanSkyPainter: @unchecked Sendable {
    /// How large the parts are that one core works on. The result is the same
    /// for every size. The first two are in pixels of half the size.
    struct PartSizes: Sendable {
        /// A multiple of 128, so that every place of the noise is in one part.
        var look = 256
        var clouds = 448
        var finish = 384
    }

    let file: StackedFile
    let options: CleanSkyOptions
    let work: CleanSkyWork
    let horizon: StackPlane?
    let sizes: PartSizes
    let width, height, halfWidth, halfHeight, smallWidth, smallHeight: Int
    /// The distance between two places where the light of the sky is measured.
    /// Smaller for pictures that are smaller than those of any camera.
    let cell: Int

    /// - Parameter sky: 1 where the sky is, from the model that knows photos.
    init(_ file: StackedFile, sky: StackPlane?, options: CleanSkyOptions, work: CleanSkyWork, sizes: PartSizes = PartSizes()) {
        self.sizes = sizes
        self.file = file
        self.options = options.usable
        self.work = work
        horizon = sky
        (width, height) = (file.layout.width, file.layout.height)
        (halfWidth, halfHeight) = ((width + 1) / 2, (height + 1) / 2)
        (smallWidth, smallHeight) = ((width + 3) / 4, (height + 3) / 4)
        let shorter = min(width, height)
        cell = shorter >= 1536 ? 128 : shorter >= 768 ? 64 : 32
    }

    /// The dark sky between the clouds lies this far above black, in values of
    /// the file, so that nothing next to it turns into a black hole.
    static func pedestal(_ unit: Float) -> Float { 110 * unit }

    struct Result {
        let adjustments: PhotoAdjustments
        let stackAdjustments: PhotoAdjustments
        let foundClearSky: Bool
        let hasAurora: Bool
    }

    func paint(to url: URL) throws -> Result {
        let halfParts = parts(halfWidth, halfHeight, sizes.look), cloudParts = parts(halfWidth, halfHeight, sizes.clouds)
        let fullParts = parts(width, height, sizes.finish)
        work.begin(steps: halfParts + 4 * cloudParts + 3 * fullParts)

        let look = try look()
        let found = findGround(look), ground = found?.share
        let (air, clearShare) = skyLight(look, ground), brightness = brightness(look, air, ground), unit = brightness.unit
        let skyLight = air.map { $0.scaled(Float(options.skyLight)) }
        let grain = grain(look), noise = noise(look)
        try work.check()

        let clouds = try clouds(look, skyLight, ground, grain)
        try work.check()
        let quiet = quiet(clouds, noise)
        try work.check()
        let colors = colors(quiet, unit)
        try work.check()
        let finish = Finish(
            skyLight: skyLight, grain: grain, noise: noise, quiet: quiet, colors: colors, ground: found.map { groundLight($0.share, $0.own, look) }, unit: unit
        )
        try write(finish, to: url)
        var stack = adjustments(brightness)
        stack.exposure = max(0, brightness.exposure(1) - Double(log2(unit)))
        return Result(
            adjustments: adjustments(brightness), stackAdjustments: stack, foundClearSky: clearShare >= Self.enoughClearSky, hasAurora: hasAurora(look, ground)
        )
    }

    func parts(_ width: Int, _ height: Int, _ size: Int) -> Int { ((width + size - 1) / size) * ((height + size - 1) / size) }

    /// Reads a part at half size, black at 0. Beyond the edge the last pixel goes on.
    func readHalf(x: Int, y: Int, into planes: ArraySlice<CleanSkyPlane>, also body: (UnsafePointer<UInt16>) -> Void = { _ in }) throws {
        let red = planes[planes.startIndex], green = planes[planes.startIndex + 1], blue = planes[planes.startIndex + 2]
        let w = red.width, h = red.height, white = options.white / 4, black = 4 * LinearDNG.black
        try withUnsafeTemporaryAllocation(of: UInt16.self, capacity: 12 * w * h) { memory in
            let values = memory.baseAddress!
            guard file.read(x: 2 * x, y: 2 * y, width: 2 * w, height: 2 * h, into: values) else { throw CleanSkyWork.Problem.unreadable }
            for row in 0..<h {
                let top = values + 12 * row * w, bottom = top + 6 * w
                for column in 0..<w {
                    let i = 6 * column, out = row * w + column
                    red.pixels[out] = (Float(Int32(top[i]) + Int32(top[i + 3]) + Int32(bottom[i]) + Int32(bottom[i + 3])) - black) * white.x
                    green.pixels[out] = (Float(Int32(top[i + 1]) + Int32(top[i + 4]) + Int32(bottom[i + 1]) + Int32(bottom[i + 4])) - black) * white.y
                    blue.pixels[out] = (Float(Int32(top[i + 2]) + Int32(top[i + 5]) + Int32(bottom[i + 2]) + Int32(bottom[i + 5])) - black) * white.z
                }
            }
            body(values)
        }
    }

    /// One row of a small plane, stretched so that it is `scale` times as fine.
    @inline(__always)
    func stretch(_ plane: CleanSkyPlane, y: Int, x: Int, count: Int, scale: Int, into row: UnsafeMutablePointer<Float>) {
        let step = 1 / Float(scale), w = plane.width, h = plane.height
        let v = min(Float(h - 1), max(0, (Float(y) + 0.5) * step - 0.5)), i = min(max(0, h - 2), Int(v)), t = v - Float(i)
        let top = plane.pixels + i * w, bottom = plane.pixels + min(h - 1, i + 1) * w
        for k in 0..<count {
            let u = min(Float(w - 1), max(0, (Float(x + k) + 0.5) * step - 0.5)), j = min(max(0, w - 2), Int(u)), next = min(w - 1, j + 1), s = u - Float(j)
            row[k] = (top[j] * (1 - s) + top[next] * s) * (1 - t) + (bottom[j] * (1 - s) + bottom[next] * s) * t
        }
    }
}
