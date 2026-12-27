import Foundation
import XCTest

/// Inspector hierarchy/typography/preview-responsiveness spec (2026-09-14)
/// §5.2/§5.6: "Changing the selected band must not render the photo, write
/// history, save the sidecar, or reset any values" and "Group expansion,
/// histogram collapse, HSL band selection...submit zero photo previews."
///
/// The real guarantee is architectural, not a runtime flag to assert on: the
/// band-selector view has no reference to `EditorSession`/`EditorCore` at
/// all, so there is no code path by which selecting a band could reach the
/// preview scheduler, undo history, or sidecar writer. These tests pin that
/// architecture so a future change can't quietly reintroduce a dependency
/// that would make band selection capable of triggering a render.
final class ZeroRenderPresentationContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // ZeroRenderPresentationContractTests.swift
            .deletingLastPathComponent() // AdjustmentUITests
            .deletingLastPathComponent() // Tests
    }()

    private static func loadSource(_ relativePath: String) throws -> String {
        try String(contentsOf: repositoryRootURL.appendingPathComponent(relativePath), encoding: .utf8)
    }

    func testHSLBandGridSelectorHasNoDependencyOnEditorCoreOrRawProcessingRender() throws {
        let source = try Self.loadSource("Sources/AdjustmentUI/HSLBandGridSelector.swift")

        XCTAssertFalse(source.contains("import EditorCore"), "the band selector must not depend on EditorSession -- selecting a band must be architecturally incapable of rendering, writing history, or saving")
    }

    func testHSLBandSelectorModelHasNoDependencyOnEditorCore() throws {
        let source = try Self.loadSource("Sources/AdjustmentUI/HSLBandSelectorModel.swift")

        XCTAssertFalse(source.contains("import EditorCore"))
    }

    /// The Level 1 disclosure toggle must only mutate host-local expansion
    /// state, never call into `model.editor`. T4b: Mac now binds the shared
    /// `InspectorLevel1DisclosureGroup` to `$expandedSections.isExpanded(_:)`;
    /// the binding's set/get behavior is covered by
    /// `InspectorShellTests.testExpansionBindingReadsAndWritesOneSectionOnly`
    /// and the component's lack of an `EditorSession` dependency by
    /// `InspectorLevel1DisclosureGroupContractTests`.
    func testInspectorViewDisclosureToggleOnlyMutatesLocalExpansionState() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/InspectorView.swift")
        XCTAssertTrue(source.contains("@State private var expandedSections = InspectorSectionExpansionPolicy.initialExpanded"))
        XCTAssertTrue(source.contains("isExpanded: $expandedSections.isExpanded(host)"))
        let binding = try XCTUnwrap(source.range(of: "isExpanded: $expandedSections.isExpanded(host)"))
        let line = source[source.lineRange(for: binding)]
        XCTAssertFalse(line.contains("model.editor"), "the disclosure binding must never call into EditorSession")
    }

    /// The histogram's own collapse toggle must be pure local `@State` --
    /// nothing about it may reach `EditorSession`.
    func testHistogramPanelCollapseToggleHasNoDependencyOnEditorCore() throws {
        let source = try Self.loadSource("Sources/AdjustmentUI/HistogramPanel.swift")

        XCTAssertTrue(source.contains("@State private var isExpandedHere"))
        XCTAssertTrue(source.contains("isExpanded: isExpanded,"), "the title row must open and close the panel")
        XCTAssertTrue(source.contains("showsContent: !isCollapsed || hasClipping"))
        XCTAssertFalse(source.contains("import EditorCore"))
        XCTAssertFalse(source.contains("EditorSession"))
    }

    /// Every continuous-adjustment panel the spec names (§5.6's migration
    /// list) must share the same preview/commit transaction, not a
    /// per-panel reinvention.
    func testEveryMigratedContinuousPanelSharesThePreviewCommitTransaction() throws {
        for filename in [
            "BasicAdjustmentPanel.swift", "ColorAdjustmentPanel.swift", "ColorGradingAdjustmentPanel.swift",
            "DetailAdjustmentPanel.swift", "EffectsAdjustmentPanel.swift", "PresenceAdjustmentPanel.swift",
        ] {
            let source = try Self.loadSource("Sources/AdjustmentUI/\(filename)")
            XCTAssertTrue(source.contains("onPreview:"), "\(filename) must preview drags through the shared transaction")
            XCTAssertTrue(source.contains("previewContinuousEdit"), "\(filename) must call EditorSession.previewContinuousEdit")
            XCTAssertTrue(source.contains("onCommitPreview:"), "\(filename) must commit exactly once at gesture end")
            XCTAssertTrue(source.contains("commitContinuousEdit()"), "\(filename) must call EditorSession.commitContinuousEdit()")
        }
    }
}
