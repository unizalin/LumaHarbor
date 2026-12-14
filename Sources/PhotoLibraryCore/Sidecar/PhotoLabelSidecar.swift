import Foundation
import PresetCore

/// Stores only the color label here. Ratings and other app curation have
/// their existing storage and can coexist with Lightroom's XMP fields.
struct PhotoLabelSidecar {
    private static let property = XMPPropertyID(namespaceURI: XMPNamespace.xmpBasic, localName: "Label")
    private let rawURL: URL
    private let coordinatesAccess: Bool
    private let codec = XMPCodec()

    init(rawURL: URL, coordinatesAccess: Bool = false) {
        self.rawURL = rawURL
        self.coordinatesAccess = coordinatesAccess
    }

    func read() throws -> PhotoColorLabel? {
        guard let (_, data) = try existingPacket() else { return nil }
        return try codec.photoTextProperty(Self.property, in: data).flatMap(PhotoColorLabel.init(rawValue:))
    }

    func write(_ label: PhotoColorLabel?) throws {
        let existing = try existingPacket()
        guard existing != nil || label != nil else { return }
        let url = existing?.0 ?? sidecarURL(extension: "xmp")
        try access(url, writing: true) { destination in
            // A File Provider can change the packet between the read probe
            // and the write. Merge against the contents under the write claim.
            let data = coordinatesAccess ? try readPacket(at: destination) : existing?.1
            if let data {
                guard let output = try codec.updatingPhotoTextProperty(Self.property, in: data, transform: { previous in
                    // Clear a recognized color. A custom label stays until explicitly replaced.
                    if let label { return label.rawValue }
                    if let previous, PhotoColorLabel(rawValue: previous) == nil { return previous }
                    return nil
                }) else { return }
                try AtomicFileWriter.write(output, to: destination)
            } else if let label {
                let output = try codec.serialize(XMPDocument(properties: [Self.property: .text(label.rawValue)]))
                try AtomicFileWriter.write(output, to: destination)
            }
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
                if let data = try access(url, writing: false, readPacket(at:)) { return (url, data) }
            } catch let error as CocoaError where Self.isMissing(error) {
                // A File Provider can report absence before calling the accessor.
                continue
            }
        }
        return nil
    }

    private func readPacket(at url: URL) throws -> Data? {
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
            return data
        } catch let error as CocoaError where Self.isMissing(error) {
            return nil
        }
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    }

    private func access<T>(_ url: URL, writing: Bool, _ body: (URL) throws -> T) throws -> T {
        guard coordinatesAccess else { return try body(url) }
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<T, Error>?
        let accessor: (URL) -> Void = { coordinatedURL in
            result = Result { try body(coordinatedURL) }
        }
        if writing {
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error, byAccessor: accessor)
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error, byAccessor: accessor)
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
