import Foundation
import XCTest
@testable import AdjustmentUI

/// The editor root composes the universal workspace; feature-heavy view
/// implementations live in focused files so iPad and future iPhone shells
/// can share the same Inspector and canvas owners.
final class PadEditorCompositionContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: Self.repositoryRootURL.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    func testRootComposesFocusedEditorOwners() throws {
        let root = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift")

        XCTAssertTrue(root.contains("PadEditorToolbar("))
        XCTAssertTrue(root.contains("PadEditorCanvasView("))
        XCTAssertTrue(root.contains("PadEditorInspectorContainer("))
        XCTAssertGreaterThanOrEqual(
            root.components(separatedBy: "editor: editor").count - 1,
            2,
            "the canvas and Inspector must receive the same EditorSession"
        )
    }

    func testStarMapFollowsTheOpenPhotoAndBothCanvasLayouts() throws {
        let root = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift")
        let toolbar = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift")
        let canvas = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift")
        XCTAssertTrue(root.contains(".onChange(of: editor.sourceURL, initial: true)"))
        XCTAssertTrue(root.contains("skyMap.use(url, isStack: editor.photo?.metadata.stackedPhotoCount != nil)"))
        XCTAssertTrue(root.contains(".onDisappear { skyMap.use(nil, isStack: false) }"))
        XCTAssertEqual(root.components(separatedBy: "skyMap: skyMap").count - 1, 3)
        XCTAssertTrue(toolbar.contains("SkyMapButton(map: skyMap)"))
        XCTAssertTrue(canvas.contains("SkyMapLayer(map: skyMap, editor: editor, viewSize: viewportSize, imageFrame: frame)"))
        XCTAssertTrue(canvas.contains("imageFrame.width * scale"))
        XCTAssertTrue(canvas.contains("visibleViewport.offset.width"))
        XCTAssertTrue(canvas.contains(".allowsHitTesting(false)"))
    }

    func testRootDoesNotDeclareExtractedFeatureViews() throws {
        let root = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift")

        for declaration in [
            "struct PadPresetPanel:",
            "struct PadExportOptionsSheet:",
            "struct PadCropOverlayView:",
            "struct PadEditorFilmstrip:",
            "struct PadHistogramBlock:",
            "struct PadMetadataBlock:",
            "struct PadSaveStateBlock:"
        ] {
            XCTAssertFalse(root.contains(declaration), "root still owns extracted declaration: \(declaration)")
        }
    }

    /// The strip lists library photos. `editor.photo` has the ID of its document,
    /// so comparing with it never marks the open photo.
    func testComparisonsNameBothHalvesAndShowTheSamePartOfThePhoto() throws {
        let canvas = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift")
        XCTAssertEqual(canvas.components(separatedBy: "let original = editor.comparisonOriginalImage").count, 3)
        XCTAssertEqual(canvas.components(separatedBy: #"halfLabel(L10n.t("Original")"#).count, 3)
        XCTAssertEqual(canvas.components(separatedBy: #"halfLabel(L10n.t("Edited")"#).count, 3)
        let mac = try source("Sources/LumaHarborApp/Views/EditorView.swift")
        XCTAssertTrue(mac.contains("if isComparingLayout, let original = model.editor.comparisonOriginalImage {"))
        let toolbar = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift")
        XCTAssertTrue(toolbar.contains(#"Label(L10n.t("Show Original"), systemImage: "eye")"#), "it is a switch, not a hold")
    }

    func testTheFilmstripMarksTheOpenPhotoByItsLibraryID() throws {
        let root = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift")
        let canvas = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift")

        XCTAssertEqual(root.components(separatedBy: "PadEditorCanvasView(").count,
                       root.components(separatedBy: "filmstripCurrentPhotoID: batchCoordinator.sourcePhotoID").count)
        XCTAssertTrue(canvas.contains("currentPhotoID: filmstripCurrentPhotoID"))

        let filmstrip = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorFilmstrip.swift")
        XCTAssertTrue(filmstrip.contains("photos.firstIndex { $0.id == currentPhotoID }"))
        XCTAssertTrue(filmstrip.contains(".onChange(of: openPhoto, initial: true)"), "also when the photos arrive later")
        XCTAssertTrue(filmstrip.contains("proxy.scrollTo(photo.id, anchor: .center)"))
    }

    /// "Light" is the light appearance in Settings, for example 淺色 in Chinese.
    func testTheToneTabDoesNotUseTheNameOfTheLightAppearance() throws {
        let inspector = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadInspectorHost.swift")

        XCTAssertFalse(inspector.contains(#"L10n.t("Light")"#))
        XCTAssertTrue(inspector.contains("PadPanelPage(domain: .adjust, submode: page).titleKey"))
        XCTAssertEqual(PadPanelPage.light.titleKey, "Tone")
    }

    func testAdjustmentClipboardLivesAcrossTheLibraryAndEditorRoutes() throws {
        let root = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadRootView.swift")
        let editor = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift")

        XCTAssertTrue(root.contains("@State private var adjustmentClipboard: PadAdjustmentClipboard?"))
        XCTAssertTrue(root.contains("adjustmentClipboard: $adjustmentClipboard"))
        XCTAssertFalse(editor.contains("@State private var adjustmentClipboard"))
        XCTAssertTrue(editor.contains("@Binding private var adjustmentClipboard: PadAdjustmentClipboard?"))
        XCTAssertTrue(editor.contains("self._adjustmentClipboard = adjustmentClipboard"))
        XCTAssertTrue(editor.contains("adjustmentClipboard = .copying(from: editor.adjustments, groups: groups)"))
        XCTAssertTrue(editor.contains("AdjustmentSettingsSheet("))

        let toolbar = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift")
        XCTAssertTrue(toolbar.contains(#"Label(L10n.t("More"), systemImage:"#))
    }

    func testFocusedEditorSourcesArePresentAndInTheXcodeTarget() throws {
        let project = try source("Apps/LumaHarborPad.xcodeproj/project.pbxproj")
        let fileNames = [
            "PadEditorToolbar.swift",
            "PadEditorCanvasView.swift",
            "PadEditorFilmstrip.swift",
            "PadEditorInspectorContainer.swift",
            "PadEditorExportViews.swift",
            "PadEditorPresetViews.swift",
            "PadEditorInfoViews.swift",
            "PadCropOverlayView.swift"
        ]

        for fileName in fileNames {
            let path = Self.repositoryRootURL
                .appendingPathComponent("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp")
                .appendingPathComponent(fileName)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path.path), "missing focused source: \(fileName)")
            XCTAssertTrue(project.contains("path = \(fileName);"), "missing PBXFileReference for \(fileName)")
            XCTAssertTrue(project.contains("\(fileName) in Sources"), "missing PBXSourcesBuildPhase entry for \(fileName)")
        }
    }

    // UIKit touch routing and the iPad host are outside the macOS test target.
    func testComparisonUsesAnActiveCanvasAndDisablesInteractiveDismissal() throws {
        let comparison = try source("Sources/AdjustmentUI/PhotoComparisonView.swift")
        XCTAssertTrue(comparison.contains("anchor?.activeTouches.isDisjoint(with: touches)"))
        XCTAssertTrue(comparison.contains("touch.view as? PhotoComparisonTouchSurface.Canvas"))

        let grid = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadLibraryGrid.swift")
        let cover = try XCTUnwrap(grid.range(of: ".fullScreenCover(item: $comparisonSelection)"))
        let presentation = grid[cover.lowerBound...].prefix(while: { $0 != "}" })
        XCTAssertTrue(presentation.contains("PhotoComparisonView("))
        XCTAssertTrue(presentation.contains(".interactiveDismissDisabled()"))
    }

    func testColorLabelNoticeSizesTheButtonLabelForTouch() throws {
        let editor = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorView.swift")
        let notice = try XCTUnwrap(editor.range(of: "if let colorLabelNotice"))
        let noticeContent = editor[notice.lowerBound...].components(separatedBy: ".padding(.horizontal, 12)")[0]
        XCTAssertTrue(noticeContent.contains(#"Text(L10n.t("OK"))"#))
        XCTAssertTrue(noticeContent.contains(".frame(minWidth: 44, minHeight: 44)"))
        XCTAssertTrue(noticeContent.contains(".contentShape(Rectangle())"))
    }

    // The iPad toolbar isn't part of the host SwiftPM test target.
    func testDocumentColorLabelReadFinishesLoadingEvenWhenXMPIsUnavailable() throws {
        let toolbar = try source("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorToolbar.swift")
        let action = try XCTUnwrap(toolbar.range(of: "private struct PadDocumentColorLabelAction"))
        let labelControl = toolbar[action.lowerBound...]
        let load = try XCTUnwrap(labelControl.range(of: ".task(id: document.id)"))
        let readPath = labelControl[load.lowerBound...]
        XCTAssertTrue(labelControl.contains(".disabled(isLoading || isSaving)"))
        XCTAssertTrue(readPath.contains("let loaded = try? await coordinator.colorLabel(for: document)"))
        XCTAssertTrue(readPath.contains("isLoading = false"))
        XCTAssertFalse(readPath.contains("onFailure("))
    }
}
