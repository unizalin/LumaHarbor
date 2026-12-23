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
            known = ids.compactMap { id in manifest.relativePath(of: id).map { (id, $0) } }
        }
        let missing = known.filter { !isStillThere($0.path, fingerprint, movedTo: file.url, root: root) }
        if missing.isEmpty { return .new }
        if missing.count == 1 { return .moved(missing[0].id, previousRelativePath: missing[0].path) }

        // Several identical files are gone, for example because their folder was
        // renamed. The one whose name and folders fit best is this file, and at
        // the same depth before any other. Without a single best one, spec §8.1
        // forbids picking.
        let fits = missing.map { fit($0.path, file.relativePath) }
        let best = fits.max() ?? 0
        guard best > 1, fits.filter({ $0 == best }).count == 1, let index = fits.firstIndex(of: best) else {
            return .ambiguous(missing.map(\.id).sorted { $0.description < $1.description })
        }
        return .moved(missing[index].id, previousRelativePath: missing[index].path)
    }

    private static func isStillThere(
        _ relativePath: String, _ fingerprint: FileFingerprint, movedTo newURL: URL, root: URL
    ) -> Bool {
        let url = root.appendingPathComponent(relativePath)
        var info = stat()
        // Only a proven absence counts. A folder that cannot be searched may
        // still hold the file.
        guard lstat(url.path, &info) == 0 else { return errno != ENOENT && errno != ENOTDIR }
        // A rename that changes case or Unicode form only: the old path still
        // opens the same file.
        if let old = onDiskPath(url), old == onDiskPath(newURL) { return false }
        // Another photo may have taken the old path.
        return (try? FingerprintCalculator.fingerprint(forFileAt: url)).map { $0 == fingerprint } ?? true
    }

    private static func onDiskPath(_ url: URL) -> String? {
        try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
    }

    /// Two for each name in common, counted from the end, and one for the same
    /// depth. Below two, not even the file name is the same.
    private static func fit(_ left: String, _ right: String) -> Int {
        let left = left.split(separator: "/"), right = right.split(separator: "/")
        let common = zip(left.reversed(), right.reversed()).prefix { $0 == $1 }.count
        return common * 2 + (left.count == right.count ? 1 : 0)
    }
}
