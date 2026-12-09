import Foundation
import XCTest

final class PadEditorExportContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private static func loadSource(_ filename: String) throws -> String {
        let url = repositoryRootURL
            .appendingPathComponent("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp", isDirectory: true)
            .appendingPathComponent(filename)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static func loadEditorCompositionSource() throws -> String {
        try [
            "PadEditorView.swift",
            "PadEditorToolbar.swift",
            "PadEditorCanvasView.swift",
            "PadEditorFilmstrip.swift"
        ].map { try loadSource($0) }.joined(separator: "\n")
    }

    func testPadServicesOwnsTheFullResolutionExporter() throws {
        let source = try Self.loadSource("PadAppServices.swift")

        XCTAssertTrue(source.contains("let exporter: PhotoExporter"))
        XCTAssertTrue(source.contains("PhotoExporter(decoder:"))
    }

    func testPadEditorOffersFullResolutionExportPhotosAndShareActions() throws {
        let source = try Self.loadSource("PadEditorView.swift")

        XCTAssertTrue(source.contains("exportOptions.request("))
        XCTAssertTrue(source.contains("exporter.export(request)"))
        XCTAssertTrue(source.contains("ShareLink"))
        XCTAssertTrue(source.contains("PHPhotoLibrary"))
        XCTAssertTrue(source.contains("creationRequestForAssetFromImage"))
    }

    func testBatchExportSheetReceivesPhotoIDsFromItsPresentationItem() throws {
        let source = try Self.loadSource("PadLibraryGrid.swift")

        XCTAssertTrue(
            source.contains(".sheet(item: $batchExportSelection) { selection in")
                && source.contains("photoIDs: selection.photoIDs"),
            "Present the selected IDs and the sheet together so its content cannot read a stale selection."
        )
    }

    func testBatchExportShowsProgressUntilTheQueueReturns() throws {
        let source = try Self.loadSource("PadEditorExportViews.swift")

        XCTAssertTrue(
            source.contains("phase = .exporting(initialProgress)")
                && source.contains("phase = .finished(result)")
                && !source.contains("if exportTask != nil"),
            "Choose the screen from the export phase, independent of the cancellation task handle."
        )
    }

    func testBatchExportReportsTotalAndSkippedAndExplainsAnEmptyBatch() throws {
        let source = try Self.loadSource("PadEditorExportViews.swift")

        XCTAssertTrue(
            source.contains("if progress.totalCount == 0")
                && source.contains("No photos to export. Select photos in the library and try again.")
                && source.contains("LabeledContent(L10n.t(\"Total Photos\"), value: progress.totalCount.formatted())")
                && source.contains("if progress.skippedCount > 0")
                && source.contains("LabeledContent(L10n.t(\"Photos Skipped\"), value: progress.skippedCount.formatted())")
        )
    }

    func testPadRootPassesTheSharedExporterIntoTheEditor() throws {
        let source = try Self.loadSource("PadRootView.swift")

        XCTAssertTrue(
            source.contains("PadEditorView(")
                && source.contains("exporter: services.exporter")
                && source.contains("presetLibrary: services.presetLibrary"),
            "the editor must receive the shared preset library from app services"
        )
    }

    func testPadRootHidesLibraryCommandsAndLargeTitleWhileEditing() throws {
        let source = try Self.loadSource("PadRootView.swift")

        XCTAssertTrue(
            source.contains("if editor.document == nil {"),
            "Open RAW and Settings must only be contributed by the library route"
        )
        XCTAssertTrue(source.contains(".navigationTitle(navigationTitle)"))
        XCTAssertTrue(
            source.contains(".navigationBarTitleDisplayMode(editor.document == nil ? .large : .inline)"),
            "the editor must not keep the library's large navigation-title row"
        )
        XCTAssertTrue(
            source.contains("editor.document?.workingURL.deletingPathExtension().lastPathComponent"),
            "the compact editor title should identify the open photo"
        )
    }

    // MARK: - Explicit "Save to Files" (spec §5.5.1/§5.5.2)

    func testPadEditorOffersAnExplicitSaveToFilesFileExporterOverTheSameExportedFile() throws {
        let source = try Self.loadSource("PadEditorView.swift")

        XCTAssertTrue(source.contains("isPresentingFileExporter"))
        XCTAssertTrue(source.contains(".fileExporter("))
        XCTAssertTrue(source.contains("ExportedPhotoFileDocument(fileURL: $0)"))
        XCTAssertTrue(
            source.contains("document: exportedURL.map"),
            "Save to Files must reuse exportFullResolution()'s own exportedURL, not run a second export"
        )
    }

    func testFileExporterCancellationIsNeverShownAsAFailureAlert() throws {
        let source = try Self.loadSource("PadEditorView.swift")

        XCTAssertTrue(source.contains(".userCancelled"))
        XCTAssertTrue(source.contains("Couldn't save to Files"))
    }

    func testEditorWiresCompareModesToCanvasAndToolbar() throws {
        let source = try Self.loadEditorCompositionSource()
        XCTAssertTrue(source.contains("setCompareMode(.single)"))
        XCTAssertTrue(source.contains("setCompareMode(.sideBySide)"))
        XCTAssertTrue(source.contains("setCompareMode(.verticalWipe)"))
        XCTAssertTrue(source.contains("comparisonCanvas"))
        XCTAssertTrue(source.contains("setWipePosition"))
    }

    func testPadToolbarRoutesSnapshotCompareAndBrushClipboardThroughSessionAPIs() throws {
        let source = try Self.loadSource("PadEditorToolbar.swift")

        XCTAssertTrue(source.contains("editor.setComparisonSnapshot("))
        let editor = try Self.loadSource("PadEditorView.swift")
        XCTAssertTrue(source.contains("onAdjustmentAction(.paste)"))
        XCTAssertTrue(editor.contains("brushMasks: clipboard.brushMasks"))
        XCTAssertFalse(source.contains("editor.comparisonSnapshot = nil"))
        XCTAssertFalse(source.contains("editor.comparisonSnapshot = snap"))
    }

    func testEditorWiresLibraryFilmstripWithoutDuplicatingPhotoData() throws {
        let source = try Self.loadEditorCompositionSource()
        XCTAssertTrue(source.contains("PadEditorFilmstrip"))
        XCTAssertTrue(source.contains("library.photos"))
        XCTAssertTrue(source.contains("library.openAsset(for: photo)"))
        XCTAssertTrue(source.contains("model.openLibraryAsset(asset)"))
    }
}
