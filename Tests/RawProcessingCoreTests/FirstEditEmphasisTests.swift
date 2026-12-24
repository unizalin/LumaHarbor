import CoreGraphics
import CoreImage
import XCTest
@testable import RawProcessingCore

final class FirstEditEmphasisTests: XCTestCase {
    private let size = CGSize(width: 300, height: 200)
    private let person = FirstEditSubject(box: .init(minX: 0.4, minY: 0.3, maxX: 0.5, maxY: 0.7), kind: .person)
    private let rock = FirstEditSubject(box: .init(minX: 0.65, minY: 0.5, maxX: 0.8, maxY: 0.7), kind: .object)

    private func emphasis(
        _ subjects: [FirstEditSubject]? = nil, hasOutline: Bool = true, subject: Double = 0.3, around: Double = 0.3
    ) -> FirstEditEmphasis {
        FirstEditEmphasis(
            hasOutline: hasOutline, subjects: subjects ?? [person], subjectGrey: subject, aroundGrey: around, frameSize: size
        )
    }

    // MARK: - Measurement

    /// 30 x 20 cells. Everything is `around`, the box of `subject` is `inside`.
    private func measured(
        _ subjects: [FirstEditSubject], inside: Double = 0.4, around: Double = 0.2, outline: (Double, Double) -> Bool
    ) -> FirstEditEmphasis {
        var grey: [Double] = [], found: [Double] = []
        for cell in 0..<600 {
            let x = (Double(cell % 30) + 0.5) / 30, y = (Double(cell / 30) + 0.5) / 20
            grey.append(subjects.contains { $0.box.contains(x, y) } ? inside : around)
            found.append(outline(x, y) ? 1 : 0)
        }
        return FirstEditEmphasis.measure(subjects, grey: grey, outline: found, width: 30, frameSize: size)
    }

    func testAnOutlineCountsOnlyWhenItFitsEverySubject() {
        let person = person, rock = rock
        XCTAssertTrue(measured([person]) { person.box.contains($0, $1) }.hasOutline)
        XCTAssertFalse(measured([person]) { _, _ in false }.hasOutline)
        XCTAssertFalse(measured([person]) { _, _ in true }.hasOutline, "It covers the whole photo")
        XCTAssertFalse(measured([person]) { rock.box.contains($0, $1) }.hasOutline, "It belongs to something else")
        XCTAssertFalse(measured([person, rock]) { person.box.contains($0, $1) }.hasOutline)
        XCTAssertTrue(measured([person, rock]) { person.box.contains($0, $1) || rock.box.contains($0, $1) }.hasOutline)
    }

