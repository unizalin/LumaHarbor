import Foundation
import simd

/// What the photos of a stack are good for, found out before stacking.
public struct StarStackPlan: Sendable {
    public enum SkipReason: Equatable, Sendable {
        case unreadable
        /// The result of an earlier stacking.
        case alreadyStacked
        /// Another camera, focal length, size or orientation than the others.
        case differentPhoto
        /// Clouds, or a photo without stars.
        case fewStars
        /// The camera shook, or the exposure was much longer.
        case longStars
        case noMatch
        /// From before or after the camera was moved, unlike most of the
        /// photos, or moved while the photo was taken.
        case cameraMoved
    }

    public struct Frame: Sendable {
        public let url: URL
        public let metadata: RawMetadata?
        public internal(set) var skipReason: SkipReason?
        /// To one of the frames, the same for all.
        package internal(set) var transform: StackTransform?
        /// Whether its place in the sky is known, so that the user may add it
        /// although it was left out.
        public var canBeStacked: Bool { transform != nil }
    }

    /// Sorted by capture time.
    public internal(set) var frames: [Frame]
    public let referenceIndex: Int
    /// Without a border between sky and ground everything follows the stars.
    public var findsGround: Bool { sky != nil }
    public var usableCount: Int { frames.filter { $0.skipReason == nil }.count }

    package let width: Int
    package let height: Int
    package let sky: StackPlane?
    /// Whether lamps shine in some of the photos. Nobody looks for them when
    /// it is not known where the ground is. Of 48 photos and more only some
    /// are looked at.
    let hasLamps: Bool
    var small: StarStackSmallFrames?

    /// How large the finished file will be.
    public var fileByteCount: Int64 { Int64(LinearDNG.byteCount(width: width, height: height)) }

    /// The photos to stack.
    /// - Parameter photos: What the user chose, `nil` for all good ones.
    func frames(using photos: Set<URL>?) -> [Frame] {
        frames.filter { $0.canBeStacked && (photos?.contains($0.url) ?? ($0.skipReason == nil)) }
    }

    /// The photo that all others are aligned to. When the user took it out,
    /// the one in the middle takes over.
    public func reference(using photos: Set<URL>? = nil) -> URL? {
        let left = frames(using: photos)
        return left.isEmpty ? nil : left[middle(of: left)].url
    }

    func middle(of left: [Frame]) -> Int { left.firstIndex { $0.url == frames[referenceIndex].url } ?? left.count / 2 }

    /// The same plan for the small copies.
    var shrunk: StarStackPlan? {
        guard let small, let size = small.images.values.first else { return nil }
        var frames = frames
        for index in frames.indices { frames[index].transform = frames[index].transform?.shrunk(by: small.scale) }
        return StarStackPlan(frames: frames, referenceIndex: referenceIndex, width: size.width, height: size.height, sky: sky, hasLamps: hasLamps)
    }

    /// Fewer frames cannot tell a satellite from a star.
    public static let minimumCount = 3
}

public enum StarStackError: Error, Equatable, Sendable {
    /// Fewer than three photos fit together.
    case tooFewPhotos(usable: Int)
    case unreadable(path: String)
    case folderUnavailable(path: String)
    case folderNotWritable(path: String)
    case notEnoughSpace(neededBytes: Int64)
    case noFreeName
    /// The drive was taken out, or something else that nobody can foresee.
    case writeFailed
}

struct StarStackPlanner {
    let reader: any StackFrameReading
    /// Memory for small copies of the photos, 0 for none.
    var smallBytes = 0

