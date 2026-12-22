import AppKit
import CoreImage
import Darwin
import Foundation
import Metal
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// Opt-in measurements of thumbnail loading and editor rendering.
///
/// They print numbers and assert results, never durations. Build with `-c release
/// -Xswiftc -enable-testing` for timings, and compare only runs made the same way.
/// All photos are synthetic 6000 x 4000 Bayer DNG files in a temporary folder.
///
///     LUMAHARBOR_IMAGE_BENCHMARK=1            required
///     LUMAHARBOR_IMAGE_BENCHMARK_PHOTOS=240
///     LUMAHARBOR_IMAGE_BENCHMARK_ROUNDS=5
///     LUMAHARBOR_IMAGE_BENCHMARK_LIMITS=0,1,2,4,8   caller-side limits, 0 = the product as it is
///     LUMAHARBOR_IMAGE_BENCHMARK_OUTPUT=path        also append every line to a file
@MainActor
final class ImageWorkBenchmarkTests: XCTestCase {
    private static let environment = ProcessInfo.processInfo.environment
    private static let pageSize = 24

    private var root: URL!

    private var photoCount: Int { Self.integer("PHOTOS", default: 240) }
    private var rounds: Int { Self.integer("ROUNDS", default: 5) }
    private var limits: [Int] {
        (Self.environment["LUMAHARBOR_IMAGE_BENCHMARK_LIMITS"] ?? "0,1,2,4,8")
            .split(separator: ",").compactMap { Int($0) }
    }

    private static func integer(_ name: String, default value: Int) -> Int {
        max(1, Int(environment["LUMAHARBOR_IMAGE_BENCHMARK_\(name)"] ?? "") ?? value)
    }

