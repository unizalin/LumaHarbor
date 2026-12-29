import Foundation
import simd

/// The clouds of the Milky Way without stars and without noise.
extension CleanSkyPainter {
    /// At a quarter of the size: brightness, red less green, blue less green.
    struct Clouds {
        let light: CleanSkyPlane
        let red: CleanSkyPlane
        let blue: CleanSkyPlane
    }

    /// Lifts the stars off, at half the size: clouds have nothing finer.
    func clouds(_ look: Look, _ skyLight: [CleanSkyGrid], _ ground: CleanSkyPlane?, _ grain: CleanSkyPlane) throws -> Clouds {
        let size = sizes.clouds, margin = 80, side = size + 2 * margin, count = side * side
        let across = (halfWidth + size - 1) / size, down = (halfHeight + size - 1) / size
        let result = Clouds(
            light: CleanSkyPlane(smallWidth, smallHeight), red: CleanSkyPlane(smallWidth, smallHeight), blue: CleanSkyPlane(smallWidth, smallHeight)
        )
        let hidden = ground.map { skyBehind($0, look, skyLight) }
        let kernels = Dictionary(uniqueKeysWithValues: [0.6, 0.8, 2.5, 3, 3.5, 4, 5, 14].map { ($0, CleanSkyKernel($0)) } as [(Float, CleanSkyKernel)])
        try work.parts(across * down, steps: 4, planes: 11, size: side) { [self] part, planes in
            let x0 = part % across * size - margin, y0 = part / across * size - margin
            let colors = planes[0..<3], light = planes[3].pixels, noise = planes[4].pixels
            let under = planes[5], work = planes[6], scratch = planes[7], star = planes[8], hole = planes[9], share = planes[10]
            try readHalf(x: x0, y: y0, into: colors)
            for y in 0..<side {
                let row = y * side, line = scratch.pixels
                for channel in 0..<3 {
                    let to = colors[channel].pixels + row
                    let v = min(max(0, y0 + y), halfHeight - 1)
                    skyLight[channel].row(Float(2 * v) + 1, from: Float(2 * x0) + 1, step: 2, last: Float(width) - 0.5, count: side, into: line)
                    for x in 0..<side { to[x] -= line[x] }
                }
                stretch(grain, y: y0 + y, x: x0, count: side, scale: 2, into: noise + row)
                guard let hidden else { continue }
                let open = work.pixels
                stretch(hidden.open, y: y0 + y, x: x0, count: side, scale: 2, into: open)
                for channel in 0..<3 {
                    stretch(hidden.colors[channel], y: y0 + y, x: x0, count: side, scale: 2, into: line)
                    let to = colors[channel].pixels + row
                    for x in 0..<side { to[x] = to[x] * open[x] + line[x] * (1 - open[x]) }
                }
            }
            let red = colors[0].pixels, green = colors[1].pixels, blue = colors[2].pixels
            for i in 0..<count { light[i] = red[i] / 4 + green[i] / 2 + blue[i] / 4 }

            // What stands out is cut off a few times over. That leaves the
            // clouds, a little below the stars.
            planes[3].blur(kernels[5]!, scratch, into: under)
            for (step, width) in ([5, 4, 3, 3, 2.5, 2.5] as [Float]).enumerated() {
                let limit: Float = step < 3 ? 1.6 : 1.2
                for i in 0..<count { work.pixels[i] = min(light[i], under.pixels[i] + limit * noise[i]) }
                work.blur(kernels[width]!, scratch, into: under)
            }
            for i in 0..<count { work.pixels[i] = light[i] - under.pixels[i] }
            work.blur(kernels[0.6]!, scratch, into: work)
            for i in 0..<count { work.pixels[i] = cleanSkyStep(work.pixels[i] / (noise[i] * 0.7), 1.6, 3.4) }
            work.spread(1, scratch, into: star)
            star.blur(kernels[0.8]!, scratch, into: star)
            for i in 0..<count { star.pixels[i] = min(1, star.pixels[i] * 1.2) }

            let hasHoles = cutHoles(look.stars, x0: x0, y0: y0, into: hole)
            if hasHoles {
                for i in 0..<count { work.pixels[i] = 1 - hole.pixels[i] }
                work.blur(kernels[14]!, scratch, into: share)
            }
            for plane in colors {
                let color = plane.pixels
                plane.blur(kernels[5]!, scratch, into: under)
                for width in [5, 4, 3.5, 3, 3] as [Float] {
                    // One colour has twice the noise of the light.
                    for i in 0..<count { work.pixels[i] = min(color[i], under.pixels[i] + 3.08 * noise[i]) }
                    work.blur(kernels[width]!, scratch, into: under)
                }
                for i in 0..<count { color[i] = color[i] * (1 - star.pixels[i]) + under.pixels[i] * star.pixels[i] }
                guard hasHoles else { continue }
                for i in 0..<count { color[i] *= 1 - hole.pixels[i] }
                plane.blur(kernels[14]!, scratch, into: work)
                for i in 0..<count { color[i] += hole.pixels[i] * work.pixels[i] / max(share.pixels[i], 1e-3) }
            }
            for y in stride(from: margin, to: margin + min(size, 2 * smallHeight - y0 - margin), by: 2) {
                for x in stride(from: margin, to: margin + min(size, 2 * smallWidth - x0 - margin), by: 2) {
                    let i = y * side + x, at = (y0 + y) / 2 * smallWidth + (x0 + x) / 2
                    let r = (red[i] + red[i + 1] + red[i + side] + red[i + side + 1]) / 4
                    let g = (green[i] + green[i + 1] + green[i + side] + green[i + side + 1]) / 4
                    let b = (blue[i] + blue[i + 1] + blue[i + side] + blue[i + side + 1]) / 4
                    result.light.pixels[at] = r / 4 + g / 2 + b / 4
                    result.red.pixels[at] = r - g
                    result.blue.pixels[at] = b - g
                }
            }
        }
        return result
    }

