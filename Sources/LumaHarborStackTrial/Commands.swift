import CoreImage
import CryptoKit
import Foundation
import RawProcessingCore
import simd

/// The commands that work with files.
enum Commands {
    /// Writes a made-up series as RAW files.
    static func make(in folder: URL, width: Int, height: Int, frames: Int) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let w = Double(width), h = Double(height)
        let scene = NightScene(width: width, height: height, frames: frames, lines: [
            .init(frame: frames / 3, from: SIMD2(w * 0.05, h * 0.10), to: SIMD2(w * 0.96, h * 0.42), light: 0.12)
        ], hotPixelCount: width * height / 13_000)
        for i in 0..<frames {
            let seconds = i * 22
            let date = String(format: "2026:12:20 01:%02d:%02d", seconds / 60, seconds % 60)
            try RawFile.write(scene.render(i), to: folder.appendingPathComponent(String(format: "NIGHT%03d.dng", i + 1)), date: date)
        }
    }

    /// Stacks every RAW file of a folder and prints what happened.
    static func stack(_ folder: URL, output: URL, products: [StarStackOptions.Product], keepsGround: Bool, first: Int, measures: Bool) async throws {
        let known = CoreImageRawDecoder.candidateFileExtensions
        let photos = Array(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { known.contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }.prefix(first))
        let before = try photos.map(hash)
        // The caches of the installed app stay untouched.
        let reader = RawStackFrameReader(skyMasks: .installed(cacheDirectory: nil))
        let clock = ContinuousClock(), stacker = StarStacker(reader: reader)
        var plan: StarStackPlan!
        let planned = try await clock.measure { plan = try await stacker.plan(photos) }
        print("planned", planned, "photos", photos.count, "usable", plan.usableCount, "ground found", plan.findsGround, "memory", peakMemory())
        for (index, frame) in plan.frames.enumerated() {
            print(index == plan.referenceIndex ? "*" : " ", frame.url.lastPathComponent, frame.skipReason.map { "skipped: \($0)" } ?? "used")
        }
        let reference = plan.frames[plan.referenceIndex].url
        if !measures, let sky = try await reader.sky(in: reference) {
            writePicture(StackImage(sky), output.appendingPathComponent("sky.png"), whole: true)
        }
        for product in products {
            let name = reference.deletingPathExtension().lastPathComponent + (product == .trails ? "-trails" : "-stack")
            var done: StarStackOutcome!
            let time = try await clock.measure {
                done = try await stacker.stack(plan, options: StarStackOptions(product: product, keepsGround: keepsGround), in: output, name: name)
            }
            print("made", done.url.lastPathComponent, "from", done.frameCount, time, "memory", peakMemory())
            if measures { try FileManager.default.removeItem(at: done.url); continue }
            let result = try reader.frame(at: done.url, halfSize: false)
            writePicture(result, output.appendingPathComponent("\(name).png"), whole: true)
            writePicture(result, output.appendingPathComponent("\(name)-detail.png"), whole: false)
        }
        if measures { return print("photos unchanged", try photos.map(hash) == before) }
        let single = try reader.frame(at: reference, halfSize: false)
        writePicture(single, output.appendingPathComponent("single.png"), whole: true)
        writePicture(single, output.appendingPathComponent("single-detail.png"), whole: false)
        print("photos unchanged", try photos.map(hash) == before)
    }

    private static func hash(_ url: URL) throws -> SHA256.Digest { SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe)) }

    static func peakMemory() -> String {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? "\(info.ledger_phys_footprint_peak / 1_000_000) MB at most" : "unknown"
    }
}
