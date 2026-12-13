import Foundation
import PresetCore

/// Stores only the color label here. Ratings and other app curation have
/// their existing storage and can coexist with Lightroom's XMP fields.
struct PhotoLabelSidecar {
    private static let property = XMPPropertyID(namespaceURI: XMPNamespace.xmpBasic, localName: "Label")
    private let rawURL: URL
    private let codec = XMPCodec()

    init(rawURL: URL) {
        self.rawURL = rawURL
    }

    func read() throws -> PhotoColorLabel? {
        guard let (_, data) = try existingPacket() else { return nil }
        return try codec.photoTextProperty(Self.property, in: data).flatMap(PhotoColorLabel.init(rawValue:))
    }

    func write(_ label: PhotoColorLabel?) throws {
        if let (url, data) = try existingPacket() {
            guard let output = try codec.updatingPhotoTextProperty(Self.property, in: data, transform: { previous in
                // Clear a recognized color. A custom label still belongs
                // to the originating XMP label set until explicitly replaced.
                if let label { return label.rawValue }
                if let previous, PhotoColorLabel(rawValue: previous) == nil { return previous }
                return nil
            }) else { return }
            try AtomicFileWriter.write(output, to: url)
        } else if let label {
            let output = try codec.serialize(XMPDocument(properties: [Self.property: .text(label.rawValue)]))
            try AtomicFileWriter.write(output, to: sidecarURL(extension: "xmp"))
        }
    }

    /// Removes metadata owned by a deleted virtual copy.
    func removeVirtualCopyPacket() {
        for suffix in ["xmp", "XMP"] {
            try? FileManager.default.removeItem(at: sidecarURL(extension: suffix))
        }
    }

    private func sidecarURL(extension suffix: String) -> URL {
        rawURL.deletingPathExtension().appendingPathExtension(suffix)
    }

    private func existingPacket() throws -> (URL, Data)? {
        for suffix in ["xmp", "XMP"] {
            let url = sidecarURL(extension: suffix)
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular else {
                    throw PresetError.unsupportedDocumentKind("XMP sidecar is not a regular file")
                }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let limit = XMPCodec.Limits.maximumDocumentBytes
                let data = try handle.read(upToCount: limit + 1) ?? Data()
                guard data.count <= limit else {
                    throw PresetError.documentTooLarge(limitBytes: limit)
                }
                return (url, data)
            } catch let error as CocoaError
                where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                continue
            }
        }
        return nil
    }
}