    /// The brightest stars light up what is around them. They get a hole as
    /// wide as that, which is filled from its edge.
    private func cutHoles(_ stars: [BrightStar], x0: Int, y0: Int, into hole: CleanSkyPlane) -> Bool {
        let side = hole.width
        var found = false
        for star in stars {
            let radius = min(34, max(7, 9 * pow(max(0, star.light) / 3e5, 0.42))), x = star.place.x - Float(x0), y = star.place.y - Float(y0)
            guard x > -2 * radius, y > -2 * radius, x < Float(side) + 2 * radius, y < Float(side) + 2 * radius else { continue }
            if !found { hole.pixels.update(repeating: 0, count: hole.count) }
            found = true
            func range(_ center: Float) -> Range<Int> { max(0, Int(center - 2 * radius))..<max(0, min(side, Int(center + 2 * radius))) }
            for v in range(y) where !range(x).isEmpty {
                for u in range(x) {
                    let distance = hypot(Float(u) - x, Float(v) - y), i = v * side + u
                    hole.pixels[i] = max(hole.pixels[i], 1 - cleanSkyStep(distance, radius * 0.8, radius * 1.4))
                }
            }
        }
        return found
    }

    /// Goes on with the sky behind the ground, so that the smoothing does not
    /// mix both along the ridge.
    private func skyBehind(_ ground: CleanSkyPlane, _ look: Look, _ skyLight: [CleanSkyGrid]) -> (open: CleanSkyPlane, colors: [CleanSkyPlane]) {
        let w = smallWidth, h = smallHeight, hidden = CleanSkyPlane(w, h), open = CleanSkyPlane(w, h)
        hidden.fill { ground.pixels[$0] > 0.01 ? 1 : 0 }
        hidden.spread(3, CleanSkyPlane(w, h), into: open)
        open.fill { 1 - open.pixels[$0] }
        let widths: [Float] = [3, 10, 30, 100], shares = widths.map { open.blurred($0) }
        let colors = (0..<3).map { channel -> CleanSkyPlane in
            let color = CleanSkyPlane(w, h), from = look.small[channel]
            stackRows(h) { rows in
                for y in rows {
                    let to = color.pixels + y * w
                    skyLight[channel].row(Float(4 * y + 2), from: 2, step: 4, count: w, into: to)
                    for x in 0..<w { to[x] = (from.pixels[y * w + x] - to[x]) * open.pixels[y * w + x] }
                }
            }
            // From close by where there is enough sky, otherwise from farther away.
            let near = widths.map { color.blurred($0) }
            color.fill { i in
                if open.pixels[i] >= 0.5 { return color.pixels[i] }
                guard let k = widths.indices.first(where: { shares[$0].pixels[i] > 0.03 }) else { return color.pixels[i] }
                return near[k].pixels[i] / shares[k].pixels[i]
            }
            return color
        }
        return (open, colors)
    }

    // MARK: - Noise

    func quiet(_ clouds: Clouds, _ noise: CleanSkyPlane) -> Clouds {
        Clouds(light: clouds.light.blurred(2), red: quietColor(clouds.red, noise), blue: quietColor(clouds.blue, noise))
    }

