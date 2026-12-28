import AppKit
import Combine
import EditorCore
import Localization
import SwiftUI

/// The SwiftUI app entry point.
///
/// Named `LumaHarborMainApp` rather than `LumaHarborApp` because the module is
/// already called `LumaHarborApp`; a type of the same name would shadow it.
@MainActor
private final class LibraryModelHolder: ObservableObject {
    let model = LibraryViewModel()
}

public struct LumaHarborMainApp: App {
    @StateObject private var libraryHolder = LibraryModelHolder()
    @NSApplicationDelegateAdaptor(LumaHarborAppDelegate.self) private var appDelegate

    public init() {}

    private var libraryModel: LibraryViewModel {
        libraryHolder.model
    }

    public var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(libraryModel)
                .frame(minWidth: 1_100, minHeight: 700)
                .onAppear { appDelegate.model = libraryModel }
        }
        .commands {
            LumaHarborCommands(model: libraryModel)
        }

        Settings {
            SettingsView()
        }
    }
}

/// Routes the native Edit menu and its key equivalents to uncommitted text
/// edits or to the photo history.
@MainActor
final class LumaHarborAppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let skyModelLifecycle = MacSkyModelLifecycle()
    private var modelObservation: AnyCancellable?
    private var historyObservation: AnyCancellable?
    private var menuDelegateProxies: [ObjectIdentifier: UndoRedoMenuDelegateProxy] = [:]
    private let fieldStartingText = NSMapTable<NSTextView, NSString>.weakToStrongObjects()
    var mainMenuProvider: () -> NSMenu? = { NSApplication.shared.mainMenu }
    var firstResponderProvider: () -> NSResponder? = { NSApplication.shared.keyWindow?.firstResponder }

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(fieldDidBeginEditing(_:)),
            name: NSControl.textDidBeginEditingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(fieldDidEndEditing(_:)),
            name: NSControl.textDidEndEditingNotification, object: nil)
    }

    weak var model: LibraryViewModel? {
        didSet {
            skyModelLifecycle.onPressure = { [weak model] pressure in
                guard pressure != .normal else { return }
                model?.editor.cancelSkyModelDetectionForMemoryPressure()
            }
            modelObservation = model?.objectWillChange.sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    self?.installUndoRedoMenuRouting(in: self?.mainMenuProvider())
                }
            }
            historyObservation = model?.editor.historyState.objectWillChange.sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    self?.installUndoRedoMenuRouting(in: self?.mainMenuProvider())
                }
            }
            installUndoRedoMenuRouting(in: mainMenuProvider())
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        skyModelLifecycle.start()
        DispatchQueue.main.async { [weak self] in
            self?.installUndoRedoMenuRouting(in: self?.mainMenuProvider())
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        installUndoRedoMenuRouting(in: mainMenuProvider())
    }

    var replyToTermination: (Bool) -> Void = { NSApplication.shared.reply(toApplicationShouldTerminate: $0) }
    /// Returns `true` when the user accepts losing the edits that couldn't be saved.
    var confirmQuitWithUnsavedEdits: (EditorAlert?) -> Bool = LumaHarborAppDelegate.presentUnsavedEditsAlert
    private var isSavingBeforeTermination = false

    /// Autosave waits for a pause in editing, so quitting inside that window
    /// has to write the last edit first. A batch step that is still copying
    /// settings to other photos has to finish, too.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isSavingBeforeTermination { return .terminateLater }
        model?.endOpenBatchDrag()
        guard let model, model.editor.hasPendingWrites || model.hasBatchWork || model.starStack?.phase == .stacking else { return .terminateNow }
        let editor = model.editor

        isSavingBeforeTermination = true
        Task { @MainActor in
            var shouldQuit = true
            // Saving can end a drag and start its batch step, and the editor
            // stays usable while a batch step is running.
            repeat {
                model.endOpenBatchDrag()
                if editor.hasPendingWrites {
                    // An older alert must not be shown as the reason this save failed.
                    editor.alert = nil
                    if !(await editor.flushPendingEdits()) {
                        // Shown here with a way to quit, so don't show it again in the editor.
                        let failure = editor.alert
                        editor.alert = nil
                        shouldQuit = confirmQuitWithUnsavedEdits(failure)
                        if shouldQuit {
                            model.endOpenBatchDrag()
                            repeat { await model.finishBatchWork() } while model.endOpenBatchDrag()
                        }
                        break
                    }
                }
                await model.finishBatchWork()
                // Saving can write the value of a drag that is still open.
            } while model.endOpenBatchDrag() || editor.hasPendingWrites || model.hasBatchWork
            // Otherwise a file could stay behind half written.
            if shouldQuit { await model.starStack?.closeAndWait() }
            isSavingBeforeTermination = false
            replyToTermination(shouldQuit)
        }
        return .terminateLater
    }

    private static func presentUnsavedEditsAlert(_ failure: EditorAlert?) -> Bool {
        // Quitting from the Dock or logging out can leave another app in front.
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failure?.title ?? L10n.t("Couldn't save your edits")
        alert.informativeText = [failure?.message, failure?.nextStep, L10n.t("If you quit now, your latest edits will be lost.")]
            .compactMap { $0 }
            .joined(separator: "\n\n")
        alert.addButton(withTitle: L10n.t("Cancel"))
        alert.addButton(withTitle: L10n.t("Quit Anyway")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func applicationWillTerminate(_ notification: Notification) {
        skyModelLifecycle.stop()
    }

    @objc func undo(_ sender: Any?) {
        if let history = focusedTextHistory, history.canUndo {
            history.undo()
        } else {
            model?.editor.undo()
        }
    }

    @objc func redo(_ sender: Any?) {
        if let history = focusedTextHistory, history.canRedo {
            history.redo()
        } else {
            model?.editor.redo()
        }
    }

    /// AppKit calls this on whichever responder it found for the menu item's
    /// action -- here, only ever `undo(_:)`/`redo(_:)`, since those are the
    /// only actions this delegate implements. Anything else is left enabled,
    /// matching `NSMenuItemValidation`'s "no opinion" default.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)):
            return focusedTextHistory?.canUndo == true || model?.editor.canUndo == true
        case #selector(redo(_:)):
            return focusedTextHistory?.canRedo == true || model?.editor.canRedo == true
        default: return true
        }
    }

    func routeUndoRedoMenuItems(in menu: NSMenu?) {
        for item in menu?.items ?? [] {
            switch item.action {
            case #selector(undo(_:)), #selector(redo(_:)):
                if item.target !== self {
                    item.target = self
                }
            default:
                break
            }
            routeUndoRedoMenuItems(in: item.submenu)
        }
    }

    func installUndoRedoMenuRouting(in menu: NSMenu?) {
        guard let menu else { return }
        routeUndoRedoMenuItems(in: menu)

        for item in menu.items {
            guard let submenu = item.submenu else { continue }
            let containsUndoRedo = submenu.items.contains {
                $0.action == #selector(undo(_:)) || $0.action == #selector(redo(_:))
            }
            if containsUndoRedo {
                let identifier = ObjectIdentifier(submenu)
                if let proxy = submenu.delegate as? UndoRedoMenuDelegateProxy {
                    menuDelegateProxies[identifier] = proxy
                } else {
                    let proxy = UndoRedoMenuDelegateProxy(
                        downstream: submenu.delegate,
                        owner: self
                    )
                    menuDelegateProxies[identifier] = proxy
                    submenu.delegate = proxy
                }
            }
            installUndoRedoMenuRouting(in: submenu)
        }
    }

    @objc private func fieldDidBeginEditing(_ notification: Notification) {
        guard let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView,
              fieldStartingText.object(forKey: editor) == nil,
              let startingText = (editor.string as NSString).copy() as? NSString else { return }
        // Capture a snapshot of AppKit's mutable buffer before the first change.
        fieldStartingText.setObject(startingText, forKey: editor)
    }

    @objc private func fieldDidEndEditing(_ notification: Notification) {
        guard let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView else { return }
        // AppKit clears its native history on blur. Forget the baseline too
        // because the window can reuse this editor for a different field.
        fieldStartingText.removeObject(forKey: editor)
    }

    private var focusedTextHistory: UndoManager? {
        guard let textView = firstResponderProvider() as? NSTextView,
              textView.isEditable else { return nil }
        if textView.isFieldEditor {
            guard let startingText = fieldStartingText.object(forKey: textView),
                  textView.string != startingText as String || textView.hasMarkedText() else { return nil }
        }
        return textView.undoManager
    }
}

extension NSWindow {
    func endFieldEditing() {
        guard (firstResponder as? NSTextView)?.isFieldEditor == true else { return }
        makeFirstResponder(nil)
    }
}

/// Keeps SwiftUI's private menu delegate in charge of rebuilding the menu,
/// then patches Undo/Redo only after that rebuild finishes. Optional delegate
/// callbacks not implemented here continue to the original delegate through
/// Objective-C forwarding.
@MainActor
private final class UndoRedoMenuDelegateProxy: NSObject, NSMenuDelegate {
    private weak var downstream: (any NSMenuDelegate)?
    private weak var owner: LumaHarborAppDelegate?

    init(downstream: (any NSMenuDelegate)?, owner: LumaHarborAppDelegate) {
        self.downstream = downstream
        self.owner = owner
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        downstream?.menuNeedsUpdate?(menu)
        owner?.routeUndoRedoMenuItems(in: menu)
    }

    override func responds(to selector: Selector!) -> Bool {
        selector == #selector(NSMenuDelegate.menuNeedsUpdate(_:))
            || downstream?.responds(to: selector) == true
            || super.responds(to: selector)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        if downstream?.responds(to: selector) == true {
            return downstream
        }
        return super.forwardingTarget(for: selector)
    }
}
