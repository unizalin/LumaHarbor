import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// The production `PreviewRendering`: decode → adjust → render.
///
/// Cancellation is checked between every stage. A full-frame RAW decode is the
/// expensive part, so bailing out before it starts is what keeps rapid photo
/// switching from queueing minutes of dead work (spec §11).
public struct CoreImagePreviewRenderer: PreviewRendering {
    private let decoder: any RawDecoding
    private let pipeline: AdjustmentPipeline
    private let renderService: ImageRenderService
    private let preparationService: ImageRenderService?
    private let brushRenderObserverFactory: @Sendable () -> BrushMaskRenderObserver?
    private let stageTimingObserver: @Sendable (PreviewStageTimings) -> Void
    private let decodedPreviewCache: DecodedPreviewCache
    package let skyMaskStore: SkyMaskStore

    /// - Parameter preparationService: Decodes photos before they are opened. It
    ///   needs a context of its own, or the open photo has to wait for it.
    ///   Without one, no photo is prepared.
    public init(
        decoder: any RawDecoding = CoreImageRawDecoder(),
        pipeline: AdjustmentPipeline = AdjustmentPipeline(),
        renderService: ImageRenderService = ImageRenderService(),
        preparationService: ImageRenderService? = nil,
        skyMaskStore: SkyMaskStore = .shared
    ) {
        self.decoder = decoder
        self.pipeline = pipeline
        self.renderService = renderService
        self.preparationService = preparationService
        self.brushRenderObserverFactory = { nil }
        self.stageTimingObserver = { _ in }
        self.decodedPreviewCache = DecodedPreviewCache()
        self.skyMaskStore = skyMaskStore
    }

    internal init(
        decoder: any RawDecoding,
        pipeline: AdjustmentPipeline = AdjustmentPipeline(),
        renderService: ImageRenderService = ImageRenderService(),
        preparationService: ImageRenderService? = nil,
        brushRenderObserverFactory: @escaping @Sendable () -> BrushMaskRenderObserver?,
        stageTimingObserver: @escaping @Sendable (PreviewStageTimings) -> Void = { _ in },
        decodedPreviewCache: DecodedPreviewCache = DecodedPreviewCache(),
        skyMaskStore: SkyMaskStore = .shared
    ) {
        self.decoder = decoder
        self.pipeline = pipeline
        self.renderService = renderService
        self.preparationService = preparationService
        self.brushRenderObserverFactory = brushRenderObserverFactory
        self.stageTimingObserver = stageTimingObserver
        self.decodedPreviewCache = decodedPreviewCache
        self.skyMaskStore = skyMaskStore
    }

    internal init(
        decoder: any RawDecoding,
        pipeline: AdjustmentPipeline = AdjustmentPipeline(),
        renderService: ImageRenderService = ImageRenderService(),
        stageTimingObserver: @escaping @Sendable (PreviewStageTimings) -> Void
    ) {
        self.init(
            decoder: decoder,
            pipeline: pipeline,
            renderService: renderService,
            brushRenderObserverFactory: { nil },
            stageTimingObserver: stageTimingObserver
        )
    }

    /// Drops retained decoded previews after a source/library change or an
    /// explicit memory-pressure boundary. File identity is also part of every
    /// cache key, so ordinary edits naturally miss without requiring callers
    /// to remember invalidation.
    public func clearDecodedPreviewCache() async {
        await decodedPreviewCache.removeAll()
    }

