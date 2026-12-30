import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI

/// The words for a star stack, the same on the Mac and the iPad.
enum StarStackText {
    static func reason(_ reason: StarStackPlan.SkipReason) -> String {
        switch reason {
        case .unreadable: return L10n.t("Cannot be read")
        case .alreadyStacked: return L10n.t("Already a stack")
        case .differentPhoto: return L10n.t("Other settings")
        case .fewStars: return L10n.t("Too few stars")
        case .longStars: return L10n.t("Stretched stars")
        case .noMatch: return L10n.t("No match")
        case .cameraMoved: return L10n.t("Camera moved")
        }
    }

    static func problem(_ problem: StarStackError) -> String {
        func name(_ path: String) -> String { (path as NSString).lastPathComponent }
        switch problem {
        case .tooFewPhotos:
            return L10n.t("Fewer than three photos fit together. Choose at least three photos with clear stars, taken from the same place.")
        case .unreadable(let path):
            return String(format: L10n.t("“%@” could not be read, so no file was made."), name(path))
        case .folderUnavailable(let path):
            return String(format: L10n.t("The folder “%@” is not available. Check the drive or choose another folder."), name(path))
        case .folderNotWritable(let path):
            return String(format: L10n.t("Nothing can be saved in the folder “%@”. Choose another folder."), name(path))
        case .notEnoughSpace(let bytes):
            return String(format: L10n.t("Not enough free space. About %@ is needed."), size(bytes))
        case .noFreeName: return L10n.t("Too many files have this name. Choose another name.")
        case .writeFailed: return L10n.t("The file could not be saved. Check the drive and try again.")
        }
    }

    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    static func progress(_ progress: StarStackSession.Progress?) -> String {
        guard let progress else { return L10n.t("Getting ready…") }
        let format: String
        switch progress.step {
        case .stars: format = L10n.t("Lining up the stars, photo %d of %d")
        case .background: format = L10n.t("Stacking the background, photo %d of %d")
        case .lines: format = L10n.t("Drawing the star trails, photo %d of %d")
        case .saving: return L10n.t("Saving the file…")
        }
        return String(format: format, progress.photo, progress.count)
    }

    static func analysis(_ done: Int, _ total: Int) -> String {
        done < total ? String(format: L10n.t("Looking for stars, photo %d of %d"), done + 1, total) : L10n.t("Lining up the photos…")
    }

    /// "20 mm, 15 s, ISO 3200", with what all photos share.
    @MainActor
    static func settings(_ session: StarStackSession) -> String? {
        let values = [
            session.shared(\.focalLengthMillimeters).map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) mm" },
            session.shared(\.shutterSpeed).map { String(format: L10n.t("%@ s"), $0.formatted(.number.precision(.significantDigits(1...3)))) },
            session.shared(\.isoSpeed).map { "ISO \($0)" }
        ].compactMap { $0 }
        return values.isEmpty ? nil : values.formatted(.list(type: .and, width: .narrow))
    }
}

/// One photo beside the stack, whole or at 100%.
struct StarStackComparison: View {
    @ObservedObject var session: StarStackSession
    /// How tall one of the two pictures may be.
    var maximumHeight: CGFloat = 240
    /// From the top left, 0 to 1. Both pictures show the same place.
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @State private var dragStart: CGPoint?

    private var pictures: StarStackSession.Pictures { session.showsFullSize ? session.full : session.small }
    #if os(macOS)
    private var ratio: CGFloat {
        guard let single = session.small.single else { return 1.5 }
        // An upright photo gets more height, but not all of it.
        return max(1.1, CGFloat(single.width) / CGFloat(max(1, single.height)))
    }
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            pane(pictures.single, title: L10n.t("Single Photo"), showsProgress: false)
            pane(pictures.stacked, title: L10n.t("Stacked"), showsProgress: true)
        }
    }

    private func pane(_ picture: StarStackPicture?, title: String, showsProgress: Bool) -> some View {
        VStack(spacing: 4) {
            GeometryReader { place in
                ZStack {
                    Color.black
                    if let picture, let tone = session.tone {
                        StarStackPart(picture: picture, tone: tone, center: session.showsFullSize ? center : nil, size: place.size)
                            .gesture(drag(over: picture), including: session.showsFullSize ? .all : .none)
                    } else if session.hasEnoughPhotos, session.problem == nil {
                        waiting(showsProgress)
                    }
                }
            }
            #if os(iOS)
            // The rows of the window go over its whole width, so the two pictures do as well.
            .frame(height: maximumHeight)
            #else
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxHeight: maximumHeight)
            #endif
            .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(title).starStackNote()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func waiting(_ showsProgress: Bool) -> some View {
        if showsProgress, session.showsFullSize, let progress = session.progress {
            ProgressView(value: progress.fraction) {
                Text(StarStackText.progress(progress)).font(.caption).foregroundStyle(.white)
            }
            .tint(.white)
            .padding(.horizontal, 24)
        } else {
            ProgressView().controlSize(.small).tint(.white)
        }
    }

    @Environment(\.displayScale) private var displayScale

    private func drag(over picture: StarStackPicture) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let start = dragStart ?? center
                dragStart = start
                let x = start.x - value.translation.width * displayScale / CGFloat(picture.width)
                let y = start.y - value.translation.height * displayScale / CGFloat(picture.height)
                center = CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
            }
            .onEnded { _ in dragStart = nil }
    }
}