    override func setUp() async throws {
        try XCTSkipUnless(
            Self.environment["LUMAHARBOR_IMAGE_BENCHMARK"] == "1",
            "Set LUMAHARBOR_IMAGE_BENCHMARK=1 to run the image measurements."
        )
        root = FileManager.default.temporaryDirectory.appendingPathComponent("image-benchmark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: - Thumbnails

    func testThumbnailsAllAtOnceAndWhileScrolling() async throws {
        let photos = try makePhotos(photoCount)
        let service = ImageRenderService()
        // Warm up under the first limit: run one limit per process for a clean memory peak.
        _ = try await loadAll(photos, limit: limits.first ?? 0, service: service)

        var all: [Int: Samples] = [:], scroll: [Int: Samples] = [:]
        for round in 0..<rounds {
            for limit in rotated(limits, by: round) {
                try await loadAll(photos, limit: limit, service: service).add(to: &all[limit, default: Samples()])
                try await scrollThrough(photos, limit: limit, service: service)
                    .add(to: &scroll[limit, default: Samples()])
            }
        }
        for limit in limits {
            report("thumbnails.all", "limit=\(limit) photos=\(photos.count)", all[limit]?.summary)
        }
        for limit in limits {
            report("thumbnails.scroll", "limit=\(limit) pages=\(photos.count / Self.pageSize)", scroll[limit]?.summary)
        }
    }

    private func loadAll(_ photos: [Photo], limit: Int, service: ImageRenderService) async throws -> Measurements {
        let bench = try ThumbnailBench(cacheURL: newFolder(), service: service, limit: limit)
        let resources = ResourceMonitor()
        let start = ContinuousClock.now
        var finished: [Double] = [], firstPage: [Double] = []
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for (index, photo) in photos.enumerated() {
                group.addTask(priority: .userInitiated) { (index, try await bench.load(photo)) }
            }
            for try await (index, data) in group {
                XCTAssertFalse(data.isEmpty)
                finished.append(start.elapsedMS)
                if index < Self.pageSize { firstPage.append(start.elapsedMS) }
            }
        }
        var result = Measurements()
        result["totalMS"] = start.elapsedMS
        result["any24MS"] = finished[min(Self.pageSize, finished.count) - 1]
        result["first24MS"] = firstPage.max()
        resources.finish(into: &result)
        await bench.decoder.work.waitUntilIdle()
        bench.decoder.work.finish(into: &result)
        let diagnostics = await bench.provider.diagnostics
        XCTAssertEqual(diagnostics.stores, photos.count)
        return result
    }

    /// Every page stays on screen for 100 ms, then its cells go away, except
    /// the last one, where the scroll stops.
    private func scrollThrough(_ photos: [Photo], limit: Int, service: ImageRenderService) async throws -> Measurements {
        let bench = try ThumbnailBench(cacheURL: newFolder(), service: service, limit: limit)
        let resources = ResourceMonitor()
        let pages = stride(from: 0, to: photos.count - Self.pageSize + 1, by: Self.pageSize).map {
            Array(photos[$0..<($0 + Self.pageSize)])
        }
        var shown = 0
        var settle = 0.0, firstOfLast = 0.0
        for (number, page) in pages.enumerated() {
            let isLast = number == pages.count - 1
            let start = ContinuousClock.now
            let cells = page.map { photo in
                Task(priority: .userInitiated) { () -> Double? in
                    guard (try? await bench.load(photo)) != nil else { return nil }
                    return start.elapsedMS
                }
            }
            if !isLast {
                try await Task.sleep(for: .milliseconds(100))
                cells.forEach { $0.cancel() }
                Task { for cell in cells where await cell.value != nil { shown += 1 } }
            } else {
                var times: [Double] = []
                for cell in cells {
                    let time = await cell.value
                    times.append(try XCTUnwrap(time))
                }
                settle = times.max() ?? 0
                firstOfLast = times.min() ?? 0
            }
        }
        var result = Measurements()
        result["lastPageMS"] = settle
        result["lastPageFirstMS"] = firstOfLast
        await bench.decoder.work.waitUntilIdle()
        resources.finish(into: &result)
        bench.decoder.work.finish(into: &result)
        result["shownBeforeLeaving"] = Double(shown)
        let diagnostics = await bench.provider.diagnostics
        result["thrownAway"] = Double(bench.decoder.work.count - diagnostics.stores)
        return result
    }

    // MARK: - Caches

    /// There is no memory cache of thumbnails, so a hit always reads the disk.
    func testCacheHitsAndRetainedThumbnails() async throws {
        let photos = try makePhotos(Self.pageSize)
        let service = ImageRenderService()
        let bench = try ThumbnailBench(cacheURL: newFolder(), service: service, limit: 0)
        var jpegs: [Data] = []
        for photo in photos { jpegs.append(try await bench.load(photo)) }

        let count = 2_000
        let cache = try DiskCache(directoryURL: newFolder(), byteBudget: .max)
        let provider = ThumbnailProvider(cache: cache)
        let ids = (0..<count).map { _ in PhotoID() }
        for (index, id) in ids.enumerated() {
            try await cache.store(jpegs[index % jpegs.count], for: provider.cacheKey(for: id))
        }

        var samples = Samples()
        for round in 0...rounds {
            for retained in [Self.pageSize * 3, count] {
                service.clearCaches()
                let before = ResourceMonitor.footprintMB
                var images: [NSImage] = []
                var hits: [Double] = [], draws: [Double] = []
                for id in ids {
                    var start = ContinuousClock.now
                    let hit = await provider.cachedThumbnailData(for: id)
                    let data = try XCTUnwrap(hit)
                    hits.append(start.elapsedMS)
                    start = .now
                    // Decoding is lazy, so the first draw is what the main thread pays.
                    try autoreleasepool {
                        let image = try XCTUnwrap(NSImage(data: data))
                        try draw(image)
                        images.append(image)
                    }
                    draws.append(start.elapsedMS)
                    if images.count > retained { images.removeFirst() }
                }
                let growth = ResourceMonitor.footprintMB - before
                images.removeAll()
                try await Task.sleep(for: .milliseconds(200))
                guard round > 0 else { continue }
                let name = "keep\(retained)"
                samples.add("\(name).hitMedianMS", hits.median)
                samples.add("\(name).hitMaxMS", hits.max() ?? 0)
                samples.add("\(name).drawMedianMS", draws.median)
                samples.add("\(name).drawMaxMS", draws.max() ?? 0)
                samples.add("\(name).growthMB", growth)
                samples.add("\(name).afterReleaseMB", ResourceMonitor.footprintMB - before)
            }
        }
        let bytes = jpegs.map { Double($0.count) / 1_024 }.median
        report("cache.hits", "thumbnails=\(count) jpegKB=\(bytes.short)", samples.summary)
    }

    /// `DiskCache.store` looks at every entry; this shows what that costs.
    func testCacheStoreWithManyEntries() async throws {
        for count in [100, 10_000, 40_000] {
            let folder = newFolder()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<count {
                let key = CacheKey.thumbnail(photoID: PhotoID(), pixelDimension: index)
                XCTAssertTrue(FileManager.default.createFile(
                    atPath: folder.appendingPathComponent(key.filename).path, contents: Data(count: 16)
                ))
            }
            var samples = Samples()
            for (name, budget) in [("underBudget", Int64.max), ("full", Int64(count * 16))] {
                let cache = try DiskCache(directoryURL: folder, byteBudget: budget)
                for _ in 0..<20 {
                    let start = ContinuousClock.now
                    try await cache.store(
                        Data(count: 16), for: .thumbnail(photoID: PhotoID(), pixelDimension: 512)
                    )
                    samples.add("\(name)MS", start.elapsedMS)
                }
            }
            report("cache.store", "entries=\(count)", samples.summary)
            try FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: - Editor

    func testEditorRenderStages() async throws {
        let photos = try makePhotos(rounds + 1)
        let probe = GPUProbe()
        let pipeline = AdjustmentPipeline()
        let decoder = CoreImageRawDecoder()
        for (sizeName, quality) in [("preview1600", DecodeQuality.highQuality(maximumPixelDimension: 1_600)), ("full24MP", .full)] {
            var decodeSamples = Samples()
            for (round, photo) in photos.enumerated() {
                let start = ContinuousClock.now
                let decoded = try decoder.decode(RawDecodeRequest(url: photo.url, quality: quality))
                let graphMS = start.elapsedMS
                let decodedBase = try probe.materialize(decoded.image)
                guard round > 0 else { continue }
                decodeSamples.add("openMS", graphMS)
                decodeSamples.add("wallMS", decodedBase.wallMS)
                decodeSamples.add("gpuMS", decodedBase.gpuMS)
            }
            report("editor.rawDecode", "size=\(sizeName)", decodeSamples.summary)

            let decoded = try decoder.decode(RawDecodeRequest(url: photos[0].url, quality: quality))
            let base = try probe.materialize(decoded.image).image
            for (name, adjustments) in Self.adjustmentSets {
                var samples = Samples()
                for round in 0...rounds {
                    var adjustments = adjustments
                    // A new value every time, so nothing can answer from a cache.
                    adjustments.exposure += Double(round) * 0.01
                    let start = ContinuousClock.now
                    let image = pipeline.apply(adjustments, to: base, scaleFactor: decoded.scaleFactor)
                    let graphMS = start.elapsedMS
                    let rendered = try probe.materialize(image)
                    guard round > 0 else { continue }
                    samples.add("graphMS", graphMS)
                    samples.add("wallMS", rendered.wallMS)
                    samples.add("gpuMS", rendered.gpuMS)
                }
                report("editor.adjust", "size=\(sizeName) set=\(name)", samples.summary)
            }
        }
    }

    func testFullExport() async throws {
        let photo = try makePhotos(1)[0]
        let output = newFolder()
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let exporter = PhotoExporter()
        for (name, adjustments) in Self.adjustmentSets {
            var samples = Samples()
            for round in 0...rounds {
                let resources = ResourceMonitor()
                let start = ContinuousClock.now
                let outcome = try await exporter.export(ExportRequest(
                    sourceURL: photo.url, adjustments: adjustments, destinationDirectory: output, baseFilename: "out"
                ))
                let ms = start.elapsedMS
                XCTAssertEqual(outcome.pixelSize, CGSize(width: 6_000, height: 4_000))
                try FileManager.default.removeItem(at: outcome.url)
                var usage = Measurements()
                resources.finish(into: &usage)
                guard round > 0 else { continue }
                samples.add("exportMS", ms)
                usage.add(to: &samples)
            }
            report("editor.export", "size=full24MP set=\(name)", samples.summary)
        }
    }

    /// Slider frames, one photo opening, and the main actor while the
    /// filmstrip or grid keeps asking for new thumbnails.
    func testDraggingWhileThumbnailsLoad() async throws {
        let photos = try makePhotos(photoCount)
        let service = ImageRenderService()
        _ = try await loadAll(Array(photos.prefix(Self.pageSize)), limit: 0, service: service)
        // The last two give the thumbnails a Core Image context of their own.
        let own = ImageRenderService()
        _ = try await loadAll(Array(photos.prefix(Self.pageSize)), limit: 0, service: own)
        let conditions = [("thumbnails=none", nil, service)]
            + limits.map { ("thumbnails=loading limit=\($0)", Optional($0), service) }
            + [0, 2].map { ("thumbnails=loading limit=\($0) ownContext", Optional($0), own) }
        var samples = [Samples](repeating: Samples(), count: conditions.count)
        for round in 0..<rounds {
            for index in rotated(Array(conditions.indices), by: round) {
                try await drag(
                    photo: photos[round], others: Array(photos.dropFirst(rounds)), limit: conditions[index].1,
                    service: service, thumbnailService: conditions[index].2, into: &samples[index]
                )
            }
        }
        for (condition, values) in zip(conditions, samples) { report("drag", condition.0, values.summary) }
    }

    private func drag(
        photo: Photo, others: [Photo], limit: Int?, service: ImageRenderService,
        thumbnailService: ImageRenderService, into samples: inout Samples
    ) async throws {
        // The app gives the thumbnails and the editor the same render service.
        let renderer = CoreImagePreviewRenderer(renderService: service)
        var adjustments = Self.adjustmentSets[1].1
        func request(_ quality: PreviewQuality, continuous: Bool) -> PreviewRequest {
            var request = PreviewRequest(
                subject: PreviewSubject(photo.id.rawValue), url: photo.url, adjustments: adjustments,
                targetPixelDimension: 1_600, quality: quality
            )
            request.isContinuousGesture = continuous
            return request
        }

        var bench: ThumbnailBench?
        var cells: [Task<Void, Never>] = []
        if let limit {
            let started = try ThumbnailBench(cacheURL: newFolder(), service: thumbnailService, limit: limit)
            bench = started
            cells = others.map { other in
                Task(priority: .userInitiated) { _ = try? await started.load(other) }
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        var start = ContinuousClock.now
        _ = try await renderer.render(request(.interactive, continuous: false))
        samples.add("openMS", start.elapsedMS)

        let heartbeat = Heartbeat()
        var frames: [Double] = []
        for step in 0..<60 {
            adjustments.exposure = Double(step) * 0.02
            start = .now
            _ = try await renderer.render(request(.interactive, continuous: true))
            frames.append(start.elapsedMS)
            // A slider event about every 16 ms, or at once when the frame was late.
            try await Task.sleep(until: start + .milliseconds(16), clock: .continuous)
        }
        samples.add("frameMedianMS", frames.median)
        samples.add("frameP95MS", frames.sorted()[Int(Double(frames.count) * 0.95) - 1])
        samples.add("frameMaxMS", frames.max() ?? 0)
        samples.add("framesOver33MS", Double(frames.filter { $0 > 33 }.count))
        samples.add("mainGapMaxMS", await heartbeat.stop())
        if let bench {
            samples.add("thumbnailsLeft", Double(others.count - bench.decoder.work.count))
        }
        cells.forEach { $0.cancel() }
        for cell in cells { await cell.value }
        await bench?.decoder.work.waitUntilIdle()
    }

    private static let adjustmentSets: [(String, PhotoAdjustments)] = {
        let neutral = PhotoAdjustments(exposure: 0.01)
        let typical = PhotoAdjustments(
            exposure: 0.4, contrast: 15, highlights: -40, shadows: 30, vibrance: 15, sharpening: Sharpening(amount: 40)
        )
        func with(_ luminance: Double, _ color: Double) -> PhotoAdjustments {
            var value = typical
            value.noiseReduction = NoiseReduction(luminanceAmount: luminance, colorAmount: color)
            return value
        }
        var heavy = with(75, 75)
        heavy.whites = 20
        heavy.blacks = -20
        heavy.advancedToneCurve = AdvancedToneCurve(points: [
            ToneCurvePoint(x: 0, y: 0), ToneCurvePoint(x: 0.3, y: 0.25), ToneCurvePoint(x: 1, y: 1)
        ])
        heavy.hsl = HSLAdjustments(orange: HSLBand(saturation: 20), blue: HSLBand(hue: 10, luminance: -20))
        heavy.presence = PresenceAdjustments(texture: 30, clarity: 30, dehaze: 20)
        heavy.colorGrading = ColorGradingAdjustments(
            shadows: ColorGradeBand(hue: 220, saturation: 20), highlights: ColorGradeBand(hue: 40, saturation: 15)
        )
        heavy.vignette = Vignette(amount: -30)
        heavy.grain = Grain(amount: 25)
        return [
            ("exposure", neutral), ("typical", typical),
            ("typical+NR50", with(50, 50)), ("typical+NR75", with(75, 75)), ("typical+NR100", with(100, 100)),
            ("heavy+NR75", heavy)
        ]
    }()

    // MARK: - Support

    private func newFolder() -> URL { root.appendingPathComponent(UUID().uuidString) }

    private func rotated(_ values: [Int], by offset: Int) -> [Int] {
        values.indices.map { values[($0 + offset) % values.count] }
    }

    /// One real file, cloned by APFS, with a different strip of pixels in each clone.
    private func makePhotos(_ count: Int) throws -> [Photo] {
        let source = root.appendingPathComponent("source.dng")
        try SyntheticDNG.write(to: source, width: 6_000, height: 4_000)
        return try (0..<count).map { index in
            let url = root.appendingPathComponent("photo-\(index).dng")
            try FileManager.default.copyItem(at: source, to: url)
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seek(toOffset: UInt64(1_000_000 + (index * 170_000) % 40_000_000))
            try file.write(contentsOf: Data((0..<65_536).map { UInt8(truncatingIfNeeded: $0 &* (index + 3)) & 0x3F }))
            return Photo(id: PhotoID(), url: url)
        }
    }

    private func draw(_ image: NSImage) throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    private func report(_ name: String, _ conditions: String, _ values: String?) {
        #if DEBUG
        let build = "debug"
        #else
        let build = "release"
        #endif
        let line = "BENCHMARK \(name) \(conditions) build=\(build) \(values ?? "")"
        print(line)
        guard let path = Self.environment["LUMAHARBOR_IMAGE_BENCHMARK_OUTPUT"],
              let file = fopen(path, "a") else { return }
        fputs(line + "\n", file)
        fclose(file)
    }
}

private struct Photo: Sendable {
    let id: PhotoID
    let url: URL
}

private struct ThumbnailBench: Sendable {
    let decoder = CountingDecoder()
    let provider: ThumbnailProvider
    let gate: Gate?

    init(cacheURL: URL, service: ImageRenderService, limit: Int) throws {
        provider = ThumbnailProvider(
            cache: try DiskCache(directoryURL: cacheURL), decoder: decoder, renderService: service
        )
        gate = limit > 0 ? Gate(limit) : nil
    }

    func load(_ photo: Photo) async throws -> Data {
        guard let gate else { return try await provider.thumbnailData(for: photo.id, sourceURL: photo.url) }
        try await gate.enter()
        do {
            let data = try await provider.thumbnailData(for: photo.id, sourceURL: photo.url)
            await gate.leave()
            return data
        } catch {
            // A cancelled render keeps running, so its place stays taken until it ends.
            await decoder.work.waitUntilFinished(photo.url)
            await gate.leave()
            throw error
        }
    }
}

/// First in, first out; a cancelled waiter gives up its place.
private actor Gate {
    private var free: Int
    private var waiting: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    init(_ limit: Int) { free = limit }

    func enter() async throws {
        try Task.checkCancellation()
        if free > 0 { free -= 1; return }
        let id = UUID()
        let entered = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false) } else { waiting.append((id, continuation)) }
            }
        } onCancel: {
            Task { await self.giveUp(id) }
        }
        guard entered else { throw CancellationError() }
        if Task.isCancelled { leave(); throw CancellationError() }
    }

    func leave() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().continuation.resume(returning: true) }
    }

    private func giveUp(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(returning: false)
    }
}

