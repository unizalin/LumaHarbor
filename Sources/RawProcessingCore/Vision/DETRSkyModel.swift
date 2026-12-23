import CoreGraphics
import CoreImage
@preconcurrency import CoreML
import CoreVideo
import Foundation
import os

/// Gamma-encoded sRGB, 8 bits per channel (0...255 represents 0...1).
/// Rows follow the orientation of the prepared preview.
struct SkyModelInput: @unchecked Sendable {
    let pixels: CVPixelBuffer
    let content: CGRect

    func removingPadding(from mask: SkyCoarseMask, matching primary: SkyCoarseMask) -> SkyCoarseMask {
        let canvas = CGFloat(CVPixelBufferGetWidth(pixels))
        let top = canvas - content.maxY
        let sourceColumns = (0..<primary.width).map {
            Int((content.minX + (CGFloat($0) + 0.5) / CGFloat(primary.width) * content.width) / canvas * CGFloat(mask.width))
        }
        var values: [UInt8] = []
        values.reserveCapacity(primary.pixels.count)
        for y in 0..<primary.height {
            let rowCenter = top + (CGFloat(y) + 0.5) / CGFloat(primary.height) * content.height
            let sourceRow = Int(rowCenter / canvas * CGFloat(mask.height))
            for x in sourceColumns { values.append(mask.value(x: x, y: sourceRow)) }
        }
        return SkyCoarseMask(width: primary.width, height: primary.height, pixels: values)
    }
}

struct SkyModelScores: Sendable {
    enum Encoding: Sendable { case classIDs, probabilities }

    let width: Int
    let height: Int
    let scores: [Float]
    let encoding: Encoding

    var coarseMask: SkyCoarseMask? {
        guard scores.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return nil }
        return SkyCoarseMask(validatingWidth: width, height: height, pixels: scores.map { UInt8(($0 * 255).rounded()) })
    }
}

/// The class number of every cell of one square model input. Rows run from top to bottom.
struct SceneLabels: Sendable {
    let size: Int
    let values: [Int32]

    static let person: Int32 = 1
    static let vehicles: ClosedRange<Int32> = 2...8
    static let sky: Int32 = 187
}

/// A model that can tell people and vehicles apart, not only the sky.
protocol SceneLabelModel: Sendable {
    var inputSize: Int { get }
    func withLabelSession<T: Sendable>(
        _ operation: @escaping @Sendable ((SkyModelInput) throws -> SceneLabels) throws -> T
    ) async throws -> T
}

protocol SkySegmentationModel: Sendable {
    var version: String { get }
    var inputSize: Int { get }
    func withPredictionSession<T: Sendable>(
        _ operation: @escaping @Sendable ((SkyModelInput) throws -> SkyModelScores) throws -> T
    ) async throws -> T
}

struct ModelSkyMaskSource: SkyMaskSource {
    let model: any SkySegmentationModel

    let refinesEdges = true

