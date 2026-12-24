import CoreGraphics
import CoreImage
import XCTest
@testable import RawProcessingCore

/// The horizon, the turn that levels it, and the crops that avoid the empty corners.
final class FirstEditLevelTests: XCTestCase {
    private let wide = CGSize(width: 900, height: 600), tall = CGSize(width: 600, height: 900)

    /// A bright sky above dark ground. `degrees` lowers the right end of the edge.
    private func landscape(_ size: CGSize, degrees: Double, height: Double = 0.55, contrast: Double = 1) -> CGImage {
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 0.8, green: 0.8, blue: 0.8, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let ground = 0.8 - 0.6 * contrast
        context.setFillColor(CGColor(srgbRed: ground, green: ground, blue: ground, alpha: 1))
        context.translateBy(x: size.width / 2, y: size.height * (1 - height))
        context.rotate(by: -degrees * .pi / 180)
        context.fill(CGRect(x: -2_000, y: -2_000, width: 4_000, height: 2_000))
        return context.makeImage()!
    }

    // MARK: - Horizon

    func testAClearHorizonGivesItsTiltAndHeight() throws {
        for (size, degrees) in [(wide, -4.0), (tall, -1.2), (wide, 0), (tall, 2.2)] {
            let horizon = try XCTUnwrap(FirstEditHorizonFinder.horizon(in: landscape(size, degrees: degrees)))
            XCTAssertEqual(horizon.degrees, degrees, accuracy: 0.25)
            XCTAssertEqual(horizon.y, 0.55, accuracy: 0.02)
            XCTAssertEqual(horizon.isLevel, degrees == 0)
        }
    }