/// The real decoder. A render counts as running from the decode until the
/// provider lets go of the decoded image, which is after the JPEG is made.
private struct CountingDecoder: RawDecoding {
    let work = Work()
    private let base = CoreImageRawDecoder()

    var identifier: DecoderIdentifier { base.identifier }
    func supportsFile(at url: URL) -> Bool { base.supportsFile(at: url) }
    func readMetadata(at url: URL) throws -> RawMetadata { try base.readMetadata(at: url) }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        let token = work.start(request.url)
        let decoded = try base.decode(request)
        token.decoded()
        objc_setAssociatedObject(decoded.image, &Work.key, token, .OBJC_ASSOCIATION_RETAIN)
        return decoded
    }

    final class Work: @unchecked Sendable {
        nonisolated(unsafe) static var key: UInt8 = 0
        private let lock = NSLock()
        private var running: Set<URL> = []
        private var peak = 0, started = 0, highPriority = 0
        private var decodeMS: [Double] = [], renderMS: [Double] = []

        var count: Int { lock.withLock { started } }

        func start(_ url: URL) -> Token {
            lock.withLock {
                running.insert(url)
                started += 1
                peak = max(peak, running.count)
                if Task.currentPriority >= .userInitiated { highPriority += 1 }
            }
            return Token(work: self, url: url)
        }

        func end(_ token: Token) {
            lock.withLock {
                running.remove(token.url)
                decodeMS.append(token.decodeMS)
                renderMS.append(token.start.elapsedMS - token.decodeMS)
            }
        }

        func waitUntilFinished(_ url: URL) async {
            while lock.withLock({ running.contains(url) }) { try? await Task.sleep(for: .milliseconds(1)) }
        }

        func waitUntilIdle() async {
            while lock.withLock({ !running.isEmpty }) { try? await Task.sleep(for: .milliseconds(2)) }
        }

        func finish(into result: inout Measurements) {
            lock.withLock {
                result["renders"] = Double(started)
                result["peakConcurrent"] = Double(peak)
                result["userInitiatedShare"] = Double(highPriority) / Double(max(1, started))
                result["decodeMS"] = decodeMS.median
                result["renderMS"] = renderMS.median
            }
        }
    }

    final class Token: @unchecked Sendable {
        let work: Work, url: URL, start = ContinuousClock.now
        private(set) var decodeMS = 0.0

        init(work: Work, url: URL) { self.work = work; self.url = url }
        func decoded() { decodeMS = start.elapsedMS }
        deinit { work.end(self) }
    }
}

