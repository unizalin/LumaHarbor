import Dispatch
import Foundation

/// Memory for many pixels, all zero at first. The system gets it back at once:
/// the normal allocator keeps such large blocks for a while, which a small
/// iPad does not have room for.
final class StackBuffer<T>: @unchecked Sendable {
    let address: UnsafeMutablePointer<T>
    private let byteCount: Int

    init(count: Int) {
        byteCount = max(1, count) * MemoryLayout<T>.stride
        let memory = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let memory, memory != MAP_FAILED else { fatalError("Out of memory") }
        address = memory.bindMemory(to: T.self, capacity: max(1, count))
    }

    deinit { munmap(address, byteCount) }
}

/// A linear picture for stacking: four half floats per pixel, rows top to bottom.
package final class StackImage: @unchecked Sendable {
    package let width: Int
    package let height: Int
    private let buffer: StackBuffer<SIMD4<Float16>>
    package var pixels: UnsafeMutablePointer<SIMD4<Float16>> { buffer.address }
    var count: Int { width * height }

    package init(width: Int, height: Int) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
        buffer = StackBuffer(count: width * height)
    }

    @inline(__always)
    package func value(_ x: Int, _ y: Int) -> SIMD4<Float> { wide(pixels[y * width + x]) }

    /// Bicubic (Catmull-Rom) value between pixels, `nil` too close to the edge.
    /// Pixel centres are whole numbers.
    @inline(__always)
    package func sample(_ x: Float, _ y: Float) -> SIMD4<Float>? {
        guard x >= 1, y >= 1, x < Float(width - 2), y < Float(height - 2) else { return nil }
        let x0 = Int(x), y0 = Int(y)
        let wx = Self.weights(x - Float(x0)), wy = Self.weights(y - Float(y0))
        var result = SIMD4<Float>.zero, darkest = SIMD4<Float>(repeating: .greatestFiniteMagnitude)
        var row = pixels + ((y0 - 1) * width + x0 - 1)
        for j in 0..<4 {
            var line = SIMD4<Float>.zero
            for i in 0..<4 {
                let value = wide(row[i])
                line += value * wx[i]
                darkest.replace(with: value, where: value .< darkest)
            }
            result += line * wy[j]
            row += width
        }
        // Next to a sharp star the curve swings below the sky, which would
        // leave dark points around it.
        result.replace(with: darkest, where: result .< darkest)
        return result
    }

    @inline(__always)
    private static func weights(_ t: Float) -> SIMD4<Float> {
        let t2 = t * t, t3 = t2 * t
        return SIMD4(
            -0.5 * t + t2 - 0.5 * t3,
            1 - 2.5 * t2 + 1.5 * t3,
            0.5 * t + 2 * t2 - 1.5 * t3,
            -0.5 * t2 + 0.5 * t3
        )
    }
}

/// One channel, rows top to bottom.
package struct StackPlane: Sendable {
    package let width: Int
    package let height: Int
    package var pixels: [Float]

    package init(width: Int, height: Int, pixels: [Float]) {
        precondition(pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// The mean of a square around every pixel; the edge pixels repeat.
    func boxBlurred(radius: Int) -> StackPlane {
        var turned = [Float](repeating: 0, count: pixels.count)
        var result = turned
        Self.blurRowsAndTurn(pixels, into: &turned, width: width, height: height, radius: radius)
        Self.blurRowsAndTurn(turned, into: &result, width: height, height: width, radius: radius)
        return StackPlane(width: width, height: height, pixels: result)
    }

    private static func blurRowsAndTurn(
        _ source: [Float], into target: inout [Float], width: Int, height: Int, radius: Int
    ) {
        let scale = 1 / Float(2 * radius + 1)
        source.withUnsafeBufferPointer { source in
            target.withUnsafeMutableBufferPointer { target in
                let input = StackPointer(source.baseAddress!), output = StackMutablePointer(target.baseAddress!)
                stackRows(height) { rows in
                    for y in rows {
                        let row = input.address + y * width
                        var sum = row[0] * Float(radius)
                        for x in 0..<radius { sum += row[min(x, width - 1)] }
                        for x in 0..<width {
                            sum += row[min(x + radius, width - 1)]
                            output.address[x * height + y] = sum * scale
                            sum -= row[max(x - radius, 0)]
                        }
                    }
                }
            }
        }
    }
}

/// Pointers that several rows share. Every row writes to its own part.
struct StackPointer<T>: @unchecked Sendable {
    let address: UnsafePointer<T>
    init(_ address: UnsafePointer<T>) { self.address = address }
}

struct StackMutablePointer<T>: @unchecked Sendable {
    let address: UnsafeMutablePointer<T>
    init(_ address: UnsafeMutablePointer<T>) { self.address = address }
}

/// Runs a part of the rows on every core and returns when all are done.
func stackRows(_ count: Int, chunk: Int = 32, _ body: @Sendable (Range<Int>) -> Void) {
    guard count > 0 else { return }
    DispatchQueue.concurrentPerform(iterations: (count + chunk - 1) / chunk) { part in
        body(part * chunk..<min(count, (part + 1) * chunk))
    }
}

func stackMedian(_ values: [Float]) -> Float {
    guard !values.isEmpty else { return 0 }
    return values.sorted()[values.count / 2]
}

extension StackImage {
    /// The brightness at half the size, for finding stars.
    package func halfSizeLight() -> StackPlane {
        let w = width / 2, h = height / 2
        var result = [Float](repeating: 0, count: w * h)
        result.withUnsafeMutableBufferPointer { result in
            let out = StackMutablePointer(result.baseAddress!)
            stackRows(h) { rows in
                for y in rows {
                    let top = self.pixels + 2 * y * self.width, bottom = top + self.width
                    for x in 0..<w {
                        let a = wide(top[2 * x]) + wide(top[2 * x + 1])
                        let sum = a + wide(bottom[2 * x]) + wide(bottom[2 * x + 1])
                        out.address[y * w + x] = (sum.x + sum.y + sum.z) / 12
                    }
                }
            }
        }
        return StackPlane(width: w, height: h, pixels: result)
    }
}

extension StackImage {
    /// The top left part, or the picture itself when nothing is left over.
    func cropped(width: Int, height: Int) -> StackImage {
        width == self.width && height == self.height ? self : part(width: width, height: height)
    }

    func copy() -> StackImage { part(width: width, height: height) }

    private func part(width: Int, height: Int) -> StackImage {
        let result = StackImage(width: width, height: height)
        for y in 0..<height {
            let row = result.pixels + y * width, source = pixels + min(y, self.height - 1) * self.width
            row.update(from: source, count: min(width, self.width))
            // Beyond the edge the last pixel goes on, which black would not.
            for x in min(width, self.width)..<width { row[x] = source[self.width - 1] }
        }
        return result
    }
}

extension StackImage {
    /// A plane as a grey picture, to look at it.
    package convenience init(_ plane: StackPlane) {
        self.init(width: plane.width, height: plane.height)
        for index in 0..<count {
            let value = Float16(plane.pixels[index])
            pixels[index] = SIMD4(value, value, value, 0)
        }
    }
}

// The conversions of the standard library ask for the system version for every
// single number, which takes ten times as long as all the rest.
@inline(__always)
package func wide(_ value: SIMD4<Float16>) -> SIMD4<Float> { SIMD4(Float(value.x), Float(value.y), Float(value.z), Float(value.w)) }

@inline(__always)
package func narrow(_ value: SIMD4<Float>) -> SIMD4<Float16> {
    SIMD4(Float16(value.x), Float16(value.y), Float16(value.z), Float16(value.w))
}
