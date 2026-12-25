import Darwin
import Foundation
import RawProcessingCore

/// Size and dates of a file, which tell whether it has to be read again.
struct ScanStamp: Codable, Equatable, Sendable {
    var size: Int64
    /// Nanoseconds since 1970.
    var modified: Int64
    /// APFS moves this on every write and nobody can set it back. On exFAT it
    /// only repeats `modified`.
    var changed: Int64

    init?(of url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        size = info.st_size
        modified = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        changed = Int64(info.st_ctimespec.tv_sec) * 1_000_000_000 + Int64(info.st_ctimespec.tv_nsec)
    }
}

/// What the last full check of each RAW file found, so that a rescan reads only
/// the files that changed.
///
/// A local cache: a missing, damaged or outdated file means a full check, never
/// an error. Only files that opened without a problem are kept.
final class ScanStampStore: @unchecked Sendable {
    struct CheckedFile: Codable, Sendable {
        var stamp: ScanStamp
        var fingerprint: FileFingerprint
        var metadata: RawMetadata
    }

    private struct Contents: Codable {
        var environment: String
        var files: [String: CheckedFile]
    }

    /// exFAT counts in steps of 10 ms and some volumes in steps of 2 s. A file
    /// written so recently can change again without getting a new date.
    static let settlingTime: Int64 = 2_000_000_000

    private let url: URL
    private let environment: String
    private let known: [String: CheckedFile]
    private let lock = NSLock()
    private var checked: [String: CheckedFile] = [:]

    init(url: URL, environment: String) {
        self.url = url
        self.environment = environment
        let contents = (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode(Contents.self, from: $0) }
        known = contents?.environment == environment ? contents?.files ?? [:] : [:]
    }

    /// A new system can read other cameras and other metadata.
    static func currentEnvironment(decoder: DecoderIdentifier) -> String {
        "1|\(ProcessInfo.processInfo.operatingSystemVersionString)|\(decoder)"
    }

    func file(at relativePath: String, stamp: ScanStamp) -> CheckedFile? {
        guard let file = known[relativePath], file.stamp == stamp else { return nil }
        lock.withLock { checked[relativePath] = file }
        return file
    }

    func record(_ file: CheckedFile, at relativePath: String, now: Date = Date()) {
        guard Int64(now.timeIntervalSince1970 * 1_000_000_000) - file.stamp.modified >= Self.settlingTime else { return }
        lock.withLock { checked[relativePath] = file }
    }

    /// After an incomplete scan the files that it did not reach stay known.
    func save(isComplete: Bool) {
        let files = lock.withLock { isComplete ? checked : known.merging(checked) { $1 } }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(Contents(environment: environment, files: files)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