    func testBrightSubjectsAndDarkScenesGetLess() {
        let person = person
        func shares(_ inside: Double, _ around: Double) -> [Double] {
            let result = measured([person], inside: inside, around: around) { person.box.contains($0, $1) }
            return [result.lift, result.dim]
        }
        XCTAssertEqual(shares(0.2, 0.5), [1, 1])
        XCTAssertEqual(shares(0.495, 0.2)[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(shares(0.495, 0.2)[1], 0.8, accuracy: 1e-9)
        XCTAssertEqual(shares(0.9, 0.01), [0.15, 0.45])
        // A white sky says nothing about how dark the rest is.
        XCTAssertEqual(shares(0.4, 0.9)[1], 1)
    }

    func testRefusals() {
        XCTAssertNil(emphasis().refusal(in: nil))
        XCTAssertEqual(emphasis(subject: 0.7, around: 0.1).refusal(in: nil), .alreadyClear)
        XCTAssertNil(emphasis(subject: 0.7, around: 0.3).refusal(in: nil))
        XCTAssertNil(emphasis(subject: 0.5, around: 0.1).refusal(in: nil))

        let small = FirstEditSubject(box: .init(minX: 0.5, minY: 0.5, maxX: 0.55, maxY: 0.6), kind: .place)
        XCTAssertNil(emphasis([small]).refusal(in: nil), "An outline makes up for the size")
        let around = emphasis([small], hasOutline: false)
        XCTAssertEqual(around.refusal(in: nil), .tooSmall)
        XCTAssertNil(around.refusal(in: .init(x: 0.3, y: 0.3, width: 0.5, height: 0.5)), "The crop makes it larger")
        XCTAssertNil(emphasis(hasOutline: false).refusal(in: nil))
    }

    // MARK: - Layers

    func testAnOutlineGivesTwoLayersAndNoOutlineOnlyTheSurroundings() {
        let both = emphasis([person, rock]).layers(strength: 60, degrees: 0, crop: nil)
        XCTAssertEqual(both.count, 2)
        XCTAssertTrue(both.allSatisfy(FirstEditEmphasisLayer.isAutomatic))
        XCTAssertFalse(FirstEditCloudLayer.contains(both))
        XCTAssertEqual(both.map(\.opacity), [60, 60])
        XCTAssertEqual(both.map(FirstEditEmphasisLayer.isSurroundings), [true, false])
        XCTAssertLessThan(both[0].adjustments.exposure ?? 0, 0)
        XCTAssertGreaterThan(both[1].adjustments.exposure ?? 0, 0)
        XCTAssertEqual(both[0].components?.map(\.kind), [.radialGradient, .radialGradient, .subject, .sky, .luminanceRange])
        XCTAssertEqual(both[0].components?.dropFirst().map(\.operation), [.subtract, .subtract, .subtract, .subtract])
        XCTAssertEqual(both[1].components?.map(\.kind), [.radialGradient, .radialGradient, .subject, .sky, .luminanceRange])
        XCTAssertEqual(both[1].components?.dropFirst().map(\.operation), [.add, .intersect, .subtract, .subtract])

        let one = emphasis(hasOutline: false).layers(strength: 100, degrees: 0, crop: nil)
        XCTAssertEqual(one.count, 1)
        XCTAssertTrue(FirstEditEmphasisLayer.isSurroundings(one[0]))
        XCTAssertEqual(one[0].components?.map(\.kind), [.radialGradient, .sky, .luminanceRange])
    }

    func testTheSameEditGivesEqualLayersThatSurviveSaving() throws {
        let emphasis = emphasis([person, rock])
        let layers = emphasis.layers(strength: 60, degrees: 2, crop: .init(x: 0.2, y: 0.1, width: 0.7, height: 0.8))
        XCTAssertEqual(layers, emphasis.layers(strength: 60, degrees: 2, crop: .init(x: 0.2, y: 0.1, width: 0.7, height: 0.8)))
        XCTAssertEqual(try JSONDecoder().decode([LocalAdjustment].self, from: JSONEncoder().encode(layers)), layers)
        let ids = layers.flatMap { [$0.id] + ($0.components ?? []).map(\.id) }
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testPeopleGetLessContrastThanObjects() {
        let people = emphasis([rock, person]).layers(strength: 100, degrees: 0, crop: nil)[1].adjustments
        let object = emphasis([rock]).layers(strength: 100, degrees: 0, crop: nil)[1].adjustments
        XCTAssertLessThan(people.contrast ?? 0, object.contrast ?? 0)
        XCTAssertNil(people.clarity)
    }

    /// A box of the head alone must not leave the body in the dark.
    func testTheOvalOfAHeadReachesTheBody() {
        let head = FirstEditSubject(box: .init(minX: 0.45, minY: 0.2, maxX: 0.55, maxY: 0.35), kind: .person)
        let oval = FirstEditEmphasisLayer.ovals(of: emphasis([head]).layers(strength: 100, degrees: 0, crop: nil)[1])[0]
        XCTAssertGreaterThan(oval.y, 0.45)
        XCTAssertGreaterThan(oval.y + oval.radiusY, 0.8)
    }

    func testMarkedLayersOnlyPaint() {
        let layers = emphasis().layers(strength: 40, degrees: 0, crop: nil)
        let marked = layers.map(FirstEditEmphasisLayer.marked)
        XCTAssertEqual(marked.map(\.opacity), [100, 100])
        XCTAssertEqual(marked.map(\.components), layers.map(\.components))
        XCTAssertTrue(marked.allSatisfy { $0.adjustments.exposure == nil && $0.adjustments.colorOverlay != nil })
        XCTAssertNotEqual(marked[0].adjustments.colorOverlay, marked[1].adjustments.colorOverlay)
    }

    // MARK: - Pixels

    /// The sky is the upper third, white is a patch on the lower right.
    func testSkyAndWhiteStayWhileTheSurroundingsGetDarker() {
        let bounds = CGRect(origin: .zero, size: size)
        let photo = CIImage(color: .white).cropped(to: CGRect(x: 240, y: 20, width: 40, height: 40))
            .composited(over: CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: bounds))
        let sky = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 134, width: 300, height: 66))
            .composited(over: CIImage(color: .black).cropped(to: bounds))
        let layers = emphasis(hasOutline: false).layers(strength: 100, degrees: 0, crop: nil)
        let result = LocalAdjustmentRenderer.apply(layers, to: photo, skyMask: sky)
        func change(_ x: Double, _ y: Double) -> Float { value(of: result, x: x, y: y) - value(of: photo, x: x, y: y) }
        XCTAssertLessThan(change(10, 10), -0.02)
        XCTAssertEqual(change(10, 190), 0, accuracy: 0.001)
        XCTAssertEqual(change(260, 40), 0, accuracy: 0.002)
        XCTAssertEqual(change(135, 100), 0, accuracy: 0.002)
    }

    func testACropShowsTheSamePartOfTheMask() {
        // Neither the subject nor the crop is in the middle, so a mix-up of
        // up and down shows.
        let crop = NormalizedCropRect(x: 0.2, y: 0.05, width: 0.7, height: 0.7)
        let bounds = CGRect(origin: .zero, size: size)
        let high = FirstEditSubject(box: .init(minX: 0.35, minY: 0.15, maxX: 0.55, maxY: 0.4), kind: .object)
        let whole = emphasis([high]).layers(strength: 100, degrees: 0, crop: nil)
        let part = emphasis([high]).layers(strength: 100, degrees: 0, crop: crop)
        // Rows run upwards in Core Image.
        let frame = CGRect(x: 60, y: 50, width: 210, height: 140)
        for index in 0..<2 {
            let full = mask(whole[index], extent: bounds), cut = mask(part[index], extent: frame)
            for (x, y) in [(70.0, 60.0), (135, 145), (160, 120), (200, 70), (110, 180)] {
                XCTAssertEqual(value(of: full, x: x, y: y), value(of: cut, x: x, y: y), accuracy: 0.004, "\(index) \(x) \(y)")
            }
        }
    }

