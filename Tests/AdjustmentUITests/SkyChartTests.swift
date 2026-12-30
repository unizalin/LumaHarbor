import EditorCore
import Localization
import SwiftUI
import XCTest
import simd
@testable import AdjustmentUI
@testable import RawProcessingCore

/// The map of the stars has to lie exactly over the photo, whatever the user
/// does to it.
final class SkyChartTests: XCTestCase {
    private let source = CGSize(width: 3000, height: 2000)
    private let frame = CGRect(x: 40, y: 20, width: 600, height: 400)
    private let chart: SkyChart = {
        let ahead = StarCatalog.direction(ascension: 300, declination: 32), right = simd_normalize(simd_cross(ahead, SIMD3(0, 0, 1)))
        let view = SkyView(width: 3000, height: 2000, turn: simd_double3x3(rows: [right, simd_cross(ahead, right), ahead]), focal: 1700, second: 0, fourth: 0)
        return SkyChart(view, names: SkyNames(language: "en"))
    }()

    private func drawing(_ geometry: GeometryAdjustments = .neutral, _ lens: LensCorrectionAdjustments = .neutral, in frame: CGRect? = nil) -> SkyChartLayout.Drawing {
        SkyChartLayout.drawing(chart, sourceSize: source, geometry: geometry, lens: lens, in: frame ?? self.frame)
    }

    private func place(_ name: String, in drawing: SkyChartLayout.Drawing) -> CGPoint? { drawing.marks.first { $0.name == name }?.place }

    func testTheMapLiesOverThePhotoAndGrowsWithIt() throws {
        let vega = try XCTUnwrap(chart.marks.first { $0.name == "Vega" }).place, plain = drawing()
        let here = try XCTUnwrap(place("Vega", in: plain))
        XCTAssertEqual(here.x, 40 + vega.x * 600, accuracy: 0.01)
        XCTAssertEqual(here.y, 20 + vega.y * 400, accuracy: 0.01)
        XCTAssertEqual(plain.marks.count, chart.marks.count)
        XCTAssertFalse(plain.figures.isEmpty)
        XCTAssertFalse(plain.milkyWay.isEmpty)
        let large = try XCTUnwrap(place("Vega", in: drawing(in: CGRect(x: -500, y: -300, width: 1800, height: 1200))))
        XCTAssertEqual(large.x, -500 + vega.x * 1800, accuracy: 0.01)
        XCTAssertEqual(drawing(in: .zero), SkyChartLayout.Drawing())
    }

    func testTheMapFollowsCropAndTurnAndMirror() throws {
        let vega = try XCTUnwrap(chart.marks.first { $0.name == "Vega" }).place
        var turned = GeometryAdjustments.neutral
        turned.rotationDegrees = 90
        let right = try XCTUnwrap(place("Vega", in: drawing(turned, in: CGRect(x: 0, y: 0, width: 400, height: 600))))
        XCTAssertEqual(right.x, (1 - vega.y) * 400, accuracy: 0.01)
        XCTAssertEqual(right.y, vega.x * 600, accuracy: 0.01)
        var mirrored = GeometryAdjustments.neutral
        mirrored.flipHorizontal = true
        XCTAssertEqual(try XCTUnwrap(place("Vega", in: drawing(mirrored))).x, 40 + (1 - vega.x) * 600, accuracy: 0.01)

        // Straightening turns the map and keeps its shape.
        var straight = GeometryAdjustments.neutral
        straight.straightenDegrees = 6
        let plain = drawing(), askew = drawing(straight)
        func line(_ a: String, _ b: String, in drawing: SkyChartLayout.Drawing) throws -> (length: Double, angle: Double) {
            let from = try XCTUnwrap(place(a, in: drawing)), to = try XCTUnwrap(place(b, in: drawing)), x = to.x - from.x, y = to.y - from.y
            return (Double(hypot(x, y)), Double(atan2(y, x)) * 180 / .pi)
        }
        let names = Set(plain.marks.map(\.name)).intersection(askew.marks.map(\.name)).sorted()
        XCTAssertGreaterThan(names.count, 3)
        var scales: [Double] = []
        for other in names.dropFirst() {
            let old = try line(names[0], other, in: plain), new = try line(names[0], other, in: askew)
            scales.append(new.length / old.length)
            XCTAssertEqual(remainder(new.angle - old.angle, 360), 6, accuracy: 0.05, other)
        }
        XCTAssertEqual(try XCTUnwrap(scales.min()), try XCTUnwrap(scales.max()), accuracy: 0.001)

        // Only one half of the photo: names of the other half are gone.
        var cropped = GeometryAdjustments.neutral
        cropped.crop = NormalizedCropRect(x: vega.x - 0.1, y: vega.y - 0.1, width: 0.2, height: 0.2)
        let small = drawing(cropped)
        XCTAssertNotNil(place("Vega", in: small))
        XCTAssertLessThan(small.marks.count, chart.marks.count)
        XCTAssertTrue(small.marks.allSatisfy { frame.contains($0.place) })
    }

