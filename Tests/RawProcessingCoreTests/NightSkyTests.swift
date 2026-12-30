import CoreImage
import XCTest
import simd
@testable import LumaHarborStackTrial
@testable import RawProcessingCore

/// The table of the stars, and what is worked out from it, from a time and from
/// a place on Earth.
final class NightSkyTests: XCTestCase {
    private func star(_ constellation: String, _ letter: String) throws -> StarCatalog.Star {
        try XCTUnwrap(StarCatalog.shared.stars.first { $0.constellation == constellation && $0.letter.hasPrefix(letter) }, "\(letter) \(constellation)")
    }

    private func date(_ text: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: text)) }

    private func angle(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { acos(max(-1, min(1, simd_dot(a, b)))) * 180 / .pi }

    // MARK: - The table

    func testTheTableHasTheStarsThatTheEyeCanSee() throws {
        let stars = StarCatalog.shared.stars
        XCTAssertGreaterThan(stars.count, 8000)
        XCTAssertLessThan(stars.count, 10500)
        XCTAssertEqual(Set(stars.map(\.constellation)).subtracting([""]).count, 88)
        XCTAssertEqual(stars.first?.constellation, "CMa")
        XCTAssertGreaterThan(Double(stars.filter { $0.color != nil }.count), 0.9 * Double(stars.count))
        XCTAssertTrue(stars.allSatisfy { abs(simd_length($0.direction) - 1) < 1e-9 && $0.magnitude <= 6.6 && $0.magnitude > -2 })
        XCTAssertTrue(stars.allSatisfy { $0.color.map { (-0.6...6).contains($0) } ?? true })
        // Known from any textbook: place, brightness and colour.
        for (constellation, letter, ascension, declination, magnitude, color) in [
            ("Lyr", "α", 279.23, 38.78, 0.03, 0.0), ("Ori", "α", 88.79, 7.41, 0.5, 1.85), ("Ori", "β", 78.63, -8.2, 0.13, -0.03),
            ("Boo", "α", 213.92, 19.18, -0.05, 1.23), ("Cru", "α", 186.65, -63.1, 0.8, -0.24), ("UMi", "α", 37.95, 89.26, 2.0, 0.6)
        ] {
            let star = try star(constellation, letter)
            XCTAssertLessThan(angle(star.direction, StarCatalog.direction(ascension: ascension, declination: declination)), 0.05, "\(letter) \(constellation)")
            XCTAssertEqual(star.magnitude, magnitude, accuracy: 0.65, "\(letter) \(constellation)")
            XCTAssertEqual(try XCTUnwrap(star.color), color, accuracy: 0.12, "\(letter) \(constellation)")
        }
    }

    /// Two entries for one star would count it twice.
    func testNoStarIsThereTwice() {
        let stars = StarCatalog.shared.stars.sorted { $0.direction.z < $1.direction.z }
        var pairs: [String] = []
        for (i, star) in stars.enumerated() {
            for other in stars[(i + 1)...] {
                if other.direction.z - star.direction.z > 1e-5 { break }
                if simd_distance(star.direction, other.direction) < 5e-6, abs(star.magnitude - other.magnitude) < 0.02 {
                    pairs.append("\(star.constellation) \(star.letter) \(star.magnitude)")
                }
            }
        }
        XCTAssertLessThan(pairs.count, 4, pairs.joined(separator: ", "))
    }

    func testADamagedTableLeavesOutOnlyTheBadLines() {
        let catalog = StarCatalog(table: "# notes\n10,20,1.5,0.6,Ari,α\n\nx,20,1,0.6,Ari,β\n10,20\n30,-40,0.5,,Eri,\nnan,1,1,1,Ari,γ\n1,2,nan,1,Ari,δ\n1,inf,2,1,Ari,ε\n")
        XCTAssertEqual(catalog.stars.map(\.magnitude), [0.5, 1.5])
        XCTAssertNil(catalog.stars[0].color)
        XCTAssertEqual(catalog.stars[1].letter, "α")
        XCTAssertNil(StarCatalog(table: "10,20,1.5,nan,Ari,α\n").stars[0].color)
    }

    func testANumberStandsForOnlyOneStar() {
        let catalog = StarCatalog(table: "10,20,1,0,Vul,1\n20,20,2,0,Vul,α\n30,20,3,0,Vul,ε2\n")
        let read = SkyFigures.read("Vul,α 13\nVul,ε1 α\nLyr,Vul.α Vul.13\n", catalog: catalog)
        XCTAssertEqual(read.missing, ["Vul.13", "Vul.13"], "Not the star with the number 1")
        XCTAssertEqual(read.lines, [[catalog.stars[2].direction, catalog.stars[1].direction]])
    }

    func testEveryLineOfTheConstellationsHasItsStars() {
        let read = SkyFigures.read(NightSkyResources.text("figures") ?? "", catalog: .shared)
        XCTAssertEqual(read.missing, [])
        XCTAssertGreaterThan(read.lines.count, 150)
        // A wrong letter would draw a line across half of the sky.
        for line in read.lines { for (a, b) in zip(line, line.dropFirst()) { XCTAssertLessThan(angle(a, b), 36) } }
    }

    func testEveryLanguageHasAllNames() throws {
        let english = SkyNames(language: "en"), vega = try star("Lyr", "α"), other = try star("Cyg", "γ")
        XCTAssertEqual(english.name(of: vega), "Vega")
        XCTAssertGreaterThan(english.nebulae.count, 15)
        for (language, name, letter) in [
            ("zh-Hant", "織女星", "天鵝座 γ"), ("zh-Hans", "织女星", "天鹅座 γ"), ("ja", "ベガ", "はくちょう座 γ"), ("ko", "베가", "백조자리 γ"),
            ("de", "Wega", "γ Cyg"), ("es", "Vega", "γ Cyg"), ("fr", "Véga", "γ Cyg")
        ] {
            let names = SkyNames(language: language)
            XCTAssertEqual(names.name(of: vega), name, language)
            XCTAssertEqual(names.name(of: other), letter, language)
            XCTAssertEqual(names.nebulae.count, english.nebulae.count, language)
        }
        // A star without a letter has no name, and neighbours have a small number.
        XCTAssertNil(english.name(of: .init(direction: SIMD3(0, 0, 1), magnitude: 5, color: nil, constellation: "Cyg", letter: "61")))
        XCTAssertEqual(english.name(of: .init(direction: SIMD3(0, 0, 1), magnitude: 5, color: nil, constellation: "Cap", letter: "α2")), "α² Cap")
        // Each name in the list has to belong to a star of the table.
        for line in (NightSkyResources.text("names") ?? "").split(separator: "\n") where !line.hasPrefix("#") && !line.hasPrefix("key") {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false), key = parts[0].split(separator: " ")
            XCTAssertEqual(parts.count, 9, String(line))
            if key.count == 2, Double(key[0]) == nil {
                XCTAssertTrue(StarCatalog.shared.stars.contains { $0.constellation == key[0] && $0.letter == key[1] }, String(line))
            }
        }
    }

    // MARK: - Time and place

    func testTheZenithFollowsTheClock() throws {
        // Greenwich, noon of the first day of 2000: a value of the almanac.
        let noon = SkyClock(date: try date("2000-01-01T12:00:00Z"), latitude: 0, longitude: 0)
        XCTAssertLessThan(angle(noon.zenith, StarCatalog.direction(ascension: 280.461, declination: 0)), 0.01)
        // One turn against the stars takes four minutes less than a day.
        let later = SkyClock(date: try date("2000-01-02T11:56:04Z"), latitude: 0, longitude: 0)
        XCTAssertLessThan(angle(noon.zenith, later.zenith), 0.01)
        // The North Star is as high as the place is north, all night long.
        let north = try star("UMi", "α").direction
        for hour in 0..<24 {
            let clock = SkyClock(date: try date("2026-03-01T00:00:00Z").addingTimeInterval(Double(hour) * 3600), latitude: 25, longitude: 121.5)
            XCTAssertEqual(clock.height(of: north), 25, accuracy: 0.8)
        }
        // The axis of the Earth moves towards the North Star during this century.
        func away(_ year: Int) throws -> Double { angle(SkyClock(date: try date("\(year)-01-01T00:00:00Z"), latitude: 90, longitude: 0).zenith, north) }
        XCTAssertEqual(try away(2000), 0.74, accuracy: 0.02)
        XCTAssertEqual(try away(2050), 0.54, accuracy: 0.02)
    }

    func testTheMiddleOfTheMilkyWayIsOnlySeenFromTheSouthHalf() throws {
        let sagittarius = StarCatalog.direction(ascension: 266.405, declination: -28.936)
        XCTAssertLessThan(angle(MilkyWay.center, sagittarius), 0.01)
        XCTAssertLessThan(angle(MilkyWay.direction(longitude: 0, latitude: 90), StarCatalog.direction(ascension: 192.859, declination: 27.128)), 0.01)
        let summer = try date("2026-07-15T14:30:00Z")
        XCTAssertEqual(SkyClock(date: summer, latitude: 25, longitude: 121.5).highestCenterOfMilkyWay, 36.1, accuracy: 0.1)
        XCTAssertEqual(SkyClock(date: summer, latitude: 25, longitude: 121.5).height(of: MilkyWay.center), 36, accuracy: 1.5)
        XCTAssertLessThan(SkyClock(date: summer, latitude: 70, longitude: 20).highestCenterOfMilkyWay, 0)
        XCTAssertEqual(SkyClock(date: summer, latitude: -29, longitude: 20).highestCenterOfMilkyWay, 90, accuracy: 0.1)
    }

    func testTheSlopeOfTheHorizonShowsAWrongTimeZone() throws {
        let moment = try date("2026-01-15T14:00:00Z"), clock = SkyClock(date: moment, latitude: 40, longitude: 10)
        // A level camera that looks to the south, a little up.
        let up = clock.zenith, north = simd_normalize(SIMD3(0, 0, 1) - up * up.z), east = simd_cross(north, up)
        func view(tilt: Double, pitch: Double) -> SkyView {
            let ahead = -north * cos(pitch) + up * sin(pitch), right = simd_normalize(simd_cross(ahead, up)), down = simd_cross(ahead, right)
            XCTAssertLessThan(simd_dot(right, east), -0.99)
            let level = simd_double3x3(rows: [right, down, ahead])
            return SkyView(width: 600, height: 400, turn: simd_double3x3(simd_quatd(angle: tilt * .pi / 180, axis: SIMD3(0, 0, 1))) * level, focal: 333)
        }
        XCTAssertEqual(try XCTUnwrap(clock.slope(of: view(tilt: 0, pitch: 0.4))), 0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(clock.slope(of: view(tilt: 7, pitch: 0.4))), 7, accuracy: 0.01)
        XCTAssertEqual(clock.height(of: view(tilt: 7, pitch: 0.4).middle), 0.4 * 180 / .pi, accuracy: 0.01)
        XCTAssertNil(clock.slope(of: view(tilt: 0, pitch: 1.4)))
        // Four hours off: the same stars would stand askew.
        let wrong = SkyClock(date: moment.addingTimeInterval(4 * 3600), latitude: 40, longitude: 10)
        XCTAssertGreaterThan(abs(wrong.slope(of: view(tilt: 0, pitch: 0.4)) ?? 90), 12)
    }

    func testAClockThatIsSetBackShowsATimeTwice() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York")), taipei = try XCTUnwrap(TimeZone(identifier: "Asia/Taipei"))
        func time(_ text: String) throws -> CameraTime { CameraTime(try date(text + "Z"), readIn: TimeZone(secondsFromGMT: 0)!) }
        XCTAssertEqual(try time("2026-11-01T01:30:00").moments(in: newYork), [try date("2026-11-01T05:30:00Z"), try date("2026-11-01T06:30:00Z")])
        XCTAssertEqual(try time("2026-03-08T02:30:00").moments(in: newYork), [])
        XCTAssertEqual(try time("2026-07-01T02:30:00").moments(in: newYork), [try date("2026-07-01T06:30:00Z")])
        XCTAssertEqual(try time("2026-11-01T01:30:00").moments(in: taipei), [try date("2026-10-31T17:30:00Z")])
        XCTAssertEqual(try time("2026-11-01T01:30:00").date, try date("2026-11-01T01:30:00Z"))
    }

    /// The clocks where the computer is may have left out the hour of the photo.
    func testTheTimeIsReadAsTheCameraWroteIt() throws {
        let taipei = try XCTUnwrap(TimeZone(identifier: "Asia/Taipei")), written = "2026:03:08 02:30:00"
        XCTAssertEqual(CameraTime(written)?.moments(in: taipei), [try date("2026-03-07T18:30:00Z")])
        let notes = SkyNotes([kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: written]])
        XCTAssertEqual(notes.time, CameraTime(written))
        XCTAssertEqual(notes.time?.text, written)
        for empty in ["", "0000:00:00 00:00:00"] {
            let notes = SkyNotes([
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFDateTime: written],
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: empty]
            ])
            XCTAssertEqual(notes.time, CameraTime(written))
        }
        for text in ["", "2026:13:08 02:30:00", "2026:02:30 02:30:00", "0000:00:00 00:00:00", "2026:03:08", "2026:03:08 25:00:00"] { XCTAssertNil(CameraTime(text), text) }
    }

    func testCitiesHaveNamesInEveryLanguage() throws {
        XCTAssertGreaterThan(SkyPlace.all.count, 400)
        XCTAssertTrue(SkyPlace.all.allSatisfy { $0.timeZone != nil && abs($0.latitude) <= 90 && abs($0.longitude) <= 180 })
        let taipei = try XCTUnwrap(SkyPlace.nearest(latitude: 24.1, longitude: 121))
        XCTAssertEqual(taipei.id, "Asia/Taipei")
        XCTAssertTrue(taipei.name(in: Locale(identifier: "zh-Hant")).hasPrefix("台北"), taipei.name(in: Locale(identifier: "zh-Hant")))
        XCTAssertTrue(taipei.name(in: Locale(identifier: "ja")).hasPrefix("台北"))
        XCTAssertTrue(taipei.name(in: Locale(identifier: "en")).hasPrefix("Taipei"))
        // Across the line where the date changes.
        XCTAssertEqual(SkyPlace.nearest(latitude: -17.5, longitude: -179.9)?.id, "Pacific/Fiji")
    }

    // MARK: - The view

    func testAPlaceAndItsDirectionBelongTogether() {
        let turn = simd_double3x3(simd_quatd(angle: 1.1, axis: simd_normalize(SIMD3(1, 2, -0.5))))
        let view = SkyView(width: 7008, height: 4672, turn: turn, focal: 3900, second: -0.04, fourth: 0.003)
        for place in [SIMD2(10.0, 20), SIMD2(3503.5, 2335.5), SIMD2(7000, 4600), SIMD2(6900, 15)] {
            XCTAssertLessThan(simd_distance(view.place(of: view.direction(at: place)) ?? .zero, place), 0.01)
        }
        XCTAssertNil(view.place(of: -view.middle))
        // Far beside the picture the terms of the lens would bend the sky back
        // over it.
        for bend in [SIMD2(-0.11, -0.01), SIMD2(-0.11, 0.004), SIMD2(0, -0.06), SIMD2(0.05, 0.02)] {
            let bent = SkyView(width: 7008, height: 4672, turn: turn, focal: 3900, second: bend.x, fourth: bend.y)
            var last = 0.0
            for degrees in stride(from: 1.0, to: 89, by: 1) {
                let a = degrees * .pi / 180, direction = turn.transpose * SIMD3(sin(a), 0, cos(a))
                guard let place = bent.place(of: direction) else { continue }
                XCTAssertGreaterThan(place.x, last, "\(bend) \(degrees)")
                last = place.x
            }
            XCTAssertGreaterThan(last, 7008, "\(bend)")
        }
        let small = view.scaled(toWidth: 1600, height: 1067), direction = view.direction(at: SIMD2(6000, 900))
        XCTAssertLessThan(simd_distance(small.place(of: direction) ?? .zero, SIMD2(6000, 900) * 1600 / 7008), 0.5)
    }

    func testTheChartStaysInsideThePhoto() throws {
        // Orion, upright.
        let ahead = StarCatalog.direction(ascension: 84, declination: 0), north = SIMD3(0.0, 0, 1), right = simd_normalize(simd_cross(ahead, north))
        let view = SkyView(width: 3000, height: 2000, turn: simd_double3x3(rows: [right, simd_cross(ahead, right), ahead]), focal: 2500)
        let chart = SkyChart(view, names: SkyNames(language: "en"))
        XCTAssertTrue(chart.marks.contains { $0.name == "Betelgeuse" })
        XCTAssertTrue(chart.marks.contains { $0.name == "Orion Nebula" })
        let betelgeuse = try XCTUnwrap(chart.marks.first { $0.name == "Betelgeuse" }).place, rigel = try XCTUnwrap(chart.marks.first { $0.name == "Rigel" }).place
        // East is on the left when north is up.
        XCTAssertLessThan(betelgeuse.x, rigel.x)
        XCTAssertLessThan(betelgeuse.y, rigel.y)
        XCTAssertTrue(chart.marks.allSatisfy { all($0.place .>= 0) && all($0.place .<= 1) })
        XCTAssertFalse(chart.figures.isEmpty)
        XCTAssertTrue(chart.figures.joined().allSatisfy { all($0 .>= -0.5) && all($0 .<= 1.5) })
        XCTAssertFalse(chart.milkyWay.isEmpty)
        XCTAssertEqual(chart, SkyChart(view, names: SkyNames(language: "en")))
    }

    /// The map has to follow the distortion slider, or the circles would miss
    /// their stars.
    func testTheMapFollowsTheDistortionSlider() throws {
        XCTAssertNil(LensShift(.neutral, width: 600, height: 400))
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        for amount in [-100.0, -40, 40, 100] {
            var lens = LensCorrectionAdjustments.neutral
            lens.mode = .manual
            lens.distortionAmount = amount
            let (w, h) = (900, 600), shift = try XCTUnwrap(LensShift(lens, width: Double(w), height: Double(h)))
            for place in [SIMD2(0.42, 0.55), SIMD2(0.2, 0.3), SIMD2(0.75, 0.82), SIMD2(0.13, 0.5)] {
                // A white spot on black, in the coordinates of Core Image.
                let center = CIVector(x: place.x * Double(w), y: (1 - place.y) * Double(h))
                let spot = try XCTUnwrap(CIFilter(name: "CIGaussianGradient", parameters: ["inputCenter": center, "inputRadius": 9]))
                    .outputImage!.composited(over: CIImage(color: .black)).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
                var values = [Float](repeating: 0, count: 4 * w * h)
                context.render(
                    AdjustmentPipeline.applyLensDistortion(lens, to: spot), toBitmap: &values, rowBytes: 16 * w,
                    bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: nil
                )
                var sum = SIMD2<Double>.zero, weight = 0.0
                for y in 0..<h {
                    for x in 0..<w where values[4 * (y * w + x)] > 0.5 {
                        sum += SIMD2(Double(x) + 0.5, Double(y) + 0.5) * Double(values[4 * (y * w + x)])
                        weight += Double(values[4 * (y * w + x)])
                    }
                }
                let seen = sum / weight, expected = shift(place) * SIMD2(Double(w), Double(h))
                XCTAssertGreaterThan(weight, 0, "\(amount) \(place)")
                XCTAssertLessThan(simd_distance(seen, expected), 2, "\(amount) \(place)")
            }
        }
        // The lines of the constellations go on beyond the edge.
        for amount in stride(from: -100.0, through: 100, by: 10) where amount != 0 {
            for (w, h) in [(900.0, 600.0), (600, 900), (640, 637), (2000, 300)] {
                var lens = LensCorrectionAdjustments.neutral
                (lens.mode, lens.distortionAmount) = (.manual, amount)
                let shift = try XCTUnwrap(LensShift(lens, width: w, height: h))
                var last = 0.0
                for part in stride(from: 0.02, through: 2, by: 0.02) {
                    let away = simd_length(shift(SIMD2(0.5 + part / 2, 0.5 + part / 2)) - 0.5) / 0.5.squareRoot()
                    XCTAssertGreaterThan(away, last, "\(amount) \(w) \(part)")
                    last = away
                }
                XCTAssertLessThan(last, 8, "\(amount) \(w)")
            }
        }
    }

    // MARK: - What the camera wrote down

    func testTheStackKeepsTimeZoneAndPlaceOfThePhoto() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SkyNotes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let taken = Date(timeIntervalSince1970: 1_800_000_000)
        let metadata = RawMetadata(pixelWidth: 256, pixelHeight: 128, captureDate: taken, cameraModel: "Test", focalLengthMillimeters: 13.5)
        var notes = SkyNotes()
        (notes.fullFrameFocalLength, notes.offset, notes.place) = (20, -12600, SIMD2(-33.8568, 151.2153))
        func written(_ notes: SkyNotes, _ name: String) throws -> URL {
            let url = folder.appendingPathComponent(name)
            let image = StackImage(width: 256, height: 128)
            try LinearDNG.write(
                image, origin: LinearDNG.Origin(metadata: metadata, white: SIMD2(0.35, 0.36), baselineExposure: 0, notes: notes), frameCount: 3, kind: .stars, to: url
            )
            return url
        }
        let url = try written(notes, "a.dng"), read = SkyNotes(url)
        XCTAssertEqual(read.focalLength ?? 0, 13.5, accuracy: 0.01)
        XCTAssertEqual(read.fullFrameFocalLength, 20)
        XCTAssertEqual(read.offset, -12600)
        XCTAssertEqual(read.time, CameraTime(taken))
        let place = try XCTUnwrap(read.place)
        XCTAssertLessThan(simd_distance(place, SIMD2(-33.8568, 151.2153)), 1e-4)
        // The clean file is made from the head of the stack.
        let clean = folder.appendingPathComponent("b.dng")
        let layout = try StackedFile(url).layout
        var data = layout.header(as: .clean)
        data.append(Data(count: 256 * 128 * 6))
        try data.write(to: clean)
        XCTAssertEqual(SkyNotes(clean), read)
        XCTAssertEqual(StackKind(clean), .clean)
        XCTAssertEqual(StackKind(url), .stars)
        // Without any of it nothing is made up.
        let bare = SkyNotes(try written(SkyNotes(), "c.dng"))
        XCTAssertNil(bare.place)
        XCTAssertNil(bare.offset)
        XCTAssertNil(bare.fullFrameFocalLength)
        XCTAssertNil(SkyNotes(folder.appendingPathComponent("nothing.dng")).time)
        // The stack has the time that the camera wrote, also when the clocks
        // here have no such hour.
        for hour in ["2026:03:08 02:30:00", "2026:03:29 01:30:00", "2026:03:29 02:30:00"] {
            var odd = SkyNotes()
            odd.time = CameraTime(hour)
            XCTAssertEqual(SkyNotes(try written(odd, "e.dng")).time?.text, hour)
        }
        // Numbers that no camera writes are left out.
        for number in [Double.nan, .infinity, -5, 0, 1e9] {
            var odd = SkyNotes()
            (odd.fullFrameFocalLength, odd.offset) = (number, .min)
            let read = SkyNotes(try written(odd, "d.dng"))
            XCTAssertNil(read.fullFrameFocalLength, "\(number)")
            XCTAssertNil(read.offset)
        }
    }

    /// Some cameras write their numbers the other way round.
    func testTheTimeZoneOfARawPhotoIsReadFromTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SkyNotes-\(UUID().uuidString).tif")
        defer { try? FileManager.default.removeItem(at: url) }
        func entry(_ tag: [UInt8], _ type: UInt8, _ count: UInt8, _ value: UInt8) -> [UInt8] { tag + [0, type, 0, 0, 0, count, 0, 0, 0, value] }
        let main = [0, 1] + entry([0x87, 0x69], 4, 1, 26) + [0, 0, 0, 0], exif = [0, 1] + entry([0x90, 0x11], 2, 7, 44) + [0, 0, 0, 0]
        let bytes = [0x4D, 0x4D, 0, 42, 0, 0, 0, 8] + main + exif + Array("+05:30".utf8) + [0]
        // Nothing else is in the file, so the system finds no picture in it.
        for length in [bytes.count, 50, 30, 12, 8, 3, 0] {
            try Data(bytes.prefix(length)).write(to: url)
            XCTAssertEqual(SkyNotes.writtenOffset(url), length == bytes.count ? 19800 : nil, "\(length)")
        }
    }

    func testOnlyRealOffsetsAreRead() {
        XCTAssertEqual(SkyNotes.seconds("+08:00"), 28800)
        XCTAssertEqual(SkyNotes.seconds("-03:30"), -12600)
        for text in ["", "+25:00", "08:00", "+8", "+08:75", "   :  "] { XCTAssertNil(SkyNotes.seconds(text), text) }
        XCTAssertEqual(SkyNotes.text(-12600), "-03:30")
    }

    func testTheFocalLengthIsTriedForEverySensor() {
        XCTAssertEqual(NightSkyPhoto.focals(20, nil, width: 7008, height: 4672).first ?? 0, 3893, accuracy: 1)
        XCTAssertEqual(NightSkyPhoto.focals(20, nil, width: 7008, height: 4672).count, NightSkyPhoto.sensors.count)
        XCTAssertEqual(NightSkyPhoto.focals(13.3, 20, width: 6000, height: 4000), NightSkyPhoto.focals(nil, 20, width: 6000, height: 4000))
        XCTAssertEqual(NightSkyPhoto.focals(nil, nil, width: 6000, height: 4000), [])
        XCTAssertEqual(NightSkyPhoto.focals(0, 0, width: 6000, height: 4000), [])
    }
}
