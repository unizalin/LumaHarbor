import Foundation
import simd

/// What the first pass over the stack finds out: noise, bright stars, the
/// ground and the light that the air adds.
extension CleanSkyPainter {
    struct BrightStar: Sendable {
        /// In pixels of half the size.
        var place: SIMD2<Float>
        var light: Float
    }

    struct Look {
        /// Red, green and blue at a quarter of the size.
        let small: [CleanSkyPlane]
        /// How much neighbouring pixels differ in brightness: noise, and the
        /// crowd of stars that are too faint to be seen one by one.
        var grain: CleanSkyGrid
        /// The part of it that is noise.
        var noise: CleanSkyGrid
        /// The typical colour around every place, which the stars do not change.
        var cells: [SIMD3<Float>]
        let columns: Int
        let rows: Int
        let stars: [BrightStar]
    }

    func look() throws -> Look {
        let size = sizes.look, margin = 16, side = size + 2 * margin
        let across = (halfWidth + size - 1) / size, down = (halfHeight + size - 1) / size
        let small = (0..<3).map { _ in CleanSkyPlane(smallWidth, smallHeight) }
        let columns = max(2, width / cell), rows = max(2, height / cell)
        let cells = StackBuffer<SIMD3<Float>>(count: columns * rows)
        // One noise cell is as large as two by two of the others.
        let noiseColumns = max(2, (halfWidth + cell - 1) / cell), noiseRows = max(2, (halfHeight + cell - 1) / cell)
        let differences = StackBuffer<SIMD2<Float>>(count: noiseColumns * noiseRows)
        let found = StackCollector<BrightStar>()
        let narrow = CleanSkyKernel(1), wide = CleanSkyKernel(4)
        try work.parts(across * down, steps: 1, planes: 7, size: side) { [self] part, planes in
            let x0 = part % across * size, y0 = part / across * size
            try readHalf(x: x0 - margin, y: y0 - margin, into: planes[0..<3]) { values in
                measureCells(values + 3 * (2 * margin * 2 * side + 2 * margin), stride: 6 * side, x: 2 * x0, y: 2 * y0, columns, rows, cells.address)
            }
            let end = (x: min(size, 2 * smallWidth - x0), y: min(size, 2 * smallHeight - y0))
            for channel in 0..<3 {
                let from = planes[channel].pixels, to = small[channel].pixels
                for y in stride(from: 0, to: end.y, by: 2) {
                    for x in stride(from: 0, to: end.x, by: 2) {
                        let i = (y + margin) * side + x + margin
                        to[(y0 + y) / 2 * smallWidth + (x0 + x) / 2] = (from[i] + from[i + 1] + from[i + side] + from[i + side + 1]) / 4
                    }
                }
                planes[channel].blur(narrow, planes[6], into: planes[3 + channel])
            }
            for y in stride(from: 0, to: min(size, halfHeight - y0), by: cell) {
                for x in stride(from: 0, to: min(size, halfWidth - x0), by: cell) {
                    let index = (y0 + y) / cell * noiseColumns + (x0 + x) / cell
                    let columns = x + margin..<min(x + cell, halfWidth - x0) + margin, rows = y + margin..<min(y + cell, halfHeight - y0) + margin
                    differences.address[index] = Self.differences(planes, columns, rows)
                }
            }
            planes[1].blur(wide, planes[6], into: planes[3])
            found.append(brightStars(planes[1], planes[3], margin: margin, x0: x0, y0: y0))
        }
        func grid(_ value: (SIMD2<Float>) -> Float) -> CleanSkyGrid {
            let values = (0..<noiseColumns * noiseRows).map { value(differences.address[$0]) }
            return CleanSkyGrid(columns: noiseColumns, rows: noiseRows, start: Float(cell) / 4, spacing: Float(cell) / 2, values: values)
        }
        return Look(
            small: small, grain: grid(\.x), noise: grid(\.y), cells: (0..<columns * rows).map { cells.address[$0] },
            columns: columns, rows: rows, stars: Self.apart(found.all)
        )
    }

