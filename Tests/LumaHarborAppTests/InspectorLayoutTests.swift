import AppKit
import SwiftUI
import XCTest
@testable import AdjustmentUI
@testable import EditorCore
@testable import LumaHarborApp
import Localization
import PhotoLibraryCore
import RawProcessingCore

/// Hosts the real inspector, because each panel looked right in its source and
/// went wrong only at certain sizes.
@MainActor
final class InspectorLayoutTests: AppViewModelTestCase {
    /// Before anything asks for a word: `L10n` picks its language only once.
    override class func setUp() {
        super.setUp()
        guard let language = ProcessInfo.processInfo.environment["LUMAHARBOR_TEST_LANGUAGE"] else { return }
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleLanguages"] = [language]
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    func testPresetsStartAtTheTopAndOnlyTheListScrolls() async throws {
        let model = try await makeModelWithOpenPhoto()
        await model.presetLibrary.load()
        XCTAssertGreaterThan(model.presetLibrary.filteredItems.count, 1)

        for height in [700.0, 230.0] {
            let window = host(InspectorView(width: 300, initialTab: .presets), width: 300, height: height, model: model)
            defer { window.close() }
            try await settle(window)

            let content = try XCTUnwrap(window.contentView)
            let search = try XCTUnwrap(textFields(in: content).first { $0.isEditable })
            XCTAssertLessThan(distanceFromTop(of: search, in: content), 170, "height \(height)")
            let list = try XCTUnwrap(
                scrollViews(in: content).first { !$0.isDescendant(of: search) && $0.documentView != nil },
                "height \(height)"
            )
            XCTAssertFalse(search.isDescendant(of: list), "The search field must stay in place")
            if height < 300 {
                XCTAssertGreaterThan(try XCTUnwrap(list.documentView).frame.height, list.contentSize.height)
            }
        }
        model.editor.close()
    }

    func testEveryTabAndHeaderButtonFitsAtAnyWidth() async throws {
        let model = try await makeModelWithOpenPhoto()
        for width in [WorkspaceLayoutState.minimumInspectorWidth, 300, 360, WorkspaceLayoutState.maximumInspectorWidth] {
            for tab in InspectorTab.allCases {
                let window = host(InspectorView(width: width, initialTab: tab), width: width, height: 700, model: model)
                defer { window.close() }
                try await settle(window)

                let content = try XCTUnwrap(window.contentView)
                let buttons = accessibleElements(in: content)
                let tabs = try InspectorTab.allCases.map { item in
                    try XCTUnwrap(buttons.first { $0.label == item.title && $0.frame.height >= 44 }, "\(item) at \(width)")
                }
                for (left, right) in zip(tabs, tabs.dropFirst()) {
                    XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX + 0.5, "\(tab) at \(width)")
                    XCTAssertEqual(left.frame.width, right.frame.width, accuracy: 1, "\(tab) at \(width)")
                    XCTAssertEqual(left.frame.height, right.frame.height, accuracy: 1, "\(tab) at \(width)")
                }
                let resetAll = try XCTUnwrap(buttons.first { $0.label == L10n.t("Reset All") })
                for element in tabs + [resetAll] {
                    XCTAssertGreaterThanOrEqual(element.frame.minX, window.frame.minX, "\(element.label) at \(width)")
                    XCTAssertLessThanOrEqual(element.frame.maxX, window.frame.maxX, "\(element.label) at \(width)")
                }
            }
        }
        model.editor.close()
    }

