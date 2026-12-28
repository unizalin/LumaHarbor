import Foundation
import ImageIO

/// EXIF summary the library browser shows and the SQLite index caches.
///
/// Codable so the index can be rebuilt from it and so tests can round-trip it
/// without a real RAW file.
public struct RawMetadata: Codable, Equatable, Sendable {
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var captureDate: Date?
    public var cameraMake: String?
    public var cameraModel: String?
    public var lensModel: String?
    public var isoSpeed: Int?
    /// Exposure time in seconds.
    public var shutterSpeed: Double?
    public var aperture: Double?
    /// TIFF orientation, 1...8.
    public var orientation: Int?
    /// Focal length in millimeters, as reported by the lens/body -- not the
    /// 35mm-equivalent value. `nil` metadata cached before this field
    /// existed decodes safely to `nil` (synthesized `Decodable` treats a
    /// missing key for an `Optional` property as `nil`, never a crash).
    public var focalLengthMillimeters: Double?
    /// How many photos a star stack was made from, `nil` for photos.
    public var stackedPhotoCount: Int?

    public init(
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        captureDate: Date? = nil,
        cameraMake: String? = nil,
        cameraModel: String? = nil,
        lensModel: String? = nil,
        isoSpeed: Int? = nil,
        shutterSpeed: Double? = nil,
        aperture: Double? = nil,
        orientation: Int? = nil,
        focalLengthMillimeters: Double? = nil,
        stackedPhotoCount: Int? = nil
    ) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.captureDate = captureDate
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.isoSpeed = isoSpeed
        self.shutterSpeed = shutterSpeed
        self.aperture = aperture
        self.orientation = orientation
        self.focalLengthMillimeters = focalLengthMillimeters
        self.stackedPhotoCount = stackedPhotoCount
    }

    /// Width and height as the photo is shown, after the turn that the camera
    /// recorded.
    public var uprightPixelSize: (width: Int, height: Int) {
        (5...8).contains(orientation ?? 1) ? (pixelHeight, pixelWidth) : (pixelWidth, pixelHeight)
    }

    public var cameraDisplayName: String? {
        switch (cameraMake, cameraModel) {
        case let (make?, model?):
            // Sony writes "SONY" into Make and "ILCE-7M4" into Model; joining them
            // blindly gives "SONY SONY ILCE-7M4" for some bodies.
            return model.hasPrefix(make) ? model : "\(make) \(model)"
        case let (nil, model?):
            return model
        case let (make?, nil):
            return make
        case (nil, nil):
            return nil
        }
    }
}

extension RawMetadata {
    /// Parses the CGImageSource property dictionary. Kept separate from the
    /// decoder so it can be tested against a literal dictionary.
    public static func from(imageProperties properties: [CFString: Any]) -> RawMetadata {
        var metadata = RawMetadata()

        metadata.pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        metadata.pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        metadata.orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue
        metadata.stackedPhotoCount = LinearDNG.frameCount(in: properties)

        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            metadata.cameraMake = (tiff[kCGImagePropertyTIFFMake] as? String)?
                .trimmingCharacters(in: .whitespaces)
            metadata.cameraModel = (tiff[kCGImagePropertyTIFFModel] as? String)?
                .trimmingCharacters(in: .whitespaces)
        }

        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            // For some RAW files iOS reports the small preview inside the file.
            // The camera wrote the size of the photo itself here.
            if let width = (exif[kCGImagePropertyExifPixelXDimension] as? NSNumber)?.intValue,
               let height = (exif[kCGImagePropertyExifPixelYDimension] as? NSNumber)?.intValue,
               width > 0, height > 0,
               Double(width) * Double(height) > Double(metadata.pixelWidth) * Double(metadata.pixelHeight) {
                metadata.pixelWidth = width
                metadata.pixelHeight = height
            }
            if let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                metadata.captureDate = exifDateFormatter.date(from: raw)
            }
            if let isoValues = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber] {
                metadata.isoSpeed = isoValues.first?.intValue
            }
            metadata.shutterSpeed = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
            metadata.aperture = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
            metadata.focalLengthMillimeters = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
            if let lens = exif[kCGImagePropertyExifLensModel] as? String {
                metadata.lensModel = lens.trimmingCharacters(in: .whitespaces)
            }
        }

        // Some Sony bodies only carry the capture date in the DNG/TIFF block.
        if metadata.captureDate == nil,
           let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let raw = tiff[kCGImagePropertyTIFFDateTime] as? String {
            metadata.captureDate = exifDateFormatter.date(from: raw)
        }

        return metadata
    }

    /// The capture date the way a camera writes it.
    static func exifText(_ date: Date) -> String { exifDateFormatter.string(from: date) }

    /// EXIF stores local wall-clock time with no zone. Parsing in the current
    /// time zone matches what the camera's clock meant to the photographer.
    private static let exifDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()
}
