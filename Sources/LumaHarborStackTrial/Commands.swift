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
        let planned = try await clock.measure { plan = try await stacker.plan(photos, previewBytes: measures ? 0 : 300_000_000) }
        print("planned", planned, "photos", photos.count, "usable", plan.usableCount, "ground found", plan.findsGround, "memory", peakMemory())
        for (index, frame) in plan.frames.enumerated() {
            print(index == plan.referenceIndex ? "*" : " ", frame.url.lastPathComponent, frame.skipReason.map { "skipped: \($0)" } ?? "used")
        }
        printMotion(plan)
        // White is sky, black is ground.
        if !measures, let sky = plan.sky { writePicture(StackImage(sky), output.appendingPathComponent("sky.png"), whole: true) }
        if !measures { try await preview(plan, stacker, products, keepsGround, output) }
        if ProcessInfo.processInfo.environment["PLAN"] != nil { return }
        let reference = plan.frames[plan.referenceIndex].url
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

    /// Makes the sky of a finished stack clean and prints what it needed.
    static func clean(_ stack: URL, output: URL, options: CleanSkyOptions, version: SkyVersion?) async throws {
        let before = try hash(stack), clean = CleanSky(reader: RawStackFrameReader(skyMasks: .installed(cacheDirectory: nil)))
        let name = stack.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-stack", with: "") + "-clean"
        var done: CleanSkyOutcome!
        let time = try await ContinuousClock().measure { done = try await clean.clean(stack, options: options, in: output, name: name) }
        print("made", done.url.lastPathComponent, time, "memory", peakMemory(), "exposure", String(format: "%.2f", done.adjustments.exposure))
        print("aurora", done.hasAurora)
        try JSONEncoder().encode(version?.adjustments(done.adjustments, hasAurora: done.hasAurora) ?? done.adjustments).write(to: done.url.deletingPathExtension().appendingPathExtension("json"))
        print("stack unchanged", try hash(stack) == before)
    }

    /// What the window of the app shows before the photo is made.
    private static func preview(
        _ plan: StarStackPlan, _ stacker: StarStacker, _ products: [StarStackOptions.Product], _ keepsGround: Bool, _ output: URL
    ) async throws {
        guard let single = stacker.smallReference(plan) else { return }
        let tone = StarStackTone(reference: single.image)
        try writePNG(single.whole(tone: tone), output.appendingPathComponent("preview-single.png"))
        for product in products {
            var result: StarStackPicture?
            let time = try await ContinuousClock().measure {
                result = try await stacker.preview(plan, options: StarStackOptions(product: product, keepsGround: keepsGround))
            }
            print("preview", product, result.map { "\($0.width)x\($0.height)" } ?? "none", time, "memory", peakMemory())
            try writePNG(result?.whole(tone: tone), output.appendingPathComponent("preview-\(product).png"))
        }
    }

    private static func writePNG(_ picture: CGImage?, _ url: URL) throws {
        guard let picture, let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(file, picture, nil)
        CGImageDestinationFinalize(file)
    }

    /// How far the sky moved since the frame before, in pixels per second, at five places.
    private static func printMotion(_ plan: StarStackPlan) {
        let usable = plan.frames.filter { $0.transform != nil }
        let w = Double(plan.width), h = Double(plan.height)
        let places: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(w, 0), SIMD2(w / 2, h / 2), SIMD2(0, h), SIMD2(w, h)]
        for (a, b) in zip(usable, usable.dropFirst()) {
            guard let from = a.transform, let to = b.transform, let start = a.metadata?.captureDate, let end = b.metadata?.captureDate else { continue }
            let way = from.followed(by: to.inverse), seconds = max(1, end.timeIntervalSince(start))
            let moves = places.map { place -> String in
                let d: SIMD2<Double> = way(place) - place
                return String(format: "%6.3f %6.3f", d.x / seconds, d.y / seconds)
            }
            print("motion", b.url.lastPathComponent, Int(seconds), "s", moves.joined(separator: " | "))
        }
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