    /// Spots of colour come in every size. Of each size only what is stronger
    /// than the noise of that size stays.
    private func quietColor(_ color: CleanSkyPlane, _ noise: CleanSkyPlane) -> CleanSkyPlane {
        let result = CleanSkyPlane(smallWidth, smallHeight)
        // Finer than eight pixels there is nothing but noise.
        var rest = color.blurred(2.236)
        for (width, limit, calm) in [(4, 3, 0.4), (8, 2.4, 0.35), (16, 1.8, 0.3), (32, 1.2, 0.2)] as [(Float, Float, Double)] {
            let layer = rest, wider = layer.blurred(width), power = CleanSkyPlane(smallWidth, smallHeight)
            layer.fill { layer.pixels[$0] - wider.pixels[$0] }
            power.fill { i in
                let value = layer.pixels[i] / noise.pixels[i]
                return value * value
            }
            // The calmest places show how strong the noise of this size is.
            let around = power.blurred(3 * width), usual = limit * around.percentile(calm)
            result.fill { result.pixels[$0] + layer.pixels[$0] * max(0, 1 - usual / max(around.pixels[$0], 1e-9)) }
            rest = wider
        }
        let widest = rest
        result.fill { result.pixels[$0] + widest.pixels[$0] }
        return result
    }

    // MARK: - Colour

    /// The finished clouds in red, green and blue, at a quarter of the size.
    func colors(_ quiet: Clouds, _ unit: Float) -> [CleanSkyPlane] {
        let w = smallWidth, h = smallHeight, pedestal = Self.pedestal(unit)
        let light = quiet.light.copy(), red = quiet.red.copy(), blue = quiet.blue.copy(), wide = quiet.light.blurred(5)
        // The dark sky between the clouds has no colour of its own.
        let weight = CleanSkyPlane(w, h)
        weight.fill { 1.1 * (0.35 + 0.65 * cleanSkyStep(wide.pixels[$0], 5 * unit, 42 * unit)) }
        red.fill { red.pixels[$0] * weight.pixels[$0] }
        blue.fill { blue.pixels[$0] * weight.pixels[$0] }
        let wideRed = red.blurred(42.5), wideBlue = blue.blurred(42.5), result = (0..<3).map { _ in CleanSkyPlane(w, h) }
        let border = Float(max(w, h)) / 1752
        stackRows(h) { rows in
            for y in rows {
                for x in 0..<w {
                    let i = y * w + x
                    var r = red.pixels[i], b = blue.pixels[i], all = light.pixels[i]
                    // The lens leaves broad spots of colour at the edges of the
                    // photo. An aurora is no such spot.
                    var edge = 1 - cleanSkyStep(Float(min(min(y, h - 1 - y), min(x, w - 1 - x))), 37.5 * border, 225 * border)
                    edge *= 1 - cleanSkyStep(-max(r, b) / max(all + pedestal, 1), 0.05, 0.15)
                    r += (0.7 * wideRed.pixels[i] - r) * edge
                    b += (0.7 * wideBlue.pixels[i] - b) * edge
                    // Nothing in the sky is as magenta as noise makes it.
                    let magenta = 0.55 * max(0, min(r, b))
                    r -= 0.4 * magenta
                    b -= 1.3 * magenta
                    // A strong aurora is eased in, so that no colour runs out
                    // of range and leaves an edge.
                    let strength = max(-max(r, b), 0) / max(all - r / 4 - b / 4 + pedestal, 1), knee: Float = 0.175
                    let eased = strength > knee ? (knee + knee * tanh((strength - knee) / knee)) / strength : 1
                    let calm = 1 - 0.32 * cleanSkyStep(strength, 0.1, 0.42)
                    r *= eased * calm
                    b *= eased * calm * (1 - 0.08 * cleanSkyStep(strength, 0.08, 0.4))
                    all *= calm
                    // The darker it is, the sooner the lowest colour ends at 0.
                    let lowest = max(-min(r, b), 0) / max(all - r / 4 - b / 4 + pedestal, 1)
                    let most = 0.47 * (1 - exp(-max(0, (all + pedestal) / unit - 70) / 120)), part = lowest / max(most, 0.12)
                    if part > 0.8 {
                        let kept = (0.8 + 0.2 * tanh((part - 0.8) / 0.2)) / part
                        (r, b) = (r * kept, b * kept)
                    }
                    light.pixels[i] = all
                    let green = all - r / 4 - b / 4
                    result[0].pixels[i] = green + r
                    result[1].pixels[i] = green
                    result[2].pixels[i] = green + b
                }
            }
        }
        // A little more contrast between bright and dark clouds.
        for color in result {
            let around = color.blurred(60)
            color.fill { color.pixels[$0] + 0.45 * (color.pixels[$0] - around.pixels[$0]) * cleanSkyStep(light.pixels[$0], 0, 60 * unit) }
        }
        return result
    }

    /// Bright like a finished photo, worked out from the clouds alone.
    func adjustments(_ brightness: Brightness) -> PhotoAdjustments {
        var result = PhotoAdjustments()
        result.exposure = brightness.exposure(1 - Float(options.skyLight))
        result.highlights = -30
        result.saturation = 8
        result.advancedToneCurve.points = [(0, 0), (0.15, 0.085), (0.28, 0.27), (0.45, 0.55), (1, 1)].map { ToneCurvePoint(x: $0.0, y: $0.1) }
        return result
    }
}
