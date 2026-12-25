import PhotoLibraryCore
import RawProcessingCore
import XCTest
@testable import EditorCore

final class PhotoBurstHintTests: XCTestCase {
    private func person(_ sharpness: Double?, closed: Bool = false) -> FaceCheck.Face {
        .init(hasClosedEyes: closed, sharpness: sharpness)
    }

    private func hints(_ checks: [FaceCheck]) -> [PhotoBurstHint?] {
        let ids = checks.map { _ in PhotoID() }
        let hints = PhotoBurstHint.hints(for: Dictionary(uniqueKeysWithValues: zip(ids, checks)))
        return ids.map { hints[$0] }
    }

    func testClosedEyesAreCounted() {
        let found = hints([
            FaceCheck(faces: [person(0.5)], sharpness: 1),
            FaceCheck(faces: [person(0.5, closed: true)], sharpness: 1),
            FaceCheck(faces: [person(0.5), person(0.5, closed: true)], sharpness: 1),
            FaceCheck(faces: [person(0.5, closed: true), person(0.5, closed: true)], sharpness: 1)
        ])
        XCTAssertEqual(found, [
            nil, .init(closedEyes: 1, people: 1), .init(closedEyes: 1, people: 2), .init(closedEyes: 2, people: 2)
        ])
        XCTAssertEqual(Set(found.compactMap(\.?.text)).count, 3)
    }

    func testAFaceIsComparedWithTheSharpestOneOfTheBurst() {
        let blurred = PhotoBurstHint(people: 1, isBlurred: true)
        // The sharp background of the first photo does not count.
        XCTAssertEqual(hints([
            FaceCheck(faces: [person(0.2)], sharpness: 2),
            FaceCheck(faces: [person(0.5)], sharpness: 1),
            FaceCheck(faces: [person(0.26)], sharpness: 1),
            FaceCheck(faces: [person(nil)], sharpness: 1),
            FaceCheck(faces: [], sharpness: 0.1)
        ]), [blurred, nil, nil, nil, nil])
        // Without a clearly sharp photo there is nothing to compare with.
        XCTAssertEqual(hints([
            FaceCheck(faces: [person(0.05)], sharpness: 1), FaceCheck(faces: [person(0.25)], sharpness: 1)
        ]), [nil, nil])
        XCTAssertEqual(hints([FaceCheck(faces: [person(0.1)], sharpness: 1)]), [nil])
        XCTAssertEqual(hints([]), [])
    }

    func testWithoutPeopleTheWholePhotoCounts() {
        XCTAssertEqual(
            hints([FaceCheck(faces: [], sharpness: 0.4), FaceCheck(faces: [], sharpness: 1)]),
            [.init(isBlurred: true), nil]
        )
        // People far away do not change that.
        XCTAssertEqual(
            hints([FaceCheck(faces: [person(nil)], sharpness: 0.4), FaceCheck(faces: [person(nil)], sharpness: 1)]),
            [.init(people: 1, isBlurred: true), nil]
        )
    }

    func testBothHintsAreShown() {
        let hint = PhotoBurstHint(closedEyes: 1, people: 1, isBlurred: true)
        XCTAssertTrue(hint.text.contains(" · "))
        XCTAssertTrue(hint.shortText.contains(" · "))
    }
}