    /// The groups as they start, and then every group open. Run it with
    /// `LUMAHARBOR_TEST_LANGUAGE=de` and so on to check the longer words of
    /// another language.
    func testNothingReachesOutOfTheNarrowestPane() async throws {
        if let language = ProcessInfo.processInfo.environment["LUMAHARBOR_TEST_LANGUAGE"] {
            let shown = L10n.bundle.bundleURL.deletingPathExtension().lastPathComponent
            XCTAssertEqual(shown.lowercased(), language.lowercased(), "Another test asked for a word first")
        }
        let model = try await makeModelWithOpenPhoto()
        model.editor.updateAdjustments {
            $0.exposure = 1
            $0.temperature = 5000
            $0.colorGrading.global.saturation = 10
            $0.geometry.straightenDegrees = 2
            $0.lensCorrection.mode = .manual
            $0.monochrome.isEnabled = true
        }
        let width = WorkspaceLayoutState.minimumInspectorWidth
        let inset = InspectorHierarchyMetrics.panelInset(paneWidth: width)
        // The tabs have a smaller margin, and the area around the first and the
        // last point of the curve is wider than the point.
        let point = L10n.t("Control point %d of %d").components(separatedBy: "%")[0]
        XCTAssertFalse(point.isEmpty)
        for tab in InspectorTab.allCases {
            let window = host(InspectorView(width: width, initialTab: tab), width: width, height: 2400, model: model)
            defer { window.close() }
            let content = try XCTUnwrap(window.contentView)
            for round in 0...3 {
                try await settle(window)
                let elements = accessibleElements(in: content)
                let tabBar = try XCTUnwrap(elements.first { $0.label == tab.title && $0.frame.height >= 44 }).frame
                func mayReachIntoTheMargin(_ element: Element) -> Bool {
                    element.text.isEmpty || element.label.hasPrefix(point)
                        || (element.frame.minY == tabBar.minY && InspectorTab.allCases.contains { $0.title == element.label })
                }
                for element in elements where element.frame.width > 0 && !mayReachIntoTheMargin(element) {
                    let name = "\(element.text) in \(tab)"
                    // Search and the apply mode of the presets are outside the boxes.
                    let isInBox = element.frame.maxY < tabBar.minY && tab != .presets
                    let margin = isInBox ? 2 * inset : inset
                    XCTAssertGreaterThanOrEqual(element.frame.minX, window.frame.minX + margin - 0.5, name)
                    XCTAssertLessThanOrEqual(element.frame.maxX, window.frame.maxX - margin + 0.5, name)
                }
                let closed = elements.filter { $0.value == L10n.t("Collapsed") }
                if round == 3 { XCTAssertEqual(closed.map(\.label), [], "\(tab)") }
                for element in closed { element.press() }
            }
        }
        model.editor.close()
    }

    func testOneTapEditHasItsOwnFirstTabUntilSettingsHidesIt() async throws {
        XCTAssertEqual(InspectorTab.visible(showsFirstEdit: true).first, .firstEdit)
        XCTAssertEqual(InspectorTab.visible(showsFirstEdit: false), InspectorTab.allCases.filter { $0 != .firstEdit })

        let key = FirstEditPreference.storageKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        let model = try await makeModelWithOpenPhoto()
        for isOn in [true, false] {
            UserDefaults.standard.set(isOn, forKey: key)
            // Hidden while it is the open tab: the adjustments take its place.
            let window = host(InspectorView(width: 300, initialTab: .firstEdit), width: 300, height: 700, model: model)
            defer { window.close() }
            try await settle(window)
            let elements = accessibleElements(in: try XCTUnwrap(window.contentView))
            XCTAssertEqual(elements.contains { $0.label == L10n.t("One-Tap Edit") && $0.frame.height >= 44 }, isOn)
            XCTAssertEqual(elements.contains { $0.label == L10n.t("Start Analysis") }, isOn)
            XCTAssertEqual(elements.contains { $0.label == L10n.t("Basic") }, !isOn)
        }
        model.editor.close()
    }

