import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

/// The photos on both sides of the open one, in the order of the library.
struct PadPhotoNeighbors {
    var previous: PhotoAsset?
    var next: PhotoAsset?
}

/// The document toolbar is kept separate from the editor root so toolbar
/// actions remain identical when the canvas and Inspector containers adapt.
struct PadEditorToolbar: ToolbarContent {
    @ObservedObject var model: PadEditorModel
    @ObservedObject var editor: EditorSession
    @ObservedObject var skyMap: SkyMapState
    @ObservedObject var batchCoordinator: PadBatchAdjustmentCoordinator
    let exportedURL: URL?
    let selectedPhotoCount: Int
    @Binding var isExporting: Bool
    @Binding var isPresentingExportOptions: Bool
    @Binding var isPresentingFileExporter: Bool
    @Binding var isSavingToPhotos: Bool
    let hasAdjustmentsClipboard: Bool
    let onAdjustmentAction: (AdjustmentTransferAction) -> Void
    let onClose: () -> Void
    /// The photos before and after this one in the library. `nil` for a file
    /// that is not in the library's list.
    let neighbors: PadPhotoNeighbors?
    let onOpenPhoto: (PhotoAsset) -> Void
    let onPresentInspector: () -> Void
    let onSaveToPhotos: (URL) -> Void
    let onBatchMessage: (String) -> Void
    let onColorLabelNotice: (String?) -> Void
    let onZoomToFocusPoint: () -> Void
    let onAdjustSkyColors: (() -> Void)?

