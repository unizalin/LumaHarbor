import Foundation
import PhotoLibraryCore
import RawProcessingCore

/// The selection captured when the library presents the batch export sheet.
public struct PadBatchExportSelection: Identifiable, Sendable {
    public let id = UUID()
    public let photoIDs: [PhotoID]

    public init?(selectedIDs: Set<PhotoID>, visibleIDs: [PhotoID]) {
        guard !selectedIDs.isEmpty else { return nil }

        let visible = visibleIDs.filter { selectedIDs.contains($0) }
        let outsideWindow = selectedIDs.subtracting(visible).sorted { $0.description < $1.description }
        photoIDs = visible + outsideWindow
    }
}

/// Resolves selected IDs as the queue reaches them, including selections
/// that have scrolled out of the grid's retained page window.
public struct PadBatchExporter: Sendable {
    private let queue: BatchExportQueue
    private let library: PhotoLibraryService
    private let documents: PhotoDocumentStore

    public init(exporter: PhotoExporter, library: PhotoLibraryService, documents: PhotoDocumentStore) {
        self.queue = BatchExportQueue(exporter: exporter)
        self.library = library
        self.documents = documents
    }

    public func run(
        photoIDs: [PhotoID],
        to directory: URL,
        options: PadExportOptions,
        onProgress: (@Sendable (BatchExportProgress) async -> Void)? = nil
    ) async -> BatchExportProgress {
        let destinationAccess = ScopedFolderAccess(url: directory)
        defer { destinationAccess.stop() }
        let index = await library.indexStore

        return await queue.run(sources: photoIDs, export: { id, exporter in
            guard let photo = try index.photo(id: id) else {
                throw RawDecodingError.fileUnavailable(path: "")
            }

            let sourceURL: URL
            let sourceFolder: LibraryFolder?
            if photo.libraryID == .appStorage {
                sourceFolder = nil
                sourceURL = try await documents.loadDocument(id: id.rawValue).workingURL
            } else {
                guard let folder = await library.library(id: photo.libraryID), folder.isOnline else {
                    throw RawDecodingError.fileUnavailable(path: photo.relativePath)
                }
                sourceFolder = folder
                sourceURL = photo.url(inLibraryRootedAt: folder.rootURL)
            }

            let sourceAccess = sourceFolder.map { ScopedFolderAccess(url: $0.rootURL) }
            defer { sourceAccess?.stop() }
            return try await FileCoordination.withAccess(
                reading: sourceFolder == nil ? nil : sourceURL, writing: directory
            ) { coordinatedSource, destination in
                let adjustments: PhotoAdjustments
                do {
                    if let sourceFolder {
                        guard coordinatedSource?.standardizedFileURL == sourceURL.standardizedFileURL else {
                            throw RawDecodingError.fileUnavailable(path: photo.relativePath)
                        }
                        adjustments = try await documents.readIndexedAdjustments(for: photo, libraryRoot: sourceFolder.rootURL)
                    } else {
                        // A damaged file stays for the opening, which tells the user.
                        adjustments = try await documents.readAppCopyAdjustments(documentID: id.rawValue)
                    }
                } catch SidecarError.corruptSidecar {
                    throw DamagedEditsError(filename: photo.filename)
                }

                try Task.checkCancellation()
                var request = options.request(
                    sourceURL: coordinatedSource ?? sourceURL, adjustments: adjustments,
                    destinationDirectory: destination, baseFilename: photo.baseFilename
                )
                request.collisionPolicy = .increment
                return try await exporter.export(request)
            }
        }, onProgress: onProgress)
    }
}