    func plan(_ urls: [URL], progress: @Sendable (Int, Int) -> Void) async throws -> StarStackPlan {
        var frames = urls.map { url in
            let metadata = try? reader.metadata(of: url)
            let reason: StarStackPlan.SkipReason? = metadata == nil ? .unreadable : reader.isStacked(url) ? .alreadyStacked : nil
            return StarStackPlan.Frame(url: url, metadata: metadata, skipReason: reason)
        }
        frames.sort {
            ($0.metadata?.captureDate ?? .distantPast, $0.url.lastPathComponent) < ($1.metadata?.captureDate ?? .distantPast, $1.url.lastPathComponent)
        }
        skipOddOnes(&frames)
        try requireEnough(frames)

        // The stars of every frame.
        var stars = [[StackStar]](repeating: [], count: frames.count)
        var size: (width: Int, height: Int)?, small: StarStackSmallFrames?
        let count = usable(frames).count
        for index in frames.indices where frames[index].skipReason == nil {
            try Task.checkCancellation()
            do {
                let image = try reader.frame(at: frames[index].url, halfSize: true)
                if size == nil { size = (image.width, image.height) }
                guard let size, size == (image.width, image.height) else { frames[index].skipReason = .differentPhoto; continue }
                stars[index] = StarFinder.stars(in: image.light(), scale: 2)
                if smallBytes > 0 {
                    if small == nil { small = StarStackSmallFrames(width: size.width, height: size.height, count: count, bytes: smallBytes) }
                    small!.images[frames[index].url] = image.shrunk(by: small!.scale / 2)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                frames[index].skipReason = .unreadable
            }
            if index + 1 < frames.count { progress(index + 1, frames.count) }
        }
        // Also when the last photos are left out: the next part begins.
        progress(frames.count, frames.count)
        try requireEnough(frames)
        guard let size else { throw StarStackError.tooFewPhotos(usable: 0) }
        let width = size.width * 2, height = size.height * 2

        // The photo in the middle shows where the sky is. When it turns out to
        // be a bad one, another photo has to, because its sky was elsewhere.
        let readable = frames, allStars = stars, indexes = usable(frames)
        var left = middleFirst(indexes), sky: StackPlane?, reference = left[0], seen = reference
        for _ in 0..<3 {
            seen = left.removeFirst()
            (frames, stars) = (readable, allStars)
            sky = try await horizon(in: frames[seen].url)
            // Lights and textures on the ground are no stars.
            if let sky {
                for index in stars.indices {
                    stars[index] = stars[index].filter { sky.value(at: $0.position, width: width, height: height) > 0.5 }
                }
            }
            for (index, moving) in zip(indexes, StarFinder.withoutFixedPoints(indexes.map { stars[$0] }, tolerance: 1.5)) { stars[index] = moving }
            skipCloudyOnes(&frames, stars)
            if usable(frames).count >= StarStackPlan.minimumCount {
                reference = try align(&frames, stars, StackMatcher(width: width, height: height))
                if frames[seen].skipReason == nil { break }
                if left.contains(reference) { left = [reference] + left.filter { $0 != reference } }
            }
            if left.isEmpty { break }
        }
        try requireEnough(frames)
        if frames[seen].skipReason != nil,
           let other = ([reference] + left).first(where: { left.contains($0) && frames[$0].skipReason == nil }) {
            sky = try await horizon(in: frames[other].url)
        }
        var hasLamps = false
        if var found = sky {
            let (still, quiet, isLit) = try lookAround(found, frames, reference, width: size.width, height: size.height)
            if quiet != reference {
                reference = quiet
                // A person with a lamp may look like ground.
                found = try await horizon(in: frames[quiet].url) ?? found
            }
            (sky, hasLamps) = try refine(found, still, frames, reference, width: size.width, height: size.height)
            hasLamps = hasLamps || isLit
        }
        // Nobody can look at a photo that does not fit.
        for frame in frames where !frame.canBeStacked { small?.images[frame.url] = nil }
        return StarStackPlan(frames: frames, referenceIndex: reference, width: width, height: height, sky: sky, hasLamps: hasLamps, small: small)
    }

    // MARK: - Steps

    /// The sky of a photo, `nil` when it does not show both sky and ground.
    private func horizon(in url: URL) async throws -> StackPlane? {
        do {
            guard let sky = try await reader.sky(in: url),
                  sky.pixels.contains(where: { $0 > 0.5 }), sky.pixels.contains(where: { $0 < 0.5 }) else { return nil }
            return sky
        } catch is CancellationError { throw CancellationError() } catch { throw StarStackError.unreadable(path: url.path) }
    }

    /// Half the size, after everything was read once. A drive may be gone now.
    private func half(of url: URL, width: Int, height: Int) throws -> StackImage {
        try Task.checkCancellation()
        do {
            let image = try reader.frame(at: url, halfSize: true)
            if image.width == width, image.height == height { return image }
        } catch is CancellationError { throw CancellationError() } catch {}
        throw StarStackError.unreadable(path: url.path)
    }

    private func middleFirst(_ indexes: [Int]) -> [Int] {
        let middle = indexes[indexes.count / 2]
        return indexes.sorted { (abs($0 - middle), $0) < (abs($1 - middle), $1) }
    }

    /// Looks at the photos next to the reference.
    /// - Returns: The brightness of what does not move, which photo is the
    ///   better reference, and whether any has a lamp. The others take their
    ///   light from the reference, so a lamp that shines in it alone would
    ///   shine in the result.
    private func lookAround(
        _ sky: StackPlane, _ frames: [StarStackPlan.Frame], _ reference: Int, width: Int, height: Int
    ) throws -> (still: StackPlane, quiet: Int, isLit: Bool) {
        // A few photos have little noise, and their stars are in other places.
        let near = usable(frames).sorted { (abs($0 - reference), $0) < (abs($1 - reference), $1) }.prefix(5)
        var sum = [Float](repeating: 0, count: width * height), most = [Float](repeating: -.greatestFiniteMagnitude, count: width * height)
        var light: StackSkyLight?, differences: [Int: StackSkyLight.Difference] = [:]
        for index in near {
            let image = try half(of: frames[index].url, width: width, height: height), plane = image.light()
            for i in sum.indices {
                sum[i] += plane.pixels[i]
                most[i] = max(most[i], plane.pixels[i])
            }
            if index == reference {
                light = StackSkyLight(reference: image, sky: sky)
            } else if let transform = frames[index].transform, let origin = frames[reference].transform {
                let grid = StackWarpGrid(origin.followed(by: transform.inverse).halfSize, width: width, height: height)
                differences[index] = light?.difference(to: image, grid: grid)
            }
        }
        for i in sum.indices { sum[i] = (sum[i] - most[i]) / Float(near.count - 1) }
        let still = StackPlane(width: width, height: height, pixels: sum)
        guard differences.values.contains(where: \.hasLamp) else { return (still, reference, false) }
        // What most of the others do not have is the lamp of the reference.
        var votes: [Int: Int] = [:]
        for cell in differences.values.map(\.unlike).joined() { votes[cell, default: 0] += 1 }
        let own = Set(votes.filter { $0.value * 2 > differences.count }.keys)
        var cells = differences.mapValues { $0.unlike.symmetricDifference(own) }
        cells[reference] = own
        return (still, near.min { cells[$0]!.count < cells[$1]!.count }!, true)
    }

    /// - Returns: The sky up to the real ridge, and whether one of the photos
    ///   that it looks at has a lamp.
    private func refine(
        _ sky: StackPlane, _ still: StackPlane, _ frames: [StarStackPlan.Frame], _ reference: Int, width: Int, height: Int
    ) throws -> (sky: StackPlane, hasLamps: Bool) {
        let indexes = usable(frames), border = StackSkyBorder.snapped(sky, to: still)
        let finder = StackGroundFinder(width: width, height: height, sky: border)
        let first = try half(of: frames[reference].url, width: width, height: height), light = StackSkyLight(reference: first, sky: border)
        var unlike: Set<Int> = [], lit: StackSkyLight.Difference?
        // This many show clearly what moves.
        let step = max(1, indexes.count / 24)
        for index in stride(from: 0, to: indexes.count, by: step).map({ indexes[$0] }) {
            guard let transform = frames[index].transform, let origin = frames[reference].transform else { continue }
            let way = origin.followed(by: transform.inverse)
            let image = index == reference ? first : try half(of: frames[index].url, width: width, height: height)
            finder.add(image.light(), transform: way)
            guard index != reference else { continue }
            let difference = light.difference(to: image, grid: StackWarpGrid(way.halfSize, width: width, height: height))
            unlike.formUnion(difference.unlike)
            if difference.hasLamp { lit = difference }
        }
        return (finder.refined(except: lit.map { StackSkyLight.Lamps(unlike, of: $0) }), lit != nil)
    }

    private func usable(_ frames: [StarStackPlan.Frame]) -> [Int] { frames.indices.filter { frames[$0].skipReason == nil } }

    private func requireEnough(_ frames: [StarStackPlan.Frame]) throws {
        let count = usable(frames).count
        if count < StarStackPlan.minimumCount { throw StarStackError.tooFewPhotos(usable: count) }
    }

    /// Keeps the largest set of photos from one camera with one setting.
    private func skipOddOnes(_ frames: inout [StarStackPlan.Frame]) {
        func kind(_ metadata: RawMetadata) -> String {
            let size = metadata.uprightPixelSize
            return [
                metadata.cameraDisplayName ?? "", "\(size.width)x\(size.height)",
                metadata.focalLengthMillimeters.map { String(format: "%.1f", $0) } ?? ""
            ].joined(separator: "|")
        }
        var counts: [String: Int] = [:]
        for case let metadata? in usable(frames).map({ frames[$0].metadata }) { counts[kind(metadata), default: 0] += 1 }
        guard let main = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return }
        for index in usable(frames) {
            if let metadata = frames[index].metadata, kind(metadata) != main { frames[index].skipReason = .differentPhoto }
        }
    }