    func testAPictureWithoutALongLevelEdgeGivesNoAnswer() throws {
        XCTAssertNil(try FirstEditHorizonFinder.horizon(in: landscape(wide, degrees: 0, contrast: 0)))
        XCTAssertNil(try FirstEditHorizonFinder.horizon(in: landscape(wide, degrees: 40)))
        let context = CGContext(
            data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 150, y: 150, width: 300, height: 300))
        XCTAssertNil(try FirstEditHorizonFinder.horizon(in: context.makeImage()!))
    }

    func testTheFinderStopsWhenItIsCancelled() {
        XCTAssertThrowsError(try FirstEditHorizonFinder.horizon(in: landscape(wide, degrees: 2), isCancelled: { true }))
    }

    /// The real renderer turns the photo, so a wrong sign or a wrong centre shows here.
    func testTheRendererLevelsThePhotoAndTheCropShowsNoEmptyCorner() async throws {
        for (size, degrees) in [(wide, -3.0), (tall, 3)] {
            let photo = CIImage(cgImage: landscape(size, degrees: degrees))
            let horizon = try XCTUnwrap(FirstEditHorizonFinder.horizon(in: landscape(size, degrees: degrees)))
            let turn = FirstEditTurn(degrees: -horizon.degrees, frameSize: size)
            var geometry = GeometryAdjustments.neutral
            geometry.straightenDegrees = turn.degrees
            geometry.crop = turn.wholeCrop
            let output = GeometryRenderer.apply(geometry, to: photo)
            let picture = try XCTUnwrap(CIContext().createCGImage(output, from: output.extent.integral.insetBy(dx: 1, dy: 1)))
            let after = try XCTUnwrap(FirstEditHorizonFinder.horizon(in: picture))
            XCTAssertTrue(after.isLevel, "\(size) \(degrees) \(after.degrees)")

            let crop = turn.wholeCrop
            let place = turn.turned(x: 0.5, y: horizon.y)
            XCTAssertEqual(after.y, (place.y - crop.y) / crop.height, accuracy: 0.02)

            // Empty corners are clear, so they would be dark or see-through.
            let small = CGContext(
                data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8,
                bytesPerRow: picture.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            small.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
            let bytes = small.data!.assumingMemoryBound(to: UInt8.self)
            for x in [0, picture.width - 1] {
                for y in [0, picture.height - 1] {
                    XCTAssertGreaterThan(bytes[(y * picture.width + x) * 4 + 3], 250)
                }
            }
        }
    }

    /// The renderer and the small pictures round to whole pixels, outwards at
    /// worst. The outermost pixels must still be photo.
    func testTheOutermostPixelsOfALevelledCropShowThePhoto() throws {
        func clearest(_ image: CGImage) -> UInt8 {
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = CGContext(
                data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return [(0, 0), (image.width - 1, 0), (0, image.height - 1), (image.width - 1, image.height - 1)]
                .map { bytes[($0.1 * image.width + $0.0) * 4] }.min()!
        }
        for size in [wide, tall] {
            let fill = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )!
            fill.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            fill.fill(CGRect(origin: .zero, size: size))
            let white = fill.makeImage()!, renderer = CIContext()
            for degrees in [-10.0, -6.3, -3.1, -0.6, 0.7, 2.1, 4.4, 8.9] {
                let turn = FirstEditTurn(degrees: degrees, frameSize: size), whole = turn.wholeCrop
                let part = NormalizedCropRect(x: 0, y: 0, width: whole.width * 0.8, height: whole.height * 0.7)
                var crops = [whole]
                for (x, y) in [(0.0, 0.0), (1, 0), (0, 1), (1, 1)] {
                    crops.append(turn.moved(
                        NormalizedCropRect(x: 0.5 - part.width / 2, y: 0.5 - part.height / 2, width: part.width, height: part.height),
                        to: NormalizedCropRect(x: x, y: y, width: part.width, height: part.height)
                    ))
                }
                let turned = turn.image(of: white)
                for crop in crops {
                    var geometry = GeometryAdjustments.neutral
                    geometry.straightenDegrees = degrees
                    geometry.crop = crop
                    let output = GeometryRenderer.apply(geometry, to: CIImage(cgImage: white))
                    let picture = try XCTUnwrap(renderer.createCGImage(output, from: output.extent))
                    XCTAssertGreaterThan(clearest(picture), 250, "\(size) \(degrees) \(crop)")
                    XCTAssertGreaterThan(clearest(FirstEditScene.thumbnail(of: crop, in: turned)), 250, "small \(size) \(degrees) \(crop)")
                }
            }
        }
    }

    // MARK: - Turn

    func testTurnedPlacesReturnAndNoTurnChangesNothing() {
        let turn = FirstEditTurn(degrees: 7, frameSize: tall), place = turn.turned(x: 0.2, y: 0.9)
        let back = turn.unturned(x: place.x, y: place.y)
        XCTAssertEqual(back.x, 0.2, accuracy: 1e-12)
        XCTAssertEqual(back.y, 0.9, accuracy: 1e-12)
        XCTAssertGreaterThan(turn.turned(x: 1, y: 0.5).y, 0.5, "clockwise lowers the right side")

        let none = FirstEditTurn(degrees: 0, frameSize: tall)
        XCTAssertEqual(none.wholeCrop, NormalizedCropRect.full)
        XCTAssertTrue(none.holds(NormalizedCropRect.full))
        let target = NormalizedCropRect(x: 0.7, y: 0, width: 0.3, height: 0.4)
        XCTAssertEqual(none.moved(.full, to: target), target)
    }

    func testTheWholeCropIsCentredKeepsTheRatioAndTouchesTheEdge() {
        for size in [wide, tall] {
            for degrees in [-10.0, -0.6, 2.2, 10] {
                let turn = FirstEditTurn(degrees: degrees, frameSize: size), crop = turn.wholeCrop
                XCTAssertEqual(crop.width, crop.height, accuracy: 1e-12)
                XCTAssertEqual(crop.x + crop.width / 2, 0.5, accuracy: 1e-9)
                XCTAssertTrue(turn.holds(crop))
                XCTAssertFalse(turn.holds(NormalizedCropRect(
                    x: crop.x - 0.003, y: crop.y - 0.003, width: crop.width + 0.006, height: crop.height + 0.006
                )))
            }
        }
    }

    func testAMovedCropStopsAtTheEmptyCorners() {
        let turn = FirstEditTurn(degrees: 5, frameSize: wide)
        let start = NormalizedCropRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)
        for (x, y) in [(0.0, 0.0), (0.7, 0.0), (0.0, 0.7), (0.7, 0.7), (0.35, 0.0)] {
            let moved = turn.moved(start, to: NormalizedCropRect(x: x, y: y, width: 0.3, height: 0.3))
            XCTAssertTrue(turn.holds(moved))
            XCTAssertEqual(moved.width, 0.3, accuracy: 1e-12)
            XCTAssertGreaterThan(hypot(moved.x - start.x, moved.y - start.y), 0.2, "it must still follow the drag")
        }
        let near = NormalizedCropRect(x: 0.4, y: 0.3, width: 0.3, height: 0.3)
        XCTAssertEqual(turn.moved(start, to: near).x, near.x, accuracy: 1e-9)
    }

    /// The edge is slanted. A crop that touches it must still slide along it.
    func testACropAtTheSlantedEdgeStillSlidesAlongIt() {
        for size in [wide, tall] {
            for degrees in [-10.0, -3.1, 2.1, 10] {
                let turn = FirstEditTurn(degrees: degrees, frameSize: size)
                func drag(_ crop: NormalizedCropRect, _ x: Double, _ y: Double) -> NormalizedCropRect {
                    turn.moved(crop, to: NormalizedCropRect(x: crop.x + x, y: crop.y + y, width: 0.5, height: 0.4))
                }
                let middle = NormalizedCropRect(x: 0.25, y: 0.3, width: 0.5, height: 0.4)
                for side in [-1.0, 1] {
                    let edge = drag(middle, side, 0)
                    for way in [-1.0, 1] {
                        let slid = drag(edge, side * 0.6, way * 0.2)
                        XCTAssertTrue(turn.holds(slid))
                        XCTAssertGreaterThan(abs(slid.y - edge.y), 0.08, "\(size) \(degrees) \(side) \(way)")
                    }
                    let top = drag(middle, 0, side)
                    for way in [-1.0, 1] {
                        let slid = drag(top, way * 0.2, side * 0.6)
                        XCTAssertTrue(turn.holds(slid))
                        XCTAssertGreaterThan(abs(slid.x - top.x), 0.08, "\(size) \(degrees) \(side) \(way)")
                    }
                }
            }
        }
    }

    /// No allowed place may be closer to the target, and the way there must not matter.
    /// Wide and tall crops also meet the edge of the canvas, not only empty corners.
    func testAMovedCropIsTheClosestAllowedPlace() {
        let shapes = [(tall, 0.5, 0.4), (wide, 0.5, 0.4), (tall, 0.91, 0.34125), (tall, 0.3, 0.8), (wide, 0.4, 0.9), (wide, 0.8, 0.3)]
        for (size, width, height) in shapes {
            let aspect = Double(size.height / size.width)
            for degrees in [-10.0, -3.1, 2.1, 10] {
                let turn = FirstEditTurn(degrees: degrees, frameSize: size)
                func rect(_ x: Double, _ y: Double) -> NormalizedCropRect { .init(x: x, y: y, width: width, height: height) }
                let middle = rect(0.5 - width / 2, 0.5 - height / 2)
                XCTAssertTrue(turn.holds(middle))
                for (x, y) in [(0.0, 0.0), (1, 0), (0, 1), (1, 1), (0.2, 0), (0, 0.3), (1, 0.4), (0.3, 1)] {
                    let target = rect(x, y), moved = turn.moved(middle, to: target), name = "\(size) \(width) \(degrees) \(x) \(y)"
                    func distance(_ place: NormalizedCropRect) -> Double { hypot(place.x - target.x, (place.y - target.y) * aspect) }
                    XCTAssertTrue(turn.holds(moved), name)
                    XCTAssertEqual(moved.width, width, accuracy: 1e-12, name)
                    XCTAssertEqual(moved.height, height, accuracy: 1e-12, name)
                    XCTAssertEqual(turn.moved(moved, to: target).y, moved.y, accuracy: 1e-9, name)
                    var closest = Double.infinity
                    for column in 0...60 {
                        for row in 0...60 {
                            let other = rect(Double(column) / 60 * (1 - width), Double(row) / 60 * (1 - height))
                            if turn.holds(other) { closest = min(closest, distance(other)) }
                        }
                    }
                    XCTAssertLessThanOrEqual(distance(moved), closest + 1e-9, name)
                }
            }
        }
    }

    /// The largest crops touch the photo on both sides. They can still slide along it.
    func testTheLargestCropsCanBeDragged() throws {
        for size in [wide, tall] {
            for degrees in [-10.0, -3.1, 2.1, 10] {
                let turn = FirstEditTurn(degrees: degrees, frameSize: size)
                let box = FirstEditBox(minX: 0.45, minY: 0.45, maxX: 0.55, maxY: 0.55)
                let planner = FirstEditCropPlanner(
                    subjects: [FirstEditSubject(box: box, kind: .object)], things: [], frameSize: size, degrees: degrees
                )
                var crops = [turn.wholeCrop]
                for ratio in FirstEditRatio.all {
                    if let crop = planner.crop(composition: .centered, ratio: ratio) { crops.append(crop.rect) }
                }
                XCTAssertGreaterThan(crops.count, 3)
                // People take another way, with sizes in fixed steps.
                let person = FirstEditCropPlanner(
                    subjects: [FirstEditSubject(box: box, kind: .person, head: FirstEditBox(
                        minX: 0.48, minY: 0.45, maxX: 0.52, maxY: 0.48
                    ))],
                    things: [], frameSize: size, degrees: degrees
                )
                let people = FirstEditRatio.all.compactMap { person.crop(composition: .centered, ratio: $0)?.rect }
                XCTAssertGreaterThan(people.count, 3)
                for crop in people {
                    let moves = [(0.03, 0.0), (-0.03, 0), (0, 0.03), (0, -0.03)].map { turn.moved(crop, to: NormalizedCropRect(
                        x: crop.x + $0.0, y: crop.y + $0.1, width: crop.width, height: crop.height
                    )) }
                    XCTAssertTrue(moves.contains { $0 != crop }, "\(size) \(degrees) \(crop)")
                }
                for crop in crops {
                    var furthest = 0.0
                    for (x, y) in [(0.03, 0.0), (-0.03, 0), (0, 0.03), (0, -0.03)] {
                        let moved = turn.moved(crop, to: NormalizedCropRect(
                            x: crop.x + x, y: crop.y + y, width: crop.width, height: crop.height
                        ))
                        XCTAssertTrue(turn.holds(moved))
                        let distance = hypot(moved.x - crop.x, moved.y - crop.y)
                        // Against the slope the slide is short, but never zero.
                        XCTAssertGreaterThan(distance, 1e-5, "\(size) \(degrees) \(crop) \(x) \(y)")
                        furthest = max(furthest, distance)
                    }
                    XCTAssertGreaterThan(furthest, 0.004, "\(size) \(degrees) \(crop)")
                }
            }
        }
    }

    /// Only one size between two steps keeps this person whole.
    func testAPersonWhoNeedsNearlyTheWholeLevelledPhotoStillGetsACrop() {
        let turn = FirstEditTurn(degrees: 10, frameSize: wide), whole = turn.wholeCrop
        let box = FirstEditBox(minX: 0.47, minY: 0.5 - whole.height * 0.43, maxX: 0.53, maxY: 0.5 + whole.height * 0.43)
        let planner = FirstEditCropPlanner(
            subjects: [FirstEditSubject(box: box, kind: .person, head: FirstEditBox(minX: 0.48, minY: 0.2, maxX: 0.52, maxY: 0.27))],
            things: [], frameSize: wide, degrees: 10
        )
        XCTAssertNotNil(planner.crop(composition: .centered, ratio: .init(width: 3, height: 2)))
    }

    /// The same for a person at the side: the crop slides along the slanted edge.
    func testATallPersonAtTheSideOfALevelledPhotoStillGetsACrop() throws {
        let turn = FirstEditTurn(degrees: 6.5, frameSize: wide), ratio = FirstEditRatio(width: 5, height: 4)
        for x in [0.845, 0.155] {
            // A thin person who nearly fills the height of the levelled photo.
            let top = turn.unturned(x: x, y: 0.12), bottom = turn.unturned(x: x, y: 0.88)
            let person = FirstEditBox(
                minX: min(top.x, bottom.x), minY: top.y, maxX: max(top.x, bottom.x), maxY: bottom.y
            )
            let head = FirstEditBox(minX: top.x - 0.01, minY: top.y, maxX: top.x + 0.01, maxY: top.y + 0.05)
            let planner = FirstEditCropPlanner(
                subjects: [FirstEditSubject(box: person, kind: .person, head: head)], things: [], frameSize: wide, degrees: 6.5
            )
            let crop = try XCTUnwrap(planner.crop(composition: .golden, ratio: ratio), "\(x)").rect
            XCTAssertTrue(turn.holds(crop))
        }
    }

    // MARK: - Crops of a levelled photo

    /// A strong turn leaves a small frame in the ratio of the photo. A 16:9 crop
    /// can then be larger than that frame, but it still is a different picture.
    func testAWideCropOfAStronglyTurnedPhotoIsStillRecommended() {
        let box = FirstEditBox(minX: 0.45, minY: 0.45, maxX: 0.55, maxY: 0.55)
        let planner = FirstEditCropPlanner(
            subjects: [FirstEditSubject(box: box, kind: .object)], things: [], frameSize: wide, degrees: 10
        )
        let flat = FirstEditRatio(width: 16, height: 9)
        let whole = FirstEditTurn(degrees: 10, frameSize: wide).wholeCrop
        guard let crop = planner.crop(composition: .centered, ratio: flat) else { return XCTFail("no crop") }
        XCTAssertGreaterThan(crop.rect.width * crop.rect.height, 0.97 * whole.width * whole.height, "the case under test")
        XCTAssertTrue(planner.isRealCrop(crop.rect))
        XCTAssertFalse(planner.isRealCrop(whole))
    }

    func testCropsOfATurnedPhotoKeepTheSubjectAndAvoidTheCorners() throws {
        var found = 0
        for size in [wide, tall] {
            for degrees in [-10.0, -3, 0.6, 2.2, 10] {
                let turn = FirstEditTurn(degrees: degrees, frameSize: size)
                for (x, y) in [(0.3, 0.6), (0.55, 0.5), (0.8, 0.75), (0.15, 0.2), (0.9, 0.9)] {
                    let box = FirstEditBox(minX: x - 0.05, minY: y - 0.06, maxX: x + 0.05, maxY: y + 0.06)
                    let planner = FirstEditCropPlanner(
                        subjects: [FirstEditSubject(box: box, kind: .object)], things: [], frameSize: size, degrees: degrees
                    )
                    var picks = planner.recommendations()
                    for composition in FirstEditComposition.allCases {
                        for ratio in [FirstEditRatio(width: 1, height: 1), .init(width: 4, height: 5), .init(width: 3, height: 2)] {
                            if let pick = planner.crop(composition: composition, ratio: ratio) { picks.append(pick) }
                        }
                    }
                    found += picks.count
                    let kept = turn.turned(box)
                    for pick in picks {
                        XCTAssertTrue(turn.holds(pick.rect), "\(size) \(degrees) \(x) \(pick.rect)")
                        XCTAssertLessThanOrEqual(pick.rect.x, kept.minX + 1e-6)
                        XCTAssertLessThanOrEqual(pick.rect.y, kept.minY + 1e-6)
                        XCTAssertGreaterThanOrEqual(pick.rect.x + pick.rect.width, kept.maxX - 1e-6)
                        XCTAssertGreaterThanOrEqual(pick.rect.y + pick.rect.height, kept.maxY - 1e-6)
                    }
                }
            }
        }
        XCTAssertGreaterThan(found, 300)
    }

    func testAPhotoWithoutATurnGetsTheSameCropsAsBefore() throws {
        let subject = FirstEditSubject(
            box: FirstEditBox(minX: 0.55, minY: 0.5, maxX: 0.65, maxY: 0.62), kind: .object
        )
        let picks = FirstEditCropPlanner(subjects: [subject], things: [], frameSize: tall).recommendations()
        // Written down from the version before levelling.
        let before: [(FirstEditComposition, [Double], Double)] = [
            (.space, [0, 0.0050277486, 0.8999550022, 0.7499625019], 0.3992937751),
            (.golden, [0, 0.3127508091, 0.9708737864, 0.6472491909], 0.3089681301),
            (.centered, [0.2, 0.2266666667, 0.8, 0.6666666667], 0.1630669937)
        ]
        XCTAssertEqual(picks.map(\.composition), before.map(\.0))
        for (pick, old) in zip(picks, before) {
            for (new, old) in zip([pick.rect.x, pick.rect.y, pick.rect.width, pick.rect.height], old.1) {
                XCTAssertEqual(new, old, accuracy: 1e-9)
            }
            XCTAssertEqual(pick.score, old.2, accuracy: 1e-9)
        }
    }

    func testTheSmallPictureIsTurnedLikeThePhoto() throws {
        let photo = landscape(wide, degrees: 3)
        let turned = FirstEditTurn(degrees: -3, frameSize: wide).image(of: photo)
        XCTAssertEqual([turned.width, turned.height], [900, 600])
        let part = FirstEditScene.thumbnail(of: FirstEditTurn(degrees: -3, frameSize: wide).wholeCrop, in: turned)
        XCTAssertEqual(try XCTUnwrap(FirstEditHorizonFinder.horizon(in: part)).degrees, 0, accuracy: 0.3)
    }
}