/// Peak memory and processor use between `init` and `finish`.
private final class ResourceMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private let startMB = ResourceMonitor.footprintMB
    private let startCPU = ResourceMonitor.cpuMS
    private var peakMB = 0.0
    private var isRunning = true

    init() {
        Thread.detachNewThread { [self] in
            while lock.withLock({ isRunning }) {
                let now = Self.footprintMB
                lock.withLock { peakMB = max(peakMB, now) }
                usleep(2_000)
            }
        }
    }

    func finish(into result: inout Measurements) {
        let cpu = Self.cpuMS - startCPU
        let peak = lock.withLock { isRunning = false; return peakMB }
        result["peakMB"] = peak
        result["peakGrowthMB"] = peak - startMB
        result["cpuMS"] = cpu
        result["cpuCores"] = cpu / start.elapsedMS
    }

    static var footprintMB: Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : .nan
    }

    private static var cpuMS: Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func ms(_ time: timeval) -> Double { Double(time.tv_sec) * 1_000 + Double(time.tv_usec) / 1_000 }
        return ms(usage.ru_utime) + ms(usage.ru_stime)
    }
}

/// The longest time the main actor could not run a 5 ms timer.
@MainActor
private final class Heartbeat {
    private var longest = 0.0
    private var task: Task<Void, Never>?