    private func skipCloudyOnes(_ frames: inout [StarStackPlan.Frame], _ stars: [[StackStar]]) {
        let indexes = usable(frames)
        let count = stackMedian(indexes.map { Float(stars[$0].count) })
        for index in indexes where stars[index].count < StackMatcher.minimumStars || Float(stars[index].count) < count * 0.35 {
            frames[index].skipReason = .fewStars
        }
    }

    /// The photo in the middle has the shortest way to all others. When it is
    /// the bad one itself, one next to it takes its place.
    private func align(_ frames: inout [StarStackPlan.Frame], _ stars: [[StackStar]], _ rough: StackMatcher) throws -> Int {
        var best: (frames: [StarStackPlan.Frame], reference: Int, isGood: Bool, count: Int)?
        for reference in middleFirst(usable(frames)).prefix(5) {
            try Task.checkCancellation()
            var attempt = frames
            let found = align(&attempt, to: reference, stars, rough), count = usable(attempt).count
            if best.map({ found.isGood && !$0.isGood || found.isGood == $0.isGood && count > $0.count }) ?? true {
                best = (attempt, reference, found.isGood, count)
            }
            if found.isGood, found.isLikeMost { break }
        }
        frames = best!.frames
        return best!.reference
    }

    /// Goes from the reference frame outwards, so that each frame starts from
    /// the way the sky moved until the frame before.
    /// - Returns: Whether nothing is wrong with the reference itself, and
    ///   whether most of the others show the same sky.
    private func align(
        _ frames: inout [StarStackPlan.Frame], to reference: Int, _ stars: [[StackStar]], _ rough: StackMatcher
    ) -> (isGood: Bool, isLikeMost: Bool) {
        let indexes = usable(frames)
        let first = matches(indexes, reference, stars, rough)
        let matcher = rough.fittingLens(first.values.compactMap(\.match))
        let second = matcher.lens == rough.lens ? first : matches(indexes, reference, stars, matcher)
        // Only stars that match count: a satellite is a row of long points.
        func isLong(_ length: Float) -> Bool { length > Self.longest(typical) }
        let typical = stackMedian(second.values.compactMap(\.length))
        for index in indexes {
            if let found = second[index] {
                frames[index].transform = found.transform
                if let length = found.length, isLong(length) {
                    frames[index].skipReason = .longStars
                } else if found.strangers > 0.25 {
                    // The camera was turned before the exposure ended.
                    frames[index].skipReason = .cameraMoved
                }
            } else {
                frames[index].skipReason = isLong(stackMedian(stars[index].prefix(200).map(\.elongation))) ? .longStars : .noMatch
            }
        }
        frames[reference].skipReason = nil
        // A push while the photo was taken moves the stars and stretches them.
        // Both together need less proof than long stars alone.
        let isInMainView = skipOtherViews(&frames, reference, matcher) { (second[$0]?.length ?? 0) > typical * 1.25 }
        // Photos that fit nobody have nothing to compare them with.
        let isGood = usable(frames).count >= StarStackPlan.minimumCount && isInMainView && !isLong(second[reference]?.length ?? 0) && second[reference]?.strangers ?? 0 <= 0.25
        return (isGood, second.count * 2 > indexes.count)
    }

