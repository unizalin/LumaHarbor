import Foundation

/// What a folder holds compared with its last complete scan.
public enum LibraryFolderChange: Sendable, Equatable {
    case none
    case changed
    /// Files are still being written, or a scan is running. Look again soon.
    case settling
    /// The folder cannot be reached, so nothing is known about its photos.
    case unavailable
}

/// The RAW files of a folder with their sizes and dates.
struct FolderListing: Equatable, Sendable {
    /// A file that the last scan left out because it may still be copied.
    struct ArrivingFile: Equatable, Sendable {
        var stamp: ScanStamp
        var opened: Bool
    }

    var files: [String: ScanStamp]
    var arriving: [String: ArrivingFile] = [:]

    func change(in root: URL, scanner: FolderScanner, now: Date = Date()) throws -> LibraryFolderChange {
        let cursor = scanner.makeCursor(root: root)
        defer { cursor.close() }
        var found: Set<String> = []
        var isSettling = false
        var hasNewFile = false
        var isUnreadable = false
        while true {
            try Task.checkCancellation()
            let page = cursor.nextPage()
            for file in page.files {
                found.insert(file.relativePath)
                guard let stamp = ScanStamp(of: file.url), files[file.relativePath] != stamp else { continue }
                let last = arriving[file.relativePath]
                // An unknown file waits only until nothing is written to it.
                if stamp.isArriving(opened: last?.stamp == stamp ? last?.opened ?? true : true, now: now) {
                    isSettling = true
                } else {
                    hasNewFile = true
                }
            }
            isUnreadable = isUnreadable || !page.failures.isEmpty
            if page.isAtEnd { break }
        }
        // An empty folder can also be a drive that is not there anymore, so
        // photos never disappear by themselves in that case.
        let last = [Set(files.keys), Set(arriving.keys)]
        if found.isEmpty, isUnreadable || last.contains(where: { !$0.isEmpty }) { return .unavailable }
        if hasNewFile || !isUnreadable && last.contains(where: { !$0.isSubset(of: found) }) { return .changed }
        return isSettling ? .settling : .none
    }
}