    var identifier: String {
        "\(model.version)/srgb8-stretch-consistency-v2/\(model.inputSize)/\(SkyForegroundGuard.revision)"
    }

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        try await coarseSkyMask(for: request, needsLetterbox: { SkyMaskConfidence.isSuspicious($0) })
    }

    func coarseSkyMask(
        for request: SkyMaskSourceRequest, needsLetterbox: @escaping @Sendable (SkyCoarseMask) -> Bool
    ) async throws -> SkyCoarseMask? {
        guard let preview = request.preview else { return nil }
        let size = model.inputSize
        do {
            return try await model.withPredictionSession { predict in
                guard let input = Self.modelInput(from: preview, size: size) else { return nil }
                let primaryScores = try predict(input)
                guard let primary = primaryScores.coarseMask else { return nil }
                guard needsLetterbox(primary) else { return Self.acceptedMask(primaryScores, input: input) }
                guard let letterbox = Self.modelInput(from: preview, size: size, letterbox: true),
                      let second = try predict(letterbox).coarseMask else { return nil }

                let aligned = letterbox.removingPadding(from: second, matching: primary)
                guard !SkyMaskConfidence.agrees(primary, with: aligned) else {
                    return Self.acceptedMask(primaryScores, input: input)
                }
                return SkyCoarseMask(
                    width: primary.width, height: primary.height,
                    pixels: Array(repeating: 0, count: primary.pixels.count)
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            // Keep a real detector failure distinct from a valid all-zero
            // prediction. SkyMaskStore turns this into `.detectionFailed`,
            // which the editor exposes as an explicit retry affordance.
            throw error
        }
    }

    private static func acceptedMask(_ scores: SkyModelScores, input: SkyModelInput) -> SkyCoarseMask? {
        guard let mask = scores.coarseMask else { return nil }
        guard case .classIDs = scores.encoding else { return mask }
        return SkyForegroundGuard.suppressForeground(in: input.pixels, mask: mask)
    }

    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let context = CIContext(options: [
        .name: "Sky model input",
        .cacheIntermediates: false
    ])

    static func modelInput(from preview: CIImage, size: Int, letterbox: Bool = false) -> SkyModelInput? {
        let extent = preview.extent
        guard !extent.isInfinite, !extent.isEmpty, size > 0 else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let content: CGRect
        if letterbox {
            let scale = min(bounds.width / extent.width, bounds.height / extent.height)
            let width = max(1, (extent.width * scale).rounded())
            let height = max(1, (extent.height * scale).rounded())
            content = CGRect(
                x: floor((bounds.width - width) / 2), y: floor((bounds.height - height) / 2), width: width, height: height
            )
        } else {
            // Panoramas use the same stretch transform. Their quality is part
            // of the hard-sample gate, independent of the coordinate mapping.
            content = bounds
        }
        var image = preview.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: content.width / extent.width, y: content.height / extent.height))
            .transformed(by: CGAffineTransform(translationX: content.minX, y: content.minY))
            .cropped(to: content)
        if letterbox { image = image.composited(over: CIImage(color: .black).cropped(to: bounds)) }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, size, size, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
        ) == kCVReturnSuccess, let buffer else { return nil }
        context.render(image, to: buffer, bounds: bounds, colorSpace: srgb)
        return SkyModelInput(pixels: buffer, content: content)
    }
}

/// One Core ML job at a time. The serial queue owns each loaded model for
/// both passes and can hand a concurrent prewarm load to a waiting job.
final class DETRSkyModel: SkySegmentationModel, SceneLabelModel, @unchecked Sendable {
    static let assetName = "DETRResnet50SemanticSegmentationF16P8"
    let version = "apple-detr-f16p8-7c771f8867a479d1441ac5fb0a8de31feea76bb6"
    let inputSize = 448
    private static let skyClass = SceneLabels.sky

    private static let prewarmDefaultsKey = "skyModelPrewarmVersion"
    private static let maximumModelRetryCount = 1
    private static let logger = Logger(subsystem: "LumaHarbor", category: "DETRSkyModel")
    private let url: URL
    private let preferences: UserDefaults?
    // A short delay keeps fast loads from flashing the HUD. A slow load still
    // reports progress, even when a prior process recorded this model version.
    private let prewarmProgressDelayNanoseconds: UInt64
    private let queue = DispatchQueue(label: "LumaHarbor.DETRSkyModel", qos: .userInitiated)
    private let state = OSAllocatedUnfairLock(initialState: WorkState())
    // These hooks stay nil in production. Tests use them to inject one
    // transient Core ML failure without replacing the real model.
    private let testLoadFailure: (@Sendable () -> Bool)?
    private let testPredictionFailure: (@Sendable () -> Bool)?
    // Accessed only on queue. Set only when a detection is already waiting.
    private var preloadedModel: MLModel?
#if os(macOS)
    // Accessed only on queue. A model is retained after a successful prewarm
    // or prediction until memory pressure releases it.
    private var retainedModel: MLModel?
#endif
    private let observeModelLoad: @Sendable () -> Void

    private struct WorkState {
        var warming = false
        var warmingID: UInt64 = 0
        var warmed = false
        var detectionJobs = 0
    }

    var isWarmed: Bool {
        state.withLock { $0.warmed }
    }

    private var prewarmVersion: String {
        Self.prewarmVersion(for: version)
    }

