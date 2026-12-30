import Darwin
import Foundation
import simd

/// Puts the stars back and writes the file.
extension CleanSkyPainter {
    struct Finish {
        let skyLight: [CleanSkyGrid]
        let grain: CleanSkyPlane
        let noise: CleanSkyPlane
        let quiet: Clouds
        let colors: [CleanSkyPlane]
        let ground: Ground?
        let unit: Float
    }

    /// Everything about the ground, at a quarter of the size.
    struct Ground {
        let share: CleanSkyPlane
        /// 1 along the ridge, where the light of every pixel tells what it is.
        let ridge: CleanSkyPlane
        /// 0 so close to the ridge that a point of light may belong to it.
        let starsAllowed: CleanSkyPlane
        /// The brightness without fine details, red, green and blue.
        let base: [CleanSkyPlane]
        /// Red and blue as a part of the light. Where there is little light they
        /// are those of the wide surroundings.
        let red: CleanSkyPlane
        let blue: CleanSkyPlane
    }

    func groundLight(_ ground: CleanSkyPlane, _ found: CleanSkyPlane, _ look: Look) -> Ground {
        let w = smallWidth, h = smallHeight, allowed = CleanSkyPlane(w, h)
        allowed.fill { ground.pixels[$0] > 0.01 ? 1 : 0 }
        allowed.spread(5, CleanSkyPlane(w, h), into: allowed)
        let near = allowed.blurred(1.5)
        near.fill { 1 - cleanSkyStep(near.pixels[$0], 0.05, 0.6) }
        // The sky must not shine into the ground: along the ridge the ground
        // goes on as it is a little farther inside.
        let inside = CleanSkyPlane(w, h)
        inside.fill { ground.pixels[$0] < 1 ? 1 : 0 }
        inside.spread(2, CleanSkyPlane(w, h), into: inside)
        inside.fill { 1 - inside.pixels[$0] }
        func within(_ plane: CleanSkyPlane, _ width: Float) -> CleanSkyPlane {
            let result = CleanSkyPlane(w, h)
            result.fill { plane.pixels[$0] * inside.pixels[$0] }
            let sum = result.blurred(width), count = inside.blurred(width), farSum = result.blurred(6 * width), farCount = inside.blurred(6 * width)
            result.fill { i in
                // From close by, and more and more from farther away.
                let near = count.pixels[i], far = farCount.pixels[i], other = far > 1e-4 ? farSum.pixels[i] / far : plane.pixels[i]
                return near > 1e-4 ? other + (sum.pixels[i] / near - other) * min(1, 4 * near) : other
            }
            return result
        }
        let own = look.small.map { Self.withoutPoints($0) }, base = own.map { within($0, 1.25) }
        // Next to a lit wall the ground farther inside is brighter, and would
        // leave a coloured line along the ridge. What is certainly ground keeps
        // its own light there, and what is closer to the sky takes the same.
        @Sendable func grey(_ planes: [CleanSkyPlane], _ i: Int) -> Float { planes[0].pixels[i] / 4 + planes[1].pixels[i] / 2 + planes[2].pixels[i] / 4 }
        let sure = CleanSkyPlane(w, h), isDarker = CleanSkyPlane(w, h)
        sure.fill { found.pixels[$0] < 0.5 ? 1 : 0 }
        sure.spread(1, CleanSkyPlane(w, h), into: sure)
        sure.fill { 1 - sure.pixels[$0] }
        isDarker.fill { sure.pixels[$0] > 0 && grey(own, $0) < grey(base, $0) ? 1 : 0 }
        for (own, base) in zip(own, base) { base.fill { isDarker.pixels[$0] > 0 ? own.pixels[$0] : base.pixels[$0] } }
        let count = sure.blurred(1.25), beside = base.map { plane in
            let result = CleanSkyPlane(w, h)
            result.fill { plane.pixels[$0] * sure.pixels[$0] }
            let sum = result.blurred(1.25)
            result.fill { count.pixels[$0] > 1e-4 ? sum.pixels[$0] / count.pixels[$0] : plane.pixels[$0] }
            return result
        }
        isDarker.fill { sure.pixels[$0] == 0 && grey(beside, $0) < grey(base, $0) ? 1 : 0 }
        for (beside, base) in zip(beside, base) { base.fill { isDarker.pixels[$0] > 0 ? beside.pixels[$0] : base.pixels[$0] } }
        let light = CleanSkyPlane(w, h), red = CleanSkyPlane(w, h), blue = CleanSkyPlane(w, h)
        light.fill { grey(base, $0) }
        red.fill { base[0].pixels[$0] - base[1].pixels[$0] }
        blue.fill { base[2].pixels[$0] - base[1].pixels[$0] }
        let wide = within(light, 8), wideRed = within(red, 8), wideBlue = within(blue, 8)
        func part(_ own: CleanSkyPlane, _ around: CleanSkyPlane) -> CleanSkyPlane {
            around.fill { i in
                let level = max(light.pixels[i], 1), far = around.pixels[i] / max(wide.pixels[i], 1)
                // With enough light every place shows its own colour, and next
                // to a lamp that is not the colour of the lamp.
                let color = far + (own.pixels[i] / level - far) * cleanSkyStep(level, 60, 240)
                // Close to black it is nothing but the noise of the camera. The
                // contrast of the finished photo makes the rest stronger again.
                return 0.55 * color * cleanSkyStep(level, 40, 200)
            }
            return around
        }
        let ridge = CleanSkyPlane(w, h)
        ridge.fill { ground.pixels[$0] < 1 ? 1 : 0 }
        ridge.spread(3, CleanSkyPlane(w, h), into: ridge)
        return Ground(share: ground, ridge: ridge.blurred(1), starsAllowed: near, base: base, red: part(red, wideRed), blue: part(blue, wideBlue))
    }

