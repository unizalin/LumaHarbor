import EditorCore
import Localization
import PhotoLibraryCore
import PresetCore
import RawProcessingCore
import SwiftUI

/// Shows what Lightroom's edits look like here, before they come over. It also
/// covers the library during an undo, so that nobody edits a photo meanwhile.
public struct LightroomImportView: View {
    @ObservedObject private var model: LightroomImport
    private let loadThumbnail: (PhotoAsset) async -> Data?
    private let start: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var selectedID: PhotoID?
    @State private var pair: Pair?
    #if os(macOS)
    @State private var contentHeight: CGFloat?
    #endif

    private struct Pair {
        let photoID: PhotoID
        var now: CGImage?
        var after: CGImage?
        var isUnavailable = false
    }

    /// - Parameter start: Runs the import, closes the dialog and then offers
    ///   `LightroomImportBar`.
    public init(
        model: LightroomImport, loadThumbnail: @escaping (PhotoAsset) async -> Data?, start: @escaping () -> Void
    ) {
        self.model = model
        self.loadThumbnail = loadThumbnail
        self.start = start
    }

    private var selected: LightroomImport.Item? {
        model.items.first { $0.id == selectedID } ?? model.items.first
    }

    private var isImporting: Bool {
        if case .importing = model.phase { return true }
        return false
    }

    /// From the end of the import on, there is nothing left to choose.
    private var isPastImport: Bool {
        switch model.phase {
        case .finished, .undoing, .undone: return true
        case .looking, .ready, .importing, .failed: return false
        }
    }

    public var body: some View {
        host
            .interactiveDismissDisabled(isImporting || isPastImport)
            .task { await model.look() }
    }

    /// It stays outside the scroll view, so that nobody misses it.
    private var leftOutNote: String? {
        guard model.foundCount > 0, !isPastImport else { return nil }
        return String(format: L10n.t("Does not come over: %@."), Self.leftOutList(model.leftOut))
    }

    private var startTitle: String { String(format: L10n.t("Bring Over %d Photos"), model.items.count) }

    #if os(iOS)
    private var host: some View { window }

    private var window: some View {
        TouchWindow(
            L10n.t("Bring Over Lightroom Edits"), leading: isPastImport ? nil : leadingAction,
            main: isPastImport || isImporting || model.items.isEmpty
                ? nil : TouchWindowAction(startTitle, isEnabled: model.phase == .ready, run: start),
            mainNote: leftOutNote
        ) {
            VStack(alignment: .leading, spacing: 14) { content }
        }
    }

    private var leadingAction: TouchWindowAction {
        if isImporting { return TouchWindowAction(L10n.t("Stop")) { model.stop() } }
        return TouchWindowAction(L10n.t(model.items.isEmpty ? "Close" : "Cancel")) { dismiss() }
    }
    #else
    private var host: some View { SheetHost { window } }

    private var window: some View {
        SheetWindow(
            L10n.t("Bring Over Lightroom Edits"), width: 620, leave: isPastImport ? nil : leave,
            main: isPastImport || isImporting || model.items.isEmpty
                ? nil : SheetAction(startTitle, isEnabled: model.phase == .ready, run: start),
            mainNote: leftOutNote
        ) {
            // As tall as its content. It only scrolls when that is too tall.
            // `ViewThatFits` would load everything again when that changes.
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Not an ideal height: the window kept the height of the first step
            // and hid nearly all of the photos.
            .frame(height: contentHeight.map { min($0, tallest) })
        }
    }

    /// Leaves room for the title and the buttons, also on a small screen.
    private var tallest: CGFloat { max(200, min(540, (NSScreen.main?.visibleFrame.height ?? 800) - 190)) }

