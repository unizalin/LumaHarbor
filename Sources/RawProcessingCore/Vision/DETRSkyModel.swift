import CoreGraphics
import CoreImage
@preconcurrency import CoreML
import CoreVideo
import Foundation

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
    func predict(_ input: SkyModelInput) async throws -> SkyModelScores
}

struct ModelSkyMaskSource: SkyMaskSource {
    let model: any SkySegmentationModel

    let refinesEdges = true

    var identifier: String { "\(model.version)/srgb8-stretch-consistency-v2/\(model.inputSize)" }

    func coarseSkyMask(for request: SkyMaskSourceRequest) async throws -> SkyCoarseMask? {
        guard let preview = request.preview,
              let input = Self.modelInput(from: preview, size: model.inputSize) else { return nil }
        do {
            let scores = try await model.predict(input)
            try Task.checkCancellation()
            guard let primary = scores.coarseMask else { return nil }
            guard SkyMaskConfidence.isSuspicious(primary) else { return primary }

            let empty = SkyCoarseMask(
                width: primary.width, height: primary.height, pixels: Array(repeating: 0, count: primary.pixels.count)
            )
            try Task.checkCancellation()
            guard let letterbox = Self.modelInput(from: preview, size: model.inputSize, letterbox: true) else { return empty }
            let second: SkyCoarseMask?
            do {
                second = try await model.predict(letterbox).coarseMask
            } catch {
                try Task.checkCancellation()
                return empty
            }
            try Task.checkCancellation()
            guard let second else { return empty }
            let aligned = letterbox.removingPadding(from: second, matching: primary)
            return SkyMaskConfidence.agrees(primary, with: aligned) ? primary : empty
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
        var image = preview
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: content.width / extent.width, y: content.height / extent.height))
            .transformed(by: CGAffineTransform(translationX: content.minX, y: content.minY))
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
            if !warmed, !Task.isCancelled,
               let input = ModelSkyMaskSource.modelInput(from: dummy, size: inputSize) {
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
                var scores = [Float]()
                scores.reserveCapacity(size * size)
                for y in 0..<size {
                    for x in 0..<size {
                        scores.append(labels[y * rowStride + x * columnStride] == Self.skyClass ? 1 : 0)
                    }
                }
                return scores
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