    /// The middle value of nine pixels: coloured points of the sensor go.
    private static func withoutPoints(_ plane: CleanSkyPlane) -> CleanSkyPlane {
        let w = plane.width, h = plane.height, result = CleanSkyPlane(w, h)
        stackRows(h) { rows in
            for y in rows {
                for x in 0..<w {
                    var values = (SIMD8<Float>.zero, Float.zero)
                    for k in 0..<9 {
                        let value = plane.pixels[min(h - 1, max(0, y + k / 3 - 1)) * w + min(w - 1, max(0, x + k % 3 - 1))]
                        if k < 8 { values.0[k] = value } else { values.1 = value }
                    }
                    // The one with four others on each side.
                    for k in 0..<9 {
                        let value = k < 8 ? values.0[k] : values.1
                        var below = values.1 < value ? 1 : 0, same = values.1 == value ? 1 : 0
                        for j in 0..<8 {
                            if values.0[j] < value { below += 1 } else if values.0[j] == value { same += 1 }
                        }
                        if below <= 4, below + same > 4 {
                            result.pixels[y * w + x] = value
                            break
                        }
                    }
                }
            }
        }
        return result
    }

    private struct Kernels {
        let star = CleanSkyKernel(0.9), top = CleanSkyKernel(1.5), color = CleanSkyKernel(2.2), glow = CleanSkyKernel(6)
        let detail = CleanSkyKernel(0.8), around = CleanSkyKernel(3)
    }