    public func render(_ request: PreviewRequest) async throws -> PreviewImage {
        try Task.checkCancellation()

        let parameters = AdjustmentMapping.renderParameters(for: request.adjustments)
        let isDrag = request.quality == .interactive && request.isContinuousGesture
        let decodeWhiteBalance = (isDrag ? request.dragWhiteBalanceAnchor : nil) ?? parameters.whiteBalance
        let (decodeRequest, recipe, cacheKey) = decodePlan(for: request, whiteBalance: decodeWhiteBalance)

        // Spec §11: never decode, hash or encode on the main thread.
        let decoder = self.decoder
        let pipeline = self.pipeline
        let renderService = self.renderService.configured(for: recipe)
        let brushRenderObserver = brushRenderObserverFactory()
        let decodedPreviewCache = self.decodedPreviewCache

        let stageTimingObserver = self.stageTimingObserver
        let priority: TaskPriority = request.quality == .interactive ? .userInitiated : .utility
        return try await runOffActor(priority: priority) {
            let stageCollector = PreviewStageTimingCollector()
            let totalStart = DispatchTime.now().uptimeNanoseconds
            defer {
                var timings = PreviewStageTimings()
                timings.rawDecode = stageCollector.duration(for: .rawDecode)
                timings.globalAdjustmentGraph = stageCollector.duration(for: .globalAdjustmentGraph)
                timings.validationSampling = stageCollector.duration(for: .validationSampling)
                timings.coverageRaster = stageCollector.duration(for: .coverageRaster)
                timings.perMaskAdjustmentBlend = stageCollector.duration(for: .perMaskAdjustmentBlend)
                timings.finalMakeCGImage = stageCollector.duration(for: .finalMakeCGImage)
                timings.totalMaterialized = Double(
                    DispatchTime.now().uptimeNanoseconds - totalStart
                ) / 1_000_000_000
                stageTimingObserver(timings)
            }
            try Task.checkCancellation()
            let decodeStart = DispatchTime.now().uptimeNanoseconds
            let base: DecodedPreviewCache.Decoded
            if request.usesExistingDecodeOnly {
                guard let cacheKey, let lookup = try await decodedPreviewCache.existingDecode(for: cacheKey) else {
                    throw PreviewDecodeNotCached()
                }
                base = try await lookup.value()
            } else if let cacheKey {
                let lookup = try await Self.startDecode(
                    decodeRequest, for: cacheKey, in: decodedPreviewCache,
                    decoder: decoder, renderService: renderService, priority: priority
                )
                base = try await lookup.value()
            } else {
                base = .uncached(try decoder.decode(decodeRequest))
            }
            defer { withExtendedLifetime(base) {} }
            var decoded = base.image
            var renderRecipe = decoded.rawRenderRecipe ?? recipe
            if cacheKey?.sharesNativeSystemBase == true {
                // Rebuild request-specific metadata regardless of which render
                // filled the shared native base.
                renderRecipe = recipe
                if let profile = request.cameraProfileRequest {
                    renderRecipe = RawRenderRecipeResolver().resolvingCameraProfile(
                        in: renderRecipe, request: profile,
                        cameraMake: decoded.metadata.cameraMake, cameraModel: decoded.metadata.cameraModel
                    )
                }
                renderRecipe = renderRecipe.addingDiagnostics(
                    decoded.rawRenderRecipe?.diagnostics.filter { $0.code == .metadataFallback } ?? []
                )
            }
            let skyInput: SkyMaskSourceRequest?
            if request.capturesSkyMaskInput {
                switch base {
                case .retained(let retained):
                    skyInput = SkyMaskSourceRequest(
                        url: request.url, preview: decoded.image, recipe: renderRecipe, retainedBase: retained
                    )
                case .uncached:
                    // Reuse one evaluated decode even when the bounded cache
                    // declined this opening frame. Never hand a lazy RAW graph
                    // to the detector as a second consumer of that decode.
                    let layout = ImageRenderService.PreviewBaseLayout(
                        image: decoded.image, maxBytes: decodedPreviewCache.maxBytes
                    )
                    let materialized = layout.flatMap { try? renderService.materializePreviewBase(decoded.image, layout: $0) }
                    if let materialized { decoded = decoded.replacingImage(materialized) }
                    skyInput = SkyMaskSourceRequest(url: request.url, preview: materialized, recipe: renderRecipe)
                }
            } else {
                skyInput = nil
            }
            stageCollector.record(.rawDecode, start: decodeStart, end: DispatchTime.now().uptimeNanoseconds)

            try Task.checkCancellation()
            let globalStart = DispatchTime.now().uptimeNanoseconds
            if isDrag,
               decoded.image.extent.width >= 2, decoded.image.extent.height >= 2 {
                let scaled = decoded.image.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
                let outputSize = GeometryRenderer.appliedPixelSize(
                    of: scaled.extent.size, geometry: request.adjustments.geometry
                )
                // Keep the full base when the crop would round to zero pixels.
                if outputSize.width >= 1, outputSize.height >= 1 {
                    decoded = decoded.replacingImage(scaled)
                }
            }
            let adjustmentInput = try Self.applyingWhiteBalanceDelta(
                from: decodeWhiteBalance, to: parameters.whiteBalance, decoded: decoded, url: request.url
            )
            let adjusted = pipeline.apply(
                parameters,
                to: adjustmentInput,
                recipe: renderRecipe,
                scaleFactor: decoded.scaleFactor
            )
            stageCollector.record(.globalAdjustmentGraph, start: globalStart, end: DispatchTime.now().uptimeNanoseconds)
            let brushMapping: BrushCoordinateMapping? = try GeometryRenderer.brushCoordinateMapping(
                sourceExtent: decoded.image.extent,
                geometry: request.adjustments.geometry
            )
            let withBrushMasks = try await BrushMaskRenderer._applyValidatedAsync(
                request.adjustments.brushMasks,
                to: adjusted,
                mapping: brushMapping,
                recipe: renderRecipe,
                scaleFactor: decoded.scaleFactor,
                observer: brushRenderObserver,
                stageIntervalObserver: { interval in stageCollector.record(interval) }
            )
            let withGeometry = GeometryRenderer.apply(request.adjustments.geometry, to: withBrushMasks)
            let skyMask = LocalAdjustmentRenderer.usesSkyMask(request.adjustments.localAdjustments)
                ? request.skyMask?.renderMask(
                    sourceExtent: decoded.image.extent, geometry: request.adjustments.geometry,
                    lens: parameters.lensCorrection, guide: decoded.image
                )
                : nil
            let withLocalAdjustments = LocalAdjustmentRenderer.apply(
                request.adjustments.localAdjustments, to: withGeometry, scaleFactor: decoded.scaleFactor,
                skyMask: skyMask, skyMaskStrength: request.skyMaskStrength
            )
            let withPreviewOptions = ProfessionalPreviewRenderer.apply(request.previewOptions, to: withLocalAdjustments)

            try Task.checkCancellation()
            let materializeStart = DispatchTime.now().uptimeNanoseconds
            let cgImage = try renderService.makeCGImage(withPreviewOptions)
            stageCollector.record(.finalMakeCGImage, start: materializeStart, end: DispatchTime.now().uptimeNanoseconds)

            var result = PreviewImage(
                cgImage: cgImage,
                pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
                whiteBalanceBaseline: RawWhiteBalanceBaseline(
                    temperatureKelvin: decoded.baselineTemperature,
                    tint: decoded.baselineTint
                ),
                rawRenderRecipe: renderRecipe,
                brushCoordinateMapping: brushMapping
            )
            result.skyMaskInput = skyInput
            if request.capturesFirstEditFrame {
                result.firstEditFrame = FirstEditFrame.make(from: withLocalAdjustments, scaleFactor: decoded.scaleFactor)
            }
            return result
        }
    }

