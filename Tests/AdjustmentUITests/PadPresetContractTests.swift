import Foundation
import XCTest

/// Contract tests for the iPad Preset domain vertical slice (spec §7.3, §9.1, §5.3).
/// Source-parsed only — no device, network, or private paths required.
final class PadPresetContractTests: XCTestCase {

    // MARK: - Helpers

    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    private static let padAppSourceURL = repositoryRootURL
        .appendingPathComponent("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp", isDirectory: true)

    private static func loadAppSource(_ filename: String) throws -> String {
        try String(contentsOf: padAppSourceURL.appendingPathComponent(filename), encoding: .utf8)
    }

    private static func loadPresetViewSource() throws -> String {
        try loadAppSource("PadEditorPresetViews.swift")
    }

    // MARK: - Package.swift: PresetCore dependency

    func testIPadPackageIncludesPresetCoreProduct() throws {
        let packageURL = Self.padAppSourceURL
            .deletingLastPathComponent() // Sources/LumaHarborPadApp -> Sources
            .deletingLastPathComponent() // Sources -> LumaHarborPad.swiftpm
            .appendingPathComponent("Package.swift")
        let source = try String(contentsOf: packageURL, encoding: .utf8)
        XCTAssertTrue(
            source.contains("\"PresetCore\""),
            "LumaHarborPad/Package.swift must list PresetCore as a product dependency"
        )
    }

    // MARK: - File pickers

    /// Pickers chained on one view, or on a view and its ancestor, disable
    /// each other: preset import, backup restore and backup export once all
    /// did nothing. Each picker must sit alone on its own `Color.clear`.
    func testEachFilePickerSitsOnItsOwnBackgroundView() throws {
        let expected = ["PadRootView.swift": 1, "PadEditorView.swift": 1, "PadEditorPresetViews.swift": 3]
        for (file, count) in expected {
            let lines = try Self.loadAppSource(file)
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let pickers = lines.indices.filter {
                lines[$0].hasPrefix(".fileImporter(") || lines[$0].hasPrefix(".fileExporter(")
            }
            XCTAssertEqual(pickers.count, count, "unexpected number of file pickers in \(file)")
            for index in pickers where index >= 2 {
                XCTAssertEqual(lines[index - 1], "Color.clear", "\(file):\(index + 1)")
                XCTAssertEqual(lines[index - 2], ".background {", "\(file):\(index + 1)")
            }
        }
    }

    /// Backups may be larger than one preset, so restoring must not apply the
    /// single-preset size limit.
    func testRestoringABackupUsesTheBackupSizeLimit() throws {
        let library = try Self.loadAppSource("PadPresetLibrary.swift")
        XCTAssertTrue(library.contains("boundedData(from: url, limitBytes: PresetBackupArchive.maximumEncodedBytes)"))
        XCTAssertTrue(try Self.loadPresetViewSource().contains("presetLibrary.readBackupData(from: url)"))
    }

    // MARK: - PadPresetLibrary

    func testPadPresetLibraryExistsWithBothScopes() throws {
        let source = try Self.loadAppSource("PadPresetLibrary.swift")
        XCTAssertTrue(source.contains("BuiltInPresetRepository"), "must load built-in presets")
        XCTAssertTrue(source.contains("FilePresetRepository"), "must load user My Presets")
        XCTAssertTrue(source.contains("PadPresetScope"), "must expose scope enum")
    }

    func testPadPresetLibraryScopesContainBuiltInAndMyPresets() throws {
        let source = try Self.loadAppSource("PadPresetLibrary.swift")
        XCTAssertTrue(source.contains(".builtIn") || source.contains("case builtIn"), "builtIn scope required")
        XCTAssertTrue(source.contains(".myPresets") || source.contains("case myPresets"), "myPresets scope required")
    }

    func testPadPresetLibraryFiltersAreNonDestructive() throws {
        let source = try Self.loadAppSource("PadPresetLibrary.swift")
        // filteredPresets is a computed property (no mutation on allPresets)
        XCTAssertTrue(source.contains("var filteredPresets"), "must expose filteredPresets as computed view")
        XCTAssertFalse(
            source.contains("allPresets.removeAll") || source.contains("allPresets = []"),
            "allPresets must not be cleared during filtering"
        )
    }

    func testPadPresetLibraryExposesSearchQuery() throws {
        let source = try Self.loadAppSource("PadPresetLibrary.swift")
        XCTAssertTrue(source.contains("searchQuery"), "must expose searchQuery for binding")
    }

    func testPadPresetLibrarySupportsFavoriteEditingAndFilesRoundTrip() throws {
        let source = try Self.loadAppSource("PadPresetLibrary.swift")
        for required in [
            "favoritesOnly", "createPreset(", "updatePreset(", "toggleFavorite(",
            "exportNative(", "exportXMP(", "exportBackup()", "restoreBackup(",
            "importFiles("
        ] {
            XCTAssertTrue(source.contains(required), "PadPresetLibrary must implement \(required)")
        }
    }

    // MARK: - PadAppServices

