import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision

/// What a photo says about the eyes and the sharpness of the people in it.
/// It is worked out on the device and never written to a file.
public struct FaceCheck: @unchecked Sendable {
    public struct Face: Equatable, Sendable {
        public let hasClosedEyes: Bool
        /// Fine detail compared with the contrast of the face. `nil` when the
        /// face is too small to judge.
        public let sharpness: Double?

        public init(hasClosedEyes: Bool, sharpness: Double?) {
            self.hasClosedEyes = hasClosedEyes
            self.sharpness = sharpness
        }
    }

    /// The people the photo is about, largest first.
    public let faces: [Face]
    /// Only these people, small enough for a strip.
    public let facesImage: CGImage?
    /// The same measure for the sharpest parts of the whole photo.
    public let sharpness: Double

    public init(faces: [Face], facesImage: CGImage? = nil, sharpness: Double) {
        self.faces = faces
        self.facesImage = facesImage
        self.sharpness = sharpness
    }

    /// Reads the preview the camera stored in the RAW file. Without one the
    /// system makes a small picture of the photo itself, which takes longer.
    public init?(rawAt url: URL) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        self.init(image: image)
    }

    /// Runs away from the caller's actor, because it takes tens of milliseconds.
    public static func load(rawAt url: URL?) async -> FaceCheck? {
        url.flatMap { url in autoreleasepool { FaceCheck(rawAt: url) } }
    }

    private static let maximumPixelSize = 2_048
    /// Smaller faces do not show enough of the eyes.
    private static let minimumFaceSize: CGFloat = 80
    static let facesImageHeight: CGFloat = 320

    public init(image: CGImage) {
        let handler = VNImageRequestHandler(cgImage: image)
        let find = VNDetectFaceRectanglesRequest()
        find.runsInSimulator()
        try? handler.perform([find])
        let found = (find.results ?? []).sorted { $0.boundingBox.width > $1.boundingBox.width }
        // People in the background say nothing about the photo.
        let people = found.filter { $0.boundingBox.width >= (found.first?.boundingBox.width ?? 0) / 2 }

        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.runsInSimulator()
        landmarks.inputFaceObservations = people
        if !people.isEmpty { try? handler.perform([landmarks]) }

        let size = CGSize(width: image.width, height: image.height)
        /// With the origin at the top left, like the pixels of the image.
        let boxes = people.map { person in
            let box = person.boundingBox
            return CGRect(
                x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                width: box.width * size.width, height: box.height * size.height
            )
        }
        faces = zip(people, boxes).map { person, box in
            guard box.width >= Self.minimumFaceSize else { return Face(hasClosedEyes: false, sharpness: nil) }
            let eyes = landmarks.results?.first { $0.uuid == person.uuid }?.landmarks
            return Face(
                hasClosedEyes: abs(person.yaw?.doubleValue ?? 0) < 0.9
                    && Self.isNarrow(eyes?.leftEye, in: size) && Self.isNarrow(eyes?.rightEye, in: size)
                    && Self.blinks(box, in: image),
                sharpness: image.cropping(to: box.integral).flatMap(Self.sharpness(ofFace:))
            )
        }
        facesImage = Self.crop(image, to: boxes)
        sharpness = Self.sharpness(of: image)
    }

    // MARK: - Eyes

    /// Two different methods have to agree, because each of them is wrong for
    /// some open eyes. A face from the side is left out: there both often are.
    private static func isNarrow(_ eye: VNFaceLandmarkRegion2D?, in size: CGSize) -> Bool {
        let points = eye?.pointsInImage(imageSize: size) ?? []
        guard let start = points.min(by: { $0.x < $1.x }), let end = points.max(by: { $0.x < $1.x }) else { return false }
        let line = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let length = hypot(line.dx, line.dy)
        guard length >= 1 else { return false }
        let distances = points.map { (($0.x - start.x) * line.dy - ($0.y - start.y) * line.dx) / length }
        return (distances.max()! - distances.min()!) / length < 0.2
    }

    /// Safe to share between threads, and costly to make.
    private static let context = CIContext()

    private static func blinks(_ box: CGRect, in image: CGImage) -> Bool {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let area = box.insetBy(dx: -box.width * 0.6, dy: -box.height * 0.6).intersection(bounds).integral
        guard let crop = image.cropping(to: area),
              let detector = CIDetector(
                  ofType: CIDetectorTypeFace, context: context, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
              ) else { return false }
        let zoom = max(1, 400 / box.width)
        let enlarged = CIImage(cgImage: crop).transformed(by: CGAffineTransform(scaleX: zoom, y: zoom))
        let faces = detector.features(in: enlarged, options: [CIDetectorEyeBlink: true]).compactMap { $0 as? CIFaceFeature }
        // Somebody else can stand close enough to be in this part as well.
        let place = CGRect(
            x: (box.minX - area.minX) * zoom, y: (area.maxY - box.maxY) * zoom,
            width: box.width * zoom, height: box.height * zoom
        )
        guard let index = nearest(to: place, in: faces.map(\.bounds)) else { return false }
        return faces[index].leftEyeClosed && faces[index].rightEyeClosed
    }

    /// The face at this place. `nil` when none of them has its middle in it.
    static func nearest(to place: CGRect, in faces: [CGRect]) -> Int? {
        func distance(_ face: CGRect) -> CGFloat { hypot(face.midX - place.midX, face.midY - place.midY) }
        return faces.indices
            .filter { place.contains(CGPoint(x: faces[$0].midX, y: faces[$0].midY)) }
            .min { distance(faces[$0]) < distance(faces[$1]) }
    }

    // MARK: - Sharpness

    /// All faces are brought to one size, so a face can be compared with the
    /// same face in the next photo.
    static func sharpness(ofFace image: CGImage) -> Double? {
        Pixels(image, width: 128, height: 128).map { $0.detail(x: 0..<128, y: 0..<128) }
    }

    /// The sharpest parts, because the background may be blurred on purpose.
    static func sharpness(of image: CGImage) -> Double {
        let side = 64
        guard let pixels = Pixels(image, width: image.width, height: image.height) else { return 0 }
        var details: [Double] = []
        for y in stride(from: 0, through: image.height - side, by: side) {
            for x in stride(from: 0, through: image.width - side, by: side) {
                details.append(pixels.detail(x: x..<(x + side), y: y..<(y + side)))
            }
        }
        guard !details.isEmpty else { return 0 }
        return details.sorted()[details.count * 9 / 10]
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let values: [UInt8]

        init?(_ image: CGImage, width: Int, height: Int) {
            var values = [UInt8](repeating: 0, count: width * height)
            let isDrawn = values.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
                ) else { return false }
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard isDrawn else { return nil }
            self.width = width
            self.height = height
            self.values = values
        }

        /// How much each pixel differs from its neighbours, compared with the
        /// contrast of the area.
        func detail(x columns: Range<Int>, y rows: Range<Int>) -> Double {
            var differences = 0, sum = 0, squares = 0, count = 0
            for y in max(1, rows.lowerBound)..<min(height - 1, rows.upperBound) {
                for x in max(1, columns.lowerBound)..<min(width - 1, columns.upperBound) {
                    let index = y * width + x
                    let value = Int(values[index])
                    let difference = 4 * value - Int(values[index - 1]) - Int(values[index + 1])
                        - Int(values[index - width]) - Int(values[index + width])
                    differences += difference * difference
                    sum += value
                    squares += value * value
                    count += 1
                }
            }
            guard count > 0 else { return 0 }
            let mean = Double(sum) / Double(count)
            let contrast = max(0, Double(squares) / Double(count) - mean * mean).squareRoot()
            return (Double(differences) / Double(count)).squareRoot() / max(4, contrast)
        }
    }

    // MARK: - Picture for the strip

    static func crop(_ image: CGImage, to boxes: [CGRect]) -> CGImage? {
        guard let first = boxes.first else { return nil }
        let all = boxes.dropFirst().reduce(first) { $0.union($1) }
        let margin = first.width * 0.35
        let area = all.insetBy(dx: -margin, dy: -margin)
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
        guard let crop = image.cropping(to: area) else { return nil }
        // A copy, so that the whole preview does not stay in memory.
        let scale = min(1, facesImageHeight / area.height)
        let width = max(1, Int(area.width * scale)), height = max(1, Int(area.height * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

extension VNRequest {
    /// Vision has no result in the simulator unless it runs on the CPU.
    func runsInSimulator() {
        #if targetEnvironment(simulator)
        if let cpu = (try? supportedComputeStageDevices)?[.main]?.first(where: {
            if case .cpu = $0 { return true }
            return false
        }) {
            setComputeDevice(cpu, for: .main)
        }
        #endif
    }
}