    private static func prewarmVersion(for modelVersion: String) -> String {
        "\(modelVersion)|\(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    init(
        url: URL,
        preferences: UserDefaults? = nil,
        observeModelLoad: @escaping @Sendable () -> Void = {},
        testLoadFailure: (@Sendable () -> Bool)? = nil,
        testPredictionFailure: (@Sendable () -> Bool)? = nil,
        testPrewarmProgressDelayNanoseconds: UInt64 = 350_000_000
    ) {
        self.url = url
        self.preferences = preferences
        self.observeModelLoad = observeModelLoad
        self.testLoadFailure = testLoadFailure
        self.testPredictionFailure = testPredictionFailure
        self.prewarmProgressDelayNanoseconds = testPrewarmProgressDelayNanoseconds
    }

    static func modelURL(in directory: URL) -> URL {
        directory.pathExtension == "mlmodelc"
            ? directory
            : directory.appendingPathComponent(assetName).appendingPathExtension("mlmodelc")
    }

    static func installed() -> DETRSkyModel? {
        let override = ProcessInfo.processInfo.environment["LUMAHARBOR_SKY_MODEL_DIR"].flatMap { path in
            path.isEmpty ? nil : modelURL(in: URL(fileURLWithPath: path))
        }
        let bundled = Bundle.main.url(forResource: assetName, withExtension: "mlmodelc")
        guard let url = override ?? bundled, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return DETRSkyModel(url: url, preferences: override == nil ? .standard : nil)
    }

