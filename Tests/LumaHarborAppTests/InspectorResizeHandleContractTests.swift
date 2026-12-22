import Foundation
import XCTest

/// Checks the source because a real drag test needs its window frontmost,
/// which would disturb a computer in use.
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

        if let problem = Self.problem(in: source) { XCTFail(problem) }
    }

    func testCheckAcceptsFormattingChangesAndRejectsAMovingSpace() {
        func handle(_ gesture: String) -> String {
            "private var inspectorResizeHandle: some View { ZStack { }.gesture(\(gesture)) }"
        }

        XCTAssertNil(Self.problem(in: handle("DragGesture(minimumDistance: 0, coordinateSpace: .global)")))
        XCTAssertNil(Self.problem(in: handle("""
            DragGesture(
                minimumDistance: 2, // a comment (with parentheses) }
                coordinateSpace : .global
            )
            """)))

        XCTAssertNotNil(Self.problem(in: handle("DragGesture(minimumDistance: 0)")))
        XCTAssertNotNil(Self.problem(in: handle("DragGesture()")))
        XCTAssertNotNil(Self.problem(in: handle("DragGesture(minimumDistance: 0, coordinateSpace: .local)")))
        XCTAssertNotNil(Self.problem(in: handle("DragGesture(coordinateSpace: .local /* .global */)")))
        XCTAssertNotNil(Self.problem(in: handle("DragGesture(coordinateSpace: .named(\"handle\"))")))
        XCTAssertNotNil(Self.problem(in: handle(
            "DragGesture(coordinateSpace: .global).simultaneously(with: DragGesture())"
        )))
        XCTAssertNotNil(Self.problem(in: "private var centerPane: some View { EmptyView() }"))
        XCTAssertNotNil(Self.problem(in: "private var inspectorResizeHandle: some View {"))
        // A correct gesture elsewhere must not vouch for the handle.
        XCTAssertNotNil(Self.problem(in: handle("DragGesture()")
            + " var other: some View { x.gesture(DragGesture(coordinateSpace: .global)) }"))
    }

    /// Describes what is wrong with the handle's drag, or returns nil.
    private static func problem(in source: String) -> String? {
        let code = source
            .replacingOccurrences(of: #"(?s)/\*.*?\*/"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"//[^\n]*"#, with: "", options: .regularExpression)
        guard let handle = body(ofProperty: "inspectorResizeHandle", in: code) else {
            return "Could not find the body of inspectorResizeHandle in RootView.swift"
        }
        let count = handle.components(separatedBy: "DragGesture").count - 1
        guard count == 1 else {
            return "inspectorResizeHandle must have exactly one DragGesture, found \(count)"
        }
        let global = #"DragGesture\s*\([^()]*\bcoordinateSpace\s*:\s*\.global\b[^()]*\)"#
        guard handle.range(of: global, options: .regularExpression) != nil else {
            return "The resize drag must use coordinateSpace: .global; "
                + "a handle-local translation feeds back into the width and can abort the app"
        }
        return nil
    }

    /// The text between the property's own braces, so the order of the
    /// surrounding declarations does not matter.
    private static func body(ofProperty name: String, in code: String) -> Substring? {
        guard let declaration = code.range(of: #"\bvar\s+\#(name)\b[^{]*\{"#, options: .regularExpression) else {
            return nil
        }
        var depth = 1
        var index = declaration.upperBound
        while index < code.endIndex {
            if code[index] == "{" { depth += 1 }
            if code[index] == "}" { depth -= 1 }
            if depth == 0 { return code[declaration.upperBound..<index] }
            index = code.index(after: index)
        }
        return nil
    }
}
