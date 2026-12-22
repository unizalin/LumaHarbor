import Darwin
import Foundation
import Localization

public enum AtomicWriteError: Error, Equatable, Sendable {
    case destinationNotWritable(path: String)
    case volumeUnavailable(path: String)
    case insufficientDiskSpace
    case writeFailed(path: String, reason: String)
}

extension AtomicWriteError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .destinationNotWritable:
            return L10n.t("This drive is read-only, so edits can't be saved next to your photos.")
        case .volumeUnavailable:
            return L10n.t("The drive holding this library isn't available.")
        case .insufficientDiskSpace:
            return L10n.t("There isn't enough free space to save your edits.")
        case .writeFailed(_, let reason):
            return "\(L10n.t("Your edits couldn't be saved.")) \(reason)"
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .destinationNotWritable:
            return L10n.t("Unlock the drive or copy the library somewhere writable, then retry.")
        case .volumeUnavailable:
            return L10n.t("Reconnect the drive, then retry.")
        case .insufficientDiskSpace:
            return L10n.t("Free up space on the drive, then retry.")
        case .writeFailed:
            return L10n.t("Retry saving.")
        }
    }
}

/// Write-to-temp-then-replace, in the destination directory.
///
/// Spec §8.2 requires exactly this shape: a temporary file in the *same*
/// directory (so the replace is a rename on the same volume, not a copy),
/// flushed to disk before it is swapped in. A failure must leave the previous
/// file untouched — the caller then keeps the UI's "saved" state false.
public enum AtomicFileWriter {
    public static func write(
        _ data: Data,
        to url: URL,
        fileManager: FileManager = .default
    ) throws {
        try write(data, to: url, replaceExisting: true, fileManager: fileManager)
    }

    static func write(
        _ data: Data,
        to url: URL,
        replaceExisting: Bool,
        fileManager: FileManager = .default
    ) throws {
        let directory = url.deletingLastPathComponent()

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw mapError(error, path: directory.path)
        }

        let temporaryURL = directory.appendingPathComponent(
            temporaryName(for: url.lastPathComponent)
        )

        // Preserve errno so a full or disconnected drive cannot be
        // mistaken for a read-only destination.
        let descriptor = Darwin.open(temporaryURL.path, O_WRONLY | O_CREAT | O_EXCL, 0o666)
        guard descriptor >= 0 else {
            let error = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            throw mapError(error, path: url.path)
        }

        do {
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            do {
                try handle.write(contentsOf: data)
                // Without this the rename can land before the bytes do, and a
                // power loss leaves a valid-looking but empty sidecar.
                try handle.synchronize()
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }

            if replaceExisting, fileManager.fileExists(atPath: url.path) {
                _ = try fileManager.replaceItemAt(url, withItemAt: temporaryURL)
            } else {
                try fileManager.moveItem(at: temporaryURL, to: url)
            }
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw mapError(error, path: url.path)
        }
    }

    private static func temporaryName(for destinationName: String) -> String {
        ".\(destinationName).\(UUID().uuidString).tmp"
    }

    /// The destination name inside a name that `write` gave a temporary file,
    /// or `nil` for any other file.
    private static func destinationName(ofTemporaryName name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".tmp") else { return nil }
        let parts = name.dropFirst().dropLast(4)
        guard let dot = parts.lastIndex(of: "."),
              UUID(uuidString: String(parts[parts.index(after: dot)...])) != nil else { return nil }
        return String(parts[..<dot])
    }

    /// Removes temporary files that a killed process left behind. Best effort:
    /// a file that can't be read or removed stays for the next attempt.
    ///
    /// The age limit protects a write in progress in another process. A
    /// directory that is a symbolic link is skipped, because its files belong
    /// to another place.
    static func removeAbandonedTemporaryFiles(
        in directory: URL,
        olderThan age: TimeInterval = 24 * 60 * 60,
        fileManager: FileManager = .default,
        where isOwnDestination: (String) -> Bool
    ) {
        guard let type = try? fileManager.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType,
              type == .typeDirectory,
              let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for name in names {
            guard !Task.isCancelled else { return }
            guard let destination = destinationName(ofTemporaryName: name),
                  isOwnDestination(destination) else { continue }
            let path = directory.appendingPathComponent(name).path
            // `attributesOfItem` does not follow symbolic links, and `unlink`
            // never removes a directory.
            guard let attributes = try? fileManager.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let modified = attributes[.modificationDate] as? Date, modified < cutoff else { continue }
            _ = Darwin.unlink(path)
        }
    }

    static func mapError(_ error: Error, path: String) -> Error {
        if let error = error as? AtomicWriteError { return error }
        let nsError = error as NSError

        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileWriteOutOfSpaceError:
                return AtomicWriteError.insufficientDiskSpace
            case NSFileWriteVolumeReadOnlyError, NSFileWriteNoPermissionError:
                return AtomicWriteError.destinationNotWritable(path: path)
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return AtomicWriteError.volumeUnavailable(path: path)
            default:
                break
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            switch Int32(nsError.code) {
            case ENOSPC:
                return AtomicWriteError.insufficientDiskSpace
            case EROFS, EACCES, EPERM:
                return AtomicWriteError.destinationNotWritable(path: path)
            case ENOENT, ENXIO, ENODEV:
                return AtomicWriteError.volumeUnavailable(path: path)
            default:
                break
            }
        }
        if let cause = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return mapError(cause, path: path)
        }
        return AtomicWriteError.writeFailed(path: path, reason: nsError.localizedDescription)
    }
}
