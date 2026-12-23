import CoreGraphics
import CoreImage
import Foundation
import Vision

typealias SceneLabelReader = (CGImage) throws -> SceneLabels

/// Finds what was tapped. Every position is a share of the photo from the top left.
struct FirstEditSubjectFinder {
    let image: CGImage
    let readLabels: SceneLabelReader
    var checkCancellation: () throws -> Void = { try Task.checkCancellation() }

    private var aspect: Double { Double(image.width) / Double(image.height) }

    private func cropped(to box: FirstEditBox) throws -> CGImage {
        let width = Double(image.width), height = Double(image.height)
        let rect = CGRect(x: box.minX * width, y: box.minY * height, width: box.width * width, height: box.height * height)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let part = image.cropping(to: rect) else { throw FirstEditError.unavailable }
        return part
    }

    /// A square view around a point, moved inward at the frame edges.
    private func view(x: Double, y: Double, zoom: Double) -> FirstEditBox {
        guard zoom < 1 else { return .full }
        let side = zoom * Double(min(image.width, image.height))
        let width = min(1, side / Double(image.width)), height = min(1, side / Double(image.height))
        let left = min(max(0, x - width / 2), 1 - width), top = min(max(0, y - height / 2), 1 - height)
        return FirstEditBox(minX: left, minY: top, maxX: left + width, maxY: top + height)
    }

    // MARK: - People and vehicles

    /// Looks in six close views so small people count, then joins the pieces
    /// of one large thing with a view of the whole photo.
    func things() throws -> [FirstEditThing] {
        let portrait = image.height > image.width
        let columns = portrait ? 2 : 3, rows = portrait ? 3 : 2
        let width = 1.25 / Double(columns), height = 1.25 / Double(rows)
        var found: [FirstEditThing] = []
        for column in 0..<columns {
            for row in 0..<rows {
                let left = min(Double(column) / Double(columns), 1 - width)
                let top = min(Double(row) / Double(rows), 1 - height)
                let view = FirstEditBox(minX: left, minY: top, maxX: left + width, maxY: top + height)
                for thing in try things(in: view) {
                    if let index = found.firstIndex(where: {
                        $0.isPerson == thing.isPerson
                            && $0.box.overlap(thing.box) > 0.3 * min($0.box.area, thing.box.area)
                    }) {
                        found[index].box = found[index].box.union(thing.box)
                    } else {
                        found.append(thing)
                    }
                }
            }
        }
        for thing in try things(in: .full) {
            let parts = found.indices.filter {
                found[$0].isPerson == thing.isPerson && found[$0].box.overlap(thing.box) > 0.3 * found[$0].box.area
            }
            if parts.isEmpty {
                found.append(thing)
            } else if parts.reduce(0, { $0 + found[$1].box.overlap(thing.box) }) > 0.5 * thing.box.area {
                let joined = parts.reduce(thing.box) { $0.union(found[$1].box) }
                for index in parts.reversed() { found.remove(at: index) }
                found.append(FirstEditThing(isPerson: thing.isPerson, box: joined))
            }
        }
        return found
    }

    private func things(in view: FirstEditBox) throws -> [FirstEditThing] {
        let labels = try readLabels(cropped(to: view))
        var found: [FirstEditThing] = []
        FirstEditRegions.forEach(in: labels.values, width: labels.size, height: labels.size, where: {
            $0 == SceneLabels.person || SceneLabels.vehicles.contains($0)
        }) { label, cells in
            guard cells.count >= 25 else { return }
            let region = FirstEditRegions.outline(cells, width: labels.size, height: labels.size, view: view)
            found.append(FirstEditThing(isPerson: label == SceneLabels.person, box: region.box))
        }
        return found
    }

