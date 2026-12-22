import AdjustmentUI
import AppKit
import EditorCore
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI
import XCTest
@testable import LumaHarborApp

/// Sends real mouse events to each canvas overlay in an offscreen window.
/// The iPad mask overlays live in `AdjustmentUI`, so they run here too.
/// `PadCropOverlayView` is outside this package and has a source check.
@MainActor
final class CanvasDragUndoTests: XCTestCase {
    private static let size = CGSize(width: 400, height: 300)
    private static let frame = CGRect(origin: .zero, size: size)
    private static let radius = 0.2
    /// Where the direction handle of a gradient with angle 0 is drawn.
    private static let directionX = 200 + 0.4 * 500 / 2
    private var window: NSWindow?

    override func tearDown() async throws {
        await MainActor.run {
            window?.orderOut(nil)
            window = nil
        }
        try await super.tearDown()
    }

    func testMacCropDragIsOneUndoStep() throws {
        let crop = NormalizedCropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        try assertOneStep(mode: .crop, start: CGPoint(x: 200, y: 150), setUp: { $0.geometry.crop = crop }) {
            CropOverlayView(editor: $0, imageFrame: Self.frame)
        }
        try assertOneStep(mode: .crop, start: CGPoint(x: 100, y: 75), setUp: { $0.geometry.crop = crop }) {
            CropOverlayView(editor: $0, imageFrame: Self.frame)
        }
    }

    func testLinearGradientDragIsOneUndoStep() throws {
        for start in [CGPoint(x: 200, y: 150), CGPoint(x: Self.directionX, y: 150)] {
            try assertOneStep(mode: .linearGradient, start: start, setUp: Self.add(.linearGradient)) {
                LinearGradientOverlayView(editor: $0, imageFrame: Self.frame)
            }
            try assertOneStep(mode: .linearGradient, start: start, setUp: Self.add(.linearGradient)) {
                LinearGradientMaskOverlayView(editor: $0, imageFrame: Self.frame)
            }
        }
    }

    func testRadialGradientDragIsOneUndoStep() throws {
        for start in [CGPoint(x: 200, y: 150), CGPoint(x: 260, y: 150), CGPoint(x: 200, y: 210)] {
            try assertOneStep(mode: .radialGradient, start: start, setUp: Self.add(.radialGradient)) {
                RadialMaskOverlayView(editor: $0, imageFrame: Self.frame)
            }
        }
    }

    func testSpotHealDragIsOneUndoStep() throws {
        // Target, size, and the default source of a clone.
        for start in [CGPoint(x: 200, y: 150), CGPoint(x: 260, y: 150), CGPoint(x: 200, y: 15)] {
            try assertOneStep(mode: .spotHeal, start: start, setUp: Self.add(.spotHeal)) {
                SpotHealOverlayView(editor: $0, imageFrame: Self.frame)
            }
            try assertOneStep(mode: .spotHeal, start: start, setUp: Self.add(.spotHeal)) {
                SpotHealMaskOverlayView(editor: $0, imageFrame: Self.frame)
            }
        }
    }

    func testLegacyBrushStrokeIsOneUndoStepAndAClickPaintsADot() throws {
        let editor = try show(mode: .brush, setUp: Self.add(.brush)) {
            LegacyBrushMaskOverlayView(editor: $0, imageFrame: Self.frame)
        }
        let before = editor.adjustments
        drag(from: CGPoint(x: 120, y: 150))
        let released = editor.adjustments
        XCTAssertEqual(strokes(editor).count, 1)
        XCTAssertGreaterThan(strokes(editor).first?.points.count ?? 0, 100)
        click(at: CGPoint(x: 60, y: 60))
        XCTAssertEqual(strokes(editor).map(\.points.count).last, 1)

        editor.undo()
        XCTAssertEqual(editor.adjustments, released)
        editor.undo()
        XCTAssertEqual(editor.adjustments, before)
        editor.redo()
        XCTAssertEqual(editor.adjustments, released)
    }

    /// The overlay goes away before the mouse button is released.
    func testDragInterruptedByAToolChangeKeepsItsValueAndDoesNotJoinTheNextDrag() throws {
        let editor = try show(mode: .linearGradient, setUp: Self.add(.linearGradient)) {
            LinearGradientOverlayView(editor: $0, imageFrame: Self.frame)
        }
        let before = editor.adjustments
        send(.leftMouseDown, at: CGPoint(x: 200, y: 150))
        for step in 1...5 { send(.leftMouseDragged, at: CGPoint(x: 200 + step * 4, y: 150)) }
        let interrupted = editor.adjustments
        XCTAssertNotEqual(interrupted, before)
        editor.setToolMode(.adjust)
        pump()
        send(.leftMouseUp, at: CGPoint(x: 220, y: 150))
        XCTAssertEqual(editor.adjustments, interrupted)

        editor.setToolMode(.linearGradient)
        pump()
        drag(from: CGPoint(x: 220, y: 150), ticks: 5)
        XCTAssertNotEqual(editor.adjustments, interrupted)
        editor.undo()
        XCTAssertEqual(editor.adjustments, interrupted)
        editor.undo()
        XCTAssertEqual(editor.adjustments, before)
    }