    private func decodePlan(
        for request: PreviewRequest, whiteBalance: RawWhiteBalance
    ) -> (request: RawDecodeRequest, recipe: ResolvedRawRenderRecipe, key: DecodedPreviewCache.Key?) {
        let recipe = RawRenderRecipeResolver().resolve(
            RawRenderRecipeInput(
                policy: request.adjustments.rawRenderingCompatibility,
                quality: request.decodeQuality,
                whiteBalance: whiteBalance,
                lensCorrection: request.adjustments.lensCorrection,
                cameraProfileRequest: request.cameraProfileRequest
            ),
            capabilities: RawDecoderCapabilities(decoderIdentifier: decoder.identifier)
        )
        let decodeRequest = RawDecodeRequest(
            url: request.url,
            quality: request.decodeQuality,
            whiteBalance: whiteBalance,
            lensCorrection: request.adjustments.lensCorrection,
            rawRenderingCompatibility: request.adjustments.rawRenderingCompatibility,
            cameraProfileRequest: request.cameraProfileRequest,
            rawRenderRecipe: recipe
        )
        return (decodeRequest, recipe, DecodedPreviewCache.Key.make(
            request: decodeRequest, decoderIdentifier: decoder.identifier, resolvedRecipe: recipe
        ))
    }

    private static func startDecode(
        _ request: RawDecodeRequest, for key: DecodedPreviewCache.Key, in cache: DecodedPreviewCache,
        decoder: any RawDecoding, renderService: ImageRenderService, priority: TaskPriority,
        preparingNextTo openPath: String? = nil
    ) async throws -> DecodedPreviewCache.DecodeLookup {
        try await cache.lookupOrStartDecode(for: key, priority: priority, preparingNextTo: openPath) { context in
            let fresh = try decoder.decode(request)
            try Task.checkCancellation()
            guard let layout = ImageRenderService.PreviewBaseLayout(
                image: fresh.image, maxBytes: cache.maxBytes
            ) else { return .uncached(fresh) }
            let retained = await cache.materializedBase(for: key, bytes: layout.bytes, context: context) {
                guard !Task.isCancelled,
                      let image = try? renderService.materializePreviewBase(fresh.image, layout: layout)
                else { return nil }
                return fresh.replacingImage(image)
            }
            return retained.map(DecodedPreviewCache.Decoded.retained) ?? .uncached(fresh)
        }
    }