    // MARK: - Crops and turns of a finished edit

    func testACropMovesTheOvalsAndGoingBackRestoresThem() throws {
        var anchors = FirstEditLayerAnchors()
        var start = PhotoAdjustments()
        start.localAdjustments = emphasis([person, rock]).layers(strength: 60, degrees: 0, crop: nil)
        var cropped = start
        cropped.geometry.crop = .init(x: 0.3, y: 0.2, width: 0.4, height: 0.6)
        let first = anchors.convert(from: start, to: cropped, frameSize: size)
        XCTAssertFalse(first.needsAnalysis)
        XCTAssertEqual(first.switchedOff, [])
        XCTAssertTrue(first.adjustments.localAdjustments.allSatisfy(\.isEnabled))
        assertOvals(first.adjustments.localAdjustments, emphasis([person, rock]).layers(strength: 60, degrees: 0, crop: cropped.geometry.crop))
        // The ovals of the rock leave this crop; they come back all the same.
        var tight = first.adjustments
        tight.geometry.crop = .init(x: 0.35, y: 0.25, width: 0.2, height: 0.3)
        let second = anchors.convert(from: first.adjustments, to: tight, frameSize: size).adjustments
        var back = second
        back.geometry.crop = nil
        XCTAssertEqual(anchors.convert(from: second, to: back, frameSize: size).adjustments, start)
    }

    func testLevellingTurnsKeptOvalsWithTheSubject() throws {
        var anchors = FirstEditLayerAnchors()
        var start = PhotoAdjustments()
        start.localAdjustments = emphasis([rock]).layers(strength: 60, degrees: 0, crop: nil)
        let turn = FirstEditTurn(degrees: 8, frameSize: size)
        var levelled = start
        levelled.geometry.straightenDegrees = 8
        levelled.geometry.crop = turn.wholeCrop
        let result = anchors.convert(from: start, to: levelled, frameSize: size, isLevelling: true).adjustments
        let place = turn.turned(x: rock.box.midX, y: rock.box.midY)
        func expected(_ crop: NormalizedCropRect?) -> (x: Double, y: Double) {
            let crop = crop ?? .full
            return ((place.x - crop.x) / crop.width, (place.y - crop.y) / crop.height)
        }
        let oval = FirstEditEmphasisLayer.ovals(of: result.localAdjustments[0])[0]
        XCTAssertEqual(oval.x, expected(turn.wholeCrop).x, accuracy: 1e-9)
        XCTAssertEqual(oval.y, expected(turn.wholeCrop).y, accuracy: 1e-9)

        // Clearing the crop later keeps the turn, so the ovals must keep it too.
        var cleared = result
        cleared.geometry.crop = nil
        let whole = anchors.convert(from: result, to: cleared, frameSize: size).adjustments
        let last = FirstEditEmphasisLayer.ovals(of: whole.localAdjustments[0])[0]
        XCTAssertEqual(last.x, place.x, accuracy: 1e-9)
        XCTAssertEqual(last.y, place.y, accuracy: 1e-9)

        // Without levelling the picture moved in a way that nobody can follow.
        XCTAssertEqual(
            anchors.convert(from: start, to: levelled, frameSize: size).adjustments.localAdjustments, start.localAdjustments
        )
    }

    // MARK: - Helpers

    private func assertOvals(_ a: [LocalAdjustment], _ b: [LocalAdjustment], line: UInt = #line) {
        let a = a.flatMap(FirstEditEmphasisLayer.ovals), b = b.flatMap(FirstEditEmphasisLayer.ovals)
        XCTAssertEqual(a.count, b.count, line: line)
        for (a, b) in zip(a, b) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-9, line: line)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-9, line: line)
            XCTAssertEqual(a.radiusX, b.radiusX, accuracy: 1e-9, line: line)
            XCTAssertEqual(a.radiusY, b.radiusY, accuracy: 1e-9, line: line)
        }
    }

    private func mask(_ layer: LocalAdjustment, extent: CGRect) -> CIImage {
        LocalAdjustmentRenderer.makeMask(
            .radialGradient, geometry: layer.geometry, in: CIImage(color: .gray).cropped(to: extent)
        ).composited(over: CIImage(color: .black).cropped(to: extent))
    }

    private let context = CIContext(options: [
        .workingColorSpace: ImageRenderService.workingColorSpace, .workingFormat: CIFormat.RGBAf
    ])

    private func value(of image: CIImage, x: Double, y: Double) -> Float {
        var pixel = [Float](repeating: 0, count: 4)
        context.render(
            image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf,
            colorSpace: ImageRenderService.workingColorSpace
        )
        return pixel[0]
    }
}
