import AdjustmentUI
import EditorCore
import Localization
import SwiftUI

struct PadStarStackWindow: View {
    @ObservedObject var coordinator: PadNightSkyCoordinator
    @ObservedObject var session: StarStackSession
    let services: PadAppServices
    @State private var isChoosingFolder = false

    private var restoreAction: (() -> Void)? {
        guard coordinator.previewsDiscarded, !coordinator.isWriting else { return nil }
        return { coordinator.restorePreviews() }
    }

    private var window: TouchStarStackWindow {
        TouchStarStackWindow(
            session: session, loadThumbnail: { photo in await services.loadThumbnailData(for: photo) },
            start: { coordinator.startStack(session) }, close: { coordinator.close() },
            chooseFolder: { isChoosingFolder = true }, restorePreviews: restoreAction,
            isFinishing: coordinator.isFinishing, notice: coordinator.notice
        )
    }

    var body: some View {
        window.sheet(isPresented: $isChoosingFolder) {
            FolderDocumentPicker(
                onPick: { url in
                    coordinator.chooseOutputFolder(url, for: session)
                    isChoosingFolder = false
                },
                onCancel: { isChoosingFolder = false }
            )
        }
    }
}

/// Stays available after the new stack opens, including if navigation changed.
struct PadFinishedStackBar: View {
    let filename: String
    let canAdjustSky: Bool
    let adjustSky: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(filename).font(.caption).lineLimit(2).truncationMode(.middle)
                Button(action: adjustSky) {
                    Text(L10n.t("Adjust Sky Colors…"))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(!canAdjustSky)
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L10n.t("Close"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(.bar)
    }
}