    /// The numeric fields of the Basic group sit at the same distance from each
    /// other at every width, also when one inspector is resized in place.
    func testSliderRowsKeepTheirHeightWhileThePanelIsResized() async throws {
        let widestLabel = ["Exposure", "Contrast", "Highlights", "Shadows", "Whites"].map {
            (L10n.t($0) as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: .callout)]).width
        }.max() ?? 0
        try XCTSkipIf(widestLabel > 58, "A longer label takes its own line in a narrow pane")

        let model = try await makeModelWithOpenPhoto()
        let pane = ResizablePane()
        let window = host(ResizableInspector(pane: pane), width: 420, height: 900, model: model)
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)

        func spacings() -> [CGFloat] {
            // The first field is the tool search.
            let tops = textFields(in: content).filter(\.isEditable)
                .map { distanceFromTop(of: $0, in: content) }.sorted().dropFirst().prefix(5)
            return zip(tops, tops.dropFirst()).map { $1 - $0 }
        }

        try await settle(window)
        let widest = spacings()
        XCTAssertEqual(widest.count, 4)
        for width in [280.0, 300, 323, 324, 351, 280, 420] {
            pane.width = width
            try await settle(window)
            for (spacing, expected) in zip(spacings(), widest) {
                XCTAssertEqual(spacing, expected, accuracy: 1, "at \(width)")
            }
        }
        model.editor.close()
    }

    /// A brightness range of 0.02 to 0.08 looked like 0.0 to 0.1.
    func testMaskPositionAndBrightnessRangeShowTwoDecimals() async throws {
        let model = try await makeModelWithOpenPhoto()
        var geometry = LocalAdjustmentGeometry.neutral
        (geometry.x, geometry.y) = (0.36, 0.45)
        (geometry.luminanceMin, geometry.luminanceMax) = (0.02, 0.08)
        let position = ["Horizontal": "0.36", "Vertical": "0.45"]
        let brightness = ["Minimum": "0.02", "Maximum": "0.08"]
        let shown: [(LocalAdjustmentKind, [String: String])] = [
            (.linearGradient, position), (.radialGradient, position), (.brush, position), (.luminanceRange, brightness)
        ]

        for (kind, expected) in shown {
            let mask = LocalAdjustment(kind: kind, geometry: geometry)
            model.editor.updateAdjustments { $0.localAdjustments = [mask] }
            model.editor.selectedLocalAdjustmentID = mask.id
            let window = host(InspectorView(width: 300, initialTab: .local), width: 300, height: 2400, model: model)
            defer { window.close() }
            try await settle(window)

            let fields = textFields(in: try XCTUnwrap(window.contentView)).filter(\.isEditable)
            // The feather goes to 100 and keeps its one decimal.
            for (name, text) in expected.merging(["Feather": "50.0"], uniquingKeysWith: { $1 }) {
                let field = try XCTUnwrap(fields.first { $0.accessibilityLabel() == L10n.t(name) }, "\(name) of \(kind)")
                XCTAssertEqual(field.stringValue, text, "\(name) of \(kind)")
            }
        }
        model.editor.close()
    }

    private func makeModelWithOpenPhoto() async throws -> LibraryViewModel {
        try seedPhotos(["DSC0001.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let model = await makeModel(services: services, libraryID: library.id)
        model.requestSelectPhoto(try XCTUnwrap(model.photos.first).id)
        let deadline = Date().addingTimeInterval(5)
        while model.editor.photo == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(model.editor.photo)
        return model
    }

    private func host(_ view: some View, width: Double, height: Double, model: LibraryViewModel) -> NSWindow {
        // SwiftUI builds its accessibility tree only for an assistive client.
        NSApplication.shared.accessibilitySetValue(
            true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(
            rootView: view.frame(width: width, height: height).environmentObject(model)
        )
        window.orderFront(nil)
        return window
    }

    /// Waits until the layout has stopped moving.
    private func settle(_ window: NSWindow) async throws {
        let deadline = Date().addingTimeInterval(5)
        var previous: [CGRect] = []
        var stable = 0
        while stable < 5, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
            window.contentView?.layoutSubtreeIfNeeded()
            let frames = window.contentView.map { content in
                (textFields(in: content) as [NSView] + scrollViews(in: content))
                    .map { $0.convert($0.bounds, to: content) }
            } ?? []
            stable = !frames.isEmpty && frames == previous ? stable + 1 : 0
            previous = frames
        }
        XCTAssertGreaterThanOrEqual(stable, 5, "The layout did not settle")
    }

    private struct Element {
        let label: String
        let value: String
        let frame: CGRect
        let node: NSObject

        /// Plain text has its words in the value.
        var text: String { label.isEmpty ? value : label }

        func press() {
            let action = NSSelectorFromString("accessibilityPerformPress")
            if node.responds(to: action) { node.perform(action) }
        }
    }

    /// SwiftUI's nodes answer the accessibility messages without declaring
    /// `NSAccessibilityProtocol`, so this asks by key.
    private func accessibleElements(in root: Any) -> [Element] {
        guard let node = root as? NSObject else { return [] }
        func value(_ key: String) -> Any? {
            node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil
        }
        let labels = ["accessibilityLabel", "accessibilityTitle"].compactMap { value($0) as? String }
        let frame = (value("accessibilityFrame") as? NSValue)?.rectValue ?? .zero
        let state = value("accessibilityValue") as? String ?? ""
        return [Element(label: labels.first { !$0.isEmpty } ?? "", value: state, frame: frame, node: node)]
            + (value("accessibilityChildren") as? [Any] ?? []).flatMap(accessibleElements)
    }

    private func distanceFromTop(of view: NSView, in content: NSView) -> CGFloat {
        let frame = view.convert(view.bounds, to: content)
        return content.isFlipped ? frame.minY : content.bounds.height - frame.maxY
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(textFields)
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
    }
}

@MainActor
private final class ResizablePane: ObservableObject {
    @Published var width = WorkspaceLayoutState.maximumInspectorWidth
}

private struct ResizableInspector: View {
    @ObservedObject var pane: ResizablePane

    var body: some View {
        InspectorView(width: pane.width)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
