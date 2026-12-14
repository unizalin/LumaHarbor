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

    var identifier: String { "\(model.version)/srgb8-stretch-consistency-v2/\(model.inputSize)" }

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
                guard let input = Self.modelInput(from: preview, size: size),
                      let primary = try predict(input).coarseMask else { return nil }
                guard needsLetterbox(primary) else { return primary }
                guard let letterbox = Self.modelInput(from: preview, size: size, letterbox: true),
                      let second = try predict(letterbox).coarseMask else { return nil }

                let aligned = letterbox.removingPadding(from: second, matching: primary)
                guard !SkyMaskConfidence.agrees(primary, with: aligned) else { return primary }
                return SkyCoarseMask(
                    width: primary.width, height: primary.height,
                    pixels: Array(repeating: 0, count: primary.pixels.count)
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return nil
        }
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
final class DETRSkyModel: SkySegmentationModel, @unchecked Sendable {
    static let assetName = "DETRResnet50SemanticSegmentationF16P8"
    let version = "apple-detr-f16p8-7c771f8867a479d1441ac5fb0a8de31feea76bb6"
    let inputSize = 448
    private static let skyClass: Int32 = 187

    private static let prewarmDefaultsKey = "skyModelPrewarmVersion"
    private let url: URL
    private let preferences: UserDefaults?
    private let queue = DispatchQueue(label: "LumaHarbor.DETRSkyModel", qos: .userInitiated)
    private let state = OSAllocatedUnfairLock(initialState: WorkState())
    // Accessed only on queue. Set only when a detection is already waiting.
    private var preloadedModel: MLModel?

    private struct WorkState {
        var warming = false
        var warmed = false
        var detectionJobs = 0
    }

    private var prewarmVersion: String {
        "\(version)|\(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    init(url: URL, preferences: UserDefaults? = nil) {
        self.url = url
        self.preferences = preferences
        let warmed = preferences?.string(forKey: Self.prewarmDefaultsKey) == prewarmVersion
        state.withLock { $0.warmed = warmed }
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

    func prewarm(progress: @Sendable (Bool) async -> Void) async {
        guard !Task.isCancelled else { return }
        let shouldWarm = state.withLock { state in
            guard !state.warmed, !state.warming, state.detectionJobs == 0 else { return false }
            state.warming = true
            return true
        }
        guard shouldWarm else { return }
        await progress(true)
        _ = try? await onModelQueue { cancellation in
            try Self.checkCancellation(cancellation)
            guard self.state.withLock({ !$0.warmed && $0.detectionJobs == 0 }) else { return }
            let model = try self.loadModel()
            self.markWarmed()
            // A real request can arrive while Core ML is loading. Transfer
            // that load to the request and let its image be the first prediction.
            if self.state.withLock({ $0.detectionJobs > 0 }) { self.preloadedModel = model }
        }
        state.withLock { $0.warming = false }
        await progress(false)
    }

    func withPredictionSession<T: Sendable>(
        _ operation: @escaping @Sendable ((SkyModelInput) throws -> SkyModelScores) throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        state.withLock { $0.detectionJobs += 1 }
        // Queue bookkeeping also runs for cancelled requests so a model
        // handed over from prewarm is always consumed and released.
        return try await onModelQueue { cancellation in
            defer { self.state.withLock { $0.detectionJobs -= 1 } }
            let preloaded = self.preloadedModel
            self.preloadedModel = nil
            try Self.checkCancellation(cancellation)
            let model = try preloaded ?? self.loadModel()
            self.markWarmed()
            return try operation { input in
                try Self.checkCancellation(cancellation)
                let scores = try self.predict(input, using: model)
                try Self.checkCancellation(cancellation)
                return scores
            }
        }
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

    private func markWarmed() {
        let firstLoad = state.withLock { state in
            guard !state.warmed else { return false }
            state.warmed = true
            return true
        }
        if firstLoad { preferences?.set(prewarmVersion, forKey: Self.prewarmDefaultsKey) }
    }

    private func loadModel() throws -> MLModel {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        return try MLModel(contentsOf: url, configuration: configuration)
    }

    private func predict(_ input: SkyModelInput, using model: MLModel) throws -> SkyModelScores {
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input.pixels)])
        let prediction = try model.prediction(from: features)
        guard let array = prediction.featureValue(for: "semanticPredictions")?.multiArrayValue,
              array.dataType == .int32, array.shape.map(\.intValue) == [inputSize, inputSize]
        else { throw ModelError.invalidOutput }

        let size = inputSize
        let scores = try array.withUnsafeBufferPointer(ofType: Int32.self) { labels in
            let strides = array.strides.map(\.intValue)
            guard strides.count == 2,
                  Self.labelStridesFit(size: size, row: strides[0], column: strides[1], count: labels.count)
            else { throw ModelError.invalidOutput }
            var scores = [Float]()
            scores.reserveCapacity(size * size)
            for y in 0..<size {
                for x in 0..<size {
                    scores.append(labels[y * strides[0] + x * strides[1]] == Self.skyClass ? 1 : 0)
                }
            }
            return scores
        }
        return SkyModelScores(width: size, height: size, scores: scores, encoding: .classIDs)
    }

    static func labelStridesFit(size: Int, row: Int, column: Int, count: Int) -> Bool {
        guard size > 0, row > 0, column > 0 else { return false }
        let (strideSum, strideOverflow) = row.addingReportingOverflow(column)
        let (lastIndex, indexOverflow) = (size - 1).multipliedReportingOverflow(by: strideSum)
        return !strideOverflow && !indexOverflow && lastIndex < count
    }

    private enum ModelError: Error { case invalidOutput }
}

extension ModelSkyMaskSource {
    static func clearPreprocessingCaches() {
        context.clearCaches()
    }
}
