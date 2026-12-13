import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

/// The document toolbar is kept separate from the editor root so toolbar
/// actions remain identical when the canvas and Inspector containers adapt.
struct PadEditorToolbar: ToolbarContent {
    @ObservedObject var model: PadEditorModel
    @ObservedObject var editor: EditorSession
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
    let onPresentInspector: () -> Void
    let onSaveToPhotos: (URL) -> Void
    let onBatchMessage: (String) -> Void
    let onZoomToFocusPoint: () -> Void

    @AppStorage(FocusPointOverlayPolicy.storageKey) private var showFocusPoint = false

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(L10n.t("Close"), action: onClose)
                .disabled(model.isPreparingDocument)
        }
        ToolbarItem(placement: .primaryAction) {
            Button(action: onPresentInspector) {
                Label(L10n.t("Adjustments"), systemImage: "slider.horizontal.3")
            }
            .accessibilityLabel(Text(L10n.t("Adjustments")))
            .accessibilityHint(Text(L10n.t("Show Inspector")))
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                isPresentingExportOptions = true
            } label: {
                if isExporting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label(L10n.t("Export"), systemImage: "square.and.arrow.up")
                }
            }
            .disabled(isExporting || model.document == nil)
            .accessibilityLabel(Text(L10n.t("Export")))

            if let exportedURL {
                ShareLink(item: exportedURL) {
                    Label(L10n.t("Share"), systemImage: "square.and.arrow.up.on.square")
                }
                .accessibilityLabel(Text(L10n.t("Share exported photo")))

                Button {
                    onSaveToPhotos(exportedURL)
                } label: {
                    if isSavingToPhotos {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(L10n.t("Save to Photos"), systemImage: "photo.badge.plus")
                    }
                }
                .disabled(isSavingToPhotos)

                Button {
                    isPresentingFileExporter = true
                } label: {
                    Label(L10n.t("Save to Files"), systemImage: "folder")
                }
                .accessibilityLabel(Text(L10n.t("Save to Files")))
            }

            if let document = model.document {
                PadDocumentColorLabelAction(
                    document: document, coordinator: batchCoordinator, onFailure: onBatchMessage
                )
                .id(document.id)
            }
            compareMenu
            adjustmentClipboardMenu
        }
    }

    private var compareMenu: some View {
        Menu {
            Button {
                editor.setCompareMode(.single)
            } label: {
                Label(L10n.t("Single View"), systemImage: "rectangle")
            }
            .disabled(editor.compareMode == .single)

            Button {
                editor.setCompareMode(.sideBySide)
            } label: {
                Label(L10n.t("Side by Side"), systemImage: "rectangle.split.2x1")
            }
            .disabled(!editor.canCompareWithOriginal)

            Button {
                editor.setCompareMode(.verticalWipe)
            } label: {
                Label(L10n.t("Wipe"), systemImage: "rectangle.split.2x1.fill")
            }
            .disabled(!editor.canCompareWithOriginal)

            Divider()

            Toggle(isOn: $editor.isShowingOriginal) {
                Label(L10n.t("Hold Before"), systemImage: "eye")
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
            Label(L10n.t("Compare Mode"), systemImage: "rectangle.on.rectangle")
        }
        .accessibilityLabel(Text(L10n.t("Compare")))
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
            Label(L10n.t("Adjustments Actions"), systemImage: "slider.horizontal.2.square")
        }
    }
}


private struct PadDocumentColorLabelAction: View {
    let document: PhotoDocument
    let coordinator: PadBatchAdjustmentCoordinator
    let onFailure: (String) -> Void

    @State private var label: PhotoColorLabel?
    @State private var ready = false
    @State private var isSaving = false

    var body: some View {
        PhotoColorLabelMenu(selection: ready ? .uniform(label) : .unavailable) { value in
            guard !isSaving else { return }
            isSaving = true
            Task {
                defer { isSaving = false }
                do {
                    try await coordinator.setColorLabel(value, for: document)
                    label = value
                } catch {
                    if document.storageMode == .inPlace, document.indexedPhotoID == nil,
                       let writeError = error as? AtomicWriteError,
                       case .destinationNotWritable = writeError {
                        onFailure(L10n.t("Can't write an XMP file next to this photo. Open it as an App Copy to save its color label."))
                    } else if document.storageMode == .inPlace, document.indexedPhotoID == nil {
                        onFailure(L10n.t("Couldn't save the color label to the XMP file next to this photo."))
                    } else {
                        onFailure(L10n.t("Couldn't save color label"))
                    }
                }
            }
        }
        .disabled(!ready || isSaving)
        .task(id: document.id) {
            do {
                let loaded = try await coordinator.colorLabel(for: document)
                guard !Task.isCancelled else { return }
                label = loaded
                ready = true
            } catch {
                if !Task.isCancelled { onFailure(L10n.t("Couldn't read the color label from the XMP file.")) }
            }
        }
    }
}
