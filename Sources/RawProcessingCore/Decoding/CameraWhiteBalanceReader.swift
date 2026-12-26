import Foundation

/// The white balance that the camera recorded. It opens a file again only
/// when the file has changed, so a step of a few Kelvin on many photos stays
/// quick.
public actor CameraWhiteBalanceReader {
    private struct Version: Equatable {
        let modified: Date?
        let size: Int?
    }

    private let read: @Sendable (URL) -> RawWhiteBalanceBaseline?
    private var known: [URL: (version: Version, baseline: RawWhiteBalanceBaseline)] = [:]

    public init(
        read: @escaping @Sendable (URL) -> RawWhiteBalanceBaseline? = CoreImageRawDecoder.whiteBalanceBaseline(at:)
    ) {
        self.read = read
    }

    public func baseline(at url: URL) -> RawWhiteBalanceBaseline? {
        // Taken before the read, so a file that changes meanwhile is read again.
        guard let file = try? FileManager.default.attributesOfItem(atPath: url.path) else { return read(url) }
        let version = Version(modified: file[.modificationDate] as? Date, size: file[.size] as? Int)
        if let entry = known[url], entry.version == version { return entry.baseline }
        let baseline = read(url)
        known[url] = baseline.map { (version, $0) }
        return baseline
    }
}
