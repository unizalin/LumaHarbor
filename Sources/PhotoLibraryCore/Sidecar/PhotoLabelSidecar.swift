import Foundation
import PresetCore

/// Stores only the color label here. Ratings and other app curation have
/// their existing storage and can coexist with Lightroom's XMP fields.
struct PhotoLabelSidecar {
    private static let property = XMPPropertyID(namespaceURI: XMPNamespace.xmpBasic, localName: "Label")
    private let rawURL: URL
    private let coordinatesAccess: Bool
    private let makeCoordinator: @Sendable () -> NSFileCoordinator
    private let codec = XMPCodec()

    init(
        rawURL: URL, coordinatesAccess: Bool = false,
        makeCoordinator: @escaping @Sendable () -> NSFileCoordinator = { NSFileCoordinator() }
    ) {
        self.rawURL = rawURL
        self.coordinatesAccess = coordinatesAccess
        self.makeCoordinator = makeCoordinator
    }

    func read() throws -> PhotoColorLabel? {
        guard let (_, data) = try existingPacket() else { return nil }
        return try codec.photoTextProperty(Self.property, in: data).flatMap(PhotoColorLabel.init(rawValue:))
    }

    /// The Lightroom edits in the same file. Never writes.
    func lightroomEdits() throws -> LightroomPhotoEdits? {
        guard let (_, data) = try existingPacket() else { return nil }
        return try LightroomPhotoEdits.read(data, fileExtension: rawURL.pathExtension)
    }

    func write(_ label: PhotoColorLabel?) throws {
        let existing = try existingPacket()
        guard existing != nil || label != nil else { return }
        let url = existing?.0 ?? sidecarURL(extension: "xmp")
        try access(url, writing: true) { destination in
            // The read probe selects the spelling. Merge the current contents
            // that the provider materializes under the write claim.
            let data = coordinatesAccess ? try readPacket(at: destination) : existing?.1
            guard existing == nil || data != nil else { throw CocoaError(.fileReadNoSuchFile) }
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
                try AtomicFileWriter.write(output, to: destination, replaceExisting: false)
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
            if let data = try access(url, writing: false, onMissing: { nil }, readPacket(at:)) {
                return (url, data)
            }
        }
        return nil
    }

    private func readPacket(at url: URL) throws -> Data? {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch let error as CocoaError where Self.isMissing(error) {
            return nil
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw PresetError.unsupportedDocumentKind("XMP sidecar is not a regular file")
        }
        // Once the item is known to exist, even a missing-file error from
        // opening or reading it must abort the edit.
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let limit = XMPCodec.Limits.maximumDocumentBytes
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else {
            throw PresetError.documentTooLarge(limitBytes: limit)
        }
        return data
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    }

    private func access<T>(
        _ url: URL, writing: Bool, onMissing: (() -> T)? = nil, _ body: (URL) throws -> T
    ) throws -> T {
        guard coordinatesAccess else { return try body(url) }
        let coordinator = makeCoordinator()
        var error: NSError?
        var result: Result<T, Error>?
        let accessor: (URL) -> Void = { coordinatedURL in
            result = Result { try body(coordinatedURL) }
        }
        if writing {
            coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &error, byAccessor: accessor)
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error, byAccessor: accessor)
        }
        if let error {
            // A File Provider can report absence before calling the accessor.
            if result == nil, let onMissing, let missing = (error as Error) as? CocoaError,
               Self.isMissing(missing) {
                return onMissing()
            }
            throw error
        }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}

public enum LightroomSidecar {
    /// The edits that Lightroom stored in the `.xmp` file beside a RAW file,
    /// or nil if there are none. Only reads.
    public static func edits(besideRAW url: URL) throws -> LightroomPhotoEdits? {
        try PhotoLabelSidecar(rawURL: url).lightroomEdits()
    }
}
