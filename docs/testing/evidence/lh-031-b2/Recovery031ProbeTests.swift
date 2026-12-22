import Darwin
import CryptoKit
import Foundation
import XCTest
@testable import PhotoLibraryCore
@testable import RawProcessingCore

/// REC031 is an externally orchestrated crash/relaunch probe.  It is skipped
/// unless the controller supplies the deliberately isolated root and step.
final class Recovery031ProbeTests: XCTestCase {
    func testRecovery031() async throws {
        guard let step = ProcessInfo.processInfo.environment["LH_B2_STEP"],
              step == "seed" || step == "State" || step == "Restore",
              let rootText = ProcessInfo.processInfo.environment["LH_B2_ROOT"] else {
            throw XCTSkip("REC031 requires LH_B2_ROOT and LH_B2_STEP")
        }
        let root = URL(fileURLWithPath: rootText, isDirectory: true).standardizedFileURL
        let parent = root.deletingLastPathComponent()
        let grandparent = parent.deletingLastPathComponent()
        let rootIsLink = (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? true
        let parentIsLink = (try? parent.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? true
        let grandparentIsLink = (try? grandparent.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? true
        guard root.lastPathComponent == "LH_B2_ROOT",
              parent.lastPathComponent == "Results",
              grandparent.lastPathComponent == "QA031-B2",
              rootIsLink == false, parentIsLink == false, grandparentIsLink == false else {
            throw XCTSkip("REC031 root is not isolated")
        }
        let state = root.appendingPathComponent(step == "Restore" ? "Restore" : "State", isDirectory: true)
        if step == "seed" { try await seed(root: root, state: state) }
        else {
            guard !isSymlink(state) else { throw XCTSkip("REC031 state is a symlink") }
            try await restore(root: root, state: state)
        }
    }

    private func seed(root: URL, state: URL) async throws {
        let originals = root.appendingPathComponent("Originals", isDirectory: true)
        let greenURL = originals.appendingPathComponent("green.dng")
        let clearURL = originals.appendingPathComponent("clear.dng")
        guard FileManager.default.fileExists(atPath: greenURL.path),
              FileManager.default.fileExists(atPath: clearURL.path) else {
            throw XCTSkip("REC031 DNG fixtures are unavailable")
        }
        guard digest(greenURL) == Self.fixtureDigest, digest(clearURL) == Self.fixtureDigest else {
            throw XCTSkip("REC031 DNG fixtures do not match the controlled inputs")
        }
        guard !FileManager.default.fileExists(atPath: state.path) else {
            throw XCTSkip("REC031 seed state already exists")
        }
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        let store = PhotoDocumentStore(rootURL: state)
        let index = try PhotoIndexStore(databaseURL: state.appendingPathComponent("index.sqlite"))
        let green = try await store.openInPlace(greenURL, bookmarkData: nil)
        let clear = try await store.openInPlace(clearURL, bookmarkData: nil)
        try await store.saveAdjustments(.neutral.setting(.exposure, to: -1), documentID: green.document.id)
        try await store.saveAdjustments(.neutral.setting(.exposure, to: -0.5), documentID: clear.document.id)
        await store.finalizeCreation(green)
        await store.finalizeCreation(clear)
        try index.setInPlaceColorLabel(.green, for: green.document)
        try index.setInPlaceColorLabel(.green, for: clear.document)
        try index.setInPlaceColorLabel(nil, for: clear.document)
        try await store.saveActiveDocumentID(clear.document.id)
        _ = try await store.importCopy(of: clearURL, bookmarkData: nil)
        try Data("REC031".utf8).write(to: root.appendingPathComponent("READY-REC031"), options: .atomic)
        print("REC031 seed committed=2 pending=1")
        Darwin._exit(73)
    }

    private func restore(root: URL, state: URL) async throws {
        let store = PhotoDocumentStore(rootURL: state)
        let pointer = await store.loadActiveDocumentPointer()
        guard case .active = pointer else { XCTFail("REC031 active pointer missing"); return }
        let report = try await store.reconcileOrphanedImports(activePointer: pointer)
        XCTAssertEqual(report.rolledBackPendingIDs.count, 1, "REC031 rollback")
        XCTAssertTrue(report.promotedPendingIDs.isEmpty, "REC031 promotion")
        let listing = try await store.committedDocuments()
        XCTAssertEqual(listing.documents.count, 2, "REC031 committed count")
        let restoredPointer = await store.loadActiveDocumentPointer()
        XCTAssertEqual(restoredPointer, pointer, "REC031 active ID")
        var docs: [PhotoDocument] = []
        for listed in listing.documents { docs.append(try await store.loadDocument(id: listed.id)) }
        var adjustments: [PhotoAdjustments] = []
        for doc in docs { adjustments.append(try await store.loadAdjustments(documentID: doc.id)) }
        XCTAssertEqual(adjustments.map(\.exposure).sorted(), [-1, -0.5], "REC031 exposure")
        let index = try PhotoIndexStore(databaseURL: state.appendingPathComponent("index.sqlite"))
        let byName = Dictionary(uniqueKeysWithValues: docs.map { ($0.sourceURL.lastPathComponent, $0) })
        let green = try XCTUnwrap(byName["green.dng"])
        let clear = try XCTUnwrap(byName["clear.dng"])
        if case .active(let activeID) = pointer {
            XCTAssertEqual(activeID, clear.id, "REC031 active is clear")
        } else {
            XCTFail("REC031 active pointer shape")
        }
        let greenAdjustments = try await store.loadAdjustments(documentID: green.id)
        let clearAdjustments = try await store.loadAdjustments(documentID: clear.id)
        XCTAssertEqual(greenAdjustments.exposure, -1, "REC031 green exposure")
        XCTAssertEqual(clearAdjustments.exposure, -0.5, "REC031 clear exposure")
        XCTAssertEqual(docs.filter { $0.storageMode == .inPlace }.count, 2, "REC031 in-place count")
        XCTAssertEqual(try index.inPlaceColorLabel(for: green), .some(.some(.green)))
        XCTAssertEqual(try index.inPlaceColorLabel(for: clear), .some(nil))
        XCTAssertEqual(try Data(contentsOf: green.workingURL), try Data(contentsOf: green.sourceURL))
        XCTAssertEqual(try Data(contentsOf: clear.workingURL), try Data(contentsOf: clear.sourceURL))
        let originals = root.appendingPathComponent("Originals", isDirectory: true)
        XCTAssertEqual(digest(originals.appendingPathComponent("green.dng")), Self.fixtureDigest)
        XCTAssertEqual(digest(originals.appendingPathComponent("clear.dng")), Self.fixtureDigest)
        print("REC031 restored=2 rolledBack=\(report.rolledBackPendingIDs.count) green=1 clear=1")
    }

    private static let fixtureDigest = "5906706d21840d378d0cca35a98debd6f6d2d874b5b8408098f63eb063440ecc"

    private func digest(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        let hash = SHA256.hash(data: data)
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    private func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? true
    }
}
