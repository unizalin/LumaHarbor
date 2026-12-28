import Foundation
import AdjustmentUI
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import RawProcessingCore

/// Source contract for the first touch-first batch action. The actual
/// transaction is owned by PhotoLibraryCore; this test guards that the iPad
/// surface calls it through the shared service and refreshes the same query.
final class PadBatchContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private static func loadSource(_ path: String) throws -> String {
        try String(
            contentsOf: repositoryRootURL.appendingPathComponent(path),
            encoding: .utf8
        )
    }

    func testSelectionBarExposesVirtualCopyAction() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryGrid.swift")
        XCTAssertTrue(source.contains("Create virtual copies"))
        XCTAssertTrue(source.contains("createVirtualCopy(of: photo)"))
        // LibraryBrowserSessionTests exercises the effects of refresh().
        XCTAssertTrue(source.contains("library.refresh()"))
    }

    func testEditorAndServicesExposeBatchSyncHooks() throws {
        let dependencies = try Self.loadSource("Sources/EditorCore/PhotoDocumentEditor.swift")
        XCTAssertTrue(dependencies.contains("onBeginAdjustmentGesture"))
        XCTAssertTrue(dependencies.contains("onEndAdjustmentGesture"))

        let services = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadAppServices.swift")
        XCTAssertTrue(services.contains("batchCoordinator"))
        // The iPad app target has no unit tests. The Mac tests cover the behavior.
        XCTAssertTrue(dependencies.contains("onResumeAdjustmentGesture: dependencies.onResumeAdjustmentGesture"))
        XCTAssertTrue(services.contains("batchCoordinator?.resumeGesture(baseline: baseline)"))
        // Only the editor knows whether an edit was a reset.
        XCTAssertTrue(services.contains("batchCoordinator?.endGesture(after: after, isReset: isReset)"))

        let coordinator = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadBatchAdjustmentCoordinator.swift")
        XCTAssertTrue(coordinator.contains("beginGesture"))
        XCTAssertTrue(coordinator.contains("undoLastTransaction"))
        XCTAssertTrue(coordinator.contains("origin.selection == library.selectedPhotoIDs"))
        XCTAssertTrue(coordinator.contains("commitGesture(gesture, sourceAfter: after, isReset: isReset)"))
        // The same Kelvin value needs what each camera recorded. An App copy
        // has its file in the document store, not in a folder.
        XCTAssertTrue(coordinator.contains("documentStore.loadDocument(id: asset.id.rawValue).workingURL"))
        XCTAssertTrue(coordinator.contains("cameraWhiteBalance.baseline(at: url)?.temperatureKelvin"))
    }

    func testEditorFileExporterUsesSelectedExportFormat() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift")
        let optionsSheet = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorExportViews.swift")
        let exporterStart = try XCTUnwrap(source.range(of: ".fileExporter("))
        let exporterEnd = try XCTUnwrap(
            source.range(
                of: #"\n *\) \{"#,
                options: .regularExpression,
                range: exporterStart.upperBound..<source.endIndex
            )
        )
        let exporterParameters = String(source[exporterStart.lowerBound..<exporterEnd.lowerBound])

        XCTAssertTrue(
            exporterParameters.contains("document: exportedURL.map { ExportedPhotoFileDocument(fileURL: $0) }"),
            "Save to Files must wrap the already-produced exportedURL"
        )
        XCTAssertTrue(
            exporterParameters.contains(
                "contentType: exportedURL.flatMap { UTType(filenameExtension: $0.pathExtension) } ?? .data"
            ),
            "the file exporter content type must follow the produced file's extension"
        )
        XCTAssertFalse(exporterParameters.contains("exportOptions"))
        XCTAssertFalse(exporterParameters.contains(".jpeg"))

        XCTAssertTrue(source.contains("let chosenOptions = exportOptions"))
        XCTAssertTrue(source.contains("let request = chosenOptions.request("))
        XCTAssertTrue(source.contains("exporter.export(request)"))

        let exportSheet = try XCTUnwrap(source.range(of: ".sheet(isPresented: $isPresentingExportOptions)"))
        let exportSheetEnd = try XCTUnwrap(
            source.range(of: "\n        .alert(", range: exportSheet.upperBound..<source.endIndex)
        )
        let exportSheetSource = String(source[exportSheet.lowerBound..<exportSheetEnd.lowerBound])
        XCTAssertTrue(exportSheetSource.contains("PadExportOptionsSheet(options: $exportOptions)"))
        XCTAssertTrue(exportSheetSource.contains("isPresentingExportOptions = false"))
        XCTAssertTrue(exportSheetSource.contains("exportFullResolution()"))
        XCTAssertFalse(exportSheetSource.contains("exportedURL = nil"))

        XCTAssertTrue(optionsSheet.contains("@Binding var options: PadExportOptions"))
        XCTAssertTrue(optionsSheet.contains("leading: TouchWindowAction(L10n.t(\"Cancel\")) { dismiss() }"))
        XCTAssertTrue(optionsSheet.contains("commitOptionalFields()\n                onExport()"))

        try Self.assertSingleExportOptionsLifecycle()

        let expectedTypesByExtension: [String: UTType] = [
            "jpg": .jpeg,
            "png": .png,
            "heic": .heic,
            "tiff": .tiff
        ]
        XCTAssertEqual(ExportFormat.allCases.count, expectedTypesByExtension.count)

        for format in ExportFormat.allCases {
            let expectedType = try XCTUnwrap(expectedTypesByExtension[format.fileExtension])
            let derivedType = try XCTUnwrap(UTType(filenameExtension: format.fileExtension))
            XCTAssertEqual(derivedType.identifier, expectedType.identifier, "Unexpected UTType for \(format)")
            XCTAssertEqual(format.utTypeIdentifier, expectedType.identifier, "Unexpected ExportFormat mapping for \(format)")
        }
    }

    private static func assertSingleExportOptionsLifecycle() throws {
        let syntheticDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Synthetic", isDirectory: true)
        let sourceURL = syntheticDirectory.appendingPathComponent("source.ARW")
        let destinationDirectory = syntheticDirectory
        let baseFilename = "source"
        var options = PadExportOptions()

        let optionsBinding = Binding<PadExportOptions>(
            get: { options },
            set: { options = $0 }
        )

        for first in ExportFormat.allCases {
            for other in ExportFormat.allCases where first != other {
                options = PadExportOptions()
                options.format = first

                let savedRequest = options.request(
                    sourceURL: sourceURL,
                    adjustments: .neutral,
                    destinationDirectory: destinationDirectory,
                    baseFilename: baseFilename
                )
                let savedURL = try XCTUnwrap(UniqueFilenameResolver.resolve(
                    baseName: savedRequest.baseFilename,
                    fileExtension: savedRequest.format.fileExtension,
                    in: savedRequest.destinationDirectory,
                    exists: { _ in false }
                ))
                let savedUTType = try XCTUnwrap(UTType(filenameExtension: savedURL.pathExtension))

                optionsBinding.wrappedValue.format = other
                let reopenedOptions = optionsBinding.wrappedValue
                XCTAssertEqual(reopenedOptions.format, other)
                XCTAssertEqual(savedRequest.format, first)
                XCTAssertEqual(savedUTType.identifier, first.utTypeIdentifier)
                XCTAssertNotEqual(savedUTType.identifier, reopenedOptions.format.utTypeIdentifier)

                let exportRequest = reopenedOptions.request(
                    sourceURL: sourceURL,
                    adjustments: .neutral,
                    destinationDirectory: destinationDirectory,
                    baseFilename: baseFilename
                )
                let exportedURL = try XCTUnwrap(UniqueFilenameResolver.resolve(
                    baseName: exportRequest.baseFilename,
                    fileExtension: exportRequest.format.fileExtension,
                    in: exportRequest.destinationDirectory,
                    exists: { _ in false }
                ))
                let exportedUTType = try XCTUnwrap(UTType(filenameExtension: exportedURL.pathExtension))
                XCTAssertEqual(exportRequest.format, other)
                XCTAssertEqual(exportedURL.pathExtension, other.fileExtension)
                XCTAssertEqual(exportedUTType.identifier, other.utTypeIdentifier)
                XCTAssertNotEqual(exportedURL, savedURL)
            }
        }
    }

    func testBatchCoordinatorForwardsOptedInSpatialGroupsForExplicitSync() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadBatchAdjustmentCoordinator.swift")
        XCTAssertTrue(source.contains("geometry: clipboard.geometry"))
        XCTAssertTrue(source.contains("localAdjustments: clipboard.localAdjustments"))
        XCTAssertTrue(source.contains("brushMasks: clipboard.brushMasks"))
        XCTAssertTrue(source.contains("registerBatchUndo"))
    }

    func testAppCopyBatchReadsAndWritesUseTheEditorsDocumentStore() throws {
        let coordinator = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadBatchAdjustmentCoordinator.swift")
        XCTAssertTrue(coordinator.contains("asset.libraryID == .appStorage"))
        // A batch cannot tell the user about a damaged edit file, so it leaves
        // the file for the opening. DamagedEditNoticeTests covers the behavior.
        XCTAssertTrue(coordinator.contains("documentStore.readAppCopyAdjustments(documentID: asset.id.rawValue)"))
        XCTAssertFalse(coordinator.contains("documentStore.loadAdjustments("))
        XCTAssertTrue(coordinator.contains("documentStore.saveAdjustments(adjustments, documentID: asset.id.rawValue)"))
        let services = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadAppServices.swift")
        XCTAssertTrue(services.contains("libraryService: libraryService,\n            documentStore: documentStore"))
    }

    /// Behavior of the rule itself: `LibraryBrowserSessionTests`.
    func testASelectionIsNeverEditedOutOfSight() throws {
        let pad = "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/"
        let grid = try Self.loadSource(pad + "PadLibraryGrid.swift")
        XCTAssertTrue(grid.contains("if isSelectMode { library.clearPhotoSelection() }"), "Done ends the selection")
        XCTAssertTrue(grid.contains(".onAppear { if !library.selectedPhotoIDs.isEmpty { isSelectMode = true } }"))
        XCTAssertTrue(grid.contains("Button(action: editSelected)"))
        let coordinator = try Self.loadSource(pad + "PadBatchAdjustmentCoordinator.swift")
        XCTAssertTrue(coordinator.contains("library.photosEditedTogether(with: sourcePhotoID)"))
        let editor = try Self.loadSource(pad + "PadEditorView.swift")
        XCTAssertEqual(editor.components(separatedBy: ".overlay(alignment: .top) { editingTogetherBanner }").count, 3)
        XCTAssertTrue(editor.contains("library.photosEditedTogether(with: batchCoordinator.sourcePhotoID).count"))
    }

    func testBatchKeywordsAreAddedUnlessTheUserChoosesReplace() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryGrid.swift")
        XCTAssertTrue(source.contains("@State private var replacesBatchKeywords = false"))
        XCTAssertTrue(source.contains("batchKeywordsText = \"\"\n                replacesBatchKeywords = false"))
        XCTAssertTrue(source.contains("isEnabled: !batchKeywordInputs.isEmpty"))
        XCTAssertTrue(source.contains("batchCoordinator.addKeywords(inputs, for: photoID)"))
        // Both choices are on screen, under a name that says what they are about.
        XCTAssertTrue(source.contains("TouchWindowRow(L10n.t(\"Existing Keywords\")"))
        XCTAssertTrue(source.contains("Text(L10n.t(\"Keep\")).tag(false)"))
        XCTAssertTrue(source.contains("Text(L10n.t(\"Replace\")).tag(true)"))
    }

    func testInfoDomainExposesDurableCurationControls() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorInfoViews.swift")
        XCTAssertTrue(source.contains("setRating"))
        XCTAssertTrue(source.contains("setFlag"))
        XCTAssertTrue(source.contains("setKeywords"))
        XCTAssertTrue(source.contains("Keywords"))
        let coordinator = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadBatchAdjustmentCoordinator.swift")
        XCTAssertTrue(coordinator.contains("updatePhotoCuration"))
    }

    /// A folder photo's document has an ID of its own. With that ID the Info
    /// page found no rating, flag or keywords, and could not save them.
    func testTheInfoPageUsesTheLibrarysOwnPhoto() throws {
        let pad = "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/"
        let host = try Self.loadSource(pad + "PadInspectorHost.swift")
        XCTAssertTrue(host.contains("let libraryPhotoID = batchCoordinator.sourcePhotoID"))
        XCTAssertTrue(host.contains("photo: libraryPhoto,"))
        XCTAssertFalse(host.contains("library.photos.first(where: { $0.id == photo.id })"))

        // The photo can be missing from the grid's list: a filter, or a
        // restored document whose page is not loaded.
        XCTAssertTrue(host.contains("await batchCoordinator.loadUnlistedPhoto(libraryPhotoID)"))
        let coordinator = try Self.loadSource(pad + "PadBatchAdjustmentCoordinator.swift")
        XCTAssertEqual(coordinator.components(separatedBy: "guard let asset = libraryPhoto(photoID)").count, 5)
        // Another photo can open, or a newer lookup can start, meanwhile.
        XCTAssertTrue(coordinator.contains(
            "guard lookup == unlistedPhotoLookup, id == sourcePhotoID, photo != unlistedPhoto else { return }"
        ))
        // Every change of rating, flag or keywords also refreshes that copy.
        XCTAssertEqual(coordinator.components(separatedBy: "await loadUnlistedPhoto(photoID)").count, 5)
    }

    /// Saving replaces every keyword, so an empty field must never stand for a
    /// photo whose keywords are not loaded yet.
    func testKeywordsAreOnlySavedForAPhotoWhoseKeywordsAreShown() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorInfoViews.swift")
        XCTAssertTrue(source.contains("let photo: PhotoAsset?"))
        XCTAssertTrue(source.contains(".onChange(of: photo?.keywords)"))
        XCTAssertTrue(source.contains("if let photo { await change(photo.id) } else { false }"))
    }

    /// Curation sidecar v3 plan Task 7: the iPad coordinator's own curation
    /// setters must go through `PhotoLibraryService`'s sidecar-first
    /// mutation API (spec §6.1 rule 1), same as the Mac view model, not
    /// straight to `PhotoIndexStore`.
    func testBatchCoordinatorCurationSettersGoThroughLibraryServiceNotIndexStoreDirectly() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadBatchAdjustmentCoordinator.swift")
        XCTAssertFalse(source.contains("indexStore.setRating"))
        XCTAssertFalse(source.contains("indexStore.setFlag"))
        XCTAssertFalse(source.contains("indexStore.setKeywords"))
        XCTAssertTrue(source.contains("libraryService.setRating"))
        XCTAssertTrue(source.contains("libraryService.setFlag"))
        XCTAssertTrue(source.contains("libraryService.setKeywords"))
    }

    func testLibrarySelectionBarExposesBatchCurationActions() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryGrid.swift")
        XCTAssertTrue(source.contains("applyRatingToSelected"))
        XCTAssertTrue(source.contains("applyFlagToSelected"))
        XCTAssertTrue(source.contains("applyKeywordsToSelected"))
        XCTAssertTrue(source.contains("Updated %d photos."))
        XCTAssertTrue(source.contains("Updated %d of %d photos."))
    }
}