    /// The middle value of each colour. Stars cover too few pixels to change it.
    private func measureCells(
        _ values: UnsafePointer<UInt16>, stride line: Int, x: Int, y: Int, _ columns: Int, _ rows: Int, _ cells: UnsafeMutablePointer<SIMD3<Float>>
    ) {
        let size = 2 * sizes.look, step = cell / 32
        for row in y / cell..<min(rows, (y + size) / cell) {
            for column in x / cell..<min(columns, (x + size) / cell) {
                var result = SIMD3<Float>.zero
                for channel in 0..<3 {
                    var all: [UInt16] = []
                    all.reserveCapacity(1024)
                    for v in stride(from: row * cell - y, to: (row + 1) * cell - y, by: step) {
                        for u in stride(from: column * cell - x, to: (column + 1) * cell - x, by: step) { all.append(values[v * line + 3 * u + channel]) }
                    }
                    all.sort()
                    result[channel] = (Float(all[all.count / 2]) - LinearDNG.black) * options.white[channel]
                }
                cells[row * columns + column] = result
            }
        }
    }

    /// How much pixels differ from their neighbours, once in brightness and
    /// once as far as it is noise. Real stars have about the same amount of
    /// all three colours, so the differences between the colours are free of
    /// them. Two halves of real series, stacked on their own, show that this
    /// is right within a sixth all over the picture, while the brightness says
    /// three times too much in the Milky Way.
    private static func differences(_ planes: [CleanSkyPlane], _ columns: Range<Int>, _ rows: Range<Int>) -> SIMD2<Float> {
        guard columns.count * rows.count >= 200 else { return SIMD2(-1, -1) }
        var light: [Float] = [], between: [[Float]] = [[], [], []]
        let step = min(3, max(1, columns.count / 16))
        for y in stride(from: rows.lowerBound, to: rows.upperBound, by: step) {
            for x in stride(from: columns.lowerBound, to: columns.upperBound, by: step) {
                let i = y * planes[0].width + x
                let red = planes[0].pixels[i] - planes[3].pixels[i], green = planes[1].pixels[i] - planes[4].pixels[i]
                let blue = planes[2].pixels[i] - planes[5].pixels[i]
                light.append(abs(red / 4 + green / 2 + blue / 4))
                between[0].append(abs(red - green))
                between[1].append(abs(green - blue))
                between[2].append(abs(blue - red))
            }
        }
        let squares = between.map { (values: [Float]) -> Float in
            let middle = stackMedian(values)
            return middle * middle
        }
        // From the differences back to every colour, and from there to the light.
        let red = max(0, squares[2] + squares[0] - squares[1]) / 2, green = max(0, squares[0] + squares[1] - squares[2]) / 2
        let blue = max(0, squares[1] + squares[2] - squares[0]) / 2
        // Colours that were worked out from their neighbours say half as much again.
        return SIMD2(stackMedian(light), (red / 16 + green / 4 + blue / 16).squareRoot() / 1.5)
    }

    private func brightStars(_ green: CleanSkyPlane, _ around: CleanSkyPlane, margin: Int, x0: Int, y0: Int) -> [BrightStar] {
        let size = sizes.look, side = green.width, block = 32
        let right = min(size, halfWidth - x0) + margin, bottom = min(size, halfHeight - y0) + margin
        var result: [BrightStar] = []
        for top in stride(from: margin, to: bottom, by: block) {
            for left in stride(from: margin, to: right, by: block) {
                var best: Float = 300, at: (x: Int, y: Int)?
                for y in top..<min(top + block, bottom) {
                    for x in left..<min(left + block, right) where green.pixels[y * side + x] - around.pixels[y * side + x] > best {
                        best = green.pixels[y * side + x] - around.pixels[y * side + x]
                        at = (x, y)
                    }
                }
                guard let at else { continue }
                var near: [Float] = []
                for y in at.y - 7...at.y + 7 { for x in at.x - 7...at.x + 7 { near.append(green.pixels[y * side + x]) } }
                let sky = stackMedian(near)
                var light: Float = 0, weight: Float = 0, sum = SIMD2<Float>.zero
                for y in at.y - 3...at.y + 3 {
                    for x in at.x - 3...at.x + 3 {
                        let value = green.pixels[y * side + x] - sky
                        light += value
                        weight += max(0, value)
                        sum += max(0, value) * SIMD2(Float(x), Float(y))
                    }
                }
                guard weight > 0 else { continue }
                result.append(BrightStar(place: sum / weight + SIMD2(Float(x0 - margin), Float(y0 - margin)), light: 4 * light))
            }
        }
        return result
    }

