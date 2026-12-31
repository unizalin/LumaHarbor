import AdjustmentUI
import AppKit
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
        CommandGroup(replacing: .appInfo) {
            Button(L10n.t("About Rinascura")) { AboutWindow.show() }
        }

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
            .disabled(model.selectedPhotoID == nil || model.editor.firstEdit != nil)

            Button(L10n.t("Export Selected Photos…")) {
                model.isShowingBatchExportSheet = true
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(model.selectedPhotoIDs.isEmpty || model.editor.firstEdit != nil)
        }

        // Phase 2.3 (spec §6.3): a menu-bar path to the same workspace
        // toggles `RootView`'s own Workspace menu offers, plus the one
        // shortcut the spec calls for -- Focus Mode. Command+Shift always
        // gates it, so a plain "f" keeps typing normally in any text field.
        CommandMenu(L10n.t("View")) {
            Toggle(L10n.t("Show Sidebar"), isOn: $showSidebar)
            // The suggestions and their Cancel button are in the inspector.
            Toggle(L10n.t("Show Inspector"), isOn: $showInspector)
                .disabled(model.editor.firstEdit != nil)
            Toggle(L10n.t("Show Filmstrip"), isOn: $showFilmstrip)
            Divider()
            Toggle(L10n.t("Distraction-Free Mode"), isOn: $focusMode)
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model.editor.firstEdit != nil)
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

            // Keep enabled so SwiftUI never caches a stale `.disabled` state
            // across focus changes or empty search results; route active AppKit
            // text responders directly before falling back to photo selection.
            Button(L10n.t("Select All")) {
                Self.performSelectAll(
                    for: model,
                    firstResponder: NSApp?.keyWindow?.firstResponder
                )
            }
            .keyboardShortcut("a", modifiers: .command)

            Divider()

            Button(L10n.t("Compare Photos"), action: model.compareSelectedPhotos)
                .disabled(model.selectedPhotoID != nil || model.selectedPhotoIDs.count != 2 || model.isReviewingPhotos)

            Button(L10n.t("Stack Night Sky…"), action: model.presentStarStack)
                .disabled(!model.canStackStars || model.isReviewingPhotos)

            Button(L10n.t("Sky Colors and Star Map…"), action: model.presentSkyColors)
                .disabled(!model.canAdjustSkyColors)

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
                        model.setRatingForSelectedPhoto(value)
                    } label: {
                        Label(value == 0 ? L10n.t("Unrated") : "\(value)", systemImage: "star.fill")
                    }
                }
            }
            .disabled(model.curationTargets.isEmpty || model.isReviewingPhotos)

            Menu(L10n.t("Color Label")) {
                Button(L10n.t("No Color Label")) {
                    model.setColorLabel(nil, for: model.curationTargets)
                }
                ForEach(PhotoColorLabel.allCases, id: \.self) { color in
                    Button(color.localizedName) {
                        model.setColorLabel(color, for: model.curationTargets)
                    }
                }
            }
            .disabled(model.curationTargets.isEmpty || model.isReviewingPhotos)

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
            .disabled(model.isReviewingPhotos)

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

    enum SelectAllAction: Equatable {
        case textResponder
        case photos
        case ignored
    }

    private enum TextSelectAllTarget {
        case text(NSText)
        case textField(NSTextField)

        @MainActor
        func selectAll() {
            switch self {
            case .text(let text):
                text.selectAll(nil)
            case .textField(let field):
                if let editor = field.currentEditor() {
                    editor.selectAll(nil)
                } else {
                    field.selectText(nil)
                }
            }
        }
    }

    @discardableResult
    @MainActor
    static func performSelectAll(
        for model: LibraryViewModel,
        firstResponder: NSResponder?,
        hasActiveMarkedText: Bool? = nil
    ) -> SelectAllAction {
        if let textTarget = textSelectAllTarget(for: firstResponder) {
            textTarget.selectAll()
            return .textResponder
        }
        guard isPhotoShortcutAllowed(for: firstResponder, hasActiveMarkedText: hasActiveMarkedText) else {
            return .ignored
        }
        guard !model.visiblePhotos.isEmpty else {
            return .ignored
        }
        model.selectAllVisible()
        return .photos
    }

    @MainActor
    static func isPhotoShortcutAllowed(
        for firstResponder: NSResponder?,
        hasActiveMarkedText: Bool? = nil
    ) -> Bool {
        let isComposingContext = hasActiveMarkedText ?? (NSTextInputContext.current?.client.hasMarkedText() == true)
        if isComposingContext { return false }
        if textSelectAllTarget(for: firstResponder) != nil { return false }
        if isComposingText(firstResponder) { return false }
        return true
    }

    @MainActor
    private static var allowsPhotoShortcut: Bool {
        isPhotoShortcutAllowed(for: NSApp?.keyWindow?.firstResponder)
    }

    @MainActor
    private static func textSelectAllTarget(for firstResponder: NSResponder?) -> TextSelectAllTarget? {
        var current = firstResponder
        var visited: Set<ObjectIdentifier> = []
        while let responder = current {
            if responder is NSWindow || responder is NSWindowController || responder is NSApplication {
                break
            }
            guard visited.insert(ObjectIdentifier(responder)).inserted else { break }
            if let textView = responder as? NSTextView {
                return .text(textView)
            }
            if let text = responder as? NSText {
                return .text(text)
            }
            if let field = responder as? NSTextField {
                return .textField(field)
            }
            current = responder.nextResponder
        }
        return nil
    }

    @MainActor
    private static func isComposingText(_ firstResponder: NSResponder?) -> Bool {
        var current = firstResponder
        var visited: Set<ObjectIdentifier> = []
        while let responder = current {
            if responder is NSWindow || responder is NSWindowController || responder is NSApplication {
                break
            }
            guard visited.insert(ObjectIdentifier(responder)).inserted else { break }
            if (responder as? NSTextInputClient)?.hasMarkedText() == true {
                return true
            }
            current = responder.nextResponder
        }
        return false
    }
}
