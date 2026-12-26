import AdjustmentUI
import EditorCore
import Foundation
import RawProcessingCore
import XCTest
@testable import LumaHarborApp

/// Same source-parsing approach as `InspectorAdjustmentGroupsContractTests`
/// -- see that file's own header comment for why. Phase 2 Task 2.3: the
/// crop overlay must actually be reachable from `EditorView`, gated on
/// `EditorSession.toolMode == .crop`, and built from the same fitted-image
/// rectangle the photo itself is drawn in -- not merely exist as an unused
/// type somewhere in `LumaHarborApp`.
final class CropOverlayContractTests: XCTestCase {
    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CropOverlayContractTests.swift
            .deletingLastPathComponent() // LumaHarborAppTests
            .deletingLastPathComponent() // Tests
    }()

    private static func loadSource(_ relativePath: String) throws -> String {
        try String(
            contentsOf: repositoryRootURL.appendingPathComponent(relativePath, isDirectory: false),
            encoding: .utf8
        )
    }

    func testEditorViewOnlyMountsTheCropOverlayInCropToolMode() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("model.editor.toolMode == .crop"), "the overlay must be gated on the crop tool being active")
        XCTAssertTrue(source.contains("CropOverlayView("), "EditorView must actually mount the overlay, not just define the condition")
    }

    /// The overlay must line up with the same rectangle the `Image` itself
    /// is fit into (`.aspectRatio(contentMode: .fit)` plus the view's own
    /// 16pt padding), or crop handles would drift away from the photo they
    /// are supposedly editing.
    func testEditorViewComputesTheOverlaysFrameFromTheSameFittedImageRect() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/EditorView.swift")

        XCTAssertTrue(source.contains("AspectFitRect.fitting("))
        XCTAssertTrue(source.contains("imageFrame:"))
    }

    func testCropOverlayViewRoutesEveryDragThroughTheSharedCanvasDrag() throws {
        let source = try Self.loadSource("Sources/LumaHarborApp/Views/CropOverlayView.swift")

        XCTAssertTrue(source.contains("editor.updateCanvasDrag"), "crop edits must go through the same undo/autosave path every other adjustment uses")
        XCTAssertTrue(source.contains("CropDragMath.updatedCrop("), "the drag math itself must be the unit-tested pure function, not reimplemented inline")
        XCTAssertTrue(source.contains("CanvasDrag("))
    }

    func testIPadCropHandlesKeepA44PointTouchTarget() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadCropOverlayView.swift")

        XCTAssertTrue(
            source.contains("private static let handleHitAreaSize: CGFloat = 44"),
            "the iPad crop overlay must name its 44pt touch-target constant"
        )
        XCTAssertTrue(
            source.contains(".frame(width: Self.handleHitAreaSize, height: Self.handleHitAreaSize)"),
            "the iPad crop handle gesture surface must use the 44pt target"
        )
    }

    func testIPadVerticalWipeKeepsA44PointTouchTarget() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift")

        XCTAssertTrue(
            source.contains(".frame(width: 44)") &&
                source.contains(".frame(maxHeight: .infinity)"),
            "the iPad vertical-wipe divider must expose a 44pt touch target"
        )
        XCTAssertTrue(
            source.contains("value.translation.width / wipeProxy.size.width"),
            "the expanded touch target must translate from the divider's starting position"
        )
        XCTAssertTrue(
            source.contains("wipeDragStartPosition") && source.contains(".onEnded { _ in"),
            "the wipe gesture must capture and clear its starting position per drag"
        )
        XCTAssertTrue(
            source.contains("private func verticalWipeCanvas(viewportScale: CGFloat) -> some View") &&
                source.contains("GeometryReader { wipeProxy in"),
            "the wipe divider must calculate its geometry from the padded viewport, not the outer canvas"
        )
    }

    /// VoiceOver read the iPad crop handles in English on a zh-Hant device.
    func testIPadCropHandleAccessibilityLabelsAreLocalized() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadCropOverlayView.swift")

        for key in ["Crop top left", "Crop top right", "Crop bottom left", "Crop bottom right", "Move crop"] {
            XCTAssertTrue(
                source.contains("return L10n.t(\"\(key)\")"),
                "the iPad crop handle label \"\(key)\" must go through L10n"
            )
            XCTAssertFalse(
                source.contains("return \"\(key)\""),
                "the iPad crop handle label \"\(key)\" must not be a hard-coded English string"
            )
        }
    }

    /// IPAD-F4: framing the original to the divider width rescaled it, so
    /// the before side shrank and exposed the edited image above and below.
    func testIPadVerticalWipeFitsBothImagesToTheFullViewport() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift")
        let start = try XCTUnwrap(source.range(of: "private func verticalWipeCanvas(viewportScale: CGFloat) -> some View"))
        let end = try XCTUnwrap(source.range(of: ".fill(.white.opacity(0.9))", range: start.upperBound..<source.endIndex))
        let images = String(source[start.upperBound..<end.lowerBound])

        XCTAssertEqual(
            images.components(separatedBy: ".frame(width: wipeProxy.size.width, height: wipeProxy.size.height)").count - 1,
            2,
            "the edited and original images must both fit to the full wipe viewport"
        )
        XCTAssertTrue(
            images.contains(".mask(alignment: .leading)"),
            "the original must be masked at the divider instead of rescaled"
        )
        XCTAssertFalse(
            images.contains(".frame(width: wipeProxy.size.width * editor.wipePosition)"),
            "the original must not be framed to the divider width"
        )
    }

    func testIPadVerticalWipeMasksImagesOnOppositeSidesOfTheDivider() throws {
        let source = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadEditorCanvasView.swift")
        let start = try XCTUnwrap(source.range(of: "private func verticalWipeCanvas(viewportScale: CGFloat) -> some View"))
        let end = try XCTUnwrap(source.range(of: ".fill(.white.opacity(0.9))", range: start.upperBound..<source.endIndex))
        let wipe = source[start.upperBound..<end.lowerBound]
        let edited = try XCTUnwrap(wipe.range(of: "canvasImage(edited)"))
        let original = try XCTUnwrap(wipe.range(of: "canvasImage(original)"))
        let editedLayer = wipe[edited.upperBound..<original.lowerBound]
        let originalLayer = wipe[original.upperBound...]

        XCTAssertTrue(wipe.contains("let dividerX = wipeProxy.size.width * editor.wipePosition"))
        XCTAssertTrue(
            editedLayer.contains(".mask(alignment: .trailing)") &&
                editedLayer.contains("width: max(wipeProxy.size.width - dividerX, 0)"),
            "the edited image must not show through the original's letterbox margins"
        )
        XCTAssertTrue(
            originalLayer.contains(".mask(alignment: .leading)") &&
                originalLayer.contains("width: max(dividerX, 0)"),
            "the original image must be clipped at the same divider edge"
        )
    }

    /// W1-5: formerly `testEveryNewCropSourceFileExists`, which loaded each
    /// crop file by path and broke when W2-3 moves `CropDragMath` into a
    /// shared module even though nothing changes. A type contract keeps the intent (the crop types exist and
    /// have the shapes `EditorView` uses) without pinning file locations.
    /// Their math is covered by `AspectFitRectTests` and
    /// `AdjustmentUITests/CropDragMathTests` (moved there by W2-3).
    @MainActor
    func testCropTypesKeepTheShapesEditorViewUses() {
        let fitted = AspectFitRect.fitting(
            imageSize: CGSize(width: 200, height: 100),
            in: CGSize(width: 400, height: 400)
        )
        XCTAssertEqual(fitted, CGRect(x: 0, y: 100, width: 400, height: 200))

        let updateCrop: (NormalizedCropRect, CropHandle, CGSize, CGSize, Double?) -> NormalizedCropRect =
            CropDragMath.updatedCrop(base:handle:translation:imageFrameSize:normalizedAspectRatio:)
        let full = NormalizedCropRect.full
        XCTAssertEqual(updateCrop(full, .move, .zero, CGSize(width: 100, height: 100), nil), full)

        let overlay = CropOverlayView(editor: EditorSession(), imageFrame: fitted)
        XCTAssertEqual(overlay.imageFrame, fitted)
    }

    /// W2-3: Mac and iPad crop drags run through one implementation.
    /// `CropDragMath` lives in `AdjustmentUI`, which both apps import. If
    /// `LumaHarborApp` defined its own copy again, the unqualified name below
    /// would be ambiguous and this file would not compile. The iPad app is a
    /// separate SwiftPM package outside this test graph, so its side stays a
    /// source check (the same approach W1-5 kept for the other iPad tests).
    func testMacAndIPadCropOverlaysShareTheAdjustmentUICropDragMath() throws {
        XCTAssertEqual(String(reflecting: CropDragMath.self), "AdjustmentUI.CropDragMath")
        XCTAssertEqual(String(reflecting: CropHandle.self), "AdjustmentUI.CropHandle")

        let mac = try Self.loadSource("Sources/LumaHarborApp/Views/CropOverlayView.swift")
        XCTAssertTrue(mac.contains("import AdjustmentUI"), "the Mac overlay must import the shared module")
        XCTAssertTrue(mac.contains("CropDragMath.updatedCrop("), "the Mac overlay must call the shared drag math")

        let pad = try Self.loadSource("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadCropOverlayView.swift")
        XCTAssertTrue(pad.contains("import AdjustmentUI"), "the iPad overlay must import the shared module")
        XCTAssertTrue(pad.contains("CropDragMath.updatedCrop("), "the iPad overlay must call the shared drag math")
        XCTAssertFalse(pad.contains("PadCropDragMath"), "the iPad-only copy of the drag math must be gone")
        XCTAssertFalse(pad.contains("PadCropHandle"), "the iPad overlay must use the shared CropHandle")
    }
}
