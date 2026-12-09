import AppKit
import SwiftUI
import XCTest
@testable import LumaHarborApp

@MainActor
final class PresetImportSheetLayoutTests: XCTestCase {
    func testXMPPreviewAndResultsLayOutAfterImport() async throws {
        _ = NSApplication.shared
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("PresetCoreTests/Fixtures/XMP/basic-hsl-curve.xmp")
        let library = PresetLibraryViewModel(myRepository: RecordingPresetRepository())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 440),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        defer { window.close() }

        window.contentViewController = NSHostingController(rootView:
            Color.clear.frame(width: 520, height: 440)
                .sheet(isPresented: .constant(true)) {
                    ImportPresetSheet(presetLibrary: library)
                }
        )
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        let sheet = try XCTUnwrap(importSheet(in: window))
        defer { window.endSheet(sheet) }
        let initialHeight = layout(sheet)

        await library.previewImport([fixture])
        XCTAssertEqual(library.importState, .preview)
        let item = try XCTUnwrap(library.importItems.first)
        let summary = item.summary(for: item.preview.proposedPreset)
        XCTAssertEqual(summary.applied.count, 35)
        XCTAssertEqual(summary.approximated.count, 16)
        XCTAssertEqual(summary.unsupported.count + summary.preservedOnly.count, 3)
        XCTAssertGreaterThan(layout(sheet), initialHeight)

        library.setApproximateField(.basicContrast, included: false, for: item.id)
        _ = layout(sheet)

        await library.confirmImport(scope: .mine)
        guard case .result(let result) = library.importState else { return XCTFail("Expected import results") }
        let saved = try XCTUnwrap(result.imported.first)
        XCTAssertEqual(saved.approximated.count, 15)
        XCTAssertEqual(saved.excluded, ["Contrast2012"])
        XCTAssertGreaterThan(layout(sheet), initialHeight)
    }

    private func importSheet(in window: NSWindow) -> NSWindow? {
        let deadline = Date().addingTimeInterval(2)
        while window.attachedSheet == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return window.attachedSheet
    }

    private func layout(_ sheet: NSWindow) -> CGFloat {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        sheet.layoutIfNeeded()
        XCTAssertEqual(sheet.contentView?.bounds.width, 520)
        return sheet.frame.height
    }
}
