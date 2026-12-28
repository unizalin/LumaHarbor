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

        XCTAssertTrue(source.contains("let chosenOptions = exportOptions"))
        XCTAssertTrue(source.contains("chosenOptions.request("))
        XCTAssertTrue(source.contains("exporter.export(request)"))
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

    /// `PadBatchExporterTests` covers which photos count as damaged.
    func testBatchExportNamesThePhotosThatTheUserHasToOpen() throws {
        let source = try Self.loadSource("PadEditorExportViews.swift")
        let block = try XCTUnwrap(source.range(of: "if !progress.photosWithDamagedEdits.isEmpty {"))
        let failure = try XCTUnwrap(source.range(of: "if let failure = progress.firstFailure {"))
        XCTAssertLessThan(block.upperBound, failure.lowerBound)
        let text = String(source[block.upperBound..<failure.lowerBound])
        XCTAssertTrue(text.contains("progress.photosWithDamagedEdits.joined(separator: \"\\n\")"))
        XCTAssertFalse(text.contains("Check source access"), "That advice does not help here")

        let keys = [
            "Not exported because the saved edits are damaged:",
            "Open each photo and edit it again, then export.",
        ]
        for key in keys { XCTAssertTrue(text.contains("L10n.t(\"\(key)\")"), key) }
        let resources = Self.repositoryRootURL.appendingPathComponent("Sources/Localization/Resources")
        for language in ["en", "zh-Hant", "zh-Hans", "ja", "ko", "de", "fr", "es"] {
            let file = resources.appendingPathComponent("\(language).lproj/Localizable.strings")
            let strings = try XCTUnwrap(NSDictionary(contentsOf: file) as? [String: String], language)
            for key in keys {
                let value = try XCTUnwrap(strings[key], "\(language): \(key)")
                XCTAssertEqual(value == key, language == "en", "\(language): \(key)")
            }
        }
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
            source.contains(".navigationBarTitleDisplayMode(.inline)") && !source.contains(".large"),
            "a large title takes room from the photos, and they jump when the editor closes"
        )
        XCTAssertTrue(
            source.contains("if let document = editor.document {\n            return document.workingURL.deletingPathExtension().lastPathComponent"),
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
        XCTAssertTrue(source.contains("UTType(filenameExtension: $0.pathExtension)"))
    }

    func testSingleExportPresentsProgressAndAllExplicitDestinationsInAResultCard() throws {
        let view = try Self.loadSource("PadEditorView.swift")
        let exportViews = try Self.loadSource("PadEditorExportViews.swift")
        let toolbar = try Self.loadSource("PadEditorToolbar.swift")
        let cardStart = try XCTUnwrap(exportViews.range(of: "struct PadSingleExportStatusCard"))
        let batchStart = try XCTUnwrap(exportViews.range(of: "struct PadBatchExportSheet"))
        let card = String(exportViews[cardStart.lowerBound..<batchStart.lowerBound])

        XCTAssertTrue(view.contains("PadSingleExportStatusCard"))
        XCTAssertTrue(view.contains(".overlay {"))
        XCTAssertTrue(view.contains("ZStack {\n                    Color.black.opacity(0.38)"))
        XCTAssertTrue(view.contains("Color.black.opacity(0.38)"))
        XCTAssertTrue(view.contains(".contentShape(Rectangle())"))
        XCTAssertTrue(view.contains(".accessibilityHidden(isExportStatusPresented)"))
        XCTAssertFalse(view.contains(".safeAreaInset(edge: .bottom"))
        XCTAssertTrue(card.contains("Text(L10n.t(\"Exporting\"))"))
        XCTAssertTrue(card.contains("Text(exportedURL.lastPathComponent)"))
        XCTAssertTrue(card.contains("ShareLink(item: url)"))
        XCTAssertTrue(card.contains("Label(L10n.t(\"Save to Files\")"))
        XCTAssertTrue(card.contains("Label(L10n.t(\"Save to Photos\")"))
        XCTAssertTrue(card.contains("Button(action: onDone)"))
        XCTAssertTrue(card.contains("ViewThatFits(in: .vertical)"))
        XCTAssertTrue(card.contains("ScrollView(.vertical)"))
        XCTAssertTrue(card.contains("actionButtonsInColumn"))
        XCTAssertTrue(card.contains(".frame(maxWidth: .infinity, maxHeight: .infinity)"))
        XCTAssertTrue(toolbar.contains("ShareLink(item: exportedURL)"))
    }

    func testAnUnsavedExportSaysSoAndAsksBeforeItIsLost() throws {
        let view = try Self.loadSource("PadEditorView.swift")
        let card = try Self.loadSource("PadEditorExportViews.swift")

        XCTAssertTrue(view.contains("if exportedURL != nil { savedExport.insert(.files) }"))
        XCTAssertTrue(view.contains("savedExport.insert(.photos)\n            } catch {"))
        XCTAssertTrue(view.contains("onDone: { leaveExport(.card) }"))
        XCTAssertTrue(view.contains("private func closeEditor() {\n        leaveExport(.editor)"))
        XCTAssertTrue(view.contains("if exportedURL != nil, savedExport.isEmpty {\n            pendingExportExit = exit"))
        for key in ["Ready, not saved yet", "Saved to Files", "Saved to Photos"] {
            XCTAssertTrue(card.contains("statusRow(\"\(key)\""), key)
        }
    }

    func testSingleExportClearsStaleResultsAndRejectsReentryAndLateResults() throws {
        let source = try Self.loadSource("PadEditorView.swift")

        XCTAssertTrue(source.contains("exportedURL = nil"))
        XCTAssertTrue(source.contains("!isExporting"))
        XCTAssertTrue(source.contains("exportGeneration = UUID()"))
        XCTAssertTrue(source.contains("generation == exportGeneration"))
        XCTAssertTrue(source.contains("clearExportResult()"))
    }

    func testSaveToPhotosRejectsStaleAuthorizationAndWriteTasks() throws {
        let source = try Self.loadSource("PadEditorView.swift")

        XCTAssertTrue(source.contains("guard !isSavingToPhotos,"))
        XCTAssertTrue(source.contains("let documentID = model.document?.id"))
        XCTAssertTrue(source.contains("let generation = exportGeneration"))
        XCTAssertTrue(source.contains("exportedURL == url"))
        XCTAssertTrue(source.contains("model.document?.id == documentID"))
        XCTAssertTrue(source.contains("isSavingToPhotos = false"))

        let authorizationGuard = "let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)\n            guard generation == exportGeneration"
        let writeGuard = "guard generation == exportGeneration,\n                  model.document?.id == documentID,\n                  exportedURL == url,\n                  isSavingToPhotos else { return }\n            do {"
        let completionGuard = "} catch {\n                guard generation == exportGeneration,"
        XCTAssertTrue(source.contains(authorizationGuard))
        XCTAssertTrue(source.contains(writeGuard))
        XCTAssertTrue(source.contains(completionGuard))
    }

    func testFileExporterCancellationIsNeverShownAsAFailureAlert() throws {
        let source = try Self.loadSource("PadEditorView.swift")

        XCTAssertTrue(source.contains(".userCancelled"))
        XCTAssertTrue(source.contains("Couldn't save to Files"))
    }

    func testEditorWiresCompareModesToCanvasAndToolbar() throws {
        let source = try Self.loadEditorCompositionSource()
        XCTAssertTrue(source.contains("compareModeRow(.single, "))
        XCTAssertTrue(source.contains("compareModeRow(.sideBySide, "))
        XCTAssertTrue(source.contains("compareModeRow(.verticalWipe, "))
        XCTAssertTrue(source.contains("set: { _ in editor.setCompareMode(mode) }"))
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