    /// The Escape key can keep the action that the button had at first, so this
    /// looks at the step when it runs. See `StarStackWindow`.
    var leave: SheetAction {
        SheetAction(L10n.t(isImporting ? "Stop" : model.items.isEmpty ? "Close" : "Cancel")) {
            if isImporting { model.stop() } else { dismiss() }
        }
    }
    #endif

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .looking(let done, let total):
            progress(L10n.t("Looking for Lightroom edits…"), done, total)
        case .failed:
            Text(L10n.t("The photos of this folder could not be read. Try again."))
        case .importing(let done, let total):
            progress(String(format: L10n.t("Bringing over %d of %d…"), done + 1, total), done, total)
        case .finished:
            progress(String(format: L10n.t("Brought over the edits of %d photos."), model.importedCount), 1, 1)
        case .undoing(let done, let total):
            progress(String(format: L10n.t("Undoing %d of %d…"), done + 1, total), done, total)
        case .undone:
            progress(L10n.t("The photos have their earlier edits again."), 1, 1)
        case .ready where model.foundCount == 0:
            Text(String(format: L10n.t("No Lightroom edits found in “%@”."), model.folderName))
            fileNote
        case .ready:
            Text(String(
                format: L10n.t("Photos with Lightroom edits in “%@”: %d. Look at the result first. Nothing changes until you bring them over."),
                model.folderName, model.foundCount
            ))
            if let selected {
                preview(of: selected)
                strip
            }
            rows
            Text(L10n.t("Comes over: exposure, white balance, tone, curves, color, sharpening and noise reduction. The photo looks similar, but not identical."))
            fileNote
        }
    }

    private var fileNote: some View {
        Text(L10n.t("Rinascura only reads the .xmp files beside the photos and never changes them. In Lightroom, select the photos and press ⌘S (Ctrl+S) to write these files."))
            .importNoteFont()
            .foregroundStyle(.secondary)
    }

    private func progress(_ title: String, _ done: Int, _ total: Int) -> some View {
        ProgressView(value: Double(done), total: Double(max(total, 1))) { Text(title) }
            .padding(.vertical, 40)
    }

    private func preview(of item: LightroomImport.Item) -> some View {
        let shown = pair?.photoID == item.id ? pair : nil
        return HStack(spacing: 10) {
            picture(shown?.now, isUnavailable: shown?.isUnavailable == true, title: L10n.t("Photo now"))
            picture(shown?.after, isUnavailable: shown?.isUnavailable == true, title: L10n.t("Photo after bringing over"))
        }
        .task(id: item.id) { await loadPair(of: item) }
    }

    private func picture(_ image: CGImage?, isUnavailable: Bool, title: String) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Color.black.opacity(0.85)
                if let image {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                } else if isUnavailable {
                    Text(L10n.t("Preview unavailable")).importNoteFont().foregroundStyle(.white)
                } else {
                    ProgressView().controlSize(.small).tint(.white)
                }
            }
            .aspectRatio(3 / 2, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(title).importNoteFont().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(model.items) { item in
                    let isSelected = item.id == selected?.id
                    Button { selectedID = item.id } label: {
                        LightroomImportThumbnail(model: model, item: item, loadThumbnail: loadThumbnail)
                            .overlay {
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(String(
                        format: L10n.t("Preview %@"), (item.photo.relativePath as NSString).lastPathComponent
                    )))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .frame(height: 58)
    }

    // MARK: - Rows

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(model.ready.count, L10n.t("ready to bring over"))
            if !model.editedHere.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        HStack { rowText(model.editedHere.count, L10n.t("already edited here")); Spacer(); editedChoice }
                        VStack(alignment: .leading) {
                            rowText(model.editedHere.count, L10n.t("already edited here"))
                            editedChoice
                        }
                    }
                    if model.replacesEdits {
                        Text(L10n.t("Crops and masks made here stay.")).importNoteFont().foregroundStyle(.secondary)
                    }
                }
                .importRowInsets()
            }
            if model.unsupportedCount > 0 {
                Divider()
                row(model.unsupportedCount, L10n.t("only edits that do not come over, will be skipped"))
            }
            if !model.unreadable.isEmpty {
                Divider()
                row(model.unreadable.count, String(
                    format: L10n.t("Lightroom file cannot be read, will be skipped: %@"), Self.nameList(model.unreadable)
                ))
            }
        }
        #if os(iOS)
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
        #else
        .panelBox()
        #endif
    }

    private var editedChoice: some View {
        Picker(L10n.t("Photos Already Edited Here"), selection: $model.replacesEdits) {
            Text(L10n.t("Keep the Edits Made Here")).tag(false)
            Text(L10n.t("Use Lightroom’s Edits")).tag(true)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }

    private func row(_ count: Int, _ text: String) -> some View {
        rowText(count, text).importRowInsets()
    }

    private func rowText(_ count: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(format: L10n.t("%d photos"), count)).bold().monospacedDigit().fixedSize()
                #if os(macOS)
                .frame(minWidth: 40, alignment: .leading)
                #endif
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }

    static func nameList(_ names: [String]) -> String {
        let shown = names.prefix(3).formatted(.list(type: .and, width: .narrow))
        return names.count > 3 ? "\(shown) … (+\(names.count - 3))" : shown
    }

    /// The three common ones always, and others if a photo has them.
    static func leftOutList(_ counts: [LightroomLeftOut: Int]) -> String {
        LightroomLeftOut.allCases.compactMap { item -> String? in
            guard let count = counts[item] else {
                return [.masks, .spots, .crop].contains(item) ? title(of: item) : nil
            }
            return String(format: L10n.t("%@ (%d photos)"), title(of: item), count)
        }
        .formatted(.list(type: .and, width: .narrow))
    }

    private static func title(of item: LightroomLeftOut) -> String {
        switch item {
        case .masks: return L10n.t("masks")
        case .spots: return L10n.t("spot removal")
        case .crop: return L10n.t("crop")
        case .automaticWhiteBalance: return L10n.t("automatic white balance")
        case .perspective: return L10n.t("perspective correction")
        case .profile: return L10n.t("color profile")
        case .calibration: return L10n.t("camera calibration")
        case .pointColor: return L10n.t("point color")
        case .defringe: return L10n.t("defringe")
        case .lensBlur: return L10n.t("lens blur")
        case .hdr: return L10n.t("HDR editing")
        }
    }

    // MARK: - Pictures

    private func loadPair(of item: LightroomImport.Item) async {
        pair = Pair(photoID: item.id)
        let pixels = Int(420 * displayScale)
        do {
            let (now, after) = try await model.adjustments(for: item)
            let nowImage = try await model.image(of: item, with: now, pixels: pixels)
            try Task.checkCancellation()
            pair?.now = nowImage
            let afterImage = try await model.image(of: item, with: after, pixels: pixels)
            try Task.checkCancellation()
            pair?.after = afterImage
        } catch {
            guard !Task.isCancelled else { return }
            pair = Pair(photoID: item.id, isUnavailable: true)
        }
    }
}