private struct StarStackPart: View {
    let picture: StarStackPicture
    let tone: StarStackTone
    /// `nil` shows the whole picture.
    let center: CGPoint?
    let size: CGSize
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let center {
            if let image = picture.part(
                center: center, width: Int(size.width * displayScale), height: Int(size.height * displayScale), tone: tone
            ) {
                Image(decorative: image, scale: displayScale).contentShape(Rectangle())
            }
        } else {
            StarStackWhole(picture: picture, tone: tone).equatable()
        }
    }
}

/// Only drawn again for another picture.
private struct StarStackWhole: View, Equatable {
    let picture: StarStackPicture
    let tone: StarStackTone

    nonisolated static func == (a: Self, b: Self) -> Bool { a.picture === b.picture }

    var body: some View {
        if let image = picture.whole(tone: tone) {
            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
        }
    }
}

/// All photos with a tick, and why some have none.
struct StarStackStrip: View {
    @ObservedObject var session: StarStackSession
    let loadThumbnail: (PhotoAsset) async -> Data?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(session.items) { item in cell(item).id(item.url) }
                }
                .padding(.vertical, 3)
            }
            #if os(macOS)
            .frame(height: 82)
            #endif
            .onAppear { session.reference.map { proxy.scrollTo($0, anchor: .center) } }
        }
    }

    private func cell(_ item: StarStackSession.Item) -> some View {
        let isChosen = session.chosen.contains(item.url), isReference = isChosen && session.reference == item.url
        let caption = item.skipReason.map(StarStackText.reason) ?? (isReference ? L10n.t("Reference photo") : item.photo.baseFilename)
        return Button { session.setChosen(!isChosen, item) } label: {
            VStack(spacing: 3) {
                StarStackThumbnail(photo: item.photo, load: loadThumbnail)
                    .opacity(isChosen ? 1 : 0.35)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(isChosen ? .white : .secondary, isChosen ? Color.accentColor : .secondary)
                            .opacity(item.canBeStacked ? 1 : 0)
                            .padding(3)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 5).strokeBorder(isReference ? Color.accentColor : .clear, lineWidth: 3)
                    }
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    #if os(iOS)
                    .fixedSize(horizontal: false, vertical: true)
                    #else
                    .lineLimit(1)
                    .truncationMode(.middle)
                    #endif
                    .frame(width: 84)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.canBeStacked)
        .help(item.photo.filename)
        .accessibilityLabel(Text(caption == item.photo.baseFilename ? caption : "\(item.photo.baseFilename), \(caption)"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct StarStackThumbnail: View {
    let photo: PhotoAsset
    let load: (PhotoAsset) async -> Data?
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
            if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
        }
        .frame(width: 84, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .task(id: photo.id) {
            guard let data = await load(photo), !Task.isCancelled else { return }
            image = PhotoBurstPickView.image(from: data)
        }
    }
}

/// On the thumbnail of a finished stack.
public struct StarStackMark: View {
    private let count: Int

    public init(_ count: Int) { self.count = count }

    public var body: some View {
        Text(String(format: L10n.t("Stack of %d"), count))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.65), in: Capsule())
    }
}

/// Below the library, while a stack is made without its window and when it is done.
public struct StarStackBar: View {
    @ObservedObject private var session: StarStackSession
    private let open: () -> Void
    private let openTitle: String
    private let adjustSky: (() -> Void)?
    private let showWindow: () -> Void
    private let close: () -> Void

    /// - Parameters:
    ///   - open: Shows the finished file.
    ///   - adjustSky: Goes on with the colours of the sky, `nil` when that is not possible.
    ///   - close: Ends the work or takes the bar away.
    public init(
        session: StarStackSession, openTitle: String, open: @escaping () -> Void, adjustSky: (() -> Void)? = nil, showWindow: @escaping () -> Void, close: @escaping () -> Void
    ) {
        self.session = session
        self.openTitle = openTitle
        self.open = open
        self.adjustSky = adjustSky
        self.showWindow = showWindow
        self.close = close
    }

    public var body: some View {
        HStack(spacing: 12) {
            Text(message).accessibilityElement(children: .combine)
            if session.phase == .stacking {
                ProgressView(value: session.progress?.fraction ?? 0).frame(maxWidth: 180).accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            if case .finished = session.phase {
                if let adjustSky { Button(L10n.t("Adjust Sky Colors…"), action: adjustSky) }
                Button(openTitle, action: open)
                Button(action: close) {
                    Image(systemName: "xmark")
                        #if os(iOS)
                        .frame(minWidth: 44, minHeight: 44)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("Close"))
                .accessibilityLabel(Text(L10n.t("Close")))
            } else {
                Button(L10n.t("Cancel"), action: close)
                Button(L10n.t("Show Window"), action: showWindow)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var message: String {
        if case .finished(let outcome) = session.phase {
            return String(format: L10n.t("“%@” is ready, made from %d photos."), outcome.url.lastPathComponent, outcome.frameCount)
        }
        if let problem = session.problem { return StarStackText.problem(problem) }
        return StarStackText.progress(session.progress)
    }
}

extension View {
    func starStackNote() -> some View {
        #if os(iOS)
        font(.caption).foregroundStyle(.secondary)
        #else
        panelNoteFont().foregroundStyle(.secondary)
        #endif
    }
}