    func prewarm(progress: @escaping @Sendable (Bool) async -> Void) async {
        guard !Task.isCancelled else { return }
        let warmID: UInt64? = state.withLock { state in
            guard !state.warmed, !state.warming else { return nil }
            state.warming = true
            state.warmingID &+= 1
            return state.warmingID
        }
        guard let warmID else { return }
        let didShowProgress = OSAllocatedUnfairLock(initialState: false)
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let progressTask = Task {
            do {
                try await Task.sleep(nanoseconds: self.prewarmProgressDelayNanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled, !cancelled.withLock({ $0 }) else { return }
            didShowProgress.withLock { $0 = true }
            await progress(true)
        }
        do {
            try await withTaskCancellationHandler {
                try await onModelQueue { cancellation in
                    defer {
                        self.state.withLock { state in
                            if state.warmingID == warmID { state.warming = false }
                        }
                    }
                    try Self.checkCancellation(cancellation)
                    guard self.state.withLock({ !$0.warmed }) else { return }
                    var retriesRemaining = Self.maximumModelRetryCount
                    let model = try Self.retryingModelOperation(retriesRemaining: &retriesRemaining) {
                        try Self.checkCancellation(cancellation)
                        return try self.loadModel()
                    } onRetry: { error in
                        try Self.checkCancellation(cancellation)
                        Self.recordModelFailure(error, phase: .loadRetry)
                    }
                    try Self.checkCancellation(cancellation)
                    var committed = false
                    defer {
                        if !committed {
                            self.preloadedModel = nil
#if os(macOS)
                            self.retainedModel = nil
#endif
                            self.markUnwarmed()
                        }
                    }
                    // A real request can arrive while Core ML is loading. Transfer
                    // that load to the request and let its image be the first prediction.
                    if self.state.withLock({ $0.detectionJobs > 0 }) {
                        self.preloadedModel = model
                    } else {
#if os(macOS)
                        // macOS has enough resident memory for the common editor
                        // path. Keep the compiled model warm until pressure asks us
                        // to release it.
                        self.retainedModel = model
#endif
                    }
                    try Self.checkCancellation(cancellation)
                    self.markWarmed()
                    committed = true
                }
            } onCancel: {
                cancelled.withLock { $0 = true }
                progressTask.cancel()
            }
        } catch {
            Self.recordModelFailure(error, phase: .prewarm)
        }
        progressTask.cancel()
        await progressTask.value
        if didShowProgress.withLock({ $0 }) {
            if cancelled.withLock({ $0 }) {
                await Task.detached { await progress(false) }.value
            } else {
                await progress(false)
            }
        }
    }

    func withPredictionSession<T: Sendable>(
        _ operation: @escaping @Sendable ((SkyModelInput) throws -> SkyModelScores) throws -> T
    ) async throws -> T {
        try await withLabelSession { read in
            try operation { input in
                let labels = try read(input)
                return SkyModelScores(
                    width: labels.size, height: labels.size,
                    scores: labels.values.map { $0 == Self.skyClass ? 1 : 0 }, encoding: .classIDs
                )
            }
        }
    }

    /// Reads every class, for callers that also need people and vehicles.
    func withLabelSession<T: Sendable>(
        _ operation: @escaping @Sendable ((SkyModelInput) throws -> SceneLabels) throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        state.withLock { $0.detectionJobs += 1 }
        // Queue bookkeeping also runs for cancelled requests so a model
        // handed over from prewarm is always consumed and released.
        return try await onModelQueue { cancellation in
            defer { self.state.withLock { $0.detectionJobs -= 1 } }
            var activeModel = self.preloadedModel
            self.preloadedModel = nil
            #if os(macOS)
            if activeModel == nil {
                activeModel = self.retainedModel
            }
            #endif
            do {
                try Self.checkCancellation(cancellation)
            } catch {
                self.markUnwarmedIfNoRetainedModel()
                throw error
            }
            var retriesRemaining = Self.maximumModelRetryCount
            if activeModel == nil {
                do {
                    activeModel = try Self.retryingModelOperation(
                        retriesRemaining: &retriesRemaining
                    ) {
                        try Self.checkCancellation(cancellation)
                        return try self.loadModel()
                    } onRetry: { error in
                        try Self.checkCancellation(cancellation)
                        Self.recordModelFailure(error, phase: .loadRetry)
                    }
                } catch {
                    self.markUnwarmedIfNoRetainedModel()
                    throw error
                }
            }
            let didPredict = OSAllocatedUnfairLock(initialState: false)
            do {
                let result = try operation { input in
                    try Self.checkCancellation(cancellation)
                    let labels = try Self.retryingModelOperation(retriesRemaining: &retriesRemaining) {
                        try Self.checkCancellation(cancellation)
                        guard let activeModel else { throw ModelError.noModel }
                        return try self.predict(input, using: activeModel)
                    } onRetry: { error in
                        try Self.checkCancellation(cancellation)
                        Self.recordModelFailure(error, phase: .predictionRetry)
                        // A failed instance must be released before reloading.
#if os(macOS)
                        self.retainedModel = nil
#endif
                        self.markUnwarmed()
                        activeModel = nil
                        try Self.checkCancellation(cancellation)
                        activeModel = try self.loadModel()
                    }
                    try Self.checkCancellation(cancellation)
                    didPredict.withLock { $0 = true }
                    return labels
                }
                #if os(macOS)
                if didPredict.withLock({ $0 }), let activeModel {
                    self.retainedModel = activeModel
                }
                #endif
                if didPredict.withLock({ $0 }) { self.markWarmed() }
                return result
            } catch is CancellationError {
                self.markUnwarmedIfNoRetainedModel()
                throw CancellationError()
            } catch {
                #if os(macOS)
                self.retainedModel = nil
                #endif
                self.markUnwarmed()
                Self.recordModelFailure(error, phase: .prediction)
                throw error
            }
        }
    }

    func releaseRetainedModel() async {
#if os(macOS)
        _ = try? await onModelQueue { _ in
            self.retainedModel = nil
            self.preloadedModel = nil
            self.state.withLock { state in
                state.warmed = false
            }
        }
#endif
    }

    private func onModelQueue<T: Sendable>(
        _ operation: @escaping @Sendable (OSAllocatedUnfairLock<Bool>) throws -> T
    ) async throws -> T {
        let cancellation = OSAllocatedUnfairLock(initialState: false)
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    let result = autoreleasepool { Result { try operation(cancellation) } }
                    continuation.resume(with: result)
                }
            }
        } onCancel: {
            cancellation.withLock { $0 = true }
        }
        try Task.checkCancellation()
        return result
    }

    private static func checkCancellation(_ flag: OSAllocatedUnfairLock<Bool>) throws {
        if flag.withLock({ $0 }) { throw CancellationError() }
    }

    /// Retries only the Core ML operation that failed. The caller owns the
    /// single retry budget for the complete model session.
    static func retryingModelOperation<T>(
        retriesRemaining: inout Int,
        operation: () throws -> T,
        onRetry: (Error) throws -> Void = { _ in }
    ) throws -> T {
        do {
            return try operation()
        } catch {
            guard retriesRemaining > 0, isRetryableModelFailure(error) else { throw error }
            retriesRemaining -= 1
            try onRetry(error)
            return try operation()
        }
    }

    static func isRetryableModelFailure(_ error: Error) -> Bool {
        guard !(error is CancellationError), !(error is ModelError) else { return false }
        let nsError = error as NSError
        if nsError.domain == MLModelErrorDomain {
            return nsError.code == MLModelError.generic.rawValue
        }
        switch nsError.domain {
        case "com.apple.ane", "com.apple.CoreML.ANE", "com.apple.MILCompiler":
            return nsError.code == 0
        default:
            return false
        }
    }

    private enum FailurePhase: String {
        case loadRetry = "load-retry"
        case predictionRetry = "prediction-retry"
        case prediction = "prediction"
        case prewarm = "prewarm"
    }

    private static func recordModelFailure(_ error: Error, phase: FailurePhase) {
        let kind: String
        if error is CancellationError || ((error as NSError).domain == MLModelErrorDomain &&
            (error as NSError).code == MLModelError.predictionCancelled.rawValue) {
            kind = "cancelled"
        } else if error is ModelError {
            kind = "invalid-output"
        } else if isRetryableModelFailure(error) {
            kind = "transient-runtime"
        } else if (error as NSError).domain == MLModelErrorDomain {
            kind = "coreml-nonretryable"
        } else {
            kind = "other"
        }
        logger.error("DETR sky model phase=\(phase.rawValue, privacy: .public) kind=\(kind, privacy: .public)")
    }

    private func markWarmed() {
        let firstLoad = state.withLock { state in
            guard !state.warmed else { return false }
            state.warmed = true
            return true
        }
        if firstLoad { preferences?.set(prewarmVersion, forKey: Self.prewarmDefaultsKey) }
    }

    private func markUnwarmed() {
        state.withLock { $0.warmed = false }
        preferences?.removeObject(forKey: Self.prewarmDefaultsKey)
    }

    private func markUnwarmedIfNoRetainedModel() {
#if os(macOS)
        guard retainedModel == nil else { return }
#endif
        markUnwarmed()
    }

    private func loadModel() throws -> MLModel {
        if testLoadFailure?() == true { throw Self.transientRuntimeError }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let model = try MLModel(contentsOf: url, configuration: configuration)
        observeModelLoad()
        return model
    }

    private func predict(_ input: SkyModelInput, using model: MLModel) throws -> SceneLabels {
        if testPredictionFailure?() == true { throw Self.transientRuntimeError }
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input.pixels)])
        let prediction = try model.prediction(from: features)
        guard let array = prediction.featureValue(for: "semanticPredictions")?.multiArrayValue,
              array.dataType == .int32, array.shape.map(\.intValue) == [inputSize, inputSize]
        else { throw ModelError.invalidOutput }

        let size = inputSize
        let values = try array.withUnsafeBufferPointer(ofType: Int32.self) { labels in
            let strides = array.strides.map(\.intValue)
            guard strides.count == 2,
                  Self.labelStridesFit(size: size, row: strides[0], column: strides[1], count: labels.count)
            else { throw ModelError.invalidOutput }
            var values = [Int32]()
            values.reserveCapacity(size * size)
            for y in 0..<size {
                for x in 0..<size {
                    values.append(labels[y * strides[0] + x * strides[1]])
                }
            }
            return values
        }
        return SceneLabels(size: size, values: values)
    }

    static func labelStridesFit(size: Int, row: Int, column: Int, count: Int) -> Bool {
        guard size > 0, row > 0, column > 0 else { return false }
        let (strideSum, strideOverflow) = row.addingReportingOverflow(column)
        let (lastIndex, indexOverflow) = (size - 1).multipliedReportingOverflow(by: strideSum)
        return !strideOverflow && !indexOverflow && lastIndex < count
    }

    enum ModelError: Error { case invalidOutput, noModel }

    private static let transientRuntimeError = NSError(domain: MLModelErrorDomain, code: MLModelError.generic.rawValue)
}

extension ModelSkyMaskSource {
    static func clearPreprocessingCaches() {
        context.clearCaches()
    }
}
