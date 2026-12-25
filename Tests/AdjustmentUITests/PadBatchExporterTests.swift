import AdjustmentUI
import CoreImage
import EditorCore
import Foundation
import ImageIO
import PhotoLibraryCore
import RawProcessingCore
import XCTest

final class PadBatchExporterTests: XCTestCase {
    func testEmptyIDsReproduceZeroResultsWhileTwoAppCopiesExportOrReportDestinationFailure() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destination = root.appendingPathComponent("Output", isDirectory: true)
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }

        let decoder = FixtureDecoder()
        let documents = PhotoDocumentStore(rootURL: root.appendingPathComponent("Documents"))
        let library = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: root.appendingPathComponent("Index")),
            decoder: decoder, indexedEditStore: documents
        )
        let exporter = PadBatchExporter(exporter: PhotoExporter(decoder: decoder), library: library, documents: documents)
        let options = PadExportOptions()

        var appCopies: [PhotoDocument] = []
        for name in ["First", "Second"] {
            let original = root.appendingPathComponent("\(name).ARW")
            try Data(repeating: 0x31, count: 256).write(to: original)
            let copy = try await documents.importCopy(of: original, bookmarkData: nil)
            let finalized = await documents.finalizeCreation(copy)
            XCTAssertEqual(finalized, .committed)
            appCopies.append(copy.document)
        }
        try await library.refreshAppStorageProjection { [appCopies] in appCopies }

        var picker = FolderPickerHandoff()
        XCTAssertNil(picker.receive(.dismissed))
        let pickedDirectory = try XCTUnwrap(picker.receive(.picked(destination)))

        let empty = await exporter.run(photoIDs: [], to: pickedDirectory, options: options)
        XCTAssertEqual(empty, BatchExportProgress(totalCount: 0))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: destination.path), [])

        let appCopyIDs = appCopies.map { PhotoID($0.id) }
        var selectedIDs = Set(appCopyIDs)
        let selection = try XCTUnwrap(PadBatchExportSelection(selectedIDs: selectedIDs, visibleIDs: [appCopyIDs[1]]))
        selectedIDs.removeAll()
        XCTAssertNil(PadBatchExportSelection(selectedIDs: selectedIDs, visibleIDs: appCopyIDs))
        let photoIDs = selection.photoIDs
        XCTAssertEqual(photoIDs, [appCopyIDs[1], appCopyIDs[0]])
        let exported = await exporter.run(photoIDs: photoIDs, to: pickedDirectory, options: options)
        XCTAssertEqual(exported.totalCount, 2)
        XCTAssertEqual(exported.completedCount, 2)
        XCTAssertEqual(exported.succeededCount, 2)
        XCTAssertEqual(exported.skippedCount, 0)
        let outputNames = try files.contentsOfDirectory(atPath: destination.path)
        XCTAssertEqual(Set(outputNames), ["First.jpg", "Second.jpg"])
        for name in outputNames {
            let url = destination.appendingPathComponent(name)
            XCTAssertNotNil(CGImageSourceCreateWithURL(url as CFURL, nil))
        }

        let fileInsteadOfFolder = destination.appendingPathComponent("First.jpg")
        let failed = await exporter.run(photoIDs: photoIDs, to: fileInsteadOfFolder, options: options)
        XCTAssertEqual(failed.totalCount, 2)
        XCTAssertEqual(failed.failedCount, 2)
        XCTAssertNotNil(failed.firstFailure)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: destination.path).sorted(), outputNames.sorted())
    }

    func testMixedSelectionExportsReadOnlyOriginalAndAppCopyAndReportsMissingPhoto() async throws {
        try XCTSkipIf(getuid() == 0, "Directory permissions do not restrict root")
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        let destination = root.appendingPathComponent("Output", isDirectory: true)
        defer {
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path)
            try? files.removeItem(at: root)
        }
        try files.createDirectory(at: source, withIntermediateDirectories: true)
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        let originalURL = source.appendingPathComponent("Photo.ARW")
        let original = Data(repeating: 0x31, count: 256)
        try original.write(to: originalURL)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: source.path)

        let decoder = FixtureDecoder()
        let documentRoot = root.appendingPathComponent("Documents", isDirectory: true)
        let documents = PhotoDocumentStore(rootURL: documentRoot)
        let library = try PhotoLibraryService(
            locations: ApplicationSupportLocations(baseURL: root.appendingPathComponent("Index")),
            decoder: decoder, indexedEditStore: documents
        )
        let external = try await library.addLibrary(at: source)
        XCTAssertEqual(external.connectionState, .readOnly)
        for await _ in library.scan(libraryID: external.id) {}
        let photos = try await library.photos(inLibrary: external.id)
        let indexed = try XCTUnwrap(photos.first)
        try await library.saveAdjustments(PhotoAdjustments(exposure: 1), for: indexed)

        let appCopy = try await documents.importCopy(of: originalURL, bookmarkData: nil)
        let finalized = await documents.finalizeCreation(appCopy)
        XCTAssertEqual(finalized, .committed)
        try await documents.saveAdjustments(PhotoAdjustments(exposure: -1), documentID: appCopy.document.id)
        try await library.refreshAppStorageProjection { [appCopy.document] }

        let existingURL = destination.appendingPathComponent("Photo.png")
        let existing = Data("existing output".utf8)
        try existing.write(to: existingURL)
        var options = PadExportOptions()
        options.format = .png
        options.setMaximumDimension(256)
        options.collisionPolicy = .skip
        let exporter = PadBatchExporter(exporter: PhotoExporter(decoder: decoder), library: library, documents: documents)

        let result = await exporter.run(
            photoIDs: [indexed.id, PhotoID(), PhotoID(appCopy.document.id)], to: destination, options: options
        )

        XCTAssertEqual(result.completedCount, 3)
        XCTAssertEqual(result.succeededCount, 2)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(result.cancelledCount, 0)
        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertEqual(try Data(contentsOf: originalURL), original)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: source.path), ["Photo.ARW"])
        XCTAssertEqual(try Data(contentsOf: existingURL), existing)

        let externalOutput = destination.appendingPathComponent("Photo-1.png")
        let copyOutput = destination.appendingPathComponent("Photo-2.png")
        for url in [externalOutput, copyOutput] {
            let image = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
            XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 256)
        }
        XCTAssertNotEqual(try Data(contentsOf: externalOutput), try Data(contentsOf: copyOutput))
    }

    private struct FixtureDecoder: RawDecoding {
        let identifier = DecoderIdentifier(kind: "synthetic", version: "test")

        func supportsFile(at url: URL) -> Bool { true }

        func readMetadata(at url: URL) throws -> RawMetadata {
            RawMetadata(pixelWidth: 384, pixelHeight: 256)
        }

        func decode(_ request: RawDecodeRequest) throws -> DecodedRawImage {
            let size = CGSize(width: 384, height: 256)
            return DecodedRawImage(
                image: CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2))
                    .cropped(to: CGRect(origin: .zero, size: size)),
                nativePixelSize: size, decodedPixelSize: size,
                baselineTemperature: 5_500, baselineTint: 0, metadata: try readMetadata(at: request.url)
            )
        }
    }
}
