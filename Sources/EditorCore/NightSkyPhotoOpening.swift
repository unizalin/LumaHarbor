import Foundation
import PhotoLibraryCore
import RawProcessingCore

/// Records navigation intent across an asynchronous file handoff.
@MainActor
public final class NightSkyPhotoOpening {
    public private(set) var intent = UUID()

    public init() {}

    public func navigationChanged() { intent = UUID() }

    public func permitsOpening(_ captured: UUID) -> Bool { captured == intent }

    /// Preparing the file (including its sidecar) is independent of whether
    /// the user still wants it to replace the current photo.
    public func prepare<Asset>(_ prepare: () async throws -> Asset, for captured: UUID) async rethrows -> Asset? {
        let asset = try await prepare()
        return permitsOpening(captured) ? asset : nil
    }

    /// Writes initial edits to a new document before committing its creation.
    public static func keep(
        _ creation: PhotoDocumentCreation, adjustments: PhotoAdjustments?, in store: PhotoDocumentStore
    ) async throws {
        do {
            if let adjustments {
                try await store.saveAdjustments(adjustments, documentID: creation.document.id)
            }
            guard await store.finalizeCreation(creation) == .committed else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            _ = await store.rollbackNewDocument(creation)
            throw error
        }
    }

    /// The new photo is nowhere: it could not become a photo of the app.
    public struct NotSaved: Error {}

    /// Makes a new file, written beside an app copy, a photo of its own. The
    /// file never stays behind: nobody would see it in the folder of the other photo.
    public static func moveIntoApp(
        _ url: URL, adjustments: PhotoAdjustments?, store: PhotoDocumentStore, pause: Duration = .seconds(1)
    ) async throws -> PhotoDocument {
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            var tries = 10
            while true {
                do {
                    let creation = try await store.importCopy(of: url, bookmarkData: nil)
                    try await keep(creation, adjustments: adjustments, in: store)
                    return creation.document
                } catch PhotoDocumentError.importInProgress where tries > 1 {
                    // Another photo is being copied. Minutes of work are worth the wait.
                    tries -= 1
                    try await Task.sleep(for: pause)
                }
            }
        } catch {
            throw NotSaved()
        }
    }

    /// Where a file is inside a folder. The same folder can have two paths on
    /// an iPad, one of them through a link.
    public nonisolated static func relativePath(of url: URL, in root: URL) -> String? {
        let file = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let folder = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard file.count > folder.count, file.starts(with: folder) else { return nil }
        return file.dropFirst(folder.count).joined(separator: "/")
    }

    public nonisolated static func canStack(selectionCount: Int) -> Bool {
        selectionCount >= StarStackPlan.minimumCount
    }

    public nonisolated static func canAdjustSky(stackedPhotoCount: Int?, kind: StackKind?) -> Bool {
        guard stackedPhotoCount != nil else { return false }
        if case .stars = kind { return true }
        return false
    }
}