    private static func applyingWhiteBalanceDelta(
        from anchor: RawWhiteBalance, to target: RawWhiteBalance, decoded: DecodedRawImage, url: URL
    ) throws -> CIImage {
        guard anchor != target else { return decoded.image }
        let temperature = decoded.baselineTemperature
        let tint = decoded.baselineTint
        let anchored = try CoreImageRawDecoder.checkedWhiteBalance(
            anchor, baselineTemperature: temperature, baselineTint: tint, url: url
        )
        let requested = try CoreImageRawDecoder.checkedWhiteBalance(
            target, baselineTemperature: temperature, baselineTint: tint, url: url
        )
        guard anchored != requested else { return decoded.image }

        // Simulate changing which illuminant is neutralized. A higher
        // requested RAW temperature produces a warmer displayed image.
        let filter = CIFilter.temperatureAndTint()
        filter.inputImage = decoded.image
        filter.neutral = CIVector(x: temperature + requested.temperatureOffsetKelvin, y: tint + requested.tintOffset)
        filter.targetNeutral = CIVector(x: temperature + anchored.temperatureOffsetKelvin, y: tint + anchored.tintOffset)
        return filter.outputImage ?? decoded.image
    }
}

extension CoreImagePreviewRenderer: PreviewPreparing {
    package func canPrepare(nextTo openPhoto: URL) async -> Bool {
        guard preparationService != nil else { return false }
        return await decodedPreviewCache.hasRoomToPrepare(nextTo: openPhoto.standardizedFileURL.path)
    }

    package func prepare(_ request: PreviewRequest, nextTo openPhoto: URL) async {
        let whiteBalance = AdjustmentMapping.renderParameters(for: request.adjustments).whiteBalance
        let (decodeRequest, recipe, key) = decodePlan(for: request, whiteBalance: whiteBalance)
        guard let key, let preparationService else { return }
        _ = try? await Self.startDecode(
            decodeRequest, for: key, in: decodedPreviewCache, decoder: decoder,
            renderService: preparationService.configured(for: recipe), priority: .utility,
            preparingNextTo: openPhoto.standardizedFileURL.path
        ).value()
    }
}

private extension DecodedRawImage {
    func replacingImage(_ image: CIImage) -> Self {
        Self(image: image, nativePixelSize: nativePixelSize, decodedPixelSize: image.extent.size,
             baselineTemperature: baselineTemperature, baselineTint: baselineTint,
             metadata: metadata, rawRenderRecipe: rawRenderRecipe)
    }
}
