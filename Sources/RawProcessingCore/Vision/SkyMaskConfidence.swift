/// Agreement between two views is a proxy for confidence when the backend
/// returns class IDs. A small contiguous opening is not suspicious on its own.
enum SkyMaskConfidence {
    static let minimumMainRegionFraction = 0.95
    static let smallSkyFraction = 0.05
    static let minimumIntersectionOverUnion = 0.90

    static func isSuspicious(_ mask: SkyCoarseMask) -> Bool {
        var unvisited = mask.pixels.map { $0 >= SkyCoarseMask.presenceThreshold }
        let skyCount = unvisited.reduce(0) { $0 + ($1 ? 1 : 0) }
        guard skyCount > 0, skyCount < unvisited.count else { return false }

        var queue: [Int] = []
        var largest = 0
        var regions = 0
        func enqueue(_ index: Int) {
            guard unvisited[index] else { return }
            unvisited[index] = false
            queue.append(index)
        }
        for index in unvisited.indices where unvisited[index] {
            regions += 1
            queue.removeAll(keepingCapacity: true)
            enqueue(index)
            var cursor = 0
            while cursor < queue.count {
                let pixel = queue[cursor]
                cursor += 1
                let x = pixel % mask.width
                if x > 0 { enqueue(pixel - 1) }
                if x < mask.width - 1 { enqueue(pixel + 1) }
                if pixel >= mask.width { enqueue(pixel - mask.width) }
                if pixel < unvisited.count - mask.width { enqueue(pixel + mask.width) }
            }
            largest = max(largest, queue.count)
        }
        let mainFraction = Double(largest) / Double(skyCount)
        let coverage = Double(skyCount) / Double(mask.pixels.count)
        return mainFraction < minimumMainRegionFraction || (coverage < smallSkyFraction && regions > 1)
    }

    static func agrees(_ first: SkyCoarseMask, with second: SkyCoarseMask) -> Bool {
        guard first.width == second.width, first.height == second.height else { return false }
        var intersection = 0
        var union = 0
        for (lhs, rhs) in zip(first.pixels, second.pixels) {
            let a = lhs >= SkyCoarseMask.presenceThreshold
            let b = rhs >= SkyCoarseMask.presenceThreshold
            if a || b { union += 1 }
            if a && b { intersection += 1 }
        }
        return union == 0 || Double(intersection) / Double(union) >= minimumIntersectionOverUnion
    }
}
