import AppKit
import SwiftUI
import XCTest
@testable import EditorCore
@testable import LumaHarborApp
import Localization
import PhotoLibraryCore
import RawProcessingCore

/// An `.alert(item:)` around a view keeps the ones inside it from appearing.
/// These tests host the real views in a window, because the alert value on the
/// model was correct while nothing appeared on screen.
@MainActor
final class SaveFailureAlertPresentationTests: AppViewModelTestCase {
    func testAFailedSaveShowsAnAlertInTheMainWindow() async throws {
        let model = try await makeModelWithOpenPhoto()
        let window = await host(RootView(), model: model)
        defer { close(window, model: model) }

        model.editor.updateAdjustments { $0.exposure = 1 }
        await model.editor.save()

        let alert = try XCTUnwrap(model.editor.alert)
        try await assertPresented([alert.title, alert.message, try XCTUnwrap(alert.nextStep)], in: window)
    }

    func testTheAmbiguousFolderQuestionStillAppearsInTheMainWindow() async throws {
        let model = try await makeModelWithOpenPhoto()
        let window = await host(RootView(), model: model)
        defer { close(window, model: model) }

        let confirmation = LibrarySourceAddConfirmation(
            url: URL(fileURLWithPath: "/SyntheticLibrary"), ambiguousLibraryID: LibraryID()
        )
        model.sourceAddConfirmation = confirmation

        try await assertPresented([confirmation.message], in: window)
    }

    /// The presets tab can't be selected from here, so this hosts the browser
    /// inside the modifier that `RootView` puts around its detail pane.
    func testAPresetErrorShowsAnAlertInTheInspector() async throws {
        let model = try await makeModelWithOpenPhoto()
        let window = await host(
            HStack { PresetBrowserView() }.modifier(SourceAddConfirmationAlert()), model: model
        )
        defer { close(window, model: model) }

        model.presetLibrary.alert = UserAlert(title: "Preset title", message: "Preset message")

        try await assertPresented(["Preset title", "Preset message"], in: window)
    }

    func testAPresetErrorThatArrivesDuringAnotherOneAppearsNext() async throws {
        let model = try await makeModelWithOpenPhoto()
        let window = await host(PresetBrowserView(), model: model)
        defer { close(window, model: model) }

        model.presetLibrary.alert = UserAlert(title: "First title", message: "First message")
        try await assertPresented(["First title"], in: window)
        model.presetLibrary.alert = UserAlert(title: "Second title", message: "Second message")
        try await Task.sleep(for: .milliseconds(500))
        try await assertPresented(["First title"], in: window)

        try pressDefaultButton(in: window)
        try await waitUntil("the second error appears") {
            Self.texts(in: window.attachedSheet?.contentView).contains { $0.contains("Second title") }
        }

        try pressDefaultButton(in: window)
        // The sheet closes just before the alert is cleared.
        try await waitUntil("the last error closes and is cleared") {
            window.attachedSheet == nil && model.presetLibrary.alert == nil
        }
    }

    func testPresetErrorsShareOneAlertAndLeaveOpenSheetsToShowTheirOwn() {
        let export = UserAlert(title: "Export", message: "Failed")
        let library = UserAlert(title: "Library", message: "Failed")
        func visible(_ exportError: UserAlert?, _ libraryAlert: UserAlert?, sheet: Bool) -> UserAlert? {
            PresetBrowserView.visibleAlert(
                exportError: exportError, libraryAlert: libraryAlert, isPresetSheetOpen: sheet
            )
        }

        XCTAssertEqual(visible(export, nil, sheet: false), export)
        XCTAssertEqual(visible(nil, library, sheet: false), library)
        XCTAssertEqual(visible(export, library, sheet: false), export)
        XCTAssertNil(visible(nil, library, sheet: true))
        XCTAssertNil(visible(nil, nil, sheet: false))
    }

    private func makeModelWithOpenPhoto() async throws -> LibraryViewModel {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices(
            saveAdjustments: { _, _ in throw AtomicWriteError.insufficientDiskSpace }
        )
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        model.requestSelectPhoto(try XCTUnwrap(model.photos.first).id)
        try await waitUntil("the photo opens") { model.editor.photo != nil }
        return model
    }

    /// `attachForTesting` marks the model as started, so `RootView` never opens
    /// the user's own library here.
    private func host(_ content: some View, model: LibraryViewModel) async -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentViewController = NSHostingController(rootView:
            content.frame(width: 1100, height: 700).environmentObject(model)
        )
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(window.attachedSheet, "Nothing may be shown before the failure")
        return window
    }

    private func assertPresented(
        _ expected: [String], in window: NSWindow, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        try await waitUntil("the alert appears", file: file, line: line) { window.attachedSheet != nil }
        let texts = Self.texts(in: window.attachedSheet?.contentView)
        for text in expected {
            XCTAssertTrue(texts.contains { $0.contains(text) }, "\(text) not in \(texts)", file: file, line: line)
        }
    }

    private func waitUntil(
        _ description: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting until \(description)", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func close(_ window: NSWindow, model: LibraryViewModel) {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        model.editor.close()
        window.contentViewController = nil
        window.close()
    }

    private func pressDefaultButton(in window: NSWindow) throws {
        func buttons(in view: NSView) -> [NSButton] {
            ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
        }
        let content = try XCTUnwrap(window.attachedSheet?.contentView)
        try XCTUnwrap(buttons(in: content).first { $0.title == L10n.t("OK") }).performClick(nil)
    }

    private static func texts(in view: NSView?) -> [String] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { texts(in: $0) }
    }
}
