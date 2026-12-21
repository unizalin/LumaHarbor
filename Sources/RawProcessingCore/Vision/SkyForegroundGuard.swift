import CoreVideo
import Foundation

/// Applies a conservative image-evidence check to a class-ID sky mask.
///
/// The guard only removes mask pixels that continue a stable, non-sky colour
/// across the sky boundary. It never changes the BGRA input or asks the model
/// for another prediction.
enum SkyForegroundGuard {
    static let revision = "foreground-guard-v1"

    private struct RGB: Sendable {
        let red: Int
        let green: Int
        let blue: Int
    }

    private static let directions = [(x: -1, y: 0), (x: 1, y: 0), (x: 0, y: -1), (x: 0, y: 1)]
    private static let minimumComponentExtent = 3
    private static let minimumComponentArea = 9
    private static let seedNeighbourDistance = 30
    private static let continuityDistance = 52
    private static let minimumSkyContrast = 12
    private static let componentColourStep = 24

    static func suppressForeground(in pixels: CVPixelBuffer, mask: SkyCoarseMask) -> SkyCoarseMask {
        guard CVPixelBufferGetWidth(pixels) == mask.width,
              CVPixelBufferGetHeight(pixels) == mask.height,
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetBytesPerRow(pixels) >= mask.width * 4,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return mask }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixels) else { return mask }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixels)
        let base = baseAddress.assumingMemoryBound(to: UInt8.self)
        var colours = [RGB](repeating: RGB(red: 0, green: 0, blue: 0), count: mask.pixels.count)
        for y in 0..<mask.height {
            let row = base.advanced(by: y * bytesPerRow)
            for x in 0..<mask.width {
                let pixel = row.advanced(by: x * 4)
                colours[y * mask.width + x] = RGB(red: Int(pixel[2]), green: Int(pixel[1]), blue: Int(pixel[0]))
            }
        }
        return suppressForeground(mask: mask, colours: colours)
    }

    static func suppressForeground(mask: SkyCoarseMask, bgra: [UInt8], bytesPerRow: Int) -> SkyCoarseMask {
        guard bytesPerRow >= mask.width * 4,
              bgra.count >= bytesPerRow * mask.height else { return mask }
        var colours = [RGB](repeating: RGB(red: 0, green: 0, blue: 0), count: mask.pixels.count)
        for y in 0..<mask.height {
            let row = y * bytesPerRow
            for x in 0..<mask.width {
                let offset = row + x * 4
                colours[y * mask.width + x] = RGB(red: Int(bgra[offset + 2]), green: Int(bgra[offset + 1]), blue: Int(bgra[offset]))
            }
        }
        return suppressForeground(mask: mask, colours: colours)
    }

    private static func suppressForeground(mask: SkyCoarseMask, colours: [RGB]) -> SkyCoarseMask {
        let width = mask.width
        let height = mask.height
        let count = width * height
        // Bound a connected false label without assuming a fixed photo scale.
        // The limit is deliberately wider than a thin roof edge or window gap.
        let growthLimit = max(32, min(width, height) / 6)
        let minimumEdgeRun = max(4, min(width, height) / 30)
        var foregroundComponent = [Int](repeating: -1, count: count)
        var foregroundComponentSizes = [Int]()
        var foregroundComponentCount = 0
        for start in 0..<count where mask.pixels[start] < SkyCoarseMask.presenceThreshold && foregroundComponent[start] < 0 {
            var pending = [start]
            foregroundComponent[start] = foregroundComponentCount
            var componentSize = 0
            while let index = pending.popLast() {
                let x = index % width
                let y = index / width
                componentSize += 1
                for direction in directions {
                    let nx = x + direction.x
                    let ny = y + direction.y
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let neighbour = ny * width + nx
                    guard mask.pixels[neighbour] < SkyCoarseMask.presenceThreshold,
                          foregroundComponent[neighbour] < 0 else { continue }
                    foregroundComponent[neighbour] = foregroundComponentCount
                    pending.append(neighbour)
                }
            }
            foregroundComponentSizes.append(componentSize)
            foregroundComponentCount += 1
        }
        var stableSeeds = [Bool](repeating: false, count: count)

        for y in 0..<height {
            for x in 0..<width where mask.value(x: x, y: y) < SkyCoarseMask.presenceThreshold {
                let index = y * width + x
                guard foregroundComponentSizes[foregroundComponent[index]] >= 9 else { continue }
                var support = 0
                for direction in directions {
                    let nx = x + direction.x
                    let ny = y + direction.y
                    guard nx >= 0, nx < width, ny >= 0, ny < height,
                          mask.value(x: nx, y: ny) < SkyCoarseMask.presenceThreshold else { continue }
                    if colourDistance(colours[index], colours[ny * width + nx]) <= seedNeighbourDistance {
                        support += 1
                    }
                }
                stableSeeds[index] = support >= 2
            }
        }

        // Grow from all stable foreground boundary pixels at once. The owner
        // keeps the seed colour fixed, so a gradual sky transition cannot turn
        // into a foreground label merely because each adjacent pair is close.
        var owner = [Int](repeating: -1, count: count)
        var distance = [Int](repeating: Int.max, count: count)
        var pending = [Int]()
        for y in 0..<height {
            for x in 0..<width where stableSeeds[y * width + x] {
                let seedIndex = y * width + x
                for direction in directions {
                    let nx = x + direction.x
                    let ny = y + direction.y
                    guard nx >= 0, nx < width, ny >= 0, ny < height,
                          mask.value(x: nx, y: ny) >= SkyCoarseMask.presenceThreshold else { continue }
                    let neighbour = ny * width + nx
                    guard colourDistance(colours[seedIndex], colours[neighbour]) <= continuityDistance else { continue }
                    if distance[neighbour] > 1 {
                        owner[neighbour] = seedIndex
                        distance[neighbour] = 1
                        pending.append(neighbour)
                    }
                }
            }
        }
        var head = 0
        while head < pending.count {
            let index = pending[head]
            head += 1
            guard distance[index] < growthLimit else { continue }
            let x = index % width
            let y = index / width
            let seed = colours[owner[index]]
            for direction in directions {
                let nx = x + direction.x
                let ny = y + direction.y
                guard nx >= 0, nx < width, ny >= 0, ny < height,
                      mask.value(x: nx, y: ny) >= SkyCoarseMask.presenceThreshold else { continue }
                let neighbour = ny * width + nx
                guard colourDistance(seed, colours[neighbour]) <= continuityDistance else { continue }
                let nextDistance = distance[index] + 1
                if nextDistance < distance[neighbour] {
                    owner[neighbour] = owner[index]
                    distance[neighbour] = nextDistance
                    pending.append(neighbour)
                }
            }
        }
        let candidate = owner.map { $0 >= 0 }

        var output = mask.pixels
        var visited = [Bool](repeating: false, count: count)
        for start in 0..<count where candidate[start] && !visited[start] {
            var component = [Int]()
            var pending = [start]
            visited[start] = true
            while let index = pending.popLast() {
                component.append(index)
                let x = index % width
                let y = index / width
                for direction in directions {
                    let nx = x + direction.x
                    let ny = y + direction.y
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let neighbour = ny * width + nx
                    guard candidate[neighbour], !visited[neighbour],
                          colourDistance(colours[index], colours[neighbour]) <= componentColourStep else { continue }
                    visited[neighbour] = true
                    pending.append(neighbour)
                }
            }
            let minX = component.map { $0 % width }.min() ?? 0
            let maxX = component.map { $0 % width }.max() ?? 0
            let minY = component.map { $0 / width }.min() ?? 0
            let maxY = component.map { $0 / width }.max() ?? 0
            var supportSeedIndices = Set<Int>()
            for index in component {
                let x = index % width
                let y = index / width
                for direction in directions {
                    let nx = x + direction.x
                    let ny = y + direction.y
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let neighbour = ny * width + nx
                    if stableSeeds[neighbour] { supportSeedIndices.insert(neighbour) }
                }
            }
            var skyBoundaryEdges = 0
            var strongSkyBoundaryEdges = 0
            var horizontalBoundary = Set<Int>()
            var verticalBoundary = Set<Int>()
            for index in component {
                let x = index % width
                let y = index / width
                for direction in directions {
                    let nx = x + direction.x
                    let ny = y + direction.y
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let neighbour = ny * width + nx
                    guard mask.value(x: nx, y: ny) >= SkyCoarseMask.presenceThreshold,
                          !candidate[neighbour] || colourDistance(colours[index], colours[neighbour]) > componentColourStep else {
                        continue
                    }
                    skyBoundaryEdges += 1
                    if colourDistance(colours[index], colours[neighbour]) >= minimumSkyContrast {
                        strongSkyBoundaryEdges += 1
                        if direction.x == 0 {
                            horizontalBoundary.insert(index)
                        } else {
                            verticalBoundary.insert(index)
                        }
                    }
                }
            }
            var longestHorizontalRun = 0
            for y in minY...maxY {
                var run = 0
                for x in minX...maxX {
                    if horizontalBoundary.contains(y * width + x) {
                        run += 1
                        longestHorizontalRun = max(longestHorizontalRun, run)
                    } else {
                        run = 0
                    }
                }
            }
            var longestVerticalRun = 0
            for x in minX...maxX {
                var run = 0
                for y in minY...maxY {
                    if verticalBoundary.contains(y * width + x) {
                        run += 1
                        longestVerticalRun = max(longestVerticalRun, run)
                    } else {
                        run = 0
                    }
                }
            }
            guard component.count >= minimumComponentArea,
                  maxX - minX + 1 >= minimumComponentExtent,
                  maxY - minY + 1 >= minimumComponentExtent,
                  minX > 0, maxX < width - 1,
                  minY > 0, maxY < height - 1,
                  supportSeedIndices.count >= 2,
                  skyBoundaryEdges > 0,
                  strongSkyBoundaryEdges == skyBoundaryEdges,
                  longestHorizontalRun >= minimumEdgeRun,
                  longestVerticalRun >= minimumEdgeRun else { continue }
            for index in component { output[index] = 0 }
        }
        return SkyCoarseMask(width: width, height: height, pixels: output)
    }

    /// Uses all channels and chroma differences. A luminance-only match is not
    /// enough to classify a foreground continuation as a false sky label.
    private static func colourDistance(_ lhs: RGB, _ rhs: RGB) -> Int {
        let red = abs(lhs.red - rhs.red)
        let green = abs(lhs.green - rhs.green)
        let blue = abs(lhs.blue - rhs.blue)
        let chroma = abs((lhs.red - lhs.green) - (rhs.red - rhs.green))
            + abs((lhs.green - lhs.blue) - (rhs.green - rhs.blue))
        return max(red, max(green, blue)) + chroma / 2
    }
}