    /// Every head with its hair or hat. Without a detector there are none.
    func heads() -> [FirstEditBox] {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).map { face in
            let box = face.boundingBox
            return FirstEditBox(minX: box.minX, minY: 1 - box.maxY, maxX: box.maxX, maxY: 1 - box.minY)
                .grown(left: 0.25, right: 0.25, top: 0.55, bottom: 0.12)
        }.filter { $0.area > 0.0006 }
    }

    // MARK: - The tapped subject

    /// Order: the person under the tap, a clear object, something standing
    /// against the sky, a person close by, else the tapped place itself.
    func subject(
        x: Double, y: Double, things: [FirstEditThing], heads: [FirstEditBox] = []
    ) throws -> FirstEditSubject {
        // People who fill the photo cannot be framed as a whole.
        let people = things.filter { $0.isPerson && $0.box.area < 0.6 }.map(\.box)
        let near = people.filter { $0.distance(toX: x, y: y) < 0.015 }
            .min { $0.distance(toX: x, y: y) < $1.distance(toX: x, y: y) }
        let skyline = try skylineSubject(x: x, y: y)
        func isCrowd(_ box: FirstEditBox) -> Bool { box.width * aspect > 4 * box.height }

        if let near {
            // A long row of people behind the tapped thing is not the subject.
            if let skyline, isCrowd(near), skyline.box.contains(x, y) { return skyline }
            let hidesSkyline = skyline.map {
                !isCrowd(near) && $0.box.overlap(near) > 0.3 * min(near.area, $0.box.area)
            } ?? false
            if near.contains(x, y) || hidesSkyline { return person(near, people, heads) }
        }
        if near == nil, let close = closeUp(x: x, y: y, things: things, heads: heads) { return close }
        if let object = try clearObject(x: x, y: y) { return object }
        if let skyline { return skyline }
        if let near { return person(near, people, heads) }
        return FirstEditSubject(
            box: FirstEditBox(
                minX: max(0, x - 0.13), minY: max(0, y - 0.13 * aspect),
                maxX: min(1, x + 0.13), maxY: min(1, y + 0.13 * aspect)
            ),
            centerX: x, centerY: y, kind: .place
        )
    }

    /// People standing together belong together.
    private func person(_ box: FirstEditBox, _ people: [FirstEditBox], _ heads: [FirstEditBox]) -> FirstEditSubject {
        let group = people.filter { hypot($0.midX - box.midX, $0.midY - box.midY) < 0.07 }
        let whole = group.reduce(box) { $0.union($1) }
        guard whole.touchesFrame else { return FirstEditSubject(box: whole, kind: .person) }
        let own = heads.filter { $0.overlap(whole) > 0.5 * $0.area }
        // Without a face, the top of the body stands for the head.
        let top = FirstEditBox(
            minX: whole.minX, minY: whole.minY, maxX: whole.maxX,
            maxY: whole.minY + min(0.3 * whole.height, 0.7 * whole.width * aspect)
        )
        return FirstEditSubject(box: whole, kind: .person, head: own.dropFirst().reduce(own.first ?? top) { $0.union($1) })
    }

    /// People who fill the photo are framed by their heads. Heads side by side
    /// stay together.
    private func closeUp(
        x: Double, y: Double, things: [FirstEditThing], heads: [FirstEditBox]
    ) -> FirstEditSubject? {
        // A face in the background does not belong to the person in front.
        let large = things.filter { $0.isPerson && $0.box.area >= 0.6 && $0.box.contains(x, y) }.map(\.box)
        let heads = heads.filter { head in large.contains { $0.overlap(head) > 0.5 * head.area } }
        guard let tapped = heads.min(by: { $0.distance(toX: x, y: y) < $1.distance(toX: x, y: y) }) else { return nil }
        let together = heads.filter {
            abs($0.midX - tapped.midX) < 1.3 * max($0.width, tapped.width)
                && abs($0.midY - tapped.midY) < 1.3 * max($0.height, tapped.height)
        }.reduce(tapped) { $0.union($1) }
        return FirstEditSubject(box: together, kind: .person, head: together)
    }

    /// A clear object keeps the same outline in at least two different views.
    private func clearObject(x: Double, y: Double) throws -> FirstEditSubject? {
        var outlines: [FirstEditRegions.Outline] = []
        for zoom in [1.0, 0.65, 0.4, 0.22] {
            try checkCancellation()
            outlines += try foregroundOutlines(x: x, y: y, view: view(x: x, y: y, zoom: zoom))
        }
        let clear = outlines.filter { $0.touchedEdges == 0 && $0.box.area > 0.0004 && $0.box.area < 0.45 }
        guard let match = clear.first(where: { outline in
            clear.filter { $0.box.similarity(outline.box) > 0.7 }.count >= 2
        }) else { return nil }
        return FirstEditSubject(box: match.box, centerX: match.centerX, centerY: match.centerY, kind: .object)
    }

    private func foregroundOutlines(x: Double, y: Double, view: FirstEditBox) throws -> [FirstEditRegions.Outline] {
        let part = try cropped(to: view)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: part)
        // No foreground is a normal answer; the next rule takes over.
        try? handler.perform([request])
        guard let observation = request.results?.first else { return [] }
        let width = 256, height = max(1, 256 * part.height / part.width)
        return observation.allInstances.compactMap { instance in
            guard let buffer = try? observation.generateScaledMaskForImage(
                forInstances: IndexSet(integer: instance), from: handler
            ) else { return nil }
            let mask = CIImage(cvPixelBuffer: buffer)
            let scaled = mask.transformed(by: CGAffineTransform(
                scaleX: CGFloat(width) / mask.extent.width, y: CGFloat(height) / mask.extent.height
            ))
            var values = [Float](repeating: 0, count: width * height)
            values.withUnsafeMutableBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                FirstEditPixels.context.render(
                    scaled, toBitmap: base, rowBytes: width * 4,
                    bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .Rf, colorSpace: nil
                )
            }
            guard let cells = FirstEditRegions.region(
                in: values.map { $0 > 0.5 }, width: width, height: height,
                nearX: Int((x - view.minX) / view.width * Double(width)),
                y: Int((y - view.minY) / view.height * Double(height)), reach: 5
            ), cells.count > 30 else { return nil }
            return FirstEditRegions.outline(cells, width: width, height: height, view: view)
        }
    }

    /// A narrow part of the skyline that sticks up above the ground next to it.
    func skylineSubject(x: Double, y: Double) throws -> FirstEditSubject? {
        let side = 300
        for zoom in [0.3, 0.5] {
            try checkCancellation()
            let view = view(x: x, y: y, zoom: zoom)
            let labels = try readLabels(cropped(to: view))
            // There has to be sky above it.
            let upper = labels.values.count / 5
            guard labels.values[0..<upper].filter({ $0 == SceneLabels.sky }).count >= upper / 2 else { continue }
            let gray = try grayscale(view, side: side)
            let skyLevel = gray[0..<side * side / 5].sorted()[side * side / 10]
            guard skyLevel >= 0.1 else { continue }
            let dark = skyLevel * 0.8
            let top: [Double] = (0..<side).map { column in
                for row in 0..<side - 3 where gray[row * side + column] < dark
                    && gray[(row + 1) * side + column] < dark && gray[(row + 2) * side + column] < dark {
                    return Double(row)
                }
                return Double(side)
            }
            // The skyline without anything narrower than half the view.
            let reach = side / 4
            func window(_ values: [Double], _ column: Int) -> ArraySlice<Double> {
                values[max(0, column - reach)...min(side - 1, column + reach)]
            }
            let lowest = (0..<side).map { window(top, $0).max() ?? 0 }
            let ground = (0..<side).map { window(lowest, $0).min() ?? 0 }
            let rises = (0..<side).map { ground[$0] - top[$0] > 9 }
            let column = Int((x - view.minX) / view.width * Double(side))
            guard let seed = (0..<side).filter({ rises[$0] }).min(by: { abs($0 - column) < abs($1 - column) }),
                  abs(seed - column) < side / 10 else { continue }
            func edge(_ step: Int) -> Int {
                var last = seed, current = seed, gap = 0
                while current + step >= 0, current + step < side, gap < 6 {
                    current += step
                    if rises[current] { last = current; gap = 0 } else { gap += 1 }
                }
                return last
            }
            let left = edge(-1), right = edge(1)
            guard left > 2, right < side - 3, right - left >= 3,
                  let peak = top[left...right].min(), let foot = ground[left...right].max() else { continue }
            let scale = Double(side)
            let box = FirstEditBox(
                minX: view.minX + view.width * Double(left) / scale, minY: view.minY + view.height * peak / scale,
                maxX: view.minX + view.width * Double(right + 1) / scale, maxY: view.minY + view.height * foot / scale
            )
            guard box.distance(toX: x, y: y) <= 0.03 else { continue }
            return FirstEditSubject(box: box, kind: .skyline)
        }
        return nil
    }

    private func grayscale(_ view: FirstEditBox, side: Int) throws -> [Double] {
        var bytes = [UInt8](repeating: 0, count: side * side)
        let part = try cropped(to: view)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { throw FirstEditError.unavailable }
        return bytes.map { Double($0) / 255 }
    }
}

