import AdjustmentUI
import SwiftUI
import Localization
import PhotoLibraryCore

/// macOS menu bar and keyboard shortcuts (spec §4: AppKit-backed capabilities
/// where SwiftUI alone isn't enough).
struct LumaHarborCommands: Commands {
    @ObservedObject var model: LibraryViewModel

    /// Phase 2.3 (spec §6.3): the same `@AppStorage` keys `RootView`/
    /// `EditorView` bind, so toggling from the menu bar and toggling from
    /// `RootView`'s own Workspace menu always agree.
    @AppStorage(WorkspaceLayoutState.StorageKey.showSidebar) private var showSidebar = true
    @AppStorage(WorkspaceLayoutState.StorageKey.showInspector) private var showInspector = true
    @AppStorage(WorkspaceLayoutState.StorageKey.showFilmstrip) private var showFilmstrip = true
    @AppStorage(WorkspaceLayoutState.StorageKey.focusMode) private var focusMode = false
    @AppStorage(FocusPointOverlayPolicy.storageKey) private var showFocusPoint = false

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L10n.t("Add Photo Folder…")) {
                model.presentAddFolderPanel()
            }
            .keyboardShortcut("o", modifiers: .command)
        }

        // The native Edit menu keeps its shortcuts and localization.
        // LumaHarborAppDelegate routes its Undo/Redo actions to the active history.
        CommandGroup(replacing: .saveItem) {
            Button(L10n.t("Save Adjustments")) {
                Task { await model.editor.save() }
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(model.editor.photo == nil)

            Button(L10n.t("Export JPEG…")) {
                model.isShowingExportSheet = true
            }
            .keyboardShortcut("e", modifiers: .command)
            .disabled(model.selectedPhotoID == nil)

            Button(L10n.t("Export Selected Photos…")) {
                model.isShowingBatchExportSheet = true
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(model.selectedPhotoIDs.isEmpty)
        }

        // Phase 2.3 (spec §6.3): a menu-bar path to the same workspace
        // toggles `RootView`'s own Workspace menu offers, plus the one
        // shortcut the spec calls for -- Focus Mode. Command+Shift always
        // gates it, so a plain "f" keeps typing normally in any text field.
        CommandMenu(L10n.t("View")) {
            Toggle(L10n.t("Show Sidebar"), isOn: $showSidebar)
            Toggle(L10n.t("Show Inspector"), isOn: $showInspector)
            Toggle(L10n.t("Show Filmstrip"), isOn: $showFilmstrip)
            Divider()
            Toggle(L10n.t("Distraction-Free Mode"), isOn: $focusMode)
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Divider()
            Toggle(L10n.t("Show Focus Point"), isOn: $showFocusPoint)
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(!FocusPointOverlayPolicy.isToggleAvailable(focusLocation: model.editor.focusLocation))
            Button(L10n.t("Zoom to Focus Point")) {
                model.requestZoomToFocusPoint()
            }
            .disabled(!canZoomToFocusPoint)
        }

        CommandMenu(L10n.t("Photo")) {
            Button(L10n.t("Next Photo")) { model.selectNextPhoto() }
                .keyboardShortcut("]", modifiers: .command)
            Button(L10n.t("Previous Photo")) { model.selectPreviousPhoto() }
                .keyboardShortcut("[", modifiers: .command)

            Button(L10n.t("Select All")) { model.selectAllVisible() }
                .keyboardShortcut("a", modifiers: .command)
                .disabled(model.visiblePhotos.isEmpty)

            Divider()

            Button(L10n.t("Compare Photos"), action: model.compareSelectedPhotos)
                .disabled(model.selectedPhotoID != nil || model.selectedPhotoIDs.count != 2 || model.comparisonSelection != nil)

            Button(L10n.t("Show Original")) {
                model.editor.isShowingOriginal.toggle()
            }
            .keyboardShortcut("\\", modifiers: [])
            .disabled(!model.editor.canCompareWithOriginal)

            Button(L10n.t("Reset All Adjustments")) { model.editor.resetAll() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.editor.photo == nil || !model.editor.hasEdits)

            Divider()

            Menu(L10n.t("Rating")) {
                ForEach(0...5, id: \.self) { value in
                    Button {
                        guard Self.allowsPhotoShortcut else { return }
                        model.setRatingForSelectedPhoto(value)
                    } label: {
                        Label(value == 0 ? L10n.t("Unrated") : "\(value)", systemImage: "star.fill")
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(value))), modifiers: [])
                }
            }

            Menu(L10n.t("Color Label")) {
                Button(L10n.t("No Color Label")) {
                    model.setColorLabel(nil, for: model.colorLabelTargets)
                }
                ForEach(Array(PhotoColorLabel.allCases.enumerated()), id: \.element) { index, color in
                    Button(color.localizedName) {
                        guard Self.allowsPhotoShortcut else { return }
                        model.setColorLabel(color, for: model.colorLabelTargets)
                    }
                    .keyboardShortcut(index < 4
                        ? KeyboardShortcut(KeyEquivalent(Character(String(index + 6))), modifiers: [])
                        : nil)
                }
            }
            .disabled((model.selectedPhotoID == nil && model.selectedPhotoIDs.isEmpty)
                      || model.comparisonSelection != nil)

            Menu(L10n.t("Flag")) {
                Button(L10n.t("Pick")) {
                    guard Self.allowsPhotoShortcut else { return }
                    model.setFlagForSelectedPhoto(.pick)
                }
                .keyboardShortcut("p", modifiers: [])
                Button(L10n.t("Reject")) {
                    guard Self.allowsPhotoShortcut else { return }
                    model.setFlagForSelectedPhoto(.reject)
                }
                .keyboardShortcut("x", modifiers: [])
                Button(L10n.t("Clear Flag")) {
                    guard Self.allowsPhotoShortcut else { return }
                    model.setFlagForSelectedPhoto(.none)
                }
                .keyboardShortcut("u", modifiers: [])
            }

            Button(L10n.t("Undo Batch Sync")) {
                Task {
                    guard let summary = await model.undoLastBatchTransaction() else { return }
                    model.alert = UserAlert(
                        title: L10n.t("Batch Sync Undone"),
                        message: LibraryViewModel.batchUndoSummaryMessage(summary)
                    )
                }
            }
            .disabled(model.lastBatchTransaction == nil)

            Divider()

            Button(L10n.t("Rescan Folder")) { model.startScan() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!(model.selectedLibrary?.isOnline ?? false))
        }
    }

    private var canZoomToFocusPoint: Bool {
        model.editor.displayedImage != nil
            && FocusPointOverlayPolicy.canZoomToFocusPoint(
                focusLocation: model.editor.focusLocation,
                orientation: model.editor.photo?.metadata.orientation,
                geometry: model.editor.displayedAdjustments.geometry,
                toolMode: model.editor.toolMode,
                compareMode: model.editor.compareMode,
                isShowingOriginal: model.editor.isShowingOriginal
            )
    }

    private static var allowsPhotoShortcut: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return true }
        if responder is NSTextField || responder is NSTextView { return false }
        if let fieldEditor = responder as? NSView, fieldEditor.nextResponder is NSTextView {
            return false
        }
        return true
    }
}