    func write(_ finish: Finish, to url: URL) throws {
        let target = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard target >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(target) }
        @Sendable func put(_ bytes: UnsafeRawPointer, _ count: Int, at place: Int) throws {
            var done = 0
            while done < count {
                let written = pwrite(target, bytes + done, count - done, off_t(place + done))
                if written < 0, errno == EINTR { continue }
                // A full drive may take a part of it first.
                guard written > 0 else { throw POSIXError(written < 0 ? POSIXErrorCode(rawValue: errno) ?? .EIO : .ENOSPC) }
                done += written
            }
        }
        let header = file.layout.header(as: .clean), size = sizes.finish, margin = 48, side = size + 2 * margin
        try header.withUnsafeBytes { try put($0.baseAddress!, $0.count, at: 0) }
        let across = (width + size - 1) / size, down = (height + size - 1) / size, kernels = Kernels()
        let scale = 1 / finish.unit, black = Self.pedestal(1) + LinearDNG.black
        try work.parts(across * down, steps: 3, planes: 17, size: side) { [self] part, planes in
            let x0 = part % across * size, y0 = part / across * size, columns = min(size, width - x0), rows = min(size, height - y0)
            try paintPart(finish, kernels, x0: x0 - margin, y0: y0 - margin, planes)
            try withUnsafeTemporaryAllocation(of: UInt16.self, capacity: 3 * columns) { line in
                for y in 0..<rows {
                    for x in 0..<columns {
                        let i = (y + margin) * side + x + margin, grain = Self.evenGrain(x0 + x, y0 + y)
                        for channel in 0..<3 {
                            let value = planes[channel].pixels[i] * scale + black + grain
                            line[3 * x + channel] = UInt16(min(65535, max(0, value)))
                        }
                    }
                    try put(line.baseAddress!, 6 * columns, at: header.count + 6 * ((y0 + y) * width + x0))
                }
            }
        }
        guard fsync(target) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Between 0 and 1, always the same for a pixel. Added before rounding, so
    /// that a smooth sky has no steps once it is bright.
    @inline(__always)
    private static func evenGrain(_ x: Int, _ y: Int) -> Float {
        var bits = UInt32(truncatingIfNeeded: x) &* 0x9E37_79B1 ^ UInt32(truncatingIfNeeded: y) &* 0x85EB_CA77
        bits = (bits ^ (bits >> 15)) &* 0x2C1B_3C6D
        bits ^= bits >> 12
        return Float(bits >> 8) / 16_777_216
    }