    /// The brightest ones, each of them once.
    private static func apart(_ stars: [BrightStar]) -> [BrightStar] {
        var kept: [BrightStar] = []
        for star in stars.sorted(by: { ($0.light, $0.place.x, $0.place.y) > ($1.light, $1.place.x, $1.place.y) }) {
            guard kept.count < 60 else { break }
            if !kept.contains(where: { abs($0.place.x - star.place.x) < 7 && abs($0.place.y - star.place.y) < 7 }) { kept.append(star) }
        }
        return kept
    }

    // MARK: - Noise

    /// Fills cells without a measurement and leaves out single odd ones.
    private func calmed(_ grid: CleanSkyGrid, _ scale: (Int, Int) -> Float) -> CleanSkyGrid {
        var result = grid
        for y in 0..<grid.rows { for x in 0..<grid.columns where grid.values[y * grid.columns + x] > 0 { result.values[y * grid.columns + x] *= scale(x, y) } }
        let known = result.values.filter { $0 > 0 }, middle = max(0.2, stackMedian(known))
        // The deviation from the middle of all differences.
        result.values = result.values.map { 1.85 * ($0 > 0 ? min(3 * middle, max(middle / 2, $0)) : middle) }
        return result.smoothed()
    }

    /// The grain follows the brightness from pixel to pixel, so that the edge
    /// of a dark cloud keeps its own. At a quarter of the size.
    func grain(_ look: Look) -> CleanSkyPlane {
        let level = CleanSkyPlane(smallWidth, smallHeight), small = look.small
        level.fill { max(60, small[0].pixels[$0] / 4 + small[1].pixels[$0] / 2 + small[2].pixels[$0] / 4) }
        let light = level.blurred(6), usual = light.percentile(0.5), result = CleanSkyPlane(smallWidth, smallHeight)
        result.fill { (max(40, light.pixels[$0]) / usual).squareRoot() }
        let grid = calmed(look.grain) { x, y in
            let u = min(self.smallWidth - 1, x * self.cell / 2 + self.cell / 4), v = min(self.smallHeight - 1, y * self.cell / 2 + self.cell / 4)
            return 1 / result.pixels[v * self.smallWidth + u]
        }
        let areas = plane(grid)
        result.fill { result.pixels[$0] * areas.pixels[$0] }
        return result
    }

    func noise(_ look: Look) -> CleanSkyPlane { plane(calmed(look.noise) { _, _ in 1 }) }

    private func plane(_ grid: CleanSkyGrid) -> CleanSkyPlane {
        let result = CleanSkyPlane(smallWidth, smallHeight)
        stackRows(smallHeight) { rows in
            for y in rows { grid.row(Float(y) + 0.5, from: 0.5, step: 1, count: self.smallWidth, into: result.pixels + y * self.smallWidth) }
        }
        return result
    }

    // MARK: - Ground

    /// 1 on the ground, at a quarter of the size, `nil` when there is none.
    /// `share` has a soft edge that reaches a little into the sky.
    func findGround(_ look: Look) -> (share: CleanSkyPlane, own: CleanSkyPlane)? {
        let w = smallWidth, h = smallHeight, green = look.small[1], capped = CleanSkyPlane(w, h)
        capped.fill { min(1200, max(0, green.pixels[$0])) }
        // Dark, and joined to the lower edge.
        let light = capped.blurred(1.2), limit = 0.45 * light.percentile(0.5), found = CleanSkyPlane(w, h)
        for x in 0..<w {
            var y = h - 1
            while y >= 0, light.pixels[y * w + x] < limit {
                found.pixels[y * w + x] = 1
                y -= 1
            }
        }
        // A red roof under a lamp is as green as the sky, so for bright ground
        // the colour that is strongest there counts.
        func isSky(_ i: Int) -> Bool { found.pixels[i] < 0.5 }
        let red = look.small[0], blue = look.small[2], usual = max(1, green.percentile(0.5, where: isSky))
        func toGreen(_ color: CleanSkyPlane) -> Float { min(4, max(0.25, usual / max(1, color.percentile(0.5, where: isSky)))) }
        let toRed = toGreen(red), toBlue = toGreen(blue)
        let most = max(1200, 4 * usual)
        capped.fill { min(most, max(0, green.pixels[$0], red.pixels[$0] * toRed, blue.pixels[$0] * toBlue)) }
        let strongest = capped.blurred(1.2)
        if let horizon {
            // Bright ground looks like sky, and only the model knows it. Its
            // border is rough, so dark ground is better off without it.
            let plane = StackPlane(width: w, height: h, pixels: (0..<w * h).map { strongest.pixels[$0] })
            let border = StackSkyBorder.snapped(horizon, to: plane), joined = Self.joinedToTheLowerEdge(border)
            var all = 0, bright = 0, sky = 0
            for i in 0..<w * h {
                if border.pixels[i] >= 0.5 { sky += 1 }
                guard joined[i] else { continue }
                all += 1
                if found.pixels[i] == 0 { bright += 1 }
            }
            // On a dark photo it can also be wrong. A stack without sky makes
            // no sense, and what hangs in the sky is a cloud.
            if sky * 10 > w * h, bright * 5 > all {
                found.fill { joined[$0] ? max(found.pixels[$0], 1 - border.pixels[$0]) : found.pixels[$0] }
            }
        }
        addDarkPlaces(light, to: found)
        addLitPlaces(strongest, to: found)
        var count = 0
        for i in 0..<w * h where found.pixels[i] > 0 { count += 1 }
        guard Double(count) > 0.002 * Double(w * h) else { return nil }
        let result = found.blurred(1.2)
        result.fill { min(1, 4 * result.pixels[$0]) }
        return (result, found)
    }

