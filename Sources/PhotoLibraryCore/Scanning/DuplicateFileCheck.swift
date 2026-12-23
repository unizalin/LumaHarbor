import Foundation

/// Tells a moved file from a second one with the same content.
///
/// `RelinkResolver` knows records only. A file at a new path with known content
/// has moved when nothing is left at the old path. When the known file is still
/// there, the new one is a photo of its own and starts without edits.
enum DuplicateFileCheck {
    static func confirm(
        _ decision: RelinkDecision, for file: ScannedFile, fingerprint: FileFingerprint,
        manifest: ScanManifest, root: URL
    ) -> RelinkDecision {
        let known: [(id: PhotoID, path: String)]
        switch decision {
        case .unchanged, .contentChanged, .new:
            return decision
        case .moved(let id, let previous):
            known = [(id, previous)]
        case .ambiguous(let ids):
            // A damaged manifest can repeat an ID.
            known = Set(ids).compactMap { id in manifest.relativePath(of: id).map { (id, $0) } }
        }
        let missing = known.filter { !isStillThere($0.path, fingerprint, movedTo: file, root: root) }
        if missing.isEmpty { return .new }
        if missing.count == 1 { return .moved(missing[0].id, previousRelativePath: missing[0].path) }

        // Several identical files are gone, for example because their folder was
        // renamed. The walk has not seen all new paths yet, so a match by name
        // could hand the edits of one photo to another. Spec §8.1 forbids picking.
        return .ambiguous(missing.map(\.id).sorted { $0.description < $1.description })
    }

    private static func isStillThere(
        _ relativePath: String, _ fingerprint: FileFingerprint, movedTo file: ScannedFile, root: URL
    ) -> Bool {
        let url = root.appendingPathComponent(relativePath)
        var info = stat()
        // Only a proven absence counts. A folder that cannot be searched may
        // still hold the file.
        guard lstat(url.path, &info) == 0 else { return errno != ENOENT && errno != ENOTDIR }
        // A folder, for example, took the place of the file.
        guard info.st_mode & S_IFMT == S_IFREG else { return false }
        // A rename that changes case or Unicode form only: the old path still
        // opens the same file. Hard links have different names.
        if relativePath.compare(file.relativePath, options: .caseInsensitive) == .orderedSame,
           let old = onDiskPath(url), old == onDiskPath(file.url) { return false }
        // Another photo may have taken the old path.
        return (try? FingerprintCalculator.fingerprint(forFileAt: url)).map { $0 == fingerprint } ?? true
    }

    private static func onDiskPath(_ url: URL) -> String? {
        try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
    }
}
