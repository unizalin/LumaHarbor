import Foundation
import XCTest

/// Source contract, because a hosted SwiftUI gesture does not receive
/// synthetic mouse events under XCTest.
///
/// The inspector's resize handle moves with the width it controls. With the
/// default `.local` space, each layout pass changes the drag translation,
/// which changes the width and starts another pass. On 2026-12-22 the width
/// flipped between 318.7 and 357.7 pt for 411 constraint passes, the tab bar's
/// `ViewThatFits` rebuilt its scroll view each time, and AppKit aborted.
final class InspectorResizeHandleContractTests: XCTestCase {
    func testResizeDragIsMeasuredInASpaceThatDoesNotMoveWithTheHandle() throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LumaHarborAppTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root
            .appendingPathComponent("Sources/LumaHarborApp/Views/RootView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "private var inspectorResizeHandle: some View"))
        let end = try XCTUnwrap(source.range(of: "private var centerPane: some View"))
        let handle = source[start.upperBound..<end.lowerBound]

        XCTAssertEqual(handle.components(separatedBy: "DragGesture(").count - 1, 1)
        XCTAssertTrue(
            handle.contains("DragGesture(minimumDistance: 0, coordinateSpace: .global)"),
            "A handle-local translation feeds back into the width and can abort the app"
        )
    }
}