    /// Leaves red, green and blue in the first three planes.
    private func paintPart(_ finish: Finish, _ kernels: Kernels, x0: Int, y0: Int, _ planes: [CleanSkyPlane]) throws {
        let side = planes[0].width, count = side * side, colors = planes[0..<3], light = planes[3], noise = planes[4].pixels
        let clear = planes[5], top = planes[6], keep = planes[7], near = planes[8], work = planes[9], scratch = planes[10]
        let red = colors[0].pixels, green = colors[1].pixels, blue = colors[2].pixels
        // The slider: from the middle upwards fainter and fainter stars count,
        // down to where the noise begins.
        let faint = Float(options.faintStars), more = max(0, 2 * faint - 1)
        try readFull(x: x0, y: y0, into: colors)
        let hasGround = try finish.ground.map { try paintGround($0, finish, kernels, x0: x0, y0: y0, planes) } ?? false

        // What is left above the quiet clouds: stars and noise.
        for y in 0..<side {
            for channel in 0..<3 {
                let line = scratch.pixels, to = colors[channel].pixels + y * side
                finish.skyLight[channel].row(Float(min(max(0, y0 + y), height - 1)) + 0.5, from: Float(x0) + 0.5, step: 1, last: Float(width) - 0.5, count: side, into: line)
                for x in 0..<side { to[x] -= line[x] }
            }
        }
        enlarge(finish.quiet.light, x0: x0, y0: y0, into: light)
        enlarge(finish.quiet.red, x0: x0, y0: y0, into: work)
        enlarge(finish.quiet.blue, x0: x0, y0: y0, into: scratch)
        for y in 0..<side { stretch(finish.grain, y: y0 + y, x: x0, count: side, scale: 4, into: noise + y * side) }
        if hasGround { ridgeShare(planes) }
        for i in 0..<count {
            let base = light.pixels[i] - work.pixels[i] / 4 - scratch.pixels[i] / 4
            red[i] -= base + work.pixels[i]
            green[i] -= base
            blue[i] -= base + scratch.pixels[i]
            light.pixels[i] = red[i] / 4 + green[i] / 2 + blue[i] / 4
        }

        // How clearly every point stands out, and the clearest one around it.
        light.blur(kernels.star, scratch, into: clear)
        var hasGlow = false
        for i in 0..<count {
            clear.pixels[i] /= 0.6 * noise[i]
            work.pixels[i] = max(0, clear.pixels[i])
            if clear.pixels[i] > 1200 { hasGlow = true }
        }
        work.spread(4, scratch, into: top)
        top.blur(kernels.top, scratch, into: top)
        if hasGlow {
            for i in 0..<count { work.pixels[i] = clear.pixels[i] > 1200 ? clear.pixels[i] : 0 }
            work.spread(16, scratch, into: near)
            near.blur(kernels.glow, scratch, into: near)
        }
        let quietest = faint < 0.5 ? 2.5 - 3.5 * faint : 1.5 * (1 - faint), knee = Self.starKnee * finish.unit, strength = 0.65 + 0.35 * more
        let starLight = Float(options.starLight)
        for y in 0..<side {
            let row = y * side, real = work.pixels, allowed = scratch.pixels
            stretch(finish.noise, y: y0 + y, x: x0, count: side, scale: 4, into: real)
            if hasGround { stretch(finish.ground!.starsAllowed, y: y0 + y, x: x0, count: side, scale: 4, into: allowed) }
            for x in 0..<side {
                let i = row + x, still = max(real[x], 0.1), height = top.pixels[i], value = clear.pixels[i]
                // Above the middle the noise alone decides, and no longer the crowd.
                let sure = more > 0 ? pow(max(1, noise[i] / still), more) : 1
                let shape = max(cleanSkyStep(value / max(height, 1e-3), 0, 0.2), cleanSkyStep(value * sure, 8, 40))
                var part = height * sure <= 3.5 ? 0 : cleanSkyStep(height * sure, 3.5, 8.75 - 3.75 * more) * pow(min(1, height / 120), quietest) * shape
                // The glow around the brightest stars gets as dark as they do.
                // With less it would rise again and leave a dark ring.
                let glow = hasGlow ? near.pixels[i] : 0
                part = max(part, min(1, glow / 1200) * shape)
                let tallest = max(height, glow * (1 - cleanSkyStep(height / max(glow, 1), 0.04, 0.14)))
                var star = cleanSkyStep(height * sure, 2.5, 6) * cleanSkyStep(value * sure, 0.8, 2.5)
                if hasGround { (part, star) = (part * allowed[x], star * allowed[x]) }
                keep.pixels[i] = part
                // The bright ones lose light, or the photo could not show them.
                // All of a star loses the same, otherwise it gets wide.
                let own = max(0, light.pixels[i]) * part * strength, peak = max(own, 0.6 * tallest * noise[i] * strength)
                let tamed = own > 0 ? pow(Self.tamed(peak / knee), 0.9 * (1 - more)) * pow(Self.tamed(own / knee), 0.1 * (1 - more)) : 0
                let left = 0.4 * min(1, Self.usualNoise * finish.unit / still)
                // Every part of a star loses the same share, so it gets no wider
                // and leaves no dark ring. What is no star stays as it is.
                let shown = own * tamed * starLight
                light.pixels[i] = shown + light.pixels[i] * (1 - star) * left
                clear.pixels[i] = shown
            }
        }
        for plane in colors {
            for i in 0..<count { plane.pixels[i] *= keep.pixels[i] }
            plane.blur(kernels.color, scratch, into: plane)
        }
        paintStars(finish, x0: x0, y0: y0, planes)
        guard hasGround, let ground = finish.ground else { return }
        for y in 0..<side {
            let share = scratch.pixels, ridge = work.pixels
            stretch(ground.share, y: y0 + y, x: x0, count: side, scale: 4, into: share)
            stretch(ground.ridge, y: y0 + y, x: x0, count: side, scale: 4, into: ridge)
            for x in 0..<side {
                let i = y * side + x, sure = ridge[x] * planes[16].pixels[i]
                share[x] += (planes[15].pixels[i] * min(1, 4 * share[x]) - share[x]) * sure
                for channel in 0..<3 {
                    colors[channel].pixels[i] = colors[channel].pixels[i] * (1 - share[x]) + planes[12 + channel].pixels[i] * share[x]
                }
            }
        }
    }

    /// Along the ridge the light of a pixel lies between the sky's and the
    /// ground's. Planes 11, 15 and 16 hold the smoothed light, the light and
    /// the light of the ground, plane 3 the quiet clouds. Leaves the ground's
    /// share in plane 15 and in plane 16 how sure it is.
    private func ridgeShare(_ planes: [CleanSkyPlane]) {
        let side = planes[0].width, share = planes[15], sure = planes[16]
        for i in 0..<side * side {
            // What the air adds has already been taken out of the three colours.
            let now = planes[0].pixels[i] / 4 + planes[1].pixels[i] / 2 + planes[2].pixels[i] / 4
            let sky = share.pixels[i] - now + planes[3].pixels[i], ground = sure.pixels[i], contrast = sky - ground
            let part = contrast == 0 ? 0 : (planes[11].pixels[i] - ground) / contrast
            share.pixels[i] = 1 - min(1, max(0, (part - 0.1) / 0.8))
            sure.pixels[i] = cleanSkyStep(abs(contrast) / max(planes[4].pixels[i], 0.1), 12, 30)
        }
    }

