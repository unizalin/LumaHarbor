import CoreGraphics
import CoreImage
import XCTest
@testable import RawProcessingCore

final class FirstEditCropTests: XCTestCase {
    private let portrait = CGSize(width: 1200, height: 1800)

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> FirstEditBox {
        FirstEditBox(minX: x, minY: y, maxX: x + w, maxY: y + h)
    }

    private func subject(_ box: FirstEditBox, _ kind: FirstEditSubject.Kind = .object) -> FirstEditSubject {
        FirstEditSubject(box: box, kind: kind)
    }

    // MARK: - Suggestions

    func testEverySuggestionKeepsTheSubjectAndItsRatio() throws {
        for size in [portrait, CGSize(width: 1800, height: 1200)] {
            let target = subject(box(0.55, 0.5, 0.1, 0.12))
            let picks = FirstEditCropPlanner(subjects: [target], things: [], frameSize: size).recommendations()
            XCTAssertFalse(picks.isEmpty)
            XCTAssertLessThanOrEqual(picks.count, 3)
            XCTAssertEqual(picks.map(\.score), picks.map(\.score).sorted(by: >))
            for pick in picks {
                XCTAssertLessThanOrEqual(pick.rect.x, target.box.minX)
                XCTAssertLessThanOrEqual(pick.rect.y, target.box.minY)
                XCTAssertGreaterThanOrEqual(pick.rect.x + pick.rect.width, target.box.maxX)
                XCTAssertGreaterThanOrEqual(pick.rect.y + pick.rect.height, target.box.maxY)
                let ratio = pick.rect.width * size.width / (pick.rect.height * size.height)
                XCTAssertEqual(ratio, pick.ratio.value, accuracy: 0.01)
            }
        }
    }

    func testCompositionPutsTheSubjectOnItsLine() throws {
        let planner = FirstEditCropPlanner(
            subjects: [subject(box(0.5, 0.5, 0.06, 0.06))], things: [], frameSize: portrait
        )
        let expected: [FirstEditComposition: [Double]] = [
            .golden: [0.382, 0.618], .thirds: [0.3333, 0.6667], .centered: [0.5], .space: [0.74]
        ]
        for (composition, lines) in expected {
            let crop = try XCTUnwrap(planner.crop(composition: composition, ratio: FirstEditRatio(width: 1, height: 1)))
            let position = (0.53 - crop.rect.y) / crop.rect.height
            XCTAssertTrue(lines.contains { abs($0 - position) < 0.001 }, "\(composition) \(position)")
        }
    }

    func testSeveralSubjectsAreFramedAroundTheirMiddle() throws {
        let subjects = [subject(box(0.3, 0.4, 0.05, 0.05)), subject(box(0.65, 0.55, 0.05, 0.05))]
        let planner = FirstEditCropPlanner(subjects: subjects, things: [], frameSize: portrait)
        let crop = try XCTUnwrap(planner.crop(composition: .centered, ratio: FirstEditRatio(width: 2, height: 3)))
        XCTAssertEqual(crop.rect.x + crop.rect.width / 2, 0.5, accuracy: 0.001)
        XCTAssertEqual(crop.rect.y + crop.rect.height / 2, 0.5, accuracy: 0.001)
    }

    func testNothingIsSuggestedWhenSubjectsAreTooFarApartOrMissing() {
        let subjects = [subject(box(0, 0, 0.05, 0.05)), subject(box(0.95, 0.95, 0.05, 0.05))]
        XCTAssertTrue(FirstEditCropPlanner(subjects: subjects, things: [], frameSize: portrait).recommendations().isEmpty)
        XCTAssertTrue(FirstEditCropPlanner(subjects: [], things: [], frameSize: portrait).recommendations().isEmpty)
    }

    func testCuttingAPersonIsReportedAndCostsPoints() throws {
        let target = subject(box(0.45, 0.45, 0.1, 0.1))
        let ratio = FirstEditRatio(width: 1, height: 1)
        let free = FirstEditCropPlanner(subjects: [target], things: [], frameSize: portrait)
        // Someone who stands across every possible right edge.
        let person = FirstEditThing(isPerson: true, box: box(0.6, 0.05, 0.4, 0.6))
        let crowded = FirstEditCropPlanner(subjects: [target], things: [person], frameSize: portrait)
        let before = try XCTUnwrap(free.crop(composition: .centered, ratio: ratio))
        let after = try XCTUnwrap(crowded.crop(composition: .centered, ratio: ratio))
        XCTAssertFalse(before.cutsPerson)
        XCTAssertTrue(after.cutsPerson)
        XCTAssertLessThan(after.score, before.score)
    }

