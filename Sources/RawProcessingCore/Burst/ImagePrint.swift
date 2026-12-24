import CoreGraphics
import Foundation
import ImageIO
import Vision

/// What a small copy of a photo looks like, for telling whether two shots show
/// the same scene. It stays on the device and is never written to a file.
public struct ImagePrint: @unchecked Sendable {
    // The observation is immutable once Vision returned it.
    private let observation: VNFeaturePrintObservation

    static let maximumPixelSize = 512

    /// Reads the preview the camera stored in the RAW file, which is much
    /// faster than decoding the RAW. `nil` when ImageIO finds no picture in it.
    public init?(rawAt url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        self.init(source: source, allowsFullDecode: false)
    }

    /// For the cached grid thumbnail of a photo whose drive is not connected.
    public init?(imageData: Data) {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else { return nil }
        self.init(source: source, allowsFullDecode: true)
    }

    private init?(source: CGImageSource, allowsFullDecode: Bool) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: allowsFullDecode,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        self.init(image: image)
    }

    public init?(image: CGImage) {
        let request = VNGenerateImageFeaturePrintRequest()
        #if targetEnvironment(simulator)
        // Vision has no result in the simulator unless it runs on the CPU, and
        // then all pictures look the same. Judge groups on a device or a Mac.
        if let cpu = (try? request.supportedComputeStageDevices)?[.main]?.first(where: {
            if case .cpu = $0 { return true }
            return false
        }) {
            request.setComputeDevice(cpu, for: .main)
        }
        #endif
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let observation = request.results?.first as? VNFeaturePrintObservation else { return nil }
        self.observation = observation
    }

    /// 0 for the same picture; unrelated pictures are near 1. `nil` when the
    /// two cannot be compared.
    public func distance(to other: ImagePrint) -> Float? {
        var distance: Float = 0
        do {
            try observation.computeDistance(&distance, to: other.observation)
        } catch {
            return nil
        }
        return distance
    }
}
