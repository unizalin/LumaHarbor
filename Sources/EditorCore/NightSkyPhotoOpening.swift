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

    public nonisolated static func canStack(selectionCount: Int) -> Bool {
        selectionCount >= StarStackPlan.minimumCount
    }

    public nonisolated static func canAdjustSky(stackedPhotoCount: Int?, kind: StackKind?) -> Bool {
        guard stackedPhotoCount != nil else { return false }
        if case .stars = kind { return true }
        return false
    }
}
