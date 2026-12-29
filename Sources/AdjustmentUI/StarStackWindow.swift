#if os(macOS)
import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI

/// The Mac window for stacking photos of the night sky.
public struct StarStackWindow: View {
    @ObservedObject private var session: StarStackSession
    private let loadThumbnail: (PhotoAsset) async -> Data?
    private let chooseFolder: () -> Void
    private let hide: () -> Void
    private let cancel: () -> Void
    @State private var contentHeight: CGFloat?

    /// - Parameters:
    ///   - chooseFolder: Asks for another folder, when the file cannot go beside the photos.
    ///   - hide: Closes the window while the work goes on.
    ///   - cancel: Closes the window and ends everything.
    public init(
        session: StarStackSession, loadThumbnail: @escaping (PhotoAsset) async -> Data?,
        chooseFolder: @escaping () -> Void, hide: @escaping () -> Void, cancel: @escaping () -> Void
    ) {
        self.session = session
        self.loadThumbnail = loadThumbnail
        self.chooseFolder = chooseFolder
        self.hide = hide
        self.cancel = cancel
    }

    public var body: some View {
        SheetHost { window }
            .interactiveDismissDisabled()
            .task { await session.analyse() }
    }

    private var window: some View {
        SheetWindow(
            L10n.t("Stack Night Sky"), width: session.phase == .ready ? 620 : 440, leave: leave, main: main,
            mainNote: session.phase == .ready && session.folderProblem == nil ? destination : nil
        ) {
            // As tall as its content. It only scrolls when that is too tall.
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Not an ideal height: the window kept the height of the first step
            // and hid nearly all choices.
            .frame(height: contentHeight.map { min($0, tallest) })
        }
    }

    /// Leaves room for the title and the buttons, also on a small screen.
    private var tallest: CGFloat { max(200, min(620, (NSScreen.main?.visibleFrame.height ?? 800) - 190)) }

    // The Escape and Return keys keep the action that a button had at first, so
    // both actions look at the step when they run and not when they are made.

    var leave: SheetAction {
        var title = L10n.t("Cancel")
        if case .failed = session.phase { title = L10n.t("Close") }
        return SheetAction(title) {
            switch session.phase {
            case .analysing, .ready, .failed: cancel()
            case .stacking: session.stop()
            case .finished: hide()
            }
        }
    }

    var main: SheetAction? {
        let title: String
        switch session.phase {
        case .analysing, .failed: return nil
        case .ready: title = String(format: L10n.t("Stack %d Photos"), session.chosen.count)
        case .stacking, .finished: title = L10n.t("Continue in Background")
        }
        return SheetAction(title, isEnabled: session.phase == .ready ? session.canStart : !session.isStopping) {
            if session.phase == .ready { session.start() } else { hide() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .analysing(let done, let total):
            ProgressView(value: Double(done), total: Double(max(1, total))) { Text(StarStackText.analysis(done, total)) }
            Text(L10n.t("The photos stay as they are.")).starStackNote()
        case .failed(let problem):
            Text(StarStackText.problem(problem)).fixedSize(horizontal: false, vertical: true)
        case .ready:
            choices
        case .stacking, .finished:
            ProgressView(value: session.progress?.fraction ?? 0) { Text(StarStackText.progress(session.progress)) }
            Text(L10n.t("With “Continue in Background” you can pick and edit photos meanwhile. Cancel leaves no file behind."))
                .starStackNote()
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Choices

    private var destination: String {
        let size = StarStackText.size(session.fileByteCount)
        return session.isBesidePhotos
            ? String(format: L10n.t("Adds a DNG of about %@ to the same folder. You can edit it like any photo."), size)
            : String(format: L10n.t("Saves a DNG of about %@ in the folder “%@”."), size, session.folder.lastPathComponent)
    }

    @ViewBuilder
    private var choices: some View {
        Text(summary).fixedSize(horizontal: false, vertical: true)
        StarStackComparison(session: session)
        HStack(alignment: .firstTextBaseline) {
            Text(session.showsFullSize
                ? L10n.t("Drag a photo to see another place. Both move together.")
                : L10n.t("Shown brighter here to make comparing easier. The file is not."))
                .starStackNote()
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Picker(L10n.t("Size of the pictures"), selection: $session.showsFullSize) {
                Text(L10n.t("Whole Photo")).tag(false)
                Text(verbatim: "100%").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        StarStackStrip(session: session, loadThumbnail: loadThumbnail)
        if !session.hasEnoughPhotos { warning(L10n.t("Choose at least three photos.")) }
        rows
        if let problem = session.problem { warning(StarStackText.problem(problem)) }
    }

    private var summary: String {
        var text = StarStackText.settings(session).map {
            String(format: L10n.t("%d photos, all with %@. The photos stay as they are."), session.items.count, $0)
        } ?? String(format: L10n.t("%d photos. The photos stay as they are."), session.items.count)
        if session.items.contains(where: \.photo.hasEdits) { text += " " + L10n.t("Edits you made to them are not used.") }
        return text
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.multicolor)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var rows: some View {
        SheetRow(L10n.t("Stacking result")) {
            Picker(L10n.t("Stacking result"), selection: $session.product) {
                Text(L10n.t("Milky Way")).tag(StarStackOptions.Product.milkyWay)
                Text(L10n.t("Star Trails")).tag(StarStackOptions.Product.trails)
            }
            .sheetChoices()
            note(session.product == .milkyWay
                ? L10n.t("Lines up the stars and averages the photos. The stars stay points, with less noise.")
                : L10n.t("Joins the path of every star to a line."))
        }
        if session.product == .milkyWay {
            SheetRow(L10n.t("Ground")) {
                if session.findsGround {
                    Picker(L10n.t("Ground"), selection: $session.keepsGround) {
                        Text(L10n.t("Stack Separately")).tag(true)
                        Text(L10n.t("With the Sky")).tag(false)
                    }
                    .sheetChoices()
                    note(session.keepsGround
                        ? L10n.t("For photos from a tripod. The sky follows the stars and the ground stays still, so both are sharp.")
                        : L10n.t("The ground follows the stars and gets blurred."))
                } else {
                    Text(L10n.t("With the Sky"))
                        .accessibilityLabel(Text(L10n.t("Ground")))
                        .accessibilityValue(Text(L10n.t("With the Sky")))
                    note(L10n.t("No border between sky and ground was found. If there is ground, it may be blurred."))
                }
            }
        }
        SheetRow(L10n.t("Clean Up"), showsControlLabel: true) {
            Toggle(L10n.t("Remove satellites, planes and hot pixels"), isOn: $session.cleans)
        }
        SheetRow(L10n.t("Filename")) {
            HStack(spacing: 6) {
                EditorTextField(L10n.t("Filename"), text: Binding(
                    get: { session.typedName ?? session.suggestedName }, set: { session.typedName = $0 }
                ), prompt: session.suggestedName)
                Text(verbatim: ".dng").foregroundStyle(.secondary)
            }
            if let problem = session.folderProblem {
                warning(StarStackText.problem(problem))
                Button(L10n.t("Choose Another Folder…"), action: chooseFolder)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).starStackNote().fixedSize(horizontal: false, vertical: true)
    }
}
#endif