private extension View {
    func importNoteFont() -> some View {
        #if os(iOS)
        font(.caption)
        #else
        panelNoteFont()
        #endif
    }

    /// The box of the Mac has its own margin at the sides.
    func importRowInsets() -> some View {
        #if os(iOS)
        padding(10)
        #else
        padding(.vertical, 8)
        #endif
    }
}

/// A small picture with Lightroom's edits. The usual thumbnail fills in first.
private struct LightroomImportThumbnail: View {
    let model: LightroomImport
    let item: LightroomImport.Item
    let loadThumbnail: (PhotoAsset) async -> Data?
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
            if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
        }
        .frame(width: 84, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .task(id: item.id) {
            if let thumbnail = await loadThumbnail(item.photo).flatMap(PhotoBurstPickView.image(from:)) {
                guard !Task.isCancelled else { return }
                image = thumbnail
            }
            if let edited = await model.smallImage(of: item, pixels: Int(84 * displayScale)), !Task.isCancelled {
                image = edited
            }
        }
    }
}

/// Says what came over, and takes it back.
public struct LightroomImportBar: View {
    @ObservedObject private var model: LightroomImport
    private let undo: () -> Void
    private let close: () -> Void

    public init(model: LightroomImport, undo: @escaping () -> Void, close: @escaping () -> Void) {
        self.model = model
        self.undo = undo
        self.close = close
    }

    public var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if model.phase == .finished, model.importedCount > 0 {
                Button(L10n.t("Undo This Import"), action: undo)
            }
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
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var message: String {
        model.phase == .undone
            ? L10n.t("The photos have their earlier edits again.")
            : String(format: L10n.t("Brought over the edits of %d photos."), model.importedCount)
    }

    private var note: String? {
        let undone = model.phase == .undone
        let count = undone ? model.notUndoneCount : model.skippedCount
        guard count > 0 else { return nil }
        return String(format: undone
            ? L10n.t("%d photos stayed as they are, because they were edited afterwards or could not be saved.")
            : L10n.t("%d photos were skipped, because they changed meanwhile or could not be saved."), count)
    }
}
