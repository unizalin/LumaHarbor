#if os(iOS)
import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI

public struct TouchStarStackWindow: View {
    @ObservedObject private var session: StarStackSession
    private let loadThumbnail: (PhotoAsset) async -> Data?
    private let start: () -> Void
    private let close: () -> Void
    private let chooseFolder: () -> Void
    private let restorePreviews: (() -> Void)?
    private let isFinishing: Bool
    private let notice: String?

    public init(
        session: StarStackSession, loadThumbnail: @escaping (PhotoAsset) async -> Data?,
        start: @escaping () -> Void, close: @escaping () -> Void, chooseFolder: @escaping () -> Void,
        restorePreviews: (() -> Void)?, isFinishing: Bool, notice: String?
    ) {
        self.session = session
        self.loadThumbnail = loadThumbnail
        self.start = start
        self.close = close
        self.chooseFolder = chooseFolder
        self.restorePreviews = restorePreviews
        self.isFinishing = isFinishing
        self.notice = notice
    }

    public var body: some View {
        TouchWindow(
            L10n.t("Stack Night Sky"), leading: leave,
            trailing: session.phase == .stacking
                ? TouchWindowAction(L10n.t("Stop"), isEnabled: !session.isStopping, run: session.stop) : nil,
            main: main
        ) {
            if let notice { nightSkyWarning(notice) }
            switch session.phase {
            case .analysing(let done, let total):
                ProgressView(value: Double(done), total: Double(max(total, 1))) {
                    Text(StarStackText.analysis(done, total))
                }.touchWindowRow()
                nightSkyNote(L10n.t("The photos stay as they are."))
            case .failed(let problem):
                nightSkyWarning(StarStackText.problem(problem))
            case .ready:
                choices
            case .stacking:
                ProgressView(value: session.progress?.fraction ?? 0) {
                    Text(StarStackText.progress(session.progress))
                }.touchWindowRow()
                nightSkyNote(L10n.t("Keep LumaHarbor open until the work finishes."))
            case .finished(let outcome):
                Text(String(format: L10n.t("“%@” is ready, made from %d photos."), outcome.url.lastPathComponent, outcome.frameCount))
                    .fixedSize(horizontal: false, vertical: true)
                    .touchWindowRow()
                if isFinishing { ProgressView(L10n.t("Getting ready…")).touchWindowRow() }
            }
        }
        .interactiveDismissDisabled()
    }

    private var leave: TouchWindowAction {
        switch session.phase {
        case .analysing, .ready: return TouchWindowAction(L10n.t("Cancel"), run: close)
        case .failed, .stacking, .finished: return TouchWindowAction(L10n.t("Close"), run: close)
        }
    }

    private var main: TouchWindowAction? {
        switch session.phase {
        case .ready:
            return TouchWindowAction(
                String(format: L10n.t("Stack %d Photos"), session.chosen.count), isEnabled: session.canStart, run: start
            )
        default: return nil
        }
    }

    @ViewBuilder
    private var choices: some View {
        Text(summary).fixedSize(horizontal: false, vertical: true).touchWindowRow()
        if let restorePreviews {
            nightSkyButton(L10n.t("Reload Preview"), action: restorePreviews)
        } else {
            StarStackComparison(session: session, maximumHeight: 310).touchWindowRow()
        }
        TouchWindowPicker(
            L10n.t("Size of the pictures"),
            note: session.showsFullSize ? L10n.t("Drag a photo to see another place. Both move together.")
                : L10n.t("Shown brighter here to make comparing easier. The file is not."),
            selection: $session.showsFullSize, options: [(false, L10n.t("Whole Photo")), (true, "100%")]
        )
        if restorePreviews == nil {
            StarStackStrip(session: session, loadThumbnail: loadThumbnail).touchWindowRow()
        }
        if !session.hasEnoughPhotos { nightSkyWarning(L10n.t("Choose at least three photos.")) }
        TouchWindowPicker(
            L10n.t("Stacking result"),
            note: session.product == .milkyWay
                ? L10n.t("Lines up the stars and averages the photos. The stars stay points, with less noise.")
                : L10n.t("Joins the path of every star to a line."),
            selection: $session.product, options: [(.milkyWay, L10n.t("Milky Way")), (.trails, L10n.t("Star Trails"))]
        )
        if session.product == .milkyWay {
            if session.findsGround {
                TouchWindowPicker(
                    L10n.t("Ground"),
                    note: session.keepsGround
                        ? L10n.t("For photos from a tripod. The sky follows the stars and the ground stays still, so both are sharp.")
                        : L10n.t("The ground follows the stars and gets blurred."),
                    selection: $session.keepsGround, options: [(true, L10n.t("Stack Separately")), (false, L10n.t("With the Sky"))]
                )
            } else {
                TouchWindowRow(L10n.t("Ground"), note: L10n.t("No border between sky and ground was found. If there is ground, it may be blurred.")) {
                    Text(L10n.t("With the Sky")).accessibilityLabel(L10n.t("Ground")).accessibilityValue(L10n.t("With the Sky"))
                        .accessibilityHint(L10n.t("No border between sky and ground was found. If there is ground, it may be blurred."))
                }
            }
        }
        TouchWindowRow(L10n.t("Clean Up"), note: L10n.t("Remove satellites, planes and hot pixels")) {
            Toggle(L10n.t("Clean Up"), isOn: $session.cleans)
                .labelsHidden()
                .accessibilityLabel(L10n.t("Clean Up"))
                .accessibilityHint(L10n.t("Remove satellites, planes and hot pixels"))
                .frame(minWidth: 44, minHeight: 44)
        }
        TouchWindowField(L10n.t("Filename"), text: Binding(
            get: { session.typedName ?? session.suggestedName }, set: { session.typedName = $0 }
        ), prompt: session.suggestedName)
        nightSkyNote(destination)
        nightSkyButton(L10n.t("Choose Another Folder…"), action: chooseFolder)
        if let problem = session.folderProblem ?? session.problem { nightSkyWarning(StarStackText.problem(problem)) }
    }

    private var destination: String {
        let size = StarStackText.size(session.fileByteCount)
        return session.isBesidePhotos
            ? String(format: L10n.t("Adds a DNG of about %@ to the same folder. You can edit it like any photo."), size)
            : String(format: L10n.t("Saves a DNG of about %@ in the folder “%@”."), size, session.folder.lastPathComponent)
    }

    private var summary: String {
        var text = StarStackText.settings(session).map {
            String(format: L10n.t("%d photos, all with %@. The photos stay as they are."), session.items.count, $0)
        } ?? String(format: L10n.t("%d photos. The photos stay as they are."), session.items.count)
        if session.items.contains(where: \.photo.hasEdits) { text += " " + L10n.t("Edits you made to them are not used.") }
        return text
    }
}

func nightSkyButton(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title).fixedSize(horizontal: false, vertical: true).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }.touchWindowRow()
}

func nightSkyNote(_ text: String) -> some View {
    Text(text).panelNoteFont().foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).touchWindowRow()
}

func nightSkyWarning(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
        .fixedSize(horizontal: false, vertical: true).touchWindowRow()
}
#endif
