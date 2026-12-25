import CoreServices
import Foundation

/// Reports folders in which RAW files were added, changed or removed.
///
/// The system reports changes, so nothing reads the drive while it is quiet.
/// Changes that this app makes itself are left out.
@MainActor
final class FolderWatcher {
    private final class Context {
        let report: @Sendable ([Event]) -> Void
        init(report: @escaping @Sendable ([Event]) -> Void) { self.report = report }
    }

    struct Event {
        let path: String
        /// The system left out details, so anything below the path can have
        /// changed. That path can also be a folder above the watched one.
        var isIncomplete = false
    }

    /// Only used on the main actor, and by `deinit` when nothing else can.
    private nonisolated(unsafe) var stream: FSEventStreamRef?
    private var folders: [URL] = []
    private nonisolated static let queue = DispatchQueue(label: "LumaHarbor.FolderWatcher", qos: .utility)
    private let onChange: @MainActor (URL) -> Void

    init(onChange: @escaping @MainActor (URL) -> Void) {
        self.onChange = onChange
    }

    deinit { Self.stop(stream) }

    func watch(_ folders: [URL]) {
        guard folders != self.folders else { return }
        self.folders = folders
        Self.stop(stream)
        stream = nil
        guard !folders.isEmpty else { return }
        // A drive that has to wake up answers late, and must not hold up events.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let paths = folders.map(Self.realPath)
            Task { @MainActor [weak self] in
                guard let self, self.folders == folders, stream == nil else { return }
                start(folders, paths)
            }
        }
    }

    /// Events carry the real path, also of a folder behind a link. Foundation
    /// leaves out the `/private` that some of them start with.
    private nonisolated static func realPath(of folder: URL) -> String {
        guard let path = realpath(folder.path, nil) else { return folder.path }
        defer { free(path) }
        return String(cString: path)
    }

    private func start(_ folders: [URL], _ paths: [String]) {
        let context = Context { [weak self] changed in
            Task { @MainActor [weak self] in
                guard let self else { return }
                for (folder, path) in zip(folders, paths) where Self.concerns(changed, folder: path) {
                    onChange(folder)
                }
            }
        }
        let info = Unmanaged.passRetained(context)
        var streamContext = FSEventStreamContext(
            version: 0, info: info.toOpaque(), retain: nil,
            release: { if let info = $0 { Unmanaged<Context>.fromOpaque(info).release() } }, copyDescription: nil
        )
        stream = FSEventStreamCreate(
            nil,
            { _, info, count, paths, flags, _ in
                guard let info, let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
                let incomplete = FSEventStreamEventFlags(
                    kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                        | kFSEventStreamEventFlagKernelDropped
                )
                let events = zip(paths, UnsafeBufferPointer(start: flags, count: count)).map {
                    Event(path: $0, isIncomplete: $1 & incomplete != 0)
                }
                Unmanaged<Context>.fromOpaque(info).takeUnretainedValue().report(events)
            },
            &streamContext, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1,
            FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf
            )
        )
        guard let stream else { return info.release() }
        FSEventStreamSetDispatchQueue(stream, Self.queue)
        FSEventStreamStart(stream)
    }

    private nonisolated static func stop(_ stream: FSEventStreamRef?) {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    /// Whether one of the paths can be a RAW file or a folder inside `folder`.
    nonisolated static func concerns(_ events: [Event], folder: String) -> Bool {
        events.contains { event in
            let path = event.path
            if event.isIncomplete, folder.hasPrefix(path.hasSuffix("/") ? path : path + "/") { return true }
            guard path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") else { return false }
            let parts = path.dropFirst(folder.count).split(separator: "/")
            guard !parts.contains(where: { $0.hasPrefix(".") }) else { return false }
            let fileExtension = (parts.last.map(String.init) as NSString?)?.pathExtension.lowercased() ?? ""
            return !otherExtensions.contains(fileExtension)
        }
    }

    /// Files that other apps often write next to photos. Everything else can be
    /// a photo or a folder, and looking once too often is cheap.
    private nonisolated static let otherExtensions: Set<String> = [
        "xmp", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "png", "mov", "mp4", "txt", "json", "tmp"
    ]
}
