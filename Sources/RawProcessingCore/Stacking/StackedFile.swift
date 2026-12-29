import Darwin
import Foundation

/// The pixels of a finished stack. They are read piece by piece, because all of
/// them at once need as much memory as the work itself. They are not mapped
/// into memory: a drive that is taken out would then end the app.
final class StackedFile: @unchecked Sendable {
    let layout: LinearDNG.Layout
    private let descriptor: Int32

    init(_ url: URL) throws {
        let file = open(url.path, O_RDONLY)
        guard file >= 0 else { throw StarStackError.unreadable(path: url.path) }
        var beginning = Data(count: 65536), count = 0, isReadable = true
        beginning.withUnsafeMutableBytes {
            while isReadable, count < $0.count {
                let more = pread(file, $0.baseAddress! + count, $0.count - count, off_t(count))
                if more < 0, errno == EINTR { continue }
                if more == 0 { break }
                isReadable = more > 0
                count += max(0, more)
            }
        }
        var status = stat()
        let found = isReadable ? LinearDNG.Layout(beginning.prefix(count)) : nil
        guard let layout = found, fstat(file, &status) == 0, status.st_size >= off_t(layout.start + layout.width * layout.height * 6) else {
            close(file)
            // A photo is in order, but there is nothing in it to work on.
            throw isReadable && count > 0 && found == nil ? CleanSkyError.notAStackOfStars(path: url.path) : StarStackError.unreadable(path: url.path)
        }
        self.layout = layout
        descriptor = file
    }

    deinit { close(descriptor) }

    /// Reads a part of the picture. Beyond the edge the last pixel goes on.
    /// - Parameter pixels: Room for three values for every pixel of the part.
    /// - Returns: `false` when the drive is gone or the file is damaged.
    func read(x: Int, y: Int, width: Int, height: Int, into pixels: UnsafeMutablePointer<UInt16>) -> Bool {
        precondition(x < layout.width && x + width > 0, "No pixel of the row is in the picture")
        let first = min(max(0, x), layout.width - 1), last = min(max(0, x + width - 1), layout.width - 1), wanted = (last - first + 1) * 6
        for row in 0..<height {
            let to = pixels + row * width * 3, inside = to + (first - x) * 3
            let line = min(max(0, y + row), layout.height - 1)
            var done = 0
            while done < wanted {
                let place = layout.start + (line * layout.width + first) * 6 + done
                let count = pread(descriptor, UnsafeMutableRawPointer(inside) + done, wanted - done, off_t(place))
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                done += count
            }
            for i in stride(from: 0, to: (first - x) * 3, by: 3) { (to[i], to[i + 1], to[i + 2]) = (inside[0], inside[1], inside[2]) }
            let end = to + (last - x) * 3
            for i in stride(from: 3, through: (x + width - 1 - last) * 3, by: 3) { (end[i], end[i + 1], end[i + 2]) = (end[0], end[1], end[2]) }
        }
        return true
    }
}
