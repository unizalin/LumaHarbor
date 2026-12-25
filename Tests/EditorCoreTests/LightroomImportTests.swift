import CoreGraphics
import Foundation
import PhotoLibraryCore
import RawProcessingCore
import XCTest
@testable import EditorCore

/// Bringing Lightroom's edits over with the real library service.
@MainActor
final class LightroomImportTests: XCTestCase {
    private var folder: URL!
    private var root: URL { folder.appendingPathComponent("Photos") }
    private var service: PhotoLibraryService!
    private var library: LibraryFolder!
    private var saved: [PhotoID] = []

    private struct Decoder: RawDecoding {
        let identifier = DecoderIdentifier(kind: "fake-ok", version: "1")
        func supportsFile(at url: URL) -> Bool { true }
        func readMetadata(at url: URL) throws -> RawMetadata { RawMetadata() }
        func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage { throw CancellationError() }
    }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (index, name) in ["A", "B", "C", "D", "E", "F"].enumerated() {
            try Data(repeating: UInt8(index + 1), count: 4_096).write(to: root.appendingPathComponent("\(name).ARW"))
        }
        // Also with values that are out of range or not round.
        try write("A", "crs:Exposure2012=\"+1.00\" crs:Sharpness=\"400\" crs:Vibrance=\"+33.3\"")
        try write("B", "crs:Exposure2012=\"+2.00\"")
        try Data("<broken".utf8).write(to: root.appendingPathComponent("C.xmp"))
        try write("D", "crs:HasCrop=\"True\"")
        try write("E", "crs:Contrast2012=\"0\"")
        service = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: folder.appendingPathComponent("Support")), decoder: Decoder()
        )
        library = try await service.addLibrary(at: root)
        for await _ in service.scan(libraryID: library.id) {}
        saved = []
    }

    override func tearDown() async throws {
        service = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ values: String) throws {
        try Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
        crs:ProcessVersion="15.4" crs:HasSettings="True" \(values)/></rdf:RDF></x:xmpmeta>
        """.utf8).write(to: root.appendingPathComponent("\(name).xmp"))
    }

    private func photo(_ name: String) async throws -> PhotoAsset {
        let photos = try await service.photos(inLibrary: library.id)
        return try XCTUnwrap(photos.first { $0.relativePath == "\(name).ARW" && !$0.isVirtualCopy })
    }

    private func adjustments(_ name: String) async throws -> PhotoAdjustments {
        try await service.adjustments(for: photo(name))
    }

    private func edit(_ name: String, _ change: (inout PhotoAdjustments) -> Void) async throws {
        var adjustments = try await adjustments(name)
        change(&adjustments)
        try await service.saveAdjustments(adjustments, for: photo(name))
    }

    private func makeImport(
        save: (@Sendable (PhotoAdjustments, PhotoAsset) async throws -> Void)? = nil
    ) async -> LightroomImport {
        let service = service!, library = library!, root = root
        let model = LightroomImport(folderName: "Photos", dependencies: LightroomImportDependencies(
            photos: { try await service.photos(inLibrary: library.id) },
            sourceURL: { $0.url(inLibraryRootedAt: root) },
            load: { try await service.adjustments(for: $0) },
            save: save ?? { try await service.saveAdjustments($0, for: $1) },
            whiteBalance: { _ in nil },
            render: { _, _, _ in throw CancellationError() },
            didSave: { [weak self] photo, _ in self?.saved.append(photo.id) }
        ))
        await model.look()
        return model
    }

    /// The RAW files and the `.xmp` files, byte for byte.
    private func originals() throws -> [String: Data] {
        var files: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: root.path) where !name.hasPrefix(".") {
            files[name] = try Data(contentsOf: root.appendingPathComponent(name))
        }
        return files
    }

    func testLookingChangesNothingAndSortsThePhotos() async throws {
        try await edit("B") { $0.contrast = 10 }
        let before = try originals()
        let model = await makeImport()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.ready.map(\.photo.relativePath), ["A.ARW"])
        XCTAssertEqual(model.editedHere.map(\.photo.relativePath), ["B.ARW"])
        XCTAssertEqual(model.unreadable, ["C.ARW"])
        XCTAssertEqual(model.unsupportedCount, 1)
        XCTAssertEqual(model.leftOut, [.crop: 1])
        XCTAssertEqual(model.foundCount, 4)
        XCTAssertEqual(model.items.count, 1, "Photos with edits stay by default")
        let pair = try await model.adjustments(for: model.items[0])
        XCTAssertTrue(pair.now.isNeutral)
        XCTAssertEqual(pair.after.exposure, 1)
        let a = try await adjustments("A")
        XCTAssertTrue(a.isNeutral)
        XCTAssertEqual(try originals(), before)
        XCTAssertEqual(saved, [])
    }

    func testImportAndUndo() async throws {
        try await edit("B") { $0.contrast = 10 }
        let original = try await adjustments("B")
        let before = try originals()
        for replaces in [false, true] {
            let model = await makeImport()
            model.replacesEdits = replaces
            let first = Task { await model.start() }
            let second = await model.start()
            let changed = await first.value ?? second
            XCTAssertEqual(changed?.count, replaces ? 2 : 1)
            XCTAssertEqual(model.phase, .finished)
            let again = await model.start()
            XCTAssertNil(again, "The second click of a double click")
            XCTAssertEqual(model.importedCount, replaces ? 2 : 1)
            XCTAssertEqual(model.skippedCount, 0)
            var a = try await adjustments("A"), b = try await adjustments("B")
            XCTAssertEqual(a.exposure, 1)
            XCTAssertEqual(a.sharpening.amount, 150)
            XCTAssertEqual(b.exposure, replaces ? 2 : 0)
            XCTAssertEqual(b.contrast, replaces ? 0 : 10)
            let photo = try await photo("A")
            XCTAssertTrue(photo.hasEdits)
            XCTAssertEqual(changed?.contains(photo.id), true)

            let restored = await model.undo()
            XCTAssertEqual(restored, changed)
            let nothing = await model.undo()
            XCTAssertEqual(nothing, [])
            XCTAssertEqual(model.phase, .undone)
            XCTAssertEqual(model.notUndoneCount, 0)
            a = try await adjustments("A")
            b = try await adjustments("B")
            XCTAssertTrue(a.isNeutral)
            XCTAssertEqual(b, original)
            let undone = try await self.photo("A")
            XCTAssertFalse(undone.hasEdits)
        }
        XCTAssertEqual(saved.count, 6)
        XCTAssertEqual(try originals(), before, "RAW and .xmp files never change")
    }

    func testEditsMadeMeanwhileStay() async throws {
        let model = await makeImport()
        try await edit("A") { $0.shadows = 5 }
        _ = await model.start()
        XCTAssertEqual(model.importedCount, 1, "Only B")
        XCTAssertEqual(model.skippedCount, 1)
        var a = try await adjustments("A")
        XCTAssertEqual(a.shadows, 5)
        XCTAssertEqual(a.exposure, 0)

        // Also after an import.
        let second = await makeImport()
        second.replacesEdits = true
        _ = await second.start()
        try await edit("A") { $0.shadows = 9 }
        let restored = await second.undo()
        let edited = try await photo("A")
        XCTAssertFalse(restored.contains(edited.id))
        XCTAssertEqual(second.notUndoneCount, 1)
        a = try await adjustments("A")
        XCTAssertEqual(a.shadows, 9)
        XCTAssertEqual(a.exposure, 1)
    }

    func testAPhotoThatCannotBeSavedDoesNotStopTheOthers() async throws {
        struct Full: Error {}
        try write("E", "crs:Exposure2012=\"+3.00\"")
        let service = service!
        let model = await makeImport(save: { adjustments, photo in
            guard photo.relativePath != "A.ARW" else { throw Full() }
            try await service.saveAdjustments(adjustments, for: photo)
        })
        _ = await model.start()
        XCTAssertEqual(model.importedCount, 2)
        XCTAssertEqual(model.skippedCount, 1)
        let a = try await adjustments("A"), e = try await adjustments("E")
        XCTAssertTrue(a.isNeutral)
        XCTAssertEqual(e.exposure, 3)
    }

    func testStoppingKeepsWhatCameOverAndCanBeUndone() async throws {
        let service = service!
        let box = Box()
        let model = await makeImport(save: { adjustments, photo in
            try await service.saveAdjustments(adjustments, for: photo)
            await box.model?.stop()
        })
        box.model = model
        _ = await model.start()
        XCTAssertEqual(model.importedCount, 1)
        XCTAssertEqual(model.phase, .finished)
        _ = await model.undo()
        let a = try await adjustments("A"), b = try await adjustments("B")
        XCTAssertTrue(a.isNeutral)
        XCTAssertTrue(b.isNeutral)
    }

    func testAVirtualCopyIsLeftAlone() async throws {
        _ = try await service.createVirtualCopy(of: photo("A"))
        let model = await makeImport()
        XCTAssertEqual(model.ready.map(\.photo.relativePath), ["A.ARW", "B.ARW"])
        XCTAssertFalse(model.ready.contains { $0.photo.isVirtualCopy })
    }
}

@MainActor private final class Box { weak var model: LightroomImport? }
