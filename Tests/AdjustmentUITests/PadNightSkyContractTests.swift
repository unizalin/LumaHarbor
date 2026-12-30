import Foundation
import XCTest

/// The iPad application has no SwiftPM test target.
final class PadNightSkyContractTests: XCTestCase {
    private let app = "Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/"
    private let ui = "Sources/AdjustmentUI/"

    func testTheRootPresentsBothSessionsAndHandlesSystemLifecycle() throws {
        let root = try source(app + "PadRootView.swift")
        XCTAssertTrue(root.contains("@StateObject private var nightSky: PadNightSkyCoordinator"))
        XCTAssertTrue(root.contains(".fullScreenCover("))
        XCTAssertTrue(root.contains("PadStarStackWindow(coordinator: nightSky"))
        XCTAssertTrue(root.contains("TouchSkyColorWindow("))
        XCTAssertTrue(root.contains("UIApplication.didReceiveMemoryWarningNotification"))
        XCTAssertTrue(root.contains("nightSky.discardPreviews()"))
        XCTAssertTrue(root.contains("nightSky.sceneChanged(to: phase)"))
        let activity = try source(app + "PadNightSkyActivity.swift")
        XCTAssertTrue(activity.contains("beginBackgroundTask("))
        XCTAssertTrue(activity.contains("endBackgroundTask("))
        XCTAssertTrue(activity.contains("app.isIdleTimerDisabled"))
    }

    func testTheLibraryAndEditorHaveDistinctEntriesAndTheStackCanContinueToSky() throws {
        let grid = try source(app + "PadLibraryGrid.swift")
        XCTAssertTrue(grid.contains("NightSkyPhotoOpening.canStack(selectionCount: library.selectedPhotoIDs.count)"))
        XCTAssertTrue(grid.contains("nightSky.presentStack(photos, from: position)"))
        XCTAssertTrue(grid.contains("nightSky.presentSky(for: photo, url: url"))
        XCTAssertTrue(grid.contains("skyColorCandidate?.0 != photo.id"))
        let toolbar = try source(app + "PadEditorToolbar.swift")
        XCTAssertTrue(toolbar.contains("Button(action: onAdjustSkyColors)"))
        let editor = try source(app + "PadEditorView.swift")
        XCTAssertTrue(editor.contains("nightSky.presentSkyForEditor(url)"))
        let coordinator = try source(app + "PadNightSkyCoordinator.swift")
        XCTAssertTrue(coordinator.contains("func adjustFinishedStack()"))
        XCTAssertTrue(coordinator.contains("presentSky(finishedStack.url"))
        XCTAssertTrue(coordinator.contains("await session.closeAndWait()"))
        XCTAssertTrue(coordinator.contains("await workTask?.value"))
        XCTAssertTrue(coordinator.contains("guard position == captured"))
        let services = try source(app + "PadAppServices.swift")
        XCTAssertTrue(services.contains("libraryService.saveAdjustments(adjustments, for: photo)"))
        XCTAssertTrue(services.contains("NightSkyPhotoOpening.keep(creation, adjustments: adjustments"))
    }

    func testTheWindowActionsAndControlsUseTheIPadContracts() throws {
        let stack = try source(ui + "TouchStarStackWindow.swift")
        let sky = try source(ui + "TouchSkyColorWindow.swift")
        for view in [stack, sky] {
            XCTAssertTrue(view.contains("TouchWindow(\n"))
            XCTAssertTrue(view.contains("TouchWindowPicker("))
            XCTAssertTrue(view.contains("TouchWindowField("))
            XCTAssertTrue(view.contains(".interactiveDismissDisabled()"))
            XCTAssertTrue(view.contains("Keep LumaHarbor open until the work finishes."))
            XCTAssertFalse(view.contains("Form {"))
        }
        XCTAssertTrue(stack.contains("StarStackComparison(session: session"))
        XCTAssertTrue(stack.contains("run: session.stop"))
        XCTAssertTrue(sky.contains("run: session.stopSaving"))
        XCTAssertTrue(sky.contains("picture: session.phase == .ready"), "The picture stays in view while the sliders scroll.")
        XCTAssertTrue(sky.contains("AdjustmentSliderRow("))
        XCTAssertTrue(sky.contains("SkyBeforeButtonStyle"))
        XCTAssertTrue(sky.contains("accessibilityVoiceOverEnabled"))
        XCTAssertTrue(sky.contains("SkyChartOverlay("))
    }

    func testNewAppSourcesAreInTheXcodeTarget() throws {
        let project = try source("Apps/LumaHarborPad.xcodeproj/project.pbxproj")
        for name in ["PadNightSkyActivity", "PadNightSkyCoordinator", "PadStarStackWindow"] {
            XCTAssertEqual(project.components(separatedBy: "\(name).swift in Sources").count - 1, 2, name)
            XCTAssertEqual(project.components(separatedBy: "path = \(name).swift;").count - 1, 1, name)
        }
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