    init() {
        task = Task { @MainActor [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                self?.longest = max(self?.longest ?? 0, last.elapsedMS)
                last = .now
            }
        }
    }

    func stop() async -> Double {
        task?.cancel()
        await task?.value
        return longest
    }
}

/// Renders with the same options as `ImageRenderService`, whose context is
/// private, and reads back the GPU time Core Image reports.
private struct GPUProbe {
    private let context: CIContext

    init() {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: ImageRenderService.workingColorSpace,
            .outputColorSpace: ImageRenderService.outputColorSpace,
            .cacheIntermediates: false
        ]
        context = MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: options) }
            ?? CIContext(options: options)
    }

    func materialize(_ image: CIImage) throws -> (image: CIImage, wallMS: Double, gpuMS: Double) {
        let extent = image.extent.integral
        let surface = try XCTUnwrap(IOSurface(properties: [
            .width: Int(extent.width), .height: Int(extent.height), .bytesPerElement: 8,
            .pixelFormat: kCVPixelFormatType_64RGBAHalf
        ]))
        let destination = CIRenderDestination(ioSurface: surface)
        destination.colorSpace = ImageRenderService.workingColorSpace
        let start = ContinuousClock.now
        let task = try context.startTask(
            toRender: image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)),
            to: destination
        )
        let info = try task.waitUntilCompleted()
        let wallMS = start.elapsedMS
        return (
            CIImage(ioSurface: surface, options: [.colorSpace: ImageRenderService.workingColorSpace]),
            wallMS, info.kernelExecutionTime * 1_000
        )
    }
}