    /// The sky turns evenly. When it jumps, somebody moved the camera, and the
    /// ground and the lines of the stars no longer fit together.
    /// - Returns: `false` when the reference is the one from another place.
    private func skipOtherViews(
        _ frames: inout [StarStackPlan.Frame], _ reference: Int, _ matcher: StackMatcher, isStretched: (Int) -> Bool
    ) -> Bool {
        let indexes = usable(frames), w = matcher.identity.center.x * 2, h = matcher.identity.center.y * 2
        let places: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(w, 0), SIMD2(w / 2, h / 2), SIMD2(0, h), SIMD2(w, h)]
        func motion(_ a: Int, _ b: Int) -> (seconds: Double, ways: [SIMD2<Double>])? {
            guard let from = frames[a].transform, let to = frames[b].transform,
                  let start = frames[a].metadata?.captureDate, let end = frames[b].metadata?.captureDate, end > start else { return nil }
            let way = from.followed(by: to.inverse)
            return (end.timeIntervalSince(start), places.map { way($0) - $0 })
        }
        let steps = zip(indexes, indexes.dropFirst()).compactMap { motion($0, $1) }
        guard steps.count == indexes.count - 1 else { return true }
        let speeds = places.indices.map { place in
            let all = steps.map { $0.ways[place] / $0.seconds }
            return SIMD2(Double(stackMedian(all.map { Float($0.x) })), Double(stackMedian(all.map { Float($0.y) })))
        }
        func fits(_ index: Int, after last: Int) -> Bool {
            guard let motion = motion(last, index) else { return false }
            return places.indices.allSatisfy { place in
                let speed = simd_length(speeds[place]), time = motion.seconds
                // The clock of the camera shows whole seconds, and after a pause
                // the way of a star is a curve.
                let allowed = max(1.5, 0.0006 * max(w, h)) + speed * (1 + time * (0.03 + 0.00008 * time))
                return simd_distance(motion.ways[place], speeds[place] * time) <= allowed
            }
        }
        var views = [[indexes[0]]]
        for index in indexes.dropFirst() {
            // One photo out of its place does not end a view, because the next
            // ones may be back in it.
            let fitting = views.indices.filter { fits(index, after: views[$0].last!) }
            if let view = fitting.max(by: { (views[$0].count, $0) < (views[$1].count, $1) }) {
                views[view].append(index)
            } else {
                views.append([index])
            }
        }
        // Without one view for most of the photos nobody can say which is right.
        guard let main = views.max(by: { $0.count < $1.count }), main.count * 2 > indexes.count,
              main.count >= StarStackPlan.minimumCount else { return true }
        guard main.contains(reference) else { return false }
        for index in indexes where !main.contains(index) { frames[index].skipReason = isStretched(index) ? .longStars : .cameraMoved }
        return true
    }

    private struct Alignment {
        var transform: StackTransform
        /// With the reference itself, when enough stars are in both.
        var match: StackMatcher.Match?
        var length: Float?
        /// The share of its bright stars that the other frames do not have.
        var strangers = 0.0
    }

    /// Longer than this is not a star of a photo with stars of this length.
    private static func longest(_ typical: Float) -> Float { typical * 1.35 + 0.1 }

    private func matches(_ indexes: [Int], _ reference: Int, _ stars: [[StackStar]], _ matcher: StackMatcher) -> [Int: Alignment] {
        var result = [reference: Alignment(transform: matcher.identity)]
        var steps: [Int: (last: Int, transform: StackTransform)] = [:]
        let before = Array(indexes.filter { $0 < reference }.reversed()), after = indexes.filter { $0 > reference }
        for side in [before, after] {
            var last = reference
            var step = matcher.identity
            for index in side {
                // To the frame next to it, and from there on to the reference.
                guard let toLast = matcher.match(stars[index], stars[last], guesses: [step, matcher.identity]),
                      let known = result[last]?.transform else { continue }
                step = toLast.transform
                let chained = step.followed(by: known)
                let direct = matcher.match(stars[index], stars[reference], guesses: [chained])
                // Far from the reference few stars are left in both.
                let isGood = (direct?.starCount ?? 0) * 3 >= toLast.starCount
                result[index] = Alignment(
                    transform: isGood ? direct!.transform : chained, match: isGood ? direct : nil, length: toLast.elongation
                )
                steps[index] = (last, step)
                last = index
            }
        }
        // Clouds in one of two frames hide stars, but not in both. Next to the
        // reference the second one is the frame on its other side.
        for (index, step) in steps {
            guard let found = result[index], let length = found.length else { continue }
            func strangers(in other: Int, _ transform: StackTransform) -> Double {
                matcher.strangers(stars[index], in: stars[other], transform, longest: Self.longest(length))
            }
            var shares = [strangers(in: step.last, step.transform)]
            if step.last != reference {
                shares.append(strangers(in: reference, found.transform))
            } else if let other = (index < reference ? after : before).first(where: { result[$0] != nil }), let place = result[other]?.transform {
                shares.append(strangers(in: other, found.transform.followed(by: place.inverse)))
            }
            result[index]?.strangers = shares.min()!
        }
        // The reference is seen from its two neighbours, for the same reason.
        let neighbors = [before, after].compactMap { side in side.first { result[$0] != nil } }
        let seen = neighbors.compactMap { index in
            matcher.match(stars[reference], stars[index], guesses: [result[index]!.transform.inverse]).map { (index, $0) }
        }
        result[reference]?.length = seen.map(\.1.elongation).min()
        result[reference]?.strangers = seen.map { index, match in
            matcher.strangers(stars[reference], in: stars[index], match.transform, longest: Self.longest(match.elongation))
        }.min() ?? 0
        return result
    }
}