    /// The noise of a long series, about 25 photos. A stack of few photos has
    /// more, and no more of it stays than of that one.
    private static let usualNoise: Float = 10

    /// From about here on, in values of the new file, stars lose light.
    static let starKnee: Float = 480

    /// How much more light a star had than in the new file, where its brightest
    /// place has this value. The opposite of `tamed`.
    static func lost(_ peak: Float) -> Float {
        // Beyond this nothing in the file is that bright.
        let part = min(8, peak / starKnee)
        return part > 0.01 ? sinh(part) / part : 1
    }

    /// How much of its light a star keeps: all when faint, little when bright.
    @inline(__always)
    private static func tamed(_ light: Float) -> Float { light > 0.01 ? asinh(light) / light : 1 }

    /// The light of the stars in their own colour, on the finished clouds.
    private func paintStars(_ finish: Finish, x0: Int, y0: Int, _ planes: [CleanSkyPlane]) {
        let side = planes[0].width, count = side * side, red = planes[0].pixels, green = planes[1].pixels, blue = planes[2].pixels
        let all = planes[3].pixels, own = planes[5].pixels, top = planes[6].pixels
        for i in 0..<count {
            let light = max(red[i] / 4 + green[i] / 2 + blue[i] / 4, 1), strength = 0.45 + 0.55 * cleanSkyStep(top[i], 10, 70)
            var color = SIMD3(red[i], green[i], blue[i]) / light
            color = 1 + (color.clamped(lowerBound: SIMD3(repeating: 0.35), upperBound: SIMD3(repeating: 2.2)) - 1) * strength
            // There are no green stars.
            color.y = min(color.y, (color.x + color.z) / 2)
            color /= max(color.x / 4 + color.y / 2 + color.z / 4, 0.2)
            // The rest of the noise has no colour.
            let grey = all[i] - own[i]
            (red[i], green[i], blue[i]) = (own[i] * color.x + grey, own[i] * color.y + grey, own[i] * color.z + grey)
        }
        for channel in 0..<3 {
            enlarge(finish.colors[channel], x0: x0, y0: y0, into: planes[9])
            for i in 0..<count { planes[channel].pixels[i] += planes[9].pixels[i] }
        }
    }

    // MARK: - Ground

