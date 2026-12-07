import EditorCore
import Foundation
import XCTest

final class FolderPickerHandoffTests: XCTestCase {
    private let folder = URL.temporaryDirectory.appending(path: "source", directoryHint: .isDirectory)

    func testSelectionBeforeDismissalIsDeliveredOnce() {
        var handoff = FolderPickerHandoff()

        XCTAssertNil(handoff.receive(.picked(folder)))
        XCTAssertEqual(handoff.receive(.dismissed), folder)
        XCTAssertNil(handoff.receive(.picked(folder)))
        XCTAssertNil(handoff.receive(.dismissed))
    }

    func testSelectionAfterDismissalIsDeliveredOnce() {
        var handoff = FolderPickerHandoff()

        XCTAssertNil(handoff.receive(.dismissed))
        XCTAssertNil(handoff.receive(.dismissed))
        XCTAssertEqual(handoff.receive(.picked(folder)), folder)
        XCTAssertNil(handoff.receive(.picked(folder)))
    }

    func testCancellationBeforeDismissalIgnoresLateSelection() {
        var handoff = FolderPickerHandoff()

        XCTAssertNil(handoff.receive(.cancelled))
        XCTAssertNil(handoff.receive(.dismissed))
        XCTAssertNil(handoff.receive(.picked(folder)))
    }

    func testCancellationAfterDismissalIgnoresLateSelection() {
        var handoff = FolderPickerHandoff()

        XCTAssertNil(handoff.receive(.dismissed))
        XCTAssertNil(handoff.receive(.cancelled))
        XCTAssertNil(handoff.receive(.picked(folder)))
    }
}