    func testNamesDoNotLieOnEachOtherOrOnOtherStars() {
        let places = [CGPoint(x: 100, y: 100), CGPoint(x: 104, y: 112), CGPoint(x: 150, y: 101), CGPoint(x: 590, y: 200), CGPoint(x: 300, y: 5), CGPoint(x: 101, y: 90)]
        let sizes = places.map { _ in CGSize(width: 60, height: 16) }, all = CGRect(x: 0, y: 0, width: 600, height: 400)
        let labels = SkyChartLayout.labels(places, sizes: sizes, in: all), shown = labels.compactMap { $0 }
        XCTAssertGreaterThan(shown.count, 3)
        for (i, a) in shown.enumerated() {
            XCTAssertTrue(all.contains(a))
            for b in shown[(i + 1)...] { XCTAssertFalse(a.intersects(b)) }
        }
        for (i, label) in labels.enumerated() {
            guard let label else { continue }
            for (k, place) in places.enumerated() where k != i { XCTAssertFalse(label.contains(place)) }
        }
        // At the right edge the name goes to the left.
        XCTAssertLessThan(try XCTUnwrap(labels[3]).maxX, 590)
        XCTAssertEqual(SkyChartLayout.labels([], sizes: [], in: all).count, 0)
    }

    func testTheMapIsAwayWhileThePhotoIsSomewhereElse() {
        func isAway(_ tool: EditorToolMode = .adjust, _ mode: EditorSession.CompareMode = .single, _ original: Bool = false) -> Bool {
            SkyMapLayer.isAway(toolMode: tool, compareMode: mode, isShowingOriginal: original)
        }
        XCTAssertFalse(isAway())
        // The editor cannot switch the parts on again.
        XCTAssertEqual(SkyChartParts(names: false, figures: false, milkyWay: false).orAll, SkyChartParts())
        XCTAssertEqual(SkyChartParts(names: false, figures: true, milkyWay: false).orAll, SkyChartParts(names: false, figures: true, milkyWay: false))
        XCTAssertFalse(isAway(.brush))
        XCTAssertTrue(isAway(.crop))
        XCTAssertTrue(isAway(.adjust, .sideBySide))
        XCTAssertTrue(isAway(.adjust, .verticalWipe))
        XCTAssertTrue(isAway(.adjust, .single, true))
    }

    func testTimesAndZonesAreWrittenAsPeopleReadThem() throws {
        XCTAssertEqual(SkyText.offset(28800), "UTC+8")
        XCTAssertEqual(SkyText.offset(-12600), "UTC−3:30")
        XCTAssertEqual(SkyText.offset(0), "UTC+0")
        let summer = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-01T12:00:00Z")), winter = summer.addingTimeInterval(-180 * 86400)
        XCTAssertTrue(SkyText.zone(.zone("Europe/Madrid"), at: summer).hasSuffix("(UTC+2)"))
        XCTAssertTrue(SkyText.zone(.zone("Europe/Madrid"), at: winter).hasSuffix("(UTC+1)"))
        XCTAssertFalse(SkyText.zone(.zone("GMT"), at: winter).isEmpty, "A zone without a city of its own")
        XCTAssertTrue(SkyText.zone(.written(-10800), at: winter).contains("UTC−3"))
        XCTAssertEqual(SkyText.cities.count, SkyPlace.all.count)
    }

    #if os(macOS)
    @MainActor
    func testTheMessagesOfTheWindow() {
        for center in [SkyColorSession.MilkyWayCenter.neverHere, .notNow, .up(degrees: 34)] { XCTAssertFalse(SkyColorWindow.text(center).isEmpty) }
        XCTAssertTrue(SkyColorWindow.text(.up(degrees: 34)).contains("34"))
        for problem in [SkyColorSession.Problem.trails, .alreadyClean, .notAStack] { XCTAssertFalse(SkyText.problem(problem).isEmpty) }
        // The file goes beside the stack, so the window has no other folder to offer.
        for problem in [StarStackError.folderUnavailable(path: "/a/Night"), .folderNotWritable(path: "/a/Night")] {
            XCTAssertTrue(SkyText.problem(problem).contains("Night"))
            XCTAssertNotEqual(SkyText.problem(problem), StarStackText.problem(problem))
        }
    }
    #endif
}
