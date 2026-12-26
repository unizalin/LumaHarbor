import Foundation
import XCTest
@testable import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore

/// Task 6: the iPad app composes `LibraryBrowserSession` (Task 5) and
/// `PhotoDocumentEditor` (Task 4) from one shared `PhotoLibraryService` and
/// one shared `PhotoDocumentStore`, inside `PadAppServices`. That file lives
/// in a `.swiftpm` app package with no test target `swift test` can see or
/// run, so this file verifies the two things that actually matter about it
/// from here instead:
///
/// 1. `PadLibraryModel.swift` stays exactly what it claims to be -- a
///    stable name for `LibraryBrowserSession`, not a second, untested state
///    machine (source-parsed, since nothing else can catch that here).
/// 2. The composition itself is real: one `PhotoLibraryService` and one
///    `PhotoDocumentStore`, shared between a `LibraryBrowserSession` and a
///    `PhotoDocumentEditor`, actually lets a committed App copy show up
///    through the library browser -- the "no production caller yet" gap
///    both Task 4's and Task 5's own reports flagged as deferred to Task 6.
final class PadLibraryCompositionContractTests: XCTestCase {

    // MARK: - Source-parsing contract

    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // PadLibraryCompositionContractTests.swift
            .deletingLastPathComponent() // EditorCoreTests
            .deletingLastPathComponent() // Tests
    }()

    private static func padAppSourceURL(_ filename: String) -> URL {
        repositoryRootURL
            .appendingPathComponent("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp", isDirectory: true)
            .appendingPathComponent(filename)
    }

    func testPadLibraryModelFileIsOnlyATypealiasNoSecondStateMachine() throws {
        let source = try String(contentsOf: Self.padAppSourceURL("PadLibraryModel.swift"), encoding: .utf8)

        XCTAssertTrue(
            source.contains("public typealias PadLibraryModel = LibraryBrowserSession"),
            "PadLibraryModel.swift must define PadLibraryModel as a typealias for LibraryBrowserSession"
        )
        for forbidden in ["class ", "struct ", "@Published", "ObservableObject", "func "] {
            XCTAssertFalse(
                source.contains(forbidden),
                "PadLibraryModel.swift must not contain '\(forbidden)' -- browsing logic belongs in " +
                    "EditorCore.LibraryBrowserSession, where EditorCoreTests can actually exercise it"
            )
        }
    }

    func testLumaHarborPadAppConstructsServicesInsideInitNeverInBody() throws {
        let source = try String(contentsOf: Self.padAppSourceURL("LumaHarborPadApp.swift"), encoding: .utf8)

        guard let initRange = source.range(of: "init() {"),
              let bodyRange = source.range(of: "var body: some Scene {") else {
            XCTFail("LumaHarborPadApp.swift must have both an init() and a body")
            return
        }
        XCTAssertTrue(initRange.lowerBound < bodyRange.lowerBound, "init() must come before body")

        let initSection = source[initRange.upperBound..<bodyRange.lowerBound]
        XCTAssertTrue(
            initSection.contains("makeBootstrapState()"),
            "init() must synchronously create the app bootstrap state, not defer service construction to body"
        )

        guard let bootstrapRange = source.range(of: "private static func makeBootstrapState()") else {
            XCTFail("LumaHarborPadApp.swift must keep service construction in a dedicated bootstrap helper")
            return
        }

        let bodySection = source[bodyRange.upperBound..<bootstrapRange.lowerBound]
        XCTAssertFalse(
            bodySection.contains("PadAppServices("),
            "body must reuse the PadAppServices built in init(), never construct its own"
        )

        let bootstrapSection = source[bootstrapRange.upperBound...]
        XCTAssertTrue(
            bootstrapSection.contains("PadAppServices("),
            "PadAppServices must be constructed during bootstrap, not lazily or from body"
        )
    }

    func testLumaHarborPadAppDoesNotForceCrashWhenServiceBootstrapFails() throws {
        let source = try String(contentsOf: Self.padAppSourceURL("LumaHarborPadApp.swift"), encoding: .utf8)

        XCTAssertFalse(
            source.contains("try!"),
            "LumaHarborPadApp must not force-crash if both Application Support and fallback bootstrap fail"
        )
        XCTAssertTrue(
            source.contains("PadAppBootstrapState"),
            "startup should be represented as an explicit bootstrap state"
        )
        XCTAssertTrue(
            source.contains("PadStartupFailureView"),
            "the app must render a user-visible startup failure view instead of crashing"
        )
        XCTAssertTrue(
            source.contains("Couldn't start LumaHarbor"),
            "startup failure copy must explain what happened"
        )
    }

    /// Task 2: the global operation overlay must be driven by `LibraryBrowserSession
    /// .operationState` (Task 1), with a distinct title for each lifecycle
    /// state -- never one shared generic "Loading…" string standing in for
    /// add/scan/reconnect/remove -- and a RAW-safety message.
    func testPadLibraryViewRendersDistinctSourceOperationOverlayTitles() throws {
        let source = try String(contentsOf: Self.padAppSourceURL("PadLibraryView.swift"), encoding: .utf8)

        XCTAssertTrue(
            source.contains("library.operationState"),
            "the overlay must be derived from the session's operationState"
        )
        XCTAssertTrue(source.contains("L10n.t(\"Adding source…\")"))
        XCTAssertTrue(source.contains("L10n.t(\"Scanning source…\")"))
        XCTAssertTrue(source.contains("L10n.t(\"Reconnecting source…\")"))
        XCTAssertTrue(source.contains("L10n.t(\"Removing source…\")"))
        XCTAssertTrue(
            source.contains("without moving or changing your RAW files") ||
            source.contains("RAW files and sidecars stay exactly where they are"),
            "the overlay must include a RAW-safety message"
        )
        XCTAssertTrue(
            source.contains("case .addingSource:") &&
            source.contains("case .scanningSource:") &&
            source.contains("case .reconnectingSource:") &&
            source.contains("case .removingSource:"),
            "each operation must branch to its own distinct title, not a shared generic case"
        )
    }

    func testPadLibrarySourceAlertsShareTheRootAlertPresenter() throws {
        let library = try String(contentsOf: Self.padAppSourceURL("PadLibraryView.swift"), encoding: .utf8)
        let root = try String(contentsOf: Self.padAppSourceURL("PadRootView.swift"), encoding: .utf8)

        XCTAssertFalse(library.contains(".alert("), "A second alert below the root presenter can hide the library result")
        XCTAssertEqual(root.components(separatedBy: ".alert(").count - 1, 1)
        XCTAssertTrue(root.contains(".alert(item: presentedAlert)"))
        XCTAssertTrue(root.contains("library.sourceAddConfirmation"))
        XCTAssertTrue(root.contains("library.alert"))
        XCTAssertTrue(root.contains("editor.alert"))
        XCTAssertTrue(root.contains("confirmAmbiguousSource: confirmation.ambiguousLibraryID"))
        XCTAssertTrue(library.contains(".sheet(isPresented: $isAddingSource, onDismiss:"))
    }

    func testFolderPickerHandlesPickAndDismissInEitherOrder() throws {
        let library = try String(contentsOf: Self.padAppSourceURL("PadLibraryView.swift"), encoding: .utf8)

        XCTAssertTrue(library.contains("FolderPickerHandoff()"))
        XCTAssertTrue(library.contains("handleSourcePickerEvent(.dismissed, id: sourcePickerID)"))
        XCTAssertTrue(library.contains("handleSourcePickerEvent(.picked(url), id: sourcePickerID)"))
        XCTAssertTrue(library.contains("handleSourcePickerEvent(.cancelled, id: sourcePickerID)"))
        XCTAssertFalse(library.contains("guard let url = pickedSourceURL else { return }"))
    }

    func testPadLibraryViewUsesWidthPolicyForSidebarPresentation() throws {
        let source = try String(contentsOf: Self.padAppSourceURL("PadLibraryView.swift"), encoding: .utf8)

        XCTAssertTrue(
            source.contains("PadWorkspaceLayoutPolicy.layout(forWidth:"),
            "PadLibraryView must derive its layout from the shared available-width policy"
        )
        XCTAssertTrue(
            source.contains("case .overlay:") && source.contains("case .persistent:"),
            "PadLibraryView must handle overlay and persistent sidebar profiles explicitly"
        )
        XCTAssertFalse(
            source.contains(".frame(width: 280)"),
            "PadLibraryView must not hard-code the regular sidebar width"
        )
    }

    /// Task 2: the main content area's empty grid must distinguish "no
    /// sources at all" from an offline/needs-access selected source, an
    /// empty search, and a source with no supported RAW files -- and give
    /// each state a concrete next step, not just a title.
    func testPadLibraryGridHasDistinctEmptyOfflineAccessAndSearchStates() throws {
        let source = try String(contentsOf: Self.padAppSourceURL("PadLibraryGrid.swift"), encoding: .utf8)

        XCTAssertTrue(source.contains("Add a folder to start browsing RAW files"))
        XCTAssertTrue(source.contains("This source is offline"))
        XCTAssertTrue(source.contains("This source needs access"))
        XCTAssertTrue(source.contains("No photos match this search"))
        XCTAssertTrue(source.contains("No supported RAW files found"))
        XCTAssertTrue(source.contains("No photos match these filters"))
        XCTAssertTrue(source.contains(#"Button(L10n.t("Clear Filters")) { library.clearCatalogFilters() }"#))
        XCTAssertTrue(source.contains("Connect the drive again"))
        XCTAssertTrue(source.contains("Choose the original folder again"))
    }

    /// Claude iPad Phase 1 handoff: `PadWorkspaceState` (sidebar/inspector
    /// tab/filmstrip/handedness -- presentation state only, never an
    /// adjustment or undo entry) must actually be wired at scene level, not
    /// left as dead code `PadLibraryView`/`PadEditorView` never construct.
    /// It must live in `PadRootView`, above the library/editor route switch,
    /// so it survives `PadLibraryView` being torn down and recreated every
    /// time the route flips from library to editor and back -- a `@State`
    /// declared inside `PadLibraryView` itself would not.
    func testPadRootViewOwnsSceneScopedWorkspaceStateAndPassesItToLibrary() throws {
        let source = try String(contentsOf: Self.padAppSourceURL("PadRootView.swift"), encoding: .utf8)

        XCTAssertTrue(
            source.contains("@State private var workspaceState = PadWorkspaceState.initial"),
            "PadRootView must own the scene-scoped PadWorkspaceState above the library/editor route switch"
        )
        XCTAssertTrue(
            source.range(of: #"PadLibraryView\([\s\S]*?\bworkspaceState:\s*\$workspaceState\s*\)"#,
                         options: .regularExpression) != nil,
            "PadRootView must pass its own workspaceState binding into PadLibraryView"
        )
    }

    /// `PadLibraryGrid` (referenced as `content`) owns its own Select-mode,
    /// filter-sheet, and photo-opening `@State`. If `content` is referenced
    /// from more than one branch of `workspace(forWidth:)`'s switch/if
    /// (as it was before this fix -- once inside the `.overlay` case, again
    /// inside a `.persistent`-only helper), SwiftUI treats each occurrence
    /// as a distinct view identity, so crossing a width-profile breakpoint
    /// (rotation, Stage Manager resize) tears the first down and mounts the
    /// second fresh, silently resetting Select mode and the filter sheet
    /// even though `library.selectedPhotoIDs`/`pendingScrollAnchor`
    /// (an `@ObservedObject`, not view-local) survive regardless. `content`
    /// must appear exactly once, as a stable sibling next to an appearing/
    /// disappearing sidebar, never duplicated across branches.
    func testPadLibraryViewKeepsGridContentAtAStablePositionAcrossSidebarPresentations() throws {
        let source = try String(contentsOf: Self.padAppSourceURL("PadLibraryView.swift"), encoding: .utf8)

        XCTAssertTrue(source.contains("@Binding var workspaceState: PadWorkspaceState"))
        XCTAssertTrue(
            source.contains("workspaceState.isSidebarVisible"),
            "the persistent sidebar's shown/collapsed state must be driven by the scene-scoped workspaceState"
        )

        let bareContentReferences = source
            .components(separatedBy: "\n")
            .filter { $0.trimmingCharacters(in: .whitespaces) == "content" }
        XCTAssertEqual(
            bareContentReferences.count, 1,
            "content must be referenced exactly once so PadLibraryGrid keeps one stable SwiftUI identity " +
                "across every width profile and sidebar-visibility toggle"
        )
    }

    /// Task 3: a failed save must never read as neutral "not saved" -- it
    /// must say `Save failed` plainly and immediately reassure the user the
    /// RAW original is untouched, matching spec §5.4's save-state model and
    /// the plan's own Task 3 interface. Also confirms the editor's RAW
    /// decode-in-progress state keeps its own distinct, already-shipped
    /// `Decoding RAW…` copy rather than being folded into a generic spinner.
    func testPadEditorUsesSaveFailedCopyAndRawSafetyHint() throws {
        let inspector = try String(contentsOf: Self.padAppSourceURL("PadEditorInspectorContainer.swift"), encoding: .utf8)
        let source = inspector + (try String(contentsOf: Self.padAppSourceURL("PadEditorCanvasView.swift"), encoding: .utf8))
        let compactBranch = try XCTUnwrap(
            inspector.components(separatedBy: "if showsDomainBar && (dynamicTypeSize.isAccessibilitySize || isReviewingFirstEdit) {").last?
                .components(separatedBy: "} else {").first
        )
        XCTAssertTrue(compactBranch.contains("if case .failed = editor.saveState"))
        XCTAssertTrue(compactBranch.contains("saveStatusIndicator"))

        XCTAssertTrue(source.contains("L10n.t(\"Save failed\")"))
        XCTAssertFalse(source.contains("L10n.t(\"Not saved\")"))
        XCTAssertTrue(source.contains("L10n.t(\"Your RAW original was not changed.\")"))
        XCTAssertTrue(source.contains("L10n.t(\"Decoding RAW…\")"))
    }

    // MARK: - Root-package compile/behavior contract

    /// Mirrors `PadAppServices.init` exactly (short of the two `Pad*Model`
    /// typealiases themselves, which only exist in the app package): one
    /// `PhotoLibraryService`, one `PhotoDocumentStore`, a
    /// `LibraryBrowserSession` built via `LibraryBrowserDependencies
    /// .live(service:)`, and a `PhotoDocumentEditor` built via the same
    /// full explicit `PhotoDocumentEditorDependencies` initializer
    /// `PadAppServices` uses -- proving that composition actually compiles
    /// and behaves correctly from the root package, where it's testable.
    @MainActor
    func testLibraryAndEditorShareOnePhotoLibraryServiceAndOnePhotoDocumentStore() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PadLibraryCompositionContractTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let locations = ApplicationSupportLocations(baseURL: rootURL.appendingPathComponent("LumaHarbor", isDirectory: true))
        try locations.createDirectories()

        let decoder = CoreImageRawDecoder()
        let renderService = ImageRenderService()
        let pipeline = AdjustmentPipeline()
        let previewRenderer = CoreImagePreviewRenderer(decoder: decoder, pipeline: pipeline, renderService: renderService)

        let libraryService = try PhotoLibraryService(locations: locations, decoder: decoder)
        let documentStore = PhotoDocumentStore(rootURL: rootURL.appendingPathComponent("PhotoDocuments", isDirectory: true))

        let editorDependencies = PhotoDocumentEditorDependencies(
            store: documentStore,
            decoder: decoder,
            previewScheduler: PreviewScheduler(renderer: previewRenderer),
            previewRenderer: previewRenderer,
            makeScope: { url in ScopedFolderAccess(url: url, startAccessing: true) },
            resolveScope: { data in
                let access = try ScopedFolderAccess(resolving: data)
                return ResolvedSecurityScope(resource: access, isStale: access.isStale)
            },
            makeBookmark: { url in try SecurityScopedBookmark.makeBookmarkData(for: url) }
        )

        let library = LibraryBrowserSession(dependencies: .live(service: libraryService))
        let editor = PhotoDocumentEditor(dependencies: editorDependencies)
        XCTAssertNil(editor.document)
        XCTAssertTrue(library.sources.isEmpty)

        // A committed App copy, created the same way the single-photo
        // "Open RAW…" flow does, must become visible through the library
        // browser once its projection is refreshed -- exactly the wiring
        // `PadAppServices.refreshAppStorageProjection()` performs.
        let sourceURL = rootURL.appendingPathComponent("fixture.ARW")
        try Data(repeating: 0x5A, count: 4_096).write(to: sourceURL)
        let creation = try await documentStore.importCopy(of: sourceURL, bookmarkData: nil)
        await documentStore.finalizeCreation(creation)

        let listing = try await documentStore.committedDocuments()
        XCTAssertTrue(listing.failures.isEmpty)
        try await libraryService.refreshAppStorageProjection { listing.documents }

        let appStoragePhotos = try await libraryService.photos(inLibrary: .appStorage)
        XCTAssertEqual(appStoragePhotos.count, 1)
        XCTAssertEqual(appStoragePhotos.first?.id, PhotoID(creation.document.id))
        XCTAssertEqual(appStoragePhotos.first?.libraryID, .appStorage)
        XCTAssertTrue(
            appStoragePhotos.first?.relativePath.hasSuffix(sourceURL.lastPathComponent) ?? false,
            "the projected asset's relativePath must be derived from the committed document's working file"
        )
    }
}
