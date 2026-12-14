import CoreGraphics
import CoreImage
@preconcurrency import CoreML
import CoreVideo
import Foundation

/// Gamma-encoded sRGB, 8 bits per channel (0...255 represents 0...1).
/// Rows follow the orientation of the prepared preview.
struct SkyModelInput: @unchecked Sendable {
    let pixels: CVPixelBuffer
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
    func predict(_ input: SkyModelInput) async throws -> SkyModelScores
}

struct ModelSkyMaskSource: SkyMaskSource {
    let model: any SkySegmentationModel

    let refinesEdges = true

    var identifier: String { "\(model.version)/srgb8-stretch-v1/\(model.inputSize)" }

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        guard let preview = request.preview,
              let input = Self.modelInput(from: preview, size: model.inputSize) else { return nil }
        do {
            let scores = try await model.predict(input)
            try Task.checkCancellation()
            return scores.coarseMask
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

    static func modelInput(from preview: CIImage, size: Int) -> SkyModelInput? {
        let extent = preview.extent
        guard !extent.isInfinite, !extent.isEmpty, size > 0 else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let image = preview
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: bounds.width / extent.width, y: bounds.height / extent.height))
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, size, size, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
        ) == kCVReturnSuccess, let buffer else { return nil }
        context.render(image, to: buffer, bounds: bounds, colorSpace: srgb)
        return SkyModelInput(pixels: buffer)
    }
}

/// One Core ML invocation at a time, with no resident model between jobs.
/// The first load/dummy prediction lets Core ML populate its device cache.
actor DETRSkyModel: SkySegmentationModel {
    static let assetName = "DETRResnet50SemanticSegmentationF16P8"
    nonisolated let version = "apple-detr-f16p8-7c771f8867a479d1441ac5fb0a8de31feea76bb6"
    nonisolated let inputSize = 448
    private static let skyClass: Int32 = 187

    private let url: URL
    private var warming = false
    private var warmed = false

    init(url: URL) {
        self.url = url
    }

    nonisolated static func modelURL(in directory: URL) -> URL {
        directory.pathExtension == "mlmodelc"
            ? directory
            : directory.appendingPathComponent(assetName).appendingPathExtension("mlmodelc")
    }

    nonisolated static func installed() -> DETRSkyModel? {
        let override = ProcessInfo.processInfo.environment["LUMAHARBOR_SKY_MODEL_DIR"].flatMap { path in
            path.isEmpty ? nil : modelURL(in: URL(fileURLWithPath: path))
        }
        let bundled = Bundle.main.url(forResource: assetName, withExtension: "mlmodelc")
        guard let url = override ?? bundled, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return DETRSkyModel(url: url)
    }

    func prewarm(progress: @Sendable (Bool) async -> Void) async {
        guard !warmed, !warming, !Task.isCancelled else { return }
        warming = true
        await progress(true)
        do {
            let dummy = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: inputSize, height: inputSize))
            if let input = ModelSkyMaskSource.modelInput(from: dummy, size: inputSize) {
                _ = try predict(input)
            }
        } catch {
            // Discovery remains available for a later retry.
        }
        warming = false
        await progress(false)
    }

    func predict(_ input: SkyModelInput) throws -> SkyModelScores {
        try Task.checkCancellation()
        defer { ModelSkyMaskSource.clearPreprocessingCaches() }
        return try autoreleasepool {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuAndNeuralEngine
            let model = try MLModel(contentsOf: url, configuration: configuration)
            try Task.checkCancellation()
            let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input.pixels)])
            let prediction = try model.prediction(from: features)
            try Task.checkCancellation()
            guard let array = prediction.featureValue(for: "semanticPredictions")?.multiArrayValue,
                  array.dataType == .int32, array.shape.map(\.intValue) == [inputSize, inputSize]
            else { throw ModelError.invalidOutput }

            let size = inputSize
            let scores: [Float] = array.withUnsafeBufferPointer(ofType: Int32.self) { labels in
                let rowStride = array.strides[0].intValue
                let columnStride = array.strides[1].intValue
                return (0..<size).flatMap { y in
                    (0..<size).map { x in labels[y * rowStride + x * columnStride] == Self.skyClass ? 1 : 0 }
                }
            }
            warmed = true
            return SkyModelScores(width: size, height: size, scores: scores, encoding: .classIDs)
        }
    }

    private enum ModelError: Error { case invalidOutput }
}

extension ModelSkyMaskSource {
    static func clearPreprocessingCaches() {
        context.clearCaches()
    }
}