    /// SwiftUI cancels the drag of a disabled view and never calls `onEnded`.
    func testCancelledDragDoesNotJoinTheNextDragOrUseItsStart() throws {
        let editor = try show(mode: .linearGradient, setUp: Self.add(.linearGradient)) {
            LinearGradientOverlayView(editor: $0, imageFrame: Self.frame).disabled($0.isShowingOriginal)
        }
        let before = editor.adjustments
        send(.leftMouseDown, at: CGPoint(x: 200, y: 150))
        for step in 1...5 { send(.leftMouseDragged, at: CGPoint(x: 200 + step * 4, y: 150)) }
        let cancelled = editor.adjustments
        XCTAssertNotEqual(cancelled, before)
        editor.isShowingOriginal = true
        pump()
        send(.leftMouseDragged, at: CGPoint(x: 260, y: 150))
        XCTAssertEqual(editor.adjustments, cancelled, "the drag must be cancelled")
        send(.leftMouseUp, at: CGPoint(x: 260, y: 150))
        editor.isShowingOriginal = false
        pump()

        drag(from: CGPoint(x: 220, y: 150), ticks: 20)
        XCTAssertEqual(try XCTUnwrap(editor.adjustments.localAdjustments.first).geometry.x, 0.575, accuracy: 0.001)
        editor.undo()
        XCTAssertEqual(editor.adjustments, cancelled)
        editor.undo()
        XCTAssertEqual(editor.adjustments, before)
    }

    func testPadCropOverlayUsesTheSharedDrag() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadCropOverlayView.swift"
        ), encoding: .utf8)
        XCTAssertTrue(source.contains("CanvasDrag("))
        XCTAssertTrue(source.contains("editor.updateCanvasDrag(isFirstTick: isFirstTick)"))
        XCTAssertFalse(source.contains("DragGesture("))
    }

    // MARK: - Helpers

    private static func add(_ kind: LocalAdjustmentKind) -> (inout PhotoAdjustments) -> Void {
        { adjustments in
            var geometry = LocalAdjustmentGeometry()
            geometry.x = 0.5
            geometry.y = 0.5
            geometry.angleDegrees = 0
            geometry.range = 0.4
            geometry.radius = Self.radius
            geometry.healMode = .clone
            adjustments.localAdjustments = [LocalAdjustment(kind: kind, geometry: geometry)]
        }
    }

    private func strokes(_ editor: EditorSession) -> [BrushStroke] {
        editor.adjustments.localAdjustments.first?.geometry.brushStrokes ?? []
    }

    private func assertOneStep<Overlay: View>(
        mode: EditorToolMode, start: CGPoint,
        setUp: @escaping (inout PhotoAdjustments) -> Void,
        file: StaticString = #filePath, line: UInt = #line,
        @ViewBuilder overlay: @escaping (EditorSession) -> Overlay
    ) throws {
        let editor = try show(mode: mode, setUp: setUp, overlay: overlay)
        editor.setAdjustment(.exposure, to: 0.5)
        let before = editor.adjustments

        click(at: start)
        XCTAssertEqual(editor.adjustments, before, "a click must not edit", file: file, line: line)

        drag(from: start)
        let released = editor.adjustments
        XCTAssertNotEqual(released, before, "the drag must reach the handle", file: file, line: line)

        editor.undo()
        XCTAssertEqual(editor.adjustments, before, "one undo must restore the state before the drag", file: file, line: line)
        editor.redo()
        XCTAssertEqual(editor.adjustments, released, "redo must restore the released state", file: file, line: line)
        editor.undo()
        editor.undo()
        XCTAssertEqual(editor.adjustments.exposure, 0, "steps before the drag must survive", file: file, line: line)
        XCTAssertFalse(editor.canUndo, file: file, line: line)
    }

    private func show<Overlay: View>(
        mode: EditorToolMode, setUp: (inout PhotoAdjustments) -> Void,
        @ViewBuilder overlay: @escaping (EditorSession) -> Overlay
    ) throws -> EditorSession {
        var adjustments = PhotoAdjustments.neutral
        setUp(&adjustments)
        let editor = EditorSession()
        editor.open(
            photo: PhotoAsset(
                id: PhotoID(), libraryID: LibraryID(), relativePath: "fixture.ARW",
                fingerprint: FileFingerprint(fileSize: 4, edgeDigest: "fixture"), status: .ready
            ),
            sourceURL: URL(fileURLWithPath: "/fixture.ARW"), adjustments: adjustments, isReadOnly: false
        )
        editor.setToolMode(mode)
        editor.selectLocalAdjustment(id: adjustments.localAdjustments.first?.id)

        window?.orderOut(nil)
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -4_000, y: -4_000), size: Self.size),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Canvas(editor: editor, mode: mode, overlay: overlay)
            .frame(width: Self.size.width, height: Self.size.height))
        window.orderFront(nil)
        self.window = window
        pump()
        return editor
    }

    /// More ticks than the 100-step history holds.
    private func drag(from start: CGPoint, ticks: Int = 120) {
        send(.leftMouseDown, at: start)
        for tick in 1...ticks {
            send(.leftMouseDragged, at: CGPoint(x: start.x + CGFloat(tick) * 0.5, y: start.y + CGFloat(tick) * 0.25))
        }
        send(.leftMouseUp, at: CGPoint(x: start.x + CGFloat(ticks) * 0.5, y: start.y + CGFloat(ticks) * 0.25))
        pump()
    }

    private func click(at point: CGPoint) {
        send(.leftMouseDown, at: point)
        send(.leftMouseUp, at: point)
        pump()
    }

    private func send(_ type: NSEvent.EventType, at point: CGPoint) {
        guard let window, let event = NSEvent.mouseEvent(
            with: type, location: CGPoint(x: point.x, y: Self.size.height - point.y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return XCTFail("could not create the mouse event") }
        window.sendEvent(event)
        RunLoop.main.run(until: Date().addingTimeInterval(0.001))
    }

    private func pump() {
        window?.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}

/// Shows the overlay only for its tool, as the editor canvas does.
private struct Canvas<Overlay: View>: View {
    @ObservedObject var editor: EditorSession
    let mode: EditorToolMode
    let overlay: (EditorSession) -> Overlay

    var body: some View {
        ZStack {
            if editor.toolMode == mode { overlay(editor) }
        }
    }
}