    func testOnlyALongRowOfPeopleIsIgnored() throws {
        let target = subject(box(0.45, 0.45, 0.1, 0.1))
        func score(_ things: [FirstEditThing]) throws -> Double {
            try XCTUnwrap(FirstEditCropPlanner(subjects: [target], things: things, frameSize: portrait)
                .crop(composition: .centered, ratio: FirstEditRatio(width: 1, height: 1))).score
        }
        let row = box(0.05, 0.6, 0.9, 0.05), free = try score([])
        XCTAssertEqual(try score([FirstEditThing(isPerson: true, box: row)]), free)
        XCTAssertLessThan(try score([FirstEditThing(isPerson: false, box: row)]), free)
    }

    func testRatiosUseTheCropToolsOwnValues() {
        XCTAssertEqual(FirstEditRatio(width: 1, height: 1).cropAspectRatio, .square)
        XCTAssertEqual(FirstEditRatio(width: 4, height: 5).cropAspectRatio, .custom(width: 4, height: 5))
    }

    // MARK: - People whom the photo cuts

    private func person(_ body: FirstEditBox, head: FirstEditBox) -> FirstEditSubject {
        FirstEditSubject(box: body, kind: .person, head: head)
    }

    /// Someone standing in front of a view, cut by the lower frame edge.
    func testAPersonAtTheFrameEdgeGetsSuggestionsWithTheHeadOnTheLine() throws {
        let head = box(0.6, 0.55, 0.15, 0.13), body = box(0.5, 0.55, 0.45, 0.45)
        let planner = FirstEditCropPlanner(
            subjects: [person(body, head: head)], things: [], heads: [head], frameSize: portrait
        )
        let picks = planner.recommendations()
        XCTAssertFalse(picks.isEmpty)
        XCTAssertNotEqual(picks[0].composition, .space, "the person comes before the empty space")
        for pick in picks {
            let frame = pick.rect
            XCTAssertLessThanOrEqual(frame.x, body.minX)
            XCTAssertGreaterThanOrEqual(frame.x + frame.width, body.maxX - 1e-6)
            XCTAssertLessThanOrEqual(frame.y, head.minY)
            XCTAssertGreaterThanOrEqual(frame.y + frame.height, body.minY + 0.62 * body.height - 1e-6)
            XCTAssertGreaterThanOrEqual(min(frame.x, frame.y), 0)
            XCTAssertLessThanOrEqual(max(frame.x + frame.width, frame.y + frame.height), 1 + 1e-6)
        }
        let golden = try XCTUnwrap(planner.crop(composition: .golden, ratio: FirstEditRatio(width: 1, height: 1)))
        XCTAssertEqual((head.midY - golden.rect.y) / golden.rect.height, 0.382, accuracy: 0.05)
    }

    func testACloseUpKeepsHandsAndOffersNoEmptySpace() {
        let heads = box(0.1, 0.1, 0.8, 0.4)
        let planner = FirstEditCropPlanner(subjects: [person(heads, head: heads)], things: [], frameSize: portrait)
        let picks = planner.recommendations()
        XCTAssertFalse(picks.isEmpty)
        XCTAssertTrue(picks.allSatisfy { $0.composition != .space && $0.ratio.value < 1.6 })
        XCTAssertNotNil(planner.crop(composition: .space, ratio: FirstEditRatio(width: 4, height: 5)))
    }

    func testAWideCloseUpGetsNoFlatOrEmptyCropFromTheFallback() {
        let heads = box(0.04, 0.25, 0.92, 0.4)
        let planner = FirstEditCropPlanner(
            subjects: [person(heads, head: heads)], things: [], frameSize: CGSize(width: 900, height: 600)
        )
        XCTAssertTrue(planner.recommendations().allSatisfy { $0.composition != .space && $0.ratio.value < 1.6 })
    }

