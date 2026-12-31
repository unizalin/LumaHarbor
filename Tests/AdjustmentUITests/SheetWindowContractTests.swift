import AppKit
import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI
import XCTest
@testable import AdjustmentUI

/// The Mac windows share one layout, so that a change of it reaches all of them.
final class SheetWindowContractTests: XCTestCase {
    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheMacWindowsUseTheSharedLayout() throws {
        for (path, count) in [
            ("LumaHarborApp/Views/LibraryFilterSheets", 2), ("LumaHarborApp/Views/ImportPresetSheet", 1),
            ("AdjustmentUI/AdjustmentSettingsSheet", 1), ("AdjustmentUI/LightroomImportView", 1),
            ("AdjustmentUI/LocalAdjustmentsPanel", 1), ("AdjustmentUI/StarStackWindow", 1),
            ("AdjustmentUI/SkyColorWindow", 1)
        ] {
            let source = try Self.source("Sources/\(path).swift")
            XCTAssertEqual(source.components(separatedBy: "SheetWindow(\n").count - 1, count, path)
        }
        for path in ["LibraryFilterSheets", "SettingsView"] {
            let source = try Self.source("Sources/LumaHarborApp/Views/\(path).swift")
            XCTAssertFalse(source.contains("Form {"), path)
            XCTAssertTrue(source.contains("SheetRow(L10n.t("), path)
        }
    }

    func testTheWayOutIsOnTheLeftAndTheMainActionOnTheRight() throws {
        let window = try Self.source("Sources/AdjustmentUI/SheetWindow.swift")
        let leave = try XCTUnwrap(window.range(of: "button(leave).keyboardShortcut(.cancelAction)"))
        let space = try XCTUnwrap(window.range(of: "Spacer()\n", range: leave.upperBound..<window.endIndex))
        XCTAssertNotNil(window.range(of: "button(main).keyboardShortcut(.defaultAction)", range: space.upperBound..<window.endIndex))
        XCTAssertTrue(window.contains(".panelTitle(.page)"))
    }

    /// Spanish and Japanese need more room than the row has.
    @MainActor
    func testLongChoicesBecomeAMenuInsteadOfAWiderWindow() {
        func controls(_ titles: [String]) -> [NSView] {
            let host = NSHostingView(rootView: SheetWindow("Title", leave: nil) {
                SheetRow("Name") {
                    Picker("", selection: .constant(titles[0])) { ForEach(titles, id: \.self) { Text($0).tag($0) } }
                        .sheetChoices()
                }
            })
            host.frame = NSRect(x: 0, y: 0, width: 440, height: 200)
            host.layoutSubtreeIfNeeded()
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            for view in all(host) where view is NSControl {
                let frame = view.convert(view.bounds, to: host)
                XCTAssertGreaterThanOrEqual(frame.minX, 20, titles[0])
                XCTAssertLessThanOrEqual(frame.maxX, 420, titles[0])
            }
            return all(host)
        }
        XCTAssertTrue(controls(["One", "Two"]).contains { $0 is NSSegmentedControl })
        let long = controls(["Mis ajustes preestablecidos", "Esta biblioteca de fotos"])
        XCTAssertFalse(long.contains { $0 is NSSegmentedControl })
        XCTAssertTrue(long.contains { $0 is NSPopUpButton })
        // One choice alone can be too long as well. The menu then shortens it.
        XCTAssertTrue(controls([String(repeating: "Mis ajustes preestablecidos ", count: 4), "B"]).contains { $0 is NSPopUpButton })
    }

    /// In an open sheet a new `ViewThatFits` or lazy row made the window keep its
    /// small height, and the app hung with VoiceOver on. The cycle only happens in
    /// the app itself, not in a test, so this checks the two parts of the solution.
    func testWindowsThatGrowHaveAHostAndAHeightOfTheirOwn() throws {
        for name in ["StarStackWindow", "LightroomImportView"] {
            let source = try Self.source("Sources/AdjustmentUI/\(name).swift")
            XCTAssertTrue(source.contains("SheetHost { window }"), name)
            XCTAssertTrue(source.contains(".frame(height: contentHeight.map"), name)
            XCTAssertFalse(source.contains("idealHeight"), name)
        }
    }

    /// `ViewThatFits` builds the content again when it changes its mind. All
    /// pictures were then loaded once more, and the strip jumped to its start.
    func testTheLightroomWindowKeepsItsContentAtTheHeightLimit() throws {
        let source = try Self.source("Sources/AdjustmentUI/LightroomImportView.swift")
        XCTAssertFalse(source.contains("ViewThatFits(in: .vertical)"))
    }

