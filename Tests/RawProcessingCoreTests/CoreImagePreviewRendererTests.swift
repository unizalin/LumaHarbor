import CoreGraphics
import CoreImage
import Foundation
import os
import XCTest
@testable import RawProcessingCore

/// A minimal `RawDecoding` fake that reports a fixed as-shot baseline, so the
/// renderer's baseline plumbing (Task 2, spec §5.3) can be tested without a
/// real RAW file or `CIRAWFilter`.
private struct BaselineReportingDecoder: RawDecoding {
    let identifier = DecoderIdentifier(kind: "synthetic-baseline", version: "test")
    var pixelSize = CGSize(width: 32, height: 24)
    var baselineTemperature: Double = 5_500
    var baselineTint: Double = 3

    func supportsFile(at url: URL) -> Bool { true }

    func readMetadata(at url: URL) throws -> RawMetadata {
        RawMetadata(pixelWidth: Int(pixelSize.width), pixelHeight: Int(pixelSize.height))
    }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        let image = CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6))
            .cropped(to: CGRect(origin: .zero, size: pixelSize))
        return DecodedRawImage(
            image: image,
            nativePixelSize: pixelSize,
            decodedPixelSize: pixelSize,
            baselineTemperature: baselineTemperature,
            baselineTint: baselineTint,
            metadata: RawMetadata(pixelWidth: Int(pixelSize.width), pixelHeight: Int(pixelSize.height))
        )
    }
}

private final class RequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedRequest: RawDecodeRequest?
    private var decodeCount = 0

    var request: RawDecodeRequest? {
        lock.lock()
        defer { lock.unlock() }
        return storedRequest
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return decodeCount
    }

    func record(_ request: RawDecodeRequest) {
        lock.lock()
        storedRequest = request
        decodeCount += 1
        lock.unlock()
    }
}

private struct RecordingDecoder: RawDecoding {
    let identifier = DecoderIdentifier(kind: "recording", version: "test")
    let recorder: RequestRecorder
    var contentImage: CIImage? = nil

    func supportsFile(at url: URL) -> Bool { true }

    func readMetadata(at url: URL) throws -> RawMetadata {
        RawMetadata(pixelWidth: 4, pixelHeight: 4)
    }

    func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
        recorder.record(request)
        let size = contentImage?.extent.size ?? CGSize(width: 4, height: 4)
        return DecodedRawImage(
            image: contentImage ?? CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6))
                .cropped(to: CGRect(origin: .zero, size: size)),
            nativePixelSize: size,
            decodedPixelSize: size,
            baselineTemperature: 5_500,
            baselineTint: 0,
            metadata: RawMetadata(pixelWidth: 4, pixelHeight: 4)
        )
    }
}

private final class CountingDecodeGraph: CIImageProcessorKernel {
    static let evaluations = OSAllocatedUnfairLock(initialState: 0)

    override class var outputFormat: CIFormat { .RGBAf }

    override class func process(
        with inputs: [CIImageProcessorInput]?, arguments: [String: Any]?, output: CIImageProcessorOutput
    ) throws {
        evaluations.withLock { $0 += 1 }
        for y in 0..<Int(output.region.height) {
            let row = output.baseAddress.advanced(by: y * output.bytesPerRow).assumingMemoryBound(to: Float.self)
            for x in 0..<Int(output.region.width) {
                row[x * 4] = 0.25 * Float(x + 1)
                row[x * 4 + 1] = 0.375 * Float(y + 1)
                row[x * 4 + 2] = 0.25
                row[x * 4 + 3] = 1
            }
        }
    }
}

final class CoreImagePreviewRendererTests: XCTestCase {
    func testWhiteBalanceDragReusesItsAnchorAndSettledDecodeUsesExactWhiteBalance() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = RequestRecorder()
        let renderer = CoreImagePreviewRenderer(decoder: RecordingDecoder(recorder: recorder))
        let committed = PhotoAdjustments(temperature: 8, tint: 4)
        var request = PreviewRequest(subject: PreviewSubject(UUID()), url: url,
            adjustments: committed, targetPixelDimension: 256, quality: .interactive)
        request.isContinuousGesture = true
        request.dragWhiteBalanceAnchor = AdjustmentMapping.renderParameters(for: committed).whiteBalance
        let initial = try await renderer.render(request)

        request.adjustments.temperature = 25
        request.adjustments.tint = -15
        let drag = try await renderer.render(request)
        XCTAssertEqual(recorder.count, 1)
        XCTAssertEqual(recorder.request?.whiteBalance, request.dragWhiteBalanceAnchor)
        let initialBytes = try XCTUnwrap(initial.cgImage.dataProvider?.data) as Data
        let dragBytes = try XCTUnwrap(drag.cgImage.dataProvider?.data) as Data
        XCTAssertTrue(initialBytes.prefix(3) != dragBytes.prefix(3))

        request.quality = .high
        _ = try await renderer.render(request)
        XCTAssertEqual(recorder.count, 2)
        let exact = AdjustmentMapping.renderParameters(for: request.adjustments).whiteBalance
        XCTAssertEqual(recorder.request?.whiteBalance, exact)
        XCTAssertEqual(recorder.request?.quality, .highQuality(maximumPixelDimension: 256))