/// Connected areas on a small label grid.
enum FirstEditRegions {
    struct Outline {
        var box: FirstEditBox
        var centerX: Double
        var centerY: Double
        /// How many sides of the view the area reaches.
        var touchedEdges: Int
    }

    /// Visits every connected area with one accepted label, in reading order.
    static func forEach(
        in labels: [Int32], width: Int, height: Int, where accepts: (Int32) -> Bool,
        _ body: (Int32, [Int]) -> Void
    ) {
        var seen = [Bool](repeating: false, count: labels.count)
        for seed in labels.indices where !seen[seed] && accepts(labels[seed]) {
            let label = labels[seed]
            body(label, flood(from: seed, width: width, height: height, seen: &seen) { labels[$0] == label })
        }
    }

    /// The area under a point, or the nearest one within `reach` cells.
    static func region(in mask: [Bool], width: Int, height: Int, nearX x: Int, y: Int, reach: Int) -> [Int]? {
        let x = min(max(x, 0), width - 1), y = min(max(y, 0), height - 1)
        var seed: Int?, best = Int.max
        for row in max(0, y - reach)..<max(0, min(height, y + reach + 1)) {
            for column in max(0, x - reach)..<max(0, min(width, x + reach + 1)) where mask[row * width + column] {
                let distance = (column - x) * (column - x) + (row - y) * (row - y)
                if distance < best { best = distance; seed = row * width + column }
            }
        }
        guard let seed else { return nil }
        var seen = [Bool](repeating: false, count: mask.count)
        return flood(from: seed, width: width, height: height, seen: &seen) { mask[$0] }
    }

