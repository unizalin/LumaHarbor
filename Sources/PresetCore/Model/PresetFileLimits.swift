import Foundation

/// Upper bounds for user-supplied preset containers before JSON decoding.
///
/// These limits protect every file-backed entry point from allocating based on
/// an attacker-controlled file size. The backup limit is larger because one
/// archive may contain many presets and preserved XMP packets.
public enum PresetFileLimits {
    public static let maximumNativePresetBytes = 10 * 1024 * 1024
    public static let maximumBackupArchiveBytes = 64 * 1024 * 1024

    /// Reads a file without ever holding more than `limitBytes + 1` bytes, so
    /// an oversized file is rejected even when its size is not reported.
    public static func read(from url: URL, limitBytes: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= limitBytes,
              let chunk = try handle.read(upToCount: min(1_048_576, limitBytes + 1 - data.count)),
              !chunk.isEmpty {
            data.append(chunk)
        }
        guard data.count <= limitBytes else {
            throw PresetError.documentTooLarge(limitBytes: limitBytes)
        }
        return data
    }
}