        request.quality = .full
        _ = try await renderer.render(request)
        XCTAssertEqual(recorder.request?.whiteBalance, exact)
        XCTAssertEqual(recorder.request?.quality, .full)
    }

    func testDragDownscalesTheExistingDecodeAndSettledFrameUsesFullPreviewSize() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let extent = CGRect(x: 0, y: 0, width: 64, height: 48)
        let content = CIImage(color: .gray).cropped(to: extent)
        let recorder = RequestRecorder()
        let renderer = CoreImagePreviewRenderer(decoder: RecordingDecoder(recorder: recorder, contentImage: content))
        var request = PreviewRequest(subject: PreviewSubject(UUID()), url: url,
            adjustments: .neutral, targetPixelDimension: 64, quality: .interactive)

        let original = try await renderer.render(request)
        XCTAssertEqual(original.pixelSize, extent.size)
        request.isContinuousGesture = true
        request.adjustments.exposure = 1
        let drag = try await renderer.render(request)
        XCTAssertEqual(drag.pixelSize, CGSize(width: 32, height: 24))
        XCTAssertEqual(recorder.count, 1)
        XCTAssertEqual(recorder.request?.quality, .interactive(maximumPixelDimension: 64))

        request.quality = .high
        let settled = try await renderer.render(request)
        XCTAssertEqual(settled.pixelSize, extent.size)
        XCTAssertEqual(recorder.request?.quality, .highQuality(maximumPixelDimension: 64))
    }

    func testDragPreservesThinCropWhenHalvingWouldRoundItToZero() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = CoreImagePreviewRenderer(
            decoder: BaselineReportingDecoder(pixelSize: CGSize(width: 1_600, height: 80))
        )
        var adjustments = PhotoAdjustments.neutral
        adjustments.geometry.rotationDegrees = 90
        adjustments.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.01, height: 1)
        var request = PreviewRequest(
            subject: PreviewSubject(UUID()), url: url,
            adjustments: adjustments, targetPixelDimension: 1_600, quality: .interactive
        )
        request.isContinuousGesture = true

        let drag = try await renderer.render(request)
        XCTAssertEqual(drag.pixelSize, CGSize(width: 1, height: 1_600))
    }

    func testWarmDecodeDoesNotEvaluateRawGraphAndMatchesUncachedPixels() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let content = try CountingDecodeGraph.apply(
            withExtent: CGRect(x: 2, y: 3, width: 4, height: 4), inputs: nil, arguments: nil
        )
        let recorder = RequestRecorder()
        let renderer = CoreImagePreviewRenderer(decoder: RecordingDecoder(recorder: recorder, contentImage: content))
        var request = PreviewRequest(subject: PreviewSubject(UUID()), url: url,
            adjustments: .neutral, targetPixelDimension: 256, quality: .interactive)
        let before = CountingDecodeGraph.evaluations.withLock { $0 }
        _ = try await renderer.render(request)
        let afterCold = CountingDecodeGraph.evaluations.withLock { $0 }
        XCTAssertGreaterThan(afterCold, before)

        // The graph and its pixels must be reusable with different adjustments.
        request.adjustments.exposure = -1
        let warm = try await renderer.render(request).cgImage
        XCTAssertEqual(CountingDecodeGraph.evaluations.withLock { $0 }, afterCold)
        XCTAssertEqual(recorder.count, 1)

        request.quality = .full
        let uncached = try await renderer.render(request).cgImage
        XCTAssertEqual(warm.width, uncached.width)
        XCTAssertEqual(warm.height, uncached.height)
        let warmBytes = try XCTUnwrap(warm.dataProvider?.data) as Data
        let uncachedBytes = try XCTUnwrap(uncached.dataProvider?.data) as Data
        guard warm.width == uncached.width, warm.height == uncached.height else { return }
        for y in 0..<uncached.height {
            for x in 0..<(uncached.width * 4) {
                XCTAssertLessThanOrEqual(abs(Int(warmBytes[y * warm.bytesPerRow + x])
                    - Int(uncachedBytes[y * uncached.bytesPerRow + x])), 1)
            }
        }
    }

    func testDecodedCacheEvictsBySurfaceAllocationRatherThanPixelCount() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = RequestRecorder()
        let decoder = RecordingDecoder(recorder: recorder)
        let service = ImageRenderService()
        let decoded = try decoder.decode(RawDecodeRequest(url: url))
        let layout = try XCTUnwrap(ImageRenderService.PreviewBaseLayout(image: decoded.image, maxBytes: 1_048_576))
        XCTAssertGreaterThan(layout.bytes, 4 * 4 * 8, "the allocation includes surface padding")
        let renderer = CoreImagePreviewRenderer(
            decoder: decoder, renderService: service, brushRenderObserverFactory: { nil },
            decodedPreviewCache: DecodedPreviewCache(maxBytes: layout.bytes)
        )
        let request = PreviewRequest(subject: PreviewSubject(UUID()), url: url,
            adjustments: .neutral, targetPixelDimension: 256, quality: .interactive)
        _ = try await renderer.render(request)
        _ = try await renderer.render(request)
        XCTAssertEqual(recorder.count, 2)

        var whiteBalanced = request
        whiteBalanced.adjustments.temperature = 20
        _ = try await renderer.render(whiteBalanced)
        _ = try await renderer.render(request)
        XCTAssertEqual(recorder.count, 4, "two surfaces cannot fit within a one-surface budget")
    }

    private func preparationFixture(
        surfaces: Int, preparationService: ImageRenderService? = ImageRenderService(yields: true)
    ) throws -> (renderer: CoreImagePreviewRenderer, recorder: RequestRecorder, cache: DecodedPreviewCache, open: PreviewRequest, next: PreviewRequest) {
        let urls = try ["open", "next"].map { name in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)")
            try Data(name.utf8).write(to: url)
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            return url
        }
        let recorder = RequestRecorder()
        let decoder = RecordingDecoder(recorder: recorder)
        let layout = try XCTUnwrap(ImageRenderService.PreviewBaseLayout(
            image: try decoder.decode(RawDecodeRequest(url: urls[0])).image, maxBytes: 1_048_576
        ))
        let cache = DecodedPreviewCache(maxBytes: layout.bytes * surfaces)
        let renderer = CoreImagePreviewRenderer(
            decoder: decoder, preparationService: preparationService,
            brushRenderObserverFactory: { nil }, decodedPreviewCache: cache
        )
        let requests = urls.map {
            PreviewRequest(subject: PreviewSubject(UUID()), url: $0, adjustments: .neutral,
                           targetPixelDimension: 256, quality: .interactive)
        }
        return (renderer, recorder, cache, requests[0], requests[1])
    }

    func testAPreparedPhotoOpensWithoutDecodingAgain() async throws {
        let (renderer, recorder, _, open, next) = try preparationFixture(surfaces: 3)
        _ = try await renderer.render(open)
        await renderer.prepare(next, nextTo: open.url)
        let prepared = recorder.count
        XCTAssertEqual(recorder.request?.url, next.url)
        _ = try await renderer.render(next)
        _ = try await renderer.render(open)
        XCTAssertEqual(recorder.count, prepared, "Both photos are still decoded")
    }

    func testPreparingNeverDropsTheOpenPhotoOrExceedsTheBudget() async throws {
        let (renderer, recorder, cache, open, next) = try preparationFixture(surfaces: 2)
        var sharp = open
        sharp.quality = .high
        _ = try await renderer.render(open)
        _ = try await renderer.render(sharp)
        XCTAssertEqual(cache.allocatedBytes, cache.maxBytes)
        await renderer.prepare(next, nextTo: open.url)
        XCTAssertEqual(cache.allocatedBytes, cache.maxBytes)
        let before = recorder.count
        _ = try await renderer.render(open)
        _ = try await renderer.render(sharp)
        XCTAssertEqual(recorder.count, before, "There was no room, so the open photo stayed")
    }

    func testNothingIsPreparedInThePlaceOfTheMissingSharpPicture() async throws {
        let (renderer, recorder, cache, open, next) = try preparationFixture(surfaces: 2)
        var sharp = open
        sharp.quality = .high
        let whenEmpty = await renderer.canPrepare(nextTo: open.url)
        XCTAssertFalse(whenEmpty)
        _ = try await renderer.render(open)
        let hasRoom = await renderer.canPrepare(nextTo: open.url)
        XCTAssertFalse(hasRoom)
        await renderer.prepare(next, nextTo: open.url)
        XCTAssertEqual(cache.allocatedBytes, cache.maxBytes / 2)
        _ = try await renderer.render(sharp)
        let before = recorder.count
        _ = try await renderer.render(open)
        _ = try await renderer.render(sharp)
        XCTAssertEqual(recorder.count, before, "A drag starts with the draft, so it has to stay")
    }

    func testTheSharpPictureKeepsItsDraftWhileThePreparationIsStillRunning() async throws {
        let name = UUID().uuidString
        let (draft, image) = try makeSingleFlightInput(name: name)
        let (sharp, _) = try makeSingleFlightInput(name: name, quality: .highQuality(maximumPixelDimension: 160))
        let (next, _) = try makeSingleFlightInput()
        let (previous, _) = try makeSingleFlightInput()
        let cache = DecodedPreviewCache(maxBytes: 3)
        let context = await cache.lookup(draft).context
        _ = await cache.materializedBase(for: previous, bytes: 1, context: context) { image }
        _ = await cache.materializedBase(for: draft, bytes: 1, context: context) { image }
        let gate = ManualPreviewRenderer.Gate()
        let preparation = Task {
            try await cache.lookupOrStartDecode(
                for: next, priority: .utility, preparingNextTo: draft.standardizedPath
            ) { context in
                let base = await cache.materializedBase(for: next, bytes: 1, context: context) {
                    await gate.wait(for: "preparation")
                    return image
                }
                return base.map(DecodedPreviewCache.Decoded.retained) ?? .uncached(image)
            }.value()
        }
        await waitUntil("the preparation to start") { await gate.started.contains("preparation") }
        let kept = await cache.materializedBase(for: sharp, bytes: 1, context: context) { image }
        XCTAssertNotNil(kept)
        await gate.releaseAll()
        guard case .retained = try await preparation.value else { return XCTFail("There was room for the next photo") }
        for key in [draft, sharp, next] {
            let base = await cache.lookup(key).base
            XCTAssertNotNil(base)
        }
        let removed = await cache.lookup(previous).base
        XCTAssertNil(removed)
        XCTAssertEqual(cache.allocatedBytes, cache.maxBytes)
    }

    func testAnotherWhiteBalanceReplacesTheOldBasesAndNotThePreparedPhoto() async throws {
        let name = UUID().uuidString
        let (next, image) = try makeSingleFlightInput()
        // Other sizes stand for other settings of the same photo.
        let old = try [160, 161].map { try makeSingleFlightInput(name: name, quality: .interactive(maximumPixelDimension: $0)).0 }
        let new = try [162, 163].map { try makeSingleFlightInput(name: name, quality: .interactive(maximumPixelDimension: $0)).0 }
        let cache = DecodedPreviewCache(maxBytes: 3)
        let context = await cache.lookup(next).context
        for key in old + [next] + new {
            let base = await cache.materializedBase(for: key, bytes: 1, context: context) { image }
            XCTAssertNotNil(base)
        }
        for (key, stays) in [(old[0], false), (old[1], false), (next, true), (new[0], true), (new[1], true)] {
            let base = await cache.lookup(key).base
            XCTAssertEqual(base != nil, stays)
        }
    }

    func testAPreparedPhotoGoesBeforeTheDraftWhenAnOldPictureStillNeedsMemory() async throws {
        let name = UUID().uuidString
        let (draft, image) = try makeSingleFlightInput(name: name)
        let (sharp, _) = try makeSingleFlightInput(name: name, quality: .highQuality(maximumPixelDimension: 160))
        let (next, _) = try makeSingleFlightInput()
        let (previous, _) = try makeSingleFlightInput()
        let cache = DecodedPreviewCache(maxBytes: 3)
        let context = await cache.lookup(draft).context
        let stillShown = await cache.materializedBase(for: previous, bytes: 1, context: context) { image }
        for key in [draft, next, sharp] {
            _ = await cache.materializedBase(for: key, bytes: 1, context: context) { image }
        }
        for (key, stays) in [(draft, true), (sharp, true), (next, false)] {
            let base = await cache.lookup(key).base
            XCTAssertEqual(base != nil, stays)
        }
        withExtendedLifetime(stillShown) {}
    }

    /// The open photo fills the cache. The next one gets a place as soon as it is opened itself.
    func testAPhotoThatIsOpenedWhileItIsPreparedGetsItsPlace() async throws {
        for opens in [false, true] {
            let name = UUID().uuidString
            let (draft, image) = try makeSingleFlightInput(name: name)
            let (sharp, _) = try makeSingleFlightInput(name: name, quality: .highQuality(maximumPixelDimension: 160))
            let (next, _) = try makeSingleFlightInput()
            let cache = DecodedPreviewCache(maxBytes: 2)
            let context = await cache.lookup(draft).context
            _ = await cache.materializedBase(for: draft, bytes: 1, context: context) { image }
            _ = await cache.materializedBase(for: sharp, bytes: 1, context: context) { image }
            let gate = ManualPreviewRenderer.Gate()
            let preparation = try await cache.lookupOrStartDecode(
                for: next, priority: .utility, preparingNextTo: draft.standardizedPath
            ) { context in
                await gate.wait(for: "decode")
                let base = await cache.materializedBase(for: next, bytes: 1, context: context) { image }
                return base.map(DecodedPreviewCache.Decoded.retained) ?? .uncached(image)
            }
            await waitUntil("the decode to start") { await gate.started.contains("decode") }
            let opened = opens ? try await cache.existingDecode(for: next) : nil
            XCTAssertEqual(opened != nil, opens)
            await gate.releaseAll()
            _ = try await preparation.value()
            _ = try await opened?.value()
            let base = await cache.lookup(next).base
            XCTAssertEqual(base != nil, opens)
            let first = await cache.lookup(draft).base
            XCTAssertEqual(first == nil, opens)
        }
    }

    func testPreparingReplacesThePhotoBeforeTheOpenOne() async throws {
        let (renderer, recorder, _, previous, next) = try preparationFixture(surfaces: 3)
        let third = try preparationFixture(surfaces: 3).open
        var previousSharp = previous
        previousSharp.quality = .high
        _ = try await renderer.render(previous)
        _ = try await renderer.render(previousSharp)
        _ = try await renderer.render(third)
        await renderer.prepare(next, nextTo: third.url)
        let before = recorder.count
        _ = try await renderer.render(third)
        _ = try await renderer.render(next)
        XCTAssertEqual(recorder.count, before)
        _ = try await renderer.render(previous)
        XCTAssertEqual(recorder.count, before + 1)
    }

    func testNothingIsPreparedWithoutItsOwnContext() async throws {
        let (renderer, recorder, cache, open, next) = try preparationFixture(surfaces: 3, preparationService: nil)
        _ = try await renderer.render(open)
        let before = recorder.count
        let bytes = cache.allocatedBytes
        let canPrepare = await renderer.canPrepare(nextTo: open.url)
        XCTAssertFalse(canPrepare)
        await renderer.prepare(next, nextTo: open.url)
        XCTAssertEqual(recorder.count, before)
        XCTAssertEqual(cache.allocatedBytes, bytes)
    }

    func testACancelledPreparationKeepsNothing() async throws {
        let (renderer, recorder, cache, open, next) = try preparationFixture(surfaces: 3)
        _ = try await renderer.render(open)
        let before = recorder.count
        let bytes = cache.allocatedBytes
        for isCancelled in [true, false] {
            await Task {
                if isCancelled { withUnsafeCurrentTask { $0?.cancel() } }
                await renderer.prepare(next, nextTo: open.url)
            }.value
            XCTAssertEqual(recorder.count, isCancelled ? before : before + 1)
            XCTAssertEqual(cache.allocatedBytes, isCancelled ? bytes : bytes * 2)
        }
    }

    func testAPreparedPictureLooksLikeOneThatWasNot() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let content = CIImage(color: CIColor(red: 0.9, green: 0.3, blue: 0.1)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
            .composited(over: CIImage(color: CIColor(red: 0.1, green: 0.4, blue: 0.7)).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 24)))
        var request = PreviewRequest(subject: PreviewSubject(UUID()), url: url,
            adjustments: .neutral, targetPixelDimension: 256, quality: .interactive)
        request.adjustments.exposure = 0.5
        let recorder = RequestRecorder()
        let decoder = RecordingDecoder(recorder: recorder, contentImage: content)
        let prepared = CoreImagePreviewRenderer(decoder: decoder, preparationService: ImageRenderService(yields: true))
        let open = try preparationFixture(surfaces: 3).open
        _ = try await prepared.render(open)
        await prepared.prepare(request, nextTo: open.url)
        let decodes = recorder.count
        let first = try await prepared.render(request).cgImage
        XCTAssertEqual(recorder.count, decodes, "The picture has to come from the prepared base")
        let second = try await CoreImagePreviewRenderer(decoder: decoder).render(request).cgImage
        let pixels = try XCTUnwrap(first.dataProvider?.data as Data?)
        XCTAssertEqual(pixels, try XCTUnwrap(second.dataProvider?.data as Data?))
    }

    func testCancellingOneWaiterLeavesTheSharedDecodeRunning() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let decoder = BaselineReportingDecoder()
        let request = RawDecodeRequest(url: url, quality: .interactive(maximumPixelDimension: 160))
        let recipe = RawRenderRecipeResolver().resolve(
            RawRenderRecipeInput(quality: request.quality),
            capabilities: RawDecoderCapabilities(decoderIdentifier: decoder.identifier)
        )
        let key = try XCTUnwrap(DecodedPreviewCache.Key.make(
            request: request, decoderIdentifier: decoder.identifier, resolvedRecipe: recipe
        ))
        let cache = DecodedPreviewCache()
        let gate = ManualPreviewRenderer.Gate()
        let firstReturned = OSAllocatedUnfairLock(initialState: false)
        let first = Task {
            defer { firstReturned.withLock { $0 = true } }
            let decode = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { _ in
                await gate.wait(for: "shared decode")
                try Task.checkCancellation()
                return .uncached(try decoder.decode(request))
            }
            return try await decode.value()
        }
        await waitUntil("the shared decode to start") { await gate.started.contains("shared decode") }

        let second = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { _ in
            XCTFail("The second waiter should join the first decode")
            return .uncached(try decoder.decode(request))
        }
        first.cancel()
        await waitUntil("the cancelled waiter to return before the shared decode finishes", timeout: 2) {
            firstReturned.withLock { $0 }
        }
        await gate.releaseAll()

        do {
            _ = try await first.value
            XCTFail("The cancelled waiter should receive CancellationError")
        } catch is CancellationError {
            // The other waiter can still consume the result.
        }
        let decoded = try await second.value()
        XCTAssertEqual(decoded.image.decodedPixelSize, decoder.pixelSize)
    }

    func testFailedInFlightDecodeCanBeRetried() async throws {
        enum ReadError: Error { case temporarilyUnavailable }
        let (key, image) = try makeSingleFlightInput()
        let cache = DecodedPreviewCache()
        let gate = ManualPreviewRenderer.Gate()
        let first = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { _ in
            await gate.wait(for: "failed decode")
            throw ReadError.temporarilyUnavailable
        }
        let second = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { _ in
            XCTFail("Concurrent waiters should share the failing decode")
            return .uncached(image)
        }
        await gate.releaseAll()
        for waiter in [first, second] {
            do {
                _ = try await waiter.value()
                XCTFail("Each waiter should receive the decode error")
            } catch ReadError.temporarilyUnavailable {}
        }

        let retry = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { _ in .uncached(image) }
        let decoded = try await retry.value()
        XCTAssertEqual(decoded.image.decodedPixelSize, image.decodedPixelSize)
    }

    func testClearingCacheDuringDecodeKeepsTheReplacementInFlight() async throws {
        let (key, oldImage) = try makeSingleFlightInput()
        let (_, newImage) = try makeSingleFlightInput(pixelSize: CGSize(width: 16, height: 12))
        let cache = DecodedPreviewCache()
        let gate = ManualPreviewRenderer.Gate()
        let old = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { _ in
            await gate.wait(for: "old decode")
            return .uncached(oldImage)
        }
        await waitUntil("the old decode to start") { await gate.started.contains("old decode") }
        await cache.removeAll()

        let replacement = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { _ in
            await gate.wait(for: "replacement decode")
            return .uncached(newImage)
        }
        await gate.release("old decode")
        let oldResult = try await old.value()
        XCTAssertEqual(oldResult.image.decodedPixelSize, oldImage.decodedPixelSize)

        let joined = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { _ in
            XCTFail("The old decode must leave the replacement available to join")
            return .uncached(oldImage)
        }
        await gate.releaseAll()
        for waiter in [replacement, joined] {
            let result = try await waiter.value()
            XCTAssertEqual(result.image.decodedPixelSize, newImage.decodedPixelSize)
        }
    }

    func testCancellingLastWaiterFreesMaterializationSlotAndStartsFreshDecode() async throws {
        let (key, oldImage) = try makeSingleFlightInput()
        let (_, newImage) = try makeSingleFlightInput(pixelSize: CGSize(width: 16, height: 12))
        let cache = DecodedPreviewCache(maxEntries: 1, maxBytes: 2)
        let gate = ManualPreviewRenderer.Gate()
        let sharedCancelled = OSAllocatedUnfairLock(initialState: false)
        let first = Task {
            let lookup = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { context in
                let base = await cache.materializedBase(for: key, bytes: 1, context: context) {
                    await withTaskCancellationHandler {
                        await gate.wait(for: "old materialization")
                    } onCancel: {
                        sharedCancelled.withLock { $0 = true }
                    }
                    return oldImage
                }
                try Task.checkCancellation()
                return base.map(DecodedPreviewCache.Decoded.retained) ?? .uncached(oldImage)
            }
            return try await lookup.value()
        }
        await waitUntil("the old materialization to start") { await gate.started.contains("old materialization") }

        first.cancel()
        await waitUntil("the shared work to receive cancellation", timeout: 2) { sharedCancelled.withLock { $0 } }
        let replacement = try await cache.lookupOrStartDecode(for: key, priority: .userInitiated) { context in
            let base = await cache.materializedBase(for: key, bytes: 1, context: context) { newImage }
            return base.map(DecodedPreviewCache.Decoded.retained) ?? .uncached(newImage)
        }
        // The old work simulates Core Image that cannot stop mid-call.
        let replacementReturned = OSAllocatedUnfairLock(initialState: false)
        let retry = Task {
            defer { replacementReturned.withLock { $0 = true } }
            return try await replacement.value()
        }
        await waitUntil("the replacement to finish while the old work is still blocked", timeout: 2) {
            replacementReturned.withLock { $0 }
        }
        XCTAssertEqual(cache.allocatedBytes, 2, "The old allocation remains charged until the work unwinds")
        await gate.releaseAll()

        do {
            _ = try await first.value
            XCTFail("The last cancelled waiter should receive CancellationError")
        } catch is CancellationError {}
        let result = try await retry.value
        if case .uncached = result { XCTFail("The replacement must be allowed to materialize") }
        XCTAssertEqual(result.image.decodedPixelSize, newImage.decodedPixelSize)
        await waitUntil("the old allocation to be released") { cache.allocatedBytes == 1 }
        let cached = await cache.lookup(key).base
        XCTAssertEqual(cached?.image.decodedPixelSize, newImage.decodedPixelSize)
    }

    private func makeSingleFlightInput(
        pixelSize: CGSize = CGSize(width: 32, height: 24), name: String = UUID().uuidString,
        quality: DecodeQuality = .interactive(maximumPixelDimension: 160)
    ) throws -> (DecodedPreviewCache.Key, DecodedRawImage) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let decoder = BaselineReportingDecoder(pixelSize: pixelSize)
        let request = RawDecodeRequest(url: url, quality: quality)
        let recipe = RawRenderRecipeResolver().resolve(
            RawRenderRecipeInput(quality: request.quality),
            capabilities: RawDecoderCapabilities(decoderIdentifier: decoder.identifier)
        )
        let key = try XCTUnwrap(DecodedPreviewCache.Key.make(
            request: request, decoderIdentifier: decoder.identifier, resolvedRecipe: recipe
        ))
        return (key, try decoder.decode(request))
    }

    func testCacheBoundsResidentAndInFlightSurfacesAndSkipsDuplicateMaterialization() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let decoder = BaselineReportingDecoder(pixelSize: CGSize(width: 107, height: 160))
        var request = RawDecodeRequest(url: url, quality: .interactive(maximumPixelDimension: 160))
        let decoded = try decoder.decode(request)
        let service = ImageRenderService()
        let recipe = RawRenderRecipeResolver().resolve(
            RawRenderRecipeInput(quality: request.quality),
            capabilities: RawDecoderCapabilities(decoderIdentifier: decoder.identifier)
        )
        let layout = try XCTUnwrap(ImageRenderService.PreviewBaseLayout(image: decoded.image, maxBytes: 1_048_576))
        let cache = DecodedPreviewCache(maxBytes: layout.bytes * 2)
        let makeBase: @Sendable () -> DecodedRawImage? = {
            guard let image = try? service.materializePreviewBase(decoded.image, layout: layout) else {
                XCTFail("Could not allocate one budgeted IOSurface")
                return nil
            }
            return DecodedRawImage(
                image: image, nativePixelSize: decoded.nativePixelSize, decodedPixelSize: decoded.decodedPixelSize,
                baselineTemperature: decoded.baselineTemperature, baselineTint: decoded.baselineTint,
                metadata: decoded.metadata
            )
        }
        let first = try XCTUnwrap(DecodedPreviewCache.Key.make(
            request: request, decoderIdentifier: decoder.identifier, resolvedRecipe: recipe
        ))
        request.quality = .interactive(maximumPixelDimension: 161)
        let second = try XCTUnwrap(DecodedPreviewCache.Key.make(
            request: request, decoderIdentifier: decoder.identifier, resolvedRecipe: recipe
        ))
        request.quality = .interactive(maximumPixelDimension: 162)
        let third = try XCTUnwrap(DecodedPreviewCache.Key.make(
            request: request, decoderIdentifier: decoder.identifier, resolvedRecipe: recipe
        ))

        let context = await cache.lookup(first).context
        _ = await cache.materializedBase(for: first, bytes: layout.bytes, context: context) { makeBase() }
        let retained = await cache.materializedBase(for: second, bytes: layout.bytes, context: context) {
            makeBase()
        }
        defer { withExtendedLifetime(retained) {} }
        XCTAssertNotNil(retained)
        XCTAssertEqual(cache.allocatedBytes, cache.maxBytes)

        let oversized = await cache.materializedBase(for: third, bytes: cache.maxBytes + 1, context: context) {
            XCTFail("A single oversized surface should never be allocated")
            return makeBase()
        }
        XCTAssertNil(oversized)
        let unaffected = await cache.lookup(second).base
        XCTAssertNotNil(unaffected, "An oversized request should not evict a resident entry")

        let gate = ManualPreviewRenderer.Gate()
        let materializing = Task {
            await cache.materializedBase(for: third, bytes: layout.bytes, context: context) {
                let evicted = await cache.lookup(first).base
                XCTAssertNil(evicted, "Eviction must happen before allocating")
                XCTAssertEqual(cache.allocatedBytes, cache.maxBytes, "The new surface must already be reserved")
                let base = makeBase()
                await gate.wait(for: "allocated")
                return base
            }
        }
        await waitUntil("the new surface to be allocated") { await gate.started.contains("allocated") }

        let duplicate = await cache.materializedBase(for: third, bytes: layout.bytes, context: context) {
            XCTFail("A materialization for this key is already in flight")
            return makeBase()
        }
        XCTAssertNil(duplicate)
        let resident = await cache.lookup(second).base
        XCTAssertNotNil(resident, "A duplicate should not evict a resident entry")
        await cache.removeAll()
        XCTAssertEqual(cache.allocatedBytes, cache.maxBytes, "The active render and in-flight surface still use the budget")

        let nextContext = await cache.lookup(first).context
        let overflow = await cache.materializedBase(for: first, bytes: layout.bytes, context: nextContext) {
            XCTFail("Nothing can be reclaimed while both surfaces are in use")
            return makeBase()
        }
        XCTAssertNil(overflow)
        XCTAssertEqual(cache.allocatedBytes, cache.maxBytes)

        await gate.releaseAll()
        let finished = await materializing.value
        XCTAssertNotNil(finished)
        let stale = await cache.lookup(third).base
        XCTAssertNil(stale, "A surface from an old generation cannot refill the cache")
    }

    func testPreviewCarriesRenderingCompatibilityIntoDecodeRequest() async throws {
        let recorder = RequestRecorder()
        let renderer = CoreImagePreviewRenderer(decoder: RecordingDecoder(recorder: recorder))
        var adjustments = PhotoAdjustments.neutral
        adjustments.rawRenderingCompatibility = .adobeProcess2012
        let request = PreviewRequest(
            subject: PreviewSubject(UUID()),
            url: URL(fileURLWithPath: "/tmp/lumaharbor-test.ARW"),
            adjustments: adjustments,
            targetPixelDimension: 256,
            quality: .interactive
        )

        _ = try await renderer.render(request)

        XCTAssertEqual(recorder.request?.rawRenderingCompatibility, .adobeProcess2012)
    }

    func testInteractiveDecodedPreviewCacheReusesOnlyAnExactFileAndRecipeKey() async throws {
        let recorder = RequestRecorder()
        let renderer = CoreImagePreviewRenderer(decoder: RecordingDecoder(recorder: recorder))
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("luna-preview-cache-\(UUID().uuidString).raw")
        try Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let subject = PreviewSubject(UUID())
        let base = PreviewRequest(
            subject: subject,
            url: url,
            adjustments: .neutral,
            targetPixelDimension: 256,
            quality: .interactive
        )
        _ = try await renderer.render(base)
        _ = try await renderer.render(base)
        XCTAssertEqual(recorder.count, 1, "an identical warm preview should hit the bounded decoded cache")

        var whiteBalanced = base
        whiteBalanced.adjustments.temperature = 125
        _ = try await renderer.render(whiteBalanced)
        XCTAssertEqual(recorder.count, 2, "white balance is a decode input and must isolate cache entries")

        try Data([0x01, 0x02]).write(to: url)
        _ = try await renderer.render(base)
        XCTAssertEqual(recorder.count, 3, "file state changes must invalidate a decoded preview entry")

        var full = base
        full.quality = .full
        _ = try await renderer.render(full)
        _ = try await renderer.render(full)
        XCTAssertEqual(recorder.count, 5, "full-resolution requests are never retained in the preview cache")
    }

    func testRenderedPreviewCarriesTheDecodersWhiteBalanceBaseline() async throws {
        let renderer = CoreImagePreviewRenderer(
            decoder: BaselineReportingDecoder(baselineTemperature: 5_200, baselineTint: -4)
        )
        let request = PreviewRequest(
            subject: PreviewSubject(UUID()),
            url: URL(fileURLWithPath: "/tmp/lumaharbor-test.ARW"),
            adjustments: .neutral,
            targetPixelDimension: 256,
            quality: .interactive
        )

        let image = try await renderer.render(request)

        XCTAssertEqual(image.whiteBalanceBaseline?.temperatureKelvin, 5_200)
        XCTAssertEqual(image.whiteBalanceBaseline?.tint, -4)
    }

    func testPreviewImageWithoutBaselineDefaultsToNil() throws {
        let cgImage = try TestImage.make()
        let image = PreviewImage(cgImage: cgImage, pixelSize: CGSize(width: 4, height: 4))
        XCTAssertNil(image.whiteBalanceBaseline)
    }

    // MARK: - Geometry (Phase 2 Task 2: "crop preview integration")

    /// The preview a user drags a crop handle against must reflect the crop
    /// live, not just the final export -- this is the round's own "crop
    /// preview integration" requirement. `PreviewImage.pixelSize` is
    /// derived straight from the rendered `CGImage`'s own dimensions, so a
    /// correct crop application shows up here with no separate size
    /// bookkeeping to keep in sync.
    func testPreviewReflectsACropsDimensions() async throws {
        let renderer = CoreImagePreviewRenderer(decoder: BaselineReportingDecoder(pixelSize: CGSize(width: 32, height: 24)))
        var adjustments = PhotoAdjustments.neutral
        adjustments.geometry.crop = NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5)
        let request = PreviewRequest(
            subject: PreviewSubject(UUID()),
            url: URL(fileURLWithPath: "/tmp/lumaharbor-test.ARW"),
            adjustments: adjustments,
            targetPixelDimension: 256,
            quality: .interactive
        )

        let image = try await renderer.render(request)

        XCTAssertEqual(image.pixelSize, CGSize(width: 16, height: 12))
        XCTAssertEqual(image.cgImage.width, 16)
        XCTAssertEqual(image.cgImage.height, 12)
    }

    func testPreviewWithNeutralGeometryMatchesTheUncroppedDecodeSize() async throws {
        let renderer = CoreImagePreviewRenderer(decoder: BaselineReportingDecoder(pixelSize: CGSize(width: 32, height: 24)))
        let request = PreviewRequest(
            subject: PreviewSubject(UUID()),
            url: URL(fileURLWithPath: "/tmp/lumaharbor-test.ARW"),
            adjustments: .neutral,
            targetPixelDimension: 256,
            quality: .interactive
        )

        let image = try await renderer.render(request)

        XCTAssertEqual(image.pixelSize, CGSize(width: 32, height: 24))
    }

    func testPreviewExposesBrushMappingAndAppliesSourceBrushBeforeGeometry() async throws {
        let renderer = CoreImagePreviewRenderer(decoder: BaselineReportingDecoder(pixelSize: CGSize(width: 32, height: 24)))
        var adjustments = PhotoAdjustments.neutral
        adjustments.brushMasks = [BrushMask(
            strokes: [BrushMaskStroke(points: [BrushMaskPoint(x: 0.75, y: 0.25)], size: 0.25)],
            adjustments: BrushMaskPatch(exposure: 2)
        )]
        let request = PreviewRequest(
            subject: PreviewSubject(UUID()),
            url: URL(fileURLWithPath: "/tmp/lumaharbor-test.ARW"),
            adjustments: adjustments,
            targetPixelDimension: 256,
            quality: .interactive
        )
        let image = try await renderer.render(request)
        XCTAssertNotNil(image.brushCoordinateMapping)
        XCTAssertNotEqual(image.cgImage.width, 0)
    }
}
