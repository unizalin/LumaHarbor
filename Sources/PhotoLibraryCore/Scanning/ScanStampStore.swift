import Darwin
import Foundation
import RawProcessingCore

/// Size and dates of a file, which tell whether it has to be read again.
struct ScanStamp: Codable, Equatable, Sendable {
    /// A file date as the system stores it. Some volumes use dates that do not
    /// fit into nanoseconds since 1970, for example the year 1601.
    struct Time: Codable, Equatable, Sendable {
        var seconds: Int
        var nanoseconds: Int

        init(_ time: timespec) {
            seconds = time.tv_sec
            nanoseconds = time.tv_nsec
        }

        func age(at now: Date) -> TimeInterval {
            now.timeIntervalSince1970 - Double(seconds) - Double(nanoseconds) / 1_000_000_000
        }
    }

    var size: Int64
    var modified: Time
    /// APFS moves this on every write and nobody can set it back. On exFAT it
    /// only repeats `modified`.
    var changed: Time

    init?(of url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        size = info.st_size
        modified = Time(info.st_mtimespec)
        changed = Time(info.st_ctimespec)
    }

    /// Whether the file may still be on its way here from a card or another
    /// drive. Dates in the future, such as those of a camera in another time
    /// zone, say nothing about that.
    func isArriving(opened: Bool, now: Date = Date()) -> Bool {
        // A copy can pause for a while. Until it ends the file does not open.
        let window = -1..<(opened ? 3.0 : 120)
        return window.contains(modified.age(at: now)) || window.contains(changed.age(at: now))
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
    static let settlingTime: TimeInterval = 2

    private let url: URL
    private let environment: String
    private let known: [String: CheckedFile]
    private let lock = NSLock()
    private var checked: [String: CheckedFile] = [:]
    private var seenFiles: [String: ScanStamp] = [:]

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

    /// Every file this scan came to, also those that did not open.
    var seen: [String: ScanStamp] { lock.withLock { seenFiles } }

    func seen(at relativePath: String) -> ScanStamp? { lock.withLock { seenFiles[relativePath] } }

    func see(_ stamp: ScanStamp, at relativePath: String) {
        lock.withLock { seenFiles[relativePath] = stamp }
    }

    /// The file is left for a later scan.
    func forget(_ relativePath: String) {
        lock.withLock {
            seenFiles[relativePath] = nil
            checked[relativePath] = nil
        }
    }

    /// What the last scan before this one recorded.
    var knownStamps: [String: ScanStamp] { known.mapValues(\.stamp) }

    /// The scan records the file again when it comes to it.
    func file(at relativePath: String, stamp: ScanStamp) -> CheckedFile? {
        guard let file = known[relativePath], file.stamp == stamp else { return nil }
        return file
    }

    func record(_ file: CheckedFile, at relativePath: String, now: Date = Date()) {
        guard file.stamp.modified.age(at: now) >= Self.settlingTime else { return }
        lock.withLock { checked[relativePath] = file }
    }

    /// After an incomplete scan the files that it did not reach stay known.
    func contents(isComplete: Bool) -> Data? {
        let files = lock.withLock { isComplete ? checked : known.merging(checked) { $1 } }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try? encoder.encode(Contents(environment: environment, files: files))
    }

    func write(_ contents: Data) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? contents.write(to: url, options: .atomic)
    }
}