    @AppStorage(FocusPointOverlayPolicy.storageKey) private var showFocusPoint = false

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(L10n.t("Close"), action: onClose)
                .disabled(model.isPreparingDocument)
        }
        ToolbarItem(placement: .principal) {
            HStack(spacing: 0) {
                if let neighbors {
                    stepButton("Previous Photo", symbol: "chevron.left", photo: neighbors.previous)
                }
                Text(verbatim: model.document?.workingURL.deletingPathExtension().lastPathComponent ?? "")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                if let neighbors {
                    stepButton("Next Photo", symbol: "chevron.right", photo: neighbors.next)
                }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button(action: onPresentInspector) {
                CaptionedToolbarLabel(L10n.t("Adjustments"), systemImage: "slider.horizontal.3")
            }
            .accessibilityLabel(Text(L10n.t("Adjustments")))
            .accessibilityHint(Text(L10n.t("Show Inspector")))
        }
        ToolbarItemGroup(placement: .primaryAction) {
            SkyMapButton(map: skyMap)
            Button {
                isPresentingExportOptions = true
            } label: {
                if isExporting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    CaptionedToolbarLabel(L10n.t("Export"), systemImage: "square.and.arrow.up")
                }
            }
            .disabled(isExporting || model.document == nil || editor.firstEdit != nil)
            .accessibilityLabel(Text(L10n.t("Export")))

            if let exportedURL {
                ShareLink(item: exportedURL) {
                    CaptionedToolbarLabel(L10n.t("Share"), systemImage: "square.and.arrow.up.on.square")
                }
                .accessibilityLabel(Text(L10n.t("Share exported photo")))

                Button {
                    onSaveToPhotos(exportedURL)
                } label: {
                    if isSavingToPhotos {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        CaptionedToolbarLabel(L10n.t("Save to Photos"), systemImage: "photo.badge.plus")
                    }
                }
                .disabled(isSavingToPhotos)

                Button {
                    isPresentingFileExporter = true
                } label: {
                    CaptionedToolbarLabel(L10n.t("Save to Files"), systemImage: "folder")
                }
                .accessibilityLabel(Text(L10n.t("Save to Files")))
            }

            if let document = model.document {
                PadDocumentColorLabelAction(
                    document: document, coordinator: batchCoordinator,
                    onFailure: { message in
                        if model.document?.id == document.id { onBatchMessage(message) }
                    },
                    onNotice: { message in
                        if model.document?.id == document.id { onColorLabelNotice(message) }
                    }
                )
                .id(document.id)
            }
            compareMenu
            adjustmentClipboardMenu
        }
    }

    private func stepButton(_ titleKey: String, symbol: String, photo: PhotoAsset?) -> some View {
        Button {
            if let photo { onOpenPhoto(photo) }
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(photo == nil || model.isPreparingDocument)
        .accessibilityLabel(Text(L10n.t(titleKey)))
    }

    private var compareMenu: some View {
        Menu {
            compareModeRow(.single, title: L10n.t("Single View"), symbol: "rectangle")
            compareModeRow(.sideBySide, title: L10n.t("Side by Side"), symbol: "rectangle.split.2x1")
                .disabled(!editor.canCompareWithOriginal || editor.firstEdit != nil)
            compareModeRow(.verticalWipe, title: L10n.t("Wipe"), symbol: "rectangle.split.2x1.fill")
                .disabled(!editor.canCompareWithOriginal || editor.firstEdit != nil)

            Divider()

            Toggle(isOn: $editor.isShowingOriginal) {
                Label(L10n.t("Show Original"), systemImage: "eye")
            }
            .disabled(editor.compareMode != .single || !editor.canCompareWithOriginal)

            Divider()

            Toggle(isOn: $showFocusPoint) {
                Label(L10n.t("Show Focus Point"), systemImage: "viewfinder")
            }
            .disabled(!FocusPointOverlayPolicy.isToggleAvailable(focusLocation: editor.focusLocation))
            .accessibilityHint(Text(FocusPointOverlayPolicy.toggleHelp(focusLocation: editor.focusLocation)))

            if !FocusPointOverlayPolicy.isToggleAvailable(focusLocation: editor.focusLocation) {
                Text(FocusPointOverlayPolicy.Strings.noFocusData)
            }

            Button {
                onZoomToFocusPoint()
            } label: {
                Label(L10n.t("Zoom to Focus Point"), systemImage: "scope")
            }
            .disabled(!canZoomToFocusPoint)
            .accessibilityHint(Text(FocusPointOverlayPolicy.zoomHelp(
                focusLocation: editor.focusLocation,
                orientation: editor.photo?.metadata.orientation,
                geometry: editor.displayedAdjustments.geometry
            )))

            if !editor.snapshots.isEmpty {
                Divider()
                Menu(L10n.t("Compare with Snapshot")) {
                    ForEach(editor.snapshots) { snap in
                        Button {
                            if editor.comparisonSnapshot?.id == snap.id {
                                editor.setComparisonSnapshot(nil)
                            } else {
                                editor.setComparisonSnapshot(snap)
                            }
                        } label: {
                            HStack {
                                Text(snap.name)
                                if editor.comparisonSnapshot?.id == snap.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    if editor.comparisonSnapshot != nil {
                        Divider()
                        Button(L10n.t("Exit Compare")) {
                            editor.setComparisonSnapshot(nil)
                        }
                    }
                }
            }
        } label: {
            CaptionedToolbarLabel(L10n.t("Compare Mode"), caption: L10n.t("Compare"), systemImage: "rectangle.on.rectangle")
        }
        .accessibilityLabel(Text(L10n.t("Compare")))
        .accessibilityValue(Text(editor.compareMode.localizedName))
    }

    /// A toggle, so the menu puts a check mark at the mode in use.
    private func compareModeRow(_ mode: EditorSession.CompareMode, title: String, symbol: String) -> some View {
        Toggle(isOn: Binding(get: { editor.compareMode == mode }, set: { _ in editor.setCompareMode(mode) })) {
            Label(title, systemImage: symbol)
        }
    }

    private var canZoomToFocusPoint: Bool {
        editor.displayedImage != nil
            && FocusPointOverlayPolicy.canZoomToFocusPoint(
                focusLocation: editor.focusLocation,
                orientation: editor.photo?.metadata.orientation,
                geometry: editor.displayedAdjustments.geometry,
                toolMode: editor.toolMode,
                compareMode: editor.compareMode,
                isShowingOriginal: editor.isShowingOriginal
            )
    }

    private var adjustmentClipboardMenu: some View {
        Menu {
            if let onAdjustSkyColors {
                Button(action: onAdjustSkyColors) {
                    Label(L10n.t("Adjust Sky Colors…"), systemImage: "sparkles")
                }
            }
            Button {
                onAdjustmentAction(.copy)
            } label: {
                Label(L10n.t("Copy Adjustments"), systemImage: "doc.on.doc")
            }
            .disabled(editor.photo == nil)

            Button {
                onAdjustmentAction(.paste)
            } label: {
                Label(L10n.t("Paste Adjustments"), systemImage: "doc.on.clipboard")
            }
            .disabled(editor.photo == nil || !hasAdjustmentsClipboard)

            if selectedPhotoCount > 1 {
                Button {
                    onAdjustmentAction(.sync)
                } label: {
                    Label(L10n.t("Sync Settings…"), systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(batchCoordinator.sourcePhotoID == nil || batchCoordinator.isSyncing)
            }

            Button {
                Task {
                    guard let summary = await batchCoordinator.undoLastTransaction() else { return }
                    onBatchMessage(PadBatchAdjustmentCoordinator.undoSummaryMessage(summary))
                }
            } label: {
                Label(L10n.t("Undo Batch Sync"), systemImage: "arrow.uturn.backward")
            }
            .disabled(batchCoordinator.lastTransaction == nil)
        } label: {
            CaptionedToolbarLabel(L10n.t("More"), systemImage: "ellipsis.circle")
        }
    }
}


private struct PadDocumentColorLabelAction: View {
    let document: PhotoDocument
    let coordinator: PadBatchAdjustmentCoordinator
    let onFailure: (String) -> Void
    let onNotice: (String?) -> Void

    @State private var label: PhotoColorLabel?
    @State private var isLoading = true
    @State private var isSaving = false

    var body: some View {
        PhotoColorLabelMenu(current: label, showsCaption: true) { value in
            guard !isLoading, !isSaving else { return }
            isSaving = true
            Task {
                defer { isSaving = false }
                do {
                    let destination = try await coordinator.setColorLabel(value, for: document)
                    label = value
                    onNotice(destination == .libraryIndex
                        ? L10n.t("Color label saved in LumaHarbor. The XMP file couldn't be written.")
                        : nil)
                } catch {
                    onFailure(L10n.t("Couldn't save color label"))
                }
            }
        }
        .disabled(isLoading || isSaving)
        .task(id: document.id) {
            let loaded = try? await coordinator.colorLabel(for: document)
            guard !Task.isCancelled else { return }
            label = loaded
            isLoading = false
        }
    }
}