/// An uncompressed 16-bit Bayer DNG with gradients, edges and noise.
private enum SyntheticDNG {
    static func write(to url: URL, width: Int, height: Int) throws {
        var entries: [(tag: UInt16, type: UInt16, count: Int, bytes: [UInt8])] = []
        func short(_ values: [Int]) -> [UInt8] { values.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] } }
        func long(_ values: [Int]) -> [UInt8] {
            values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        }
        func text(_ value: String) -> [UInt8] { Array(value.utf8) + [0] }
        func add(_ tag: UInt16, _ type: UInt16, _ count: Int, _ bytes: [UInt8]) {
            entries.append((tag, type, count, bytes))
        }
        let pixelOffset = 4_096
        let make = text("LumaHarbor"), model = text("Synthetic")
        add(254, 4, 1, long([0]))
        add(256, 4, 1, long([width]))
        add(257, 4, 1, long([height]))
        add(258, 3, 1, short([16]))
        add(259, 3, 1, short([1]))
        add(262, 3, 1, short([32_803]))
        add(271, 2, make.count, make)
        add(272, 2, model.count, model)
        add(273, 4, 1, long([pixelOffset]))
        add(274, 3, 1, short([1]))
        add(277, 3, 1, short([1]))
        add(278, 4, 1, long([height]))
        add(279, 4, 1, long([width * height * 2]))
        add(33_421, 3, 2, short([2, 2]))
        add(33_422, 1, 4, [0, 1, 1, 2])
        add(50_706, 1, 4, [1, 4, 0, 0])
        add(50_708, 2, model.count, model)
        add(50_714, 4, 1, long([512]))
        add(50_717, 4, 1, long([16_383]))
        add(50_721, 10, 9, long([8_000, -2_500, -800, -4_500, 12_500, 2_200, -700, 1_600, 6_000].flatMap { [$0, 10_000] }))
        add(50_728, 5, 3, long([5, 10, 10, 10, 6, 10]))
        add(50_778, 3, 1, short([21]))

        var header: [UInt8] = [0x49, 0x49] + short([42]) + long([8]) + short([entries.count])
        var extra: [UInt8] = []
        let extraOffset = 8 + 2 + entries.count * 12 + 4
        for entry in entries {
            header += short([Int(entry.tag), Int(entry.type)]) + long([entry.count])
            if entry.bytes.count <= 4 {
                header += entry.bytes + [UInt8](repeating: 0, count: 4 - entry.bytes.count)
            } else {
                header += long([extraOffset + extra.count])
                extra += entry.bytes + (entry.bytes.count % 2 == 0 ? [] : [0])
            }
        }
        header += long([0]) + extra
        header += [UInt8](repeating: 0, count: pixelOffset - header.count)

        var pixels = [UInt16](repeating: 0, count: width * height)
        var noise: UInt64 = 0x9E37_79B9_7F4A_7C15
        pixels.withUnsafeMutableBufferPointer { buffer in
            for y in 0..<height {
                for x in 0..<width {
                    noise ^= noise << 13; noise ^= noise >> 7; noise ^= noise << 17
                    let edge = ((x / 180) + (y / 140)) % 3 == 0 ? 3_000 : 0
                    let ramp = x * 5_000 / width + y * 3_000 / height
                    let gain = (x + y) % 2 == 1 ? 10 : 6
                    buffer[y * width + x] = UInt16(512 + (ramp + edge) * gain / 10 + Int(noise & 511))
                }
            }
        }
        var data = Data(header)
        pixels.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }
}