    /// Hair and a hat reach above the found body.
    func testACropKeepsTheWholeHeadOfItsOwnPerson() throws {
        let body = box(0.25, 0.45, 0.5, 0.55), head = box(0.35, 0.393, 0.3, 0.2338)
        let planner = FirstEditCropPlanner(
            subjects: [person(body, head: head)], things: [], heads: [head], frameSize: portrait
        )
        var count = 0
        for composition in FirstEditComposition.allCases {
            for ratio in FirstEditRatio.all {
                guard let crop = planner.crop(composition: composition, ratio: ratio) else { continue }
                count += 1
                XCTAssertLessThanOrEqual(crop.rect.y, head.minY + 1e-6, "\(composition) \(ratio.title)")
                XCTAssertFalse(crop.cutsPerson)
            }
        }
        XCTAssertGreaterThan(count, 0)
    }

    func testHalfAFaceCostsMoreThanAnyLine() throws {
        let target = subject(box(0.45, 0.45, 0.1, 0.1)), face = box(0.62, 0.1, 0.36, 0.5)
        let ratio = FirstEditRatio(width: 1, height: 1)
        let free = FirstEditCropPlanner(subjects: [target], things: [], frameSize: portrait)
        let near = FirstEditCropPlanner(subjects: [target], things: [], heads: [face], frameSize: portrait)
        let before = try XCTUnwrap(free.crop(composition: .centered, ratio: ratio))
        let after = try XCTUnwrap(near.crop(composition: .centered, ratio: ratio))
        XCTAssertTrue(after.cutsPerson)
        XCTAssertEqual(after.score, before.score - 0.7, accuracy: 0.2)
    }

    /// No line can be reached exactly, so the nearest crop is offered.
    func testAnObjectAtTheFrameEdgeStillGetsTheNearestCrop() {
        let planner = FirstEditCropPlanner(subjects: [subject(box(0.88, 0.7, 0.12, 0.1))], things: [], frameSize: portrait)
        XCTAssertNil(planner.crop(composition: .golden, ratio: FirstEditRatio(width: 2, height: 3)))
        XCTAssertFalse(planner.recommendations().isEmpty)
    }

    // MARK: - What was tapped