    /// Darker than it was, calm, and without coloured points. Uses the last
    /// planes for the result, 12 to 14, and for what the ridge needs.
    /// - Returns: `false` when there is no ground in this part.
    private func paintGround(
        _ ground: Ground, _ finish: Finish, _ kernels: Kernels, x0: Int, y0: Int, _ planes: [CleanSkyPlane]
    ) throws -> Bool {
        let side = planes[0].width, count = side * side, detail = planes[9], scratch = planes[10], power = planes[11]
        let share = scratch.pixels
        var hasGround = false
        for y in 0..<side {
            stretch(ground.starsAllowed, y: y0 + y, x: x0, count: side, scale: 4, into: share)
            for x in 0..<side where share[x] < 1 { hasGround = true }
        }
        guard hasGround else { return false }
        let knee = Self.starKnee * finish.unit, black = 20 * finish.unit - Self.pedestal(finish.unit)
        for channel in 0..<3 { enlarge(ground.base[channel], x0: x0, y0: y0, into: planes[12 + channel]) }
        for i in 0..<count {
            // A stone changes all colours, a point of the sensor only one of them.
            let a = planes[0].pixels[i] - planes[12].pixels[i], b = planes[1].pixels[i] - planes[13].pixels[i]
            let c = planes[2].pixels[i] - planes[14].pixels[i]
            detail.pixels[i] = max(min(a, b), min(max(a, b), c))
        }
        detail.blur(kernels.detail, scratch, into: detail)
        for i in 0..<count { power.pixels[i] = detail.pixels[i] * detail.pixels[i] }
        power.blur(kernels.around, scratch, into: power)
        for y in 0..<side {
            let row = y * side, still = planes[4].pixels, red = planes[7].pixels, blue = planes[8].pixels
            stretch(finish.noise, y: y0 + y, x: x0, count: side, scale: 4, into: still)
            stretch(ground.red, y: y0 + y, x: x0, count: side, scale: 4, into: red)
            stretch(ground.blue, y: y0 + y, x: x0, count: side, scale: 4, into: blue)
            for x in 0..<side {
                let i = row + x, base = planes[12].pixels[i] / 4 + planes[13].pixels[i] / 2 + planes[14].pixels[i] / 4
                let weight = max(0, 1 - 3 * still[x] * still[x] / max(power.pixels[i], 1e-6)), most = 0.6 * max(0, base) + 4 * still[x]
                let light = max(0, base + min(most, max(-most, detail.pixels[i])) * weight), middle = 1 - red[x] / 4 - blue[x] / 4
                // A quarter of the light, less for lamps, and close to black.
                let dimmed = knee * asinh(light / 4 / knee)
                planes[12].pixels[i] = dimmed * (middle + red[x]) + black
                planes[13].pixels[i] = dimmed * middle + black
                planes[14].pixels[i] = dimmed * (middle + blue[x]) + black
                planes[16].pixels[i] = base
                planes[15].pixels[i] = planes[0].pixels[i] / 4 + planes[1].pixels[i] / 2 + planes[2].pixels[i] / 4
            }
        }
        planes[15].blur(kernels.detail, scratch, into: power)
        return true
    }

    // MARK: - Sizes

    private func readFull(x: Int, y: Int, into planes: ArraySlice<CleanSkyPlane>) throws {
        let w = planes[0].width, h = planes[0].height, white = options.white
        try withUnsafeTemporaryAllocation(of: UInt16.self, capacity: 3 * w * h) { memory in
            let values = memory.baseAddress!
            guard file.read(x: x, y: y, width: w, height: h, into: values) else { throw CleanSkyWork.Problem.unreadable }
            for channel in 0..<3 {
                let to = planes[channel].pixels, scale = white[channel]
                for i in 0..<w * h { to[i] = (Float(values[3 * i + channel]) - LinearDNG.black) * scale }
            }
        }
    }

    /// A small plane at the full size, with a curve through four values each way.
    private func enlarge(_ plane: CleanSkyPlane, x0: Int, y0: Int, into result: CleanSkyPlane) {
        let first = (x0 >> 2) - 2, count = result.width / 4 + 6
        withUnsafeTemporaryAllocation(of: Float.self, capacity: count) { memory in
            let line = memory.baseAddress!
            for y in 0..<result.height {
                let v = min(max(0, y0 + y), height - 1), row = (v >> 2) - (v & 3 < 2 ? 1 : 0), k = Self.curve[v & 3]
                func values(_ i: Int) -> UnsafeMutablePointer<Float> { plane.pixels + min(max(0, i), plane.height - 1) * plane.width }
                let a = values(row - 1), b = values(row), c = values(row + 1), d = values(row + 2)
                for i in 0..<count {
                    let j = min(max(0, first + i), plane.width - 1)
                    line[i] = a[j] * k.x + b[j] * k.y + c[j] * k.z + d[j] * k.w
                }
                let to = result.pixels + y * result.width
                for x in 0..<result.width {
                    let u = min(max(0, x0 + x), width - 1), i = (u >> 2) - (u & 3 < 2 ? 1 : 0) - first, k = Self.curve[u & 3]
                    to[x] = line[i - 1] * k.x + line[i] * k.y + line[i + 1] * k.z + line[i + 2] * k.w
                }
            }
        }
    }

    /// The four weights for each of the four pixels inside a small one.
    private static let curve: [SIMD4<Float>] = [0.625, 0.875, 0.125, 0.375].map { (t: Float) in
        let t2 = t * t, t3 = t2 * t
        return SIMD4(-0.5 * t + t2 - 0.5 * t3, 1 - 2.5 * t2 + 1.5 * t3, 0.5 * t + 2 * t2 - 1.5 * t3, -0.5 * t2 + 0.5 * t3)
    }
}
