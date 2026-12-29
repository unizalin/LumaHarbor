import Foundation

/// Where a finished stack goes. Nothing half finished stays behind.
struct StackFolder: Sendable {
    let url: URL
    let freeBytes: @Sendable (URL) -> Int64?

    /// Whether a file of this size can be written there.
    func check(byteCount: Int64) throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw StarStackError.folderUnavailable(path: url.path)
        }
        guard FileManager.default.isWritableFile(atPath: url.path) else { throw StarStackError.folderNotWritable(path: url.path) }
        // Some room stays free for the rest of the computer.
        let wanted = byteCount + 200_000_000
        if let free = freeBytes(url), free < wanted { throw StarStackError.notEnoughSpace(neededBytes: wanted) }
    }

    /// Writes a hidden file and renames it at the end.
    /// - Parameter name: File name without extension. A number follows if it is taken.
    func save(name: String, byteCount: Int64, _ write: (URL) throws -> Void) throws -> URL {
        let files = FileManager.default
        let hidden = url.appendingPathComponent(".lumaharbor-stack-\(UUID().uuidString).tmp")
        do {
            try write(hidden)
            var taken: Set<URL> = []
            while let target = UniqueFilenameResolver.resolve(baseName: name, fileExtension: "dng", in: url, exists: {
                taken.contains($0) || files.fileExists(atPath: $0.path)
            }) {
                try Task.checkCancellation()
                do {
                    try files.moveItem(at: hidden, to: target)
                    return target
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    taken.insert(target)
                }
            }
            throw StarStackError.noFreeName
        } catch {
            try? files.removeItem(at: hidden)
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace || (error as NSError).code == Int(ENOSPC) {
                throw StarStackError.notEnoughSpace(neededBytes: byteCount)
            }
            throw error
        }
    }

    @Sendable static func freeBytes(_ folder: URL) -> Int64? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, free > 0 { return free }
        // Network and memory cards only answer the simple question.
        return values?.volumeAvailableCapacity.map(Int64.init)
    }
}