    /// A dark hut behind bright grass does not reach the lower edge.
    private func addDarkPlaces(_ light: CleanSkyPlane, to ground: CleanSkyPlane) {
        let w = ground.width, h = ground.height
        // Bright ground says nothing about how dark the sky can be.
        let limit = 0.45 * light.percentile(0.5) { ground.pixels[$0] < 0.5 }
        var next = (0..<w * h).filter { ground.pixels[$0] >= 0.5 }
        func look(from i: Int, _ step: Int, _ room: Int) {
            // Between the two, the soft edge of the grass is not dark.
            for far in 1...3 where far <= room && ground.pixels[i + far * step] < 0.5 && light.pixels[i + far * step] < limit {
                for between in 1...far where ground.pixels[i + between * step] < 0.5 {
                    ground.pixels[i + between * step] = 1
                    next.append(i + between * step)
                }
                return
            }
        }
        while let i = next.popLast() {
            look(from: i, -1, i % w)
            look(from: i, 1, w - 1 - i % w)
            look(from: i, -w, i / w)
            look(from: i, w, h - 1 - i / w)
        }
    }

    /// A lit tent on dark ground is much brighter than the sky, also than an
    /// aurora between branches. What reaches the upper edge is always sky.
    private func addLitPlaces(_ light: CleanSkyPlane, to ground: CleanSkyPlane) {
        let w = ground.width, h = ground.height
        var seen = (0..<w * h).map { ground.pixels[$0] >= 0.5 }, island: [Int] = [], done = 0
        guard seen.contains(true) else { return }
        let limit = 2 * light.percentile(0.5) { ground.pixels[$0] < 0.5 }
        func add(_ i: Int) {
            guard !seen[i] else { return }
            seen[i] = true
            island.append(i)
        }
        for start in 0..<w * h where !seen[start] {
            island.removeAll(keepingCapacity: true)
            add(start)
            done = 0
            while done < island.count {
                let i = island[done]
                done += 1
                if i % w > 0 { add(i - 1) }
                if i % w < w - 1 { add(i + 1) }
                if i >= w { add(i - w) }
                if i < (h - 1) * w { add(i + w) }
            }
            // The first place found is the highest one.
            if start >= w, stackMedian(island.map { light.pixels[$0] }) > limit {
                for i in island { ground.pixels[i] = 1 }
            }
        }
    }

    /// The ground of a border (0 is ground) without the islands in the sky.
    private static func joinedToTheLowerEdge(_ border: StackPlane) -> [Bool] {
        let w = border.width, h = border.height
        var joined = [Bool](repeating: false, count: w * h), next: [Int] = []
        // Marked when it is found, so that every place waits only once.
        func add(_ i: Int) {
            guard !joined[i], border.pixels[i] < 0.5 else { return }
            joined[i] = true
            next.append(i)
        }
        for i in (h - 1) * w..<h * w { add(i) }
        while let i = next.popLast() {
            if i % w > 0 { add(i - 1) }
            if i % w < w - 1 { add(i + 1) }
            if i >= w { add(i - w) }
            if i < (h - 1) * w { add(i + w) }
        }
        return joined
    }
}