/// Named results of one run, in the order they were set.
private struct Measurements {
    private var names: [String] = []
    private var values: [String: Double] = [:]

    subscript(name: String) -> Double? {
        get { values[name] }
        set {
            if values[name] == nil { names.append(name) }
            values[name] = newValue
        }
    }

    func add(to samples: inout Samples) {
        for name in names { samples.add(name, values[name] ?? .nan) }
    }
}

/// `median/maximum` of every value, in the order the names first appeared.
private struct Samples {
    private var names: [String] = []
    private var values: [String: [Double]] = [:]

    mutating func add(_ name: String, _ value: Double) {
        if values[name] == nil { names.append(name) }
        values[name, default: []].append(value)
    }

    var summary: String {
        names.map { name in
            let all = values[name] ?? []
            return "\(name)=\(all.median.short)/\((all.max() ?? .nan).short)"
        }.joined(separator: " ")
    }
}

private extension Array where Element == Double {
    var median: Double {
        guard !isEmpty else { return .nan }
        let sorted = self.sorted()
        return (sorted[(count - 1) / 2] + sorted[count / 2]) / 2
    }
}

private extension Double {
    var short: String { String(format: "%.2f", self) }
}

private extension ContinuousClock.Instant {
    var elapsedMS: Double {
        let duration = duration(to: .now)
        return Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    }
}