    private func image(width: Int = 600, height: Int = 900, draw: (CGContext) -> Void = { _ in }) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        return try XCTUnwrap(context.makeImage())
    }

    private func finder(_ image: CGImage, label: Int32 = 0) -> FirstEditSubjectFinder {
        FirstEditSubjectFinder(image: image, readLabels: { _ in
            SceneLabels(size: 40, values: [Int32](repeating: label, count: 1600))
        })
    }

    func testThePersonUnderTheTapWinsWithTheirGroup() throws {
        let things = [
            FirstEditThing(isPerson: true, box: box(0.4, 0.5, 0.04, 0.08)),
            FirstEditThing(isPerson: true, box: box(0.45, 0.5, 0.04, 0.08)),
            FirstEditThing(isPerson: true, box: box(0.8, 0.5, 0.04, 0.08)),
            FirstEditThing(isPerson: false, box: box(0.41, 0.52, 0.02, 0.02))
        ]
        let found = try finder(image()).subject(x: 0.42, y: 0.54, things: things)
        XCTAssertEqual(found.kind, .person)
        XCTAssertEqual(found.box.minX, 0.4, accuracy: 1e-9)
        XCTAssertEqual(found.box.maxX, 0.49, accuracy: 1e-9)
    }

    func testOnlyAPersonCutByThePhotoIsFramedByTheHead() throws {
        let cut = FirstEditThing(isPerson: true, box: box(0.4, 0.5, 0.3, 0.5)), head = box(0.45, 0.5, 0.15, 0.15)
        let found = try finder(image()).subject(x: 0.5, y: 0.8, things: [cut], heads: [head])
        XCTAssertEqual(found.box, cut.box)
        XCTAssertEqual(found.head, head)
        // Without a detected face, the top of the body stands for it.
        let back = try XCTUnwrap(finder(image()).subject(x: 0.5, y: 0.8, things: [cut]).head)
        XCTAssertEqual(back.minY, 0.5)
        XCTAssertLessThan(back.height, 0.16)

        let whole = FirstEditThing(isPerson: true, box: box(0.4, 0.4, 0.2, 0.4))
        XCTAssertNil(try finder(image()).subject(x: 0.5, y: 0.6, things: [whole], heads: [head]).head)
    }

    func testTwoHeadsSideBySideStayTogether() throws {
        let things = [FirstEditThing(isPerson: true, box: box(0, 0.1, 1, 0.9))]
        let heads = [box(0.1, 0.2, 0.35, 0.3), box(0.5, 0.25, 0.35, 0.3), box(0, 0.9, 0.05, 0.05)]
        let found = try finder(image()).subject(x: 0.2, y: 0.3, things: things, heads: heads)
        XCTAssertEqual(found.kind, .person)
        XCTAssertEqual(found.head, heads[0].union(heads[1]))
        XCTAssertEqual(found.box, found.head)
    }

    func testAFaceInTheBackgroundIsNotThePersonInFront() throws {
        let things = [FirstEditThing(isPerson: true, box: box(0.05, 0.1, 0.9, 0.9))]
        let found = try finder(image()).subject(x: 0.6, y: 0.6, things: things, heads: [box(0.01, 0.01, 0.04, 0.04)])
        XCTAssertEqual(found.kind, .place)
    }

    func testAPersonWhoFillsThePhotoCountsAsAPlace() throws {
        let things = [FirstEditThing(isPerson: true, box: box(0.05, 0.05, 0.9, 0.9))]
        let found = try finder(image()).subject(x: 0.5, y: 0.4, things: things)
        XCTAssertEqual(found.kind, .place)
        XCTAssertEqual(found.centerX, 0.5)
        XCTAssertEqual(found.centerY, 0.4)
        XCTAssertEqual(found.box.maxX - found.box.minX, 0.26, accuracy: 1e-9)
    }

    func testFindsATowerAgainstTheSky() throws {
        // Ground below the middle, and a narrow tower on it. Core Graphics counts from the bottom.
        let picture = try image { context in
            context.setFillColor(gray: 0.1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 450))
            context.fill(CGRect(x: 290, y: 450, width: 20, height: 60))
        }
        // Asks for the skyline itself: Vision may outline the same tower first.
        let found = try XCTUnwrap(finder(picture, label: SceneLabels.sky).skylineSubject(x: 0.5, y: 0.47))
        XCTAssertEqual(found.kind, .skyline)
        XCTAssertEqual(found.box.minX, 290.0 / 600, accuracy: 0.01)
        XCTAssertEqual(found.box.maxX, 310.0 / 600, accuracy: 0.01)
        XCTAssertEqual(found.box.minY, 390.0 / 900, accuracy: 0.01)
    }

    func testPiecesOfOneVehicleAreJoined() throws {
        // Every close view reports a vehicle in its middle; the whole view reports one large vehicle.
        let whole = CGSize(width: 600, height: 900)
        let finder = FirstEditSubjectFinder(image: try image(), readLabels: { part in
            var values = [Int32](repeating: 0, count: 1600)
            let isWhole = part.width == Int(whole.width) && part.height == Int(whole.height)
            for y in isWhole ? 4..<36 : 14..<26 {
                for x in isWhole ? 4..<36 : 14..<26 { values[y * 40 + x] = 3 }
            }
            return SceneLabels(size: 40, values: values)
        })
        let things = try finder.things()
        XCTAssertEqual(things.filter { !$0.isPerson }.count, 6, "separate cars stay separate")

        let large = FirstEditSubjectFinder(image: try image(), readLabels: { part in
            SceneLabels(size: 40, values: [Int32](repeating: 3, count: 1600))
        })
        XCTAssertEqual(try large.things().count, 1)
    }

    func testAPlaceJustOutsideTheGridFindsTheNearestCell() {
        var mask = [Bool](repeating: false, count: 20 * 20)
        mask[10 * 20 + 19] = true
        XCTAssertEqual(FirstEditRegions.region(in: mask, width: 20, height: 20, nearX: 30, y: 10, reach: 5), [219])
        XCTAssertNil(FirstEditRegions.region(in: mask, width: 20, height: 20, nearX: -9, y: 40, reach: 5))
    }

    func testCancellingStopsTheSearchForASubject() throws {
        var finder = finder(try image())
        finder.checkCancellation = { throw CancellationError() }
        XCTAssertThrowsError(try finder.subject(x: 0.5, y: 0.5, things: []))
    }
}