    func testPadAppServicesOwnsPresetLibraryAndRepository() throws {
        let source = try Self.loadAppSource("PadAppServices.swift")
        XCTAssertTrue(source.contains("let myPresetsRepository: FilePresetRepository"), "must own the repository")
        XCTAssertTrue(source.contains("let presetLibrary: PadPresetLibrary"), "must own the library")
        XCTAssertTrue(source.contains("BuiltInPresetRepository()"), "must construct built-in repo once")
    }

    func testPadAppServicesDoesNotBuildRepositoryInViewBody() throws {
        // The library is a stored property, never built inside content/body.
        let source = try Self.loadAppSource("PadAppServices.swift")
        XCTAssertTrue(
            source.contains("self.presetLibrary = presetLibrary"),
            "presetLibrary must be assigned from a local, not created inline"
        )
    }

    // MARK: - PadRootView

    func testPadRootPassesPresetLibraryIntoEditor() throws {
        let source = try Self.loadAppSource("PadRootView.swift")
        XCTAssertTrue(
            source.contains("presetLibrary: services.presetLibrary"),
            "PadRootView must pass services.presetLibrary to PadEditorView"
        )
    }

    // MARK: - PadEditorView / PadPresetPanel

    func testPresetPlaceholderIsGone() throws {
        let editorSource = try Self.loadAppSource("PadEditorView.swift")
        XCTAssertFalse(
            editorSource.contains("Preset browsing is not yet wired."),
            "The placeholder string must be removed now that the panel is wired"
        )
        let hostSource = try Self.loadAppSource("PadInspectorHost.swift")
        XCTAssertFalse(
            hostSource.contains("Preset browsing is not yet wired."),
            "Standalone PadInspectorHost must not still show the placeholder"
        )
    }

    func testPresetPanelCallsCommitPreset() throws {
        let source = try Self.loadPresetViewSource()
        XCTAssertTrue(
            source.contains("editor.commitPreset("),
            "Applying a preset must call editor.commitPreset for one-undo-step contract"
        )
    }

    func testPresetPanelCallsPreviewAndCancelPreview() throws {
        let source = try Self.loadPresetViewSource()
        XCTAssertTrue(source.contains("editor.previewPreset("), "must call previewPreset on tap")
        XCTAssertTrue(source.contains("editor.cancelPresetPreview()"), "must cancel preview on disappear / row change")
    }

    func testMergeAndReplaceModeExposed() throws {
        let source = try Self.loadPresetViewSource()
        XCTAssertTrue(source.contains("PresetApplicationMode.merge"), "Merge mode must be accessible")
        XCTAssertTrue(source.contains("PresetApplicationMode.replace"), "Replace mode must be accessible")
    }

    func testPresetPickersKeepStableIPadTouchHeightInBothCompositions() throws {
        let source = try Self.loadPresetViewSource()

        XCTAssertGreaterThanOrEqual(
            source.components(separatedBy: ".pickerStyle(.segmented)\n            .frame(minHeight: 44)").count - 1,
            2,
            "preset scope and apply-mode segmented controls must keep a 44pt iPad hit height"
        )
    }

    func testPresetActionsStayVisibleInsideThePageOnNarrowIPadLayouts() throws {
        let source = try Self.loadPresetViewSource()

        XCTAssertTrue(
            source.contains("private var presetActionBar: some View") &&
                source.contains("ViewThatFits(in: .horizontal)"),
            "Preset actions must have an in-page adaptive action bar"
        )
        XCTAssertGreaterThanOrEqual(
            source.components(separatedBy: ".frame(width: 44, height: 44)").count - 1,
            3,
            "favorites, create, and overflow actions must retain stable iPad hit targets"
        )
    }

    func testPresetPanelHasExplicitApplyButton() throws {
        let source = try Self.loadPresetViewSource()
        // The Apply button must be distinct from the tap-to-preview gesture
        XCTAssertTrue(source.contains("L10n.t(\"Apply\")"), "Apply button label must use L10n")
    }

    func testPresetPanelExposesImportExportAndEditingActions() throws {
        let source = try Self.loadPresetViewSource()
        for required in [
            "Import preset files", "Restore backup", "Export backup",
            "PadPresetCreateSheet", "PadPresetEditSheet", "exportPreset("
        ] {
            XCTAssertTrue(source.contains(required), "PadPresetPanel must expose \(required)")
        }
    }

    func testPresetPanelNeverModifiesAdjustmentsDirectly() throws {
        let source = try Self.loadAppSource("PadEditorView.swift")
        // Should not reach into editor.adjustments or PhotoAdjustments directly
        XCTAssertFalse(
            source.contains("editor.adjustments =") || source.contains("editor.adjustments."),
            "preset panel must not write to adjustments directly — only through commitPreset"
        )
    }

    // MARK: - No absolute paths in error messages

    func testPresetLibraryErrorsDoNotSurfaceAbsolutePaths() throws {
        let source = try Self.loadAppSource("PadPresetLibrary.swift")
        XCTAssertFalse(
            source.contains("scope.availabilityAnchorURL.path") || source.contains("/Users/"),
            "PadPresetLibrary must not surface absolute paths in error messages"
        )
    }
}
