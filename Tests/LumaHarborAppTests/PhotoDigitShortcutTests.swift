import AppKit
import Carbon.HIToolbox
@testable import LumaHarborApp
@testable import PhotoLibraryCore
import XCTest

@MainActor
final class PhotoDigitShortcutTests: AppViewModelTestCase {
    func testEditorDigitShortcutsWriteAllThreeSelectedPhotosOncePerPress() async throws {
        try await assertEditorDigitWrites(selectionCount: 3)
    }

    func testEditorDigitShortcutsWriteOnlyTheSingleOpenedPhoto() async throws {
        try await assertEditorDigitWrites(selectionCount: 1)
    }

    func testEditorDigitsStillReachSelectedPhotosThatFallOutOfTheRatingFilter() async throws {
        try seedPhotos(["A.ARW", "B.ARW", "C.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let index = await services.libraryService.indexStore
        for photo in try index.photos(inLibrary: library.id) {
            try await services.libraryService.setRating(5, for: photo)
        }
        let model = await makeModel(services: services, libraryID: library.id)
        model.ratingFilter = .exact(5)
        await waitUntilAppCondition("all three photos to match the rating filter") {
            await MainActor.run { model.visiblePhotos.count == 3 && model.libraryQuery.parameters.rating == .exact(5) }
        }
        let selectedIDs = Set(model.visiblePhotos.map(\.id))
        for id in selectedIDs { model.toggleMultiSelect(id) }
        model.editSelectedPhotos()
        await waitUntilAppCondition("the editor to open") {
            await MainActor.run { model.editor.photo != nil }
        }

        XCTAssertTrue(model.canApplyPhotoDigitShortcut)
        model.applyPhotoDigitShortcut(.rating(0))
        await waitUntilAppCondition("all three photos to leave the grid") {
            await MainActor.run { model.visiblePhotos.isEmpty && model.photos.allSatisfy { $0.rating == 0 } }
        }
        XCTAssertEqual(model.selectedPhotoIDs, selectedIDs)
        XCTAssertEqual(Set(model.photos.map(\.id)), selectedIDs)
        XCTAssertTrue(model.canApplyPhotoDigitShortcut)
        model.applyPhotoDigitShortcut(.rating(5))
        await waitUntilAppCondition("all three photos to return to the grid") {
            await MainActor.run { Set(model.visiblePhotos.map(\.id)) == selectedIDs }
        }
        XCTAssertTrue(try index.photos(inLibrary: library.id).allSatisfy { $0.rating == 5 })
    }

    func testEditorDigitsApplyOnlyToCurrentPhotoOutsideThePreviousSelection() async throws {
        try seedPhotos(["A.ARW", "B.ARW", "C.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let index = await services.libraryService.indexStore
        let model = await makeModel(services: services, libraryID: library.id)
        let outside = try XCTUnwrap(model.photos.last)
        let selectedIDs = Set(model.photos.dropLast().map(\.id))
        for id in selectedIDs { model.toggleMultiSelect(id) }
        model.editSelectedPhotos()
        await waitUntilAppCondition("the editor to open a selected photo") {
            await MainActor.run { model.editor.photo.map { selectedIDs.contains($0.id) } == true }
        }

        model.requestSelectPhoto(outside.id)
        await waitUntilAppCondition("the editor to open the photo outside the selection") {
            await MainActor.run { model.editor.photo?.id == outside.id }
        }
        XCTAssertEqual(model.selectedPhotoIDs, [outside.id])
        // A selection change while the editor stays open can leave the current
        // photo outside the selected set. The visible photo must still win.
        model.toggleMultiSelect(outside.id)
        for id in selectedIDs { model.toggleMultiSelect(id) }
        XCTAssertEqual(model.selectedPhotoIDs, selectedIDs)
        XCTAssertTrue(model.canApplyPhotoDigitShortcut)
        model.applyPhotoDigitShortcut(.rating(4))
        await waitUntilAppCondition("the digit shortcut to update the photo list") {
            await MainActor.run { model.photos.contains { $0.rating == 4 } }
        }
        let ratedIDs = try index.photos(inLibrary: library.id).filter { $0.rating == 4 }.map(\.id)
        XCTAssertEqual(ratedIDs, [outside.id])
    }

    private func assertEditorDigitWrites(selectionCount: Int) async throws {
        try seedPhotos(["A.ARW", "B.ARW", "C.ARW"])
        let services = try makeServices()
        let library = try await addLibrary(services)
        await runScan(services, libraryID: library.id)
        let index = await services.libraryService.indexStore
        for photo in try index.photos(inLibrary: library.id) {
            try await services.libraryService.setRating(5, for: photo)
        }
        let model = await makeModel(services: services, libraryID: library.id)
        let photos = model.photos
        XCTAssertEqual(photos.count, 3)

        let selectedIDs = Set(photos.prefix(selectionCount).map(\.id))
        if selectionCount > 1 {
            for id in selectedIDs { model.toggleMultiSelect(id) }
            model.editSelectedPhotos()
        } else {
            model.requestSelectPhoto(try XCTUnwrap(selectedIDs.first))
        }
        await waitUntilAppCondition("editor to open") {
            await MainActor.run { model.editor.photo != nil }
        }
        XCTAssertEqual(model.selectedPhotoIDs, selectedIDs)

        let database = try SQLiteDatabase(url: index.databaseURL)
        try database.execute("""
            CREATE TABLE digit_writes (photo_id TEXT);
            CREATE TRIGGER digit_rating_write AFTER UPDATE OF rating ON photo BEGIN
                INSERT INTO digit_writes VALUES (NEW.photo_id);
            END;
            CREATE TRIGGER digit_label_write AFTER UPDATE OF color_label ON photo BEGIN
                INSERT INTO digit_writes VALUES (NEW.photo_id);
            END;
            """)
        let keys = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                    kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        let labels: [PhotoColorLabel] = [.red, .yellow, .green, .blue]
        let route: (NSEvent) -> NSEvent? = { event in
            PhotoDigitShortcut.route(event, firstResponder: nil, isEnabled: {
                model.canApplyPhotoDigitShortcut
            }, handle: model.applyPhotoDigitShortcut)
        }
        for (digit, key) in keys.enumerated() {
            try database.execute("DELETE FROM digit_writes")
            XCTAssertNil(route(try keyEvent(key)))
            for _ in 0..<14 { XCTAssertNil(route(try keyEvent(key, isARepeat: true))) }
            let rating = min(digit, 5)
            let label: PhotoColorLabel? = digit >= 6 ? labels[digit - 6] : nil
            await waitUntilAppCondition("digit \(digit) to update every target") {
                await MainActor.run {
                    let matchingIDs = Set(model.photos.filter { $0.rating == rating && $0.colorLabel == label }.map(\.id))
                    return selectedIDs.isSubset(of: matchingIDs)
                }
            }
            let writtenIDs = try database.query("SELECT photo_id FROM digit_writes") { $0.string(0) }
            XCTAssertEqual(writtenIDs.sorted(), selectedIDs.map(\.description).sorted(), "Digit \(digit)")
            for photo in photos {
                let saved = try XCTUnwrap(index.photo(id: photo.id))
                XCTAssertEqual(saved.rating, selectedIDs.contains(photo.id) ? rating : 5)
                XCTAssertEqual(saved.colorLabel, selectedIDs.contains(photo.id) ? label : nil)
            }
        }
    }

    func testRoutesNumberRowAndKeypadDigitsToCuration() async throws {
        let numberRow = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                         kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        let keypad = [kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
                      kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
        let expected: [PhotoDigitShortcut] = (0...5).map(PhotoDigitShortcut.rating)
            + [.colorLabel(.red), .colorLabel(.yellow), .colorLabel(.green), .colorLabel(.blue)]

        for (digit, expectedAction) in expected.enumerated() {
            XCTAssertEqual(try action(numberRow[digit], characters: String(digit)), expectedAction)
            XCTAssertEqual(try action(keypad[digit], characters: String(digit), modifiers: .numericPad), expectedAction)
        }
    }

    func testZhuyinCharactersDoNotChangePhysicalDigitShortcuts() async throws {
        XCTAssertEqual(try action(kVK_ANSI_5, characters: "ㄓ"), .rating(5))
        XCTAssertEqual(try action(kVK_ANSI_6, characters: "ˊ"), .colorLabel(.red))
        XCTAssertNil(try action(kVK_ANSI_A, characters: "5"))
    }

    func testLeavesTextInputAndModifiedDigitsAlone() async throws {
        for key in [kVK_ANSI_5, kVK_ANSI_Keypad6] {
            XCTAssertNil(try action(key, firstResponder: NSTextField(frame: .zero)))
            XCTAssertNil(try action(key, firstResponder: NSTextView(frame: .zero)))
            for modifier: NSEvent.ModifierFlags in [.command, .control, .option, .shift] {
                XCTAssertNil(try action(key, modifiers: modifier))
            }
        }
    }

    func testLeavesComposingTextAlone() async throws {
        let client = CompositionClient()
        XCTAssertEqual(try action(kVK_ANSI_5, firstResponder: client), .rating(5))
        client.setMarkedText("ㄓ", selectedRange: NSRange(location: 0, length: 1),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertNil(try action(kVK_ANSI_5, firstResponder: client))
        client.unmarkText()
        XCTAssertEqual(try action(kVK_ANSI_5, firstResponder: client), .rating(5))
    }

    func testDigitRepeatsAreSwallowedWithoutHandlingTheActionAgain() async throws {
        var handled: [PhotoDigitShortcut] = []
        let handle: (PhotoDigitShortcut) -> Void = { handled.append($0) }
        for key in [kVK_ANSI_5, kVK_ANSI_Keypad6] {
            let initial = try keyEvent(key)
            let repeated = try keyEvent(key, isARepeat: true)
            XCTAssertNil(PhotoDigitShortcut.route(initial, firstResponder: nil, isEnabled: { true }, handle: handle))
            XCTAssertNil(PhotoDigitShortcut.route(repeated, firstResponder: nil, isEnabled: { true }, handle: handle))
        }
        XCTAssertEqual(handled, [.rating(5), .colorLabel(.red)])
    }

    func testDigitsPassThroughWhenShortcutsAreInactive() async throws {
        var isEnabled = false
        var handled: [PhotoDigitShortcut] = []
        let route: (NSEvent) -> NSEvent? = { event in
            PhotoDigitShortcut.route(event, firstResponder: nil, isEnabled: { isEnabled }) {
                handled.append($0)
            }
        }
        for key in [kVK_ANSI_5, kVK_ANSI_Keypad6] {
            let initial = try keyEvent(key)
            let repeated = try keyEvent(key, isARepeat: true)
            XCTAssertTrue(route(initial) === initial)
            XCTAssertTrue(route(repeated) === repeated)
            isEnabled = true
            XCTAssertNil(route(initial))
            isEnabled = false
            XCTAssertTrue(route(repeated) === repeated)
        }
        XCTAssertEqual(handled, [.rating(5), .colorLabel(.red)])
    }

    func testRepeatsOutsideShortcutContextArePassedThrough() async throws {
        let digit = try keyEvent(kVK_ANSI_6, isARepeat: true)
        let nonDigit = try keyEvent(kVK_ANSI_A, isARepeat: true)
        let handle: (PhotoDigitShortcut) -> Void = { _ in
            XCTFail("A typing event must not invoke the shortcut handler")
        }
        let typing = PhotoDigitShortcut.route(digit, firstResponder: NSTextView(), isEnabled: { true }, handle: handle)
        let other = PhotoDigitShortcut.route(nonDigit, firstResponder: nil, isEnabled: { true }, handle: handle)
        XCTAssertTrue(typing === digit)
        XCTAssertTrue(other === nonDigit)
    }

    private func action(
        _ keyCode: Int,
        characters: String = "",
        modifiers: NSEvent.ModifierFlags = [],
        firstResponder: NSResponder? = nil
    ) throws -> PhotoDigitShortcut? {
        let event = try keyEvent(keyCode, characters: characters, modifiers: modifiers)
        return PhotoDigitShortcut.action(for: event, firstResponder: firstResponder)
    }

    private func keyEvent(
        _ keyCode: Int, characters: String = "", modifiers: NSEvent.ModifierFlags = [], isARepeat: Bool = false
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: isARepeat, keyCode: UInt16(keyCode)
        ))
    }
}

private final class CompositionClient: NSResponder, NSTextInputClient {
    private var marked = NSRange(location: NSNotFound, length: 0)

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = selectedRange
    }

    func unmarkText() { marked = NSRange(location: NSNotFound, length: 0) }
    func hasMarkedText() -> Bool { marked.location != NSNotFound }
    func markedRange() -> NSRange { marked }
    func selectedRange() -> NSRange { marked }
    func insertText(_ string: Any, replacementRange: NSRange) {}
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect { .zero }
    func characterIndex(for point: NSPoint) -> Int { 0 }
}