    /// The button once said "a copy", the word for the name of a duplicate.
    func testTheCopyButtonNamesAnAction() throws {
        for (language, action) in [
            ("zh-Hant", "複製"), ("zh-Hans", "复制"), ("de", "Kopieren"), ("fr", "Copier"), ("es", "Copiar"),
            ("ja", "コピー"), ("ko", "복사"), ("en", "Copy")
        ] {
            let strings = try Self.source("Sources/Localization/Resources/\(language).lproj/Localizable.strings")
            XCTAssertTrue(strings.contains("\"Copy (button)\" = \"\(action)\";"), language)
        }
        // In English both words are "Copy", so the label alone proves nothing.
        let sheet = try Self.source("Sources/AdjustmentUI/AdjustmentSettingsSheet.swift")
        XCTAssertTrue(sheet.contains("case .copy: L10n.t(\"Copy (button)\")"))
        let strings = try Self.source("Sources/Localization/Resources/zh-Hant.lproj/Localizable.strings")
        XCTAssertTrue(strings.contains("\"Copy\" = \"副本\";"))
    }

    /// Finds a wrong height or limit. It does not find the old fault, which kept the
    /// height of the first step: that only happens in the app itself, see above.
    @MainActor
    func testTheLightroomWindowIsAsHighAsItsContent() async throws {
        _ = NSApplication.shared
        let folder = try Self.lightroomFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let save = Save()
        let model = Self.lightroomImport(folder, save)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        defer { window.close() }
        window.contentViewController = NSHostingController(
            rootView: Color.clear.frame(width: 700, height: 500).sheet(isPresented: .constant(true)) {
                LightroomImportView(model: model, loadThumbnail: { _ in nil }, start: {})
            }
        )
        window.orderFront(nil)
        defer { window.attachedSheet.map { window.endSheet($0) } }
        /// Fails when the window is closed as well.
        func waitForHeight(_ what: String, _ isRight: (CGFloat) -> Bool) async throws {
            let end = Date().addingTimeInterval(10)
            var height: CGFloat?
            while Date() < end {
                try await Task.sleep(for: .milliseconds(20))
                window.attachedSheet?.layoutIfNeeded()
                height = window.attachedSheet?.frame.height
                if let height, isRight(height) { return }
            }
            XCTFail("\(what): the height is \(String(describing: height)), the step is \(model.phase)")
        }

        try await waitForHeight("The photos, the list and the notes") { model.phase == .ready && $0 > 450 }
        save.isHeld = true
        let task = Task { await model.start() }
        try await waitForHeight("Only the progress is left") {
            guard case .importing = model.phase else { return false }
            return $0 < 350
        }
        save.isHeld = false
        _ = await task.value
    }

    /// Escape can run the action that the button had at first. It must stop the
    /// import and not only close the window.
    @MainActor
    func testEscapeStopsTheLightroomImport() async throws {
        let folder = try Self.lightroomFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let save = Save()
        let model = Self.lightroomImport(folder, save)
        let first = LightroomImportView(model: model, loadThumbnail: { _ in nil }, start: {}).leave
        await model.look()
        XCTAssertEqual(model.items.count, 5)

        save.pressKey = first.run
        defer { save.pressKey = nil }
        _ = await model.start()
        XCTAssertEqual(model.importedCount, 1)
    }

    /// What happens while a photo is saved.
    @MainActor private final class Save {
        var pressKey: (() -> Void)?
        var isHeld = false

        func run() async throws {
            pressKey?()
            while isHeld { try await Task.sleep(for: .milliseconds(5)) }
        }
    }

    private static func lightroomFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in 0..<5 {
            try Data("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
            crs:ProcessVersion="15.4" crs:HasSettings="True" crs:Exposure2012="+1.00"/></rdf:RDF></x:xmpmeta>
            """.utf8).write(to: folder.appendingPathComponent("\(name).xmp"))
        }
        return folder
    }

    @MainActor
    private static func lightroomImport(_ folder: URL, _ save: Save) -> LightroomImport {
        let library = LibraryID()
        let photos = (0..<5).map {
            PhotoAsset(
                id: PhotoID(), libraryID: library, relativePath: "\($0).ARW",
                fingerprint: FileFingerprint(fileSize: 1, edgeDigest: "\($0)")
            )
        }
        return LightroomImport(folderName: "Photos", dependencies: LightroomImportDependencies(
            photos: { photos }, sourceURL: { folder.appendingPathComponent($0.relativePath) },
            load: { _ in .neutral }, save: { _, _ in try await save.run() },
            whiteBalance: { _ in nil }, render: { _, _, _ in throw CancellationError() }, didSave: { _, _ in }
        ))
    }
}