    private static func flood(
        from seed: Int, width: Int, height: Int, seen: inout [Bool], where belongs: (Int) -> Bool
    ) -> [Int] {
        var queue = [seed], cursor = 0
        seen[seed] = true
        func visit(_ cell: Int) {
            guard !seen[cell], belongs(cell) else { return }
            seen[cell] = true
            queue.append(cell)
        }
        while cursor < queue.count {
            let cell = queue[cursor], x = cell % width
            cursor += 1
            if x < width - 1 { visit(cell + 1) }
            if x > 0 { visit(cell - 1) }
            if cell + width < width * height { visit(cell + width) }
            if cell >= width { visit(cell - width) }
        }
        return queue
    }

    /// Drops the outermost 0.5% so single stray cells do not widen the box.
    static func outline(_ cells: [Int], width: Int, height: Int, view: FirstEditBox) -> Outline {
        let columns = cells.map { $0 % width }.sorted(), rows = cells.map { $0 / width }.sorted()
        let count = cells.count, trim = count / 200
        let left = columns[trim], right = columns[count - 1 - trim] + 1
        let top = rows[trim], bottom = rows[count - 1 - trim] + 1
        let w = Double(width), h = Double(height)
        return Outline(
            box: FirstEditBox(
                minX: view.minX + view.width * Double(left) / w, minY: view.minY + view.height * Double(top) / h,
                maxX: view.minX + view.width * Double(right) / w, maxY: view.minY + view.height * Double(bottom) / h
            ),
            centerX: view.minX + view.width * (Double(columns.reduce(0, +)) / Double(count) + 0.5) / w,
            centerY: view.minY + view.height * (Double(rows.reduce(0, +)) / Double(count) + 0.5) / h,
            touchedEdges: [left <= 1, right >= width - 1, top <= 1, bottom >= height - 1].filter { $0 }.count
        )
    }
}
