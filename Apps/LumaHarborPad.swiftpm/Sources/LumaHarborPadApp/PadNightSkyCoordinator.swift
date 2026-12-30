import Combine
import EditorCore
import Foundation
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI

@MainActor
final class PadNightSkyCoordinator: ObservableObject {
    enum Window {
        case stack(StarStackSession)
        case sky(SkyColorSession)
    }

    struct Position: Equatable {
        let intent: UUID
        let folder: LibrarySelection
        let selection: Set<PhotoID>
        let documentID: UUID?
    }

    struct FinishedStack {
        let url: URL
        let destination: Destination
        let scope: ScopedFolderAccess?
    }

    enum Destination {
        case external(scope: URL)
        case appStorage
    }

    @Published private(set) var window: Window?
    @Published private(set) var isFinishing = false
    @Published private(set) var isWriting = false
    @Published private(set) var previewsDiscarded = false
    @Published private(set) var notice: String?
    @Published private(set) var finishedStack: FinishedStack?
    @Published private(set) var isClosing = false

    private let services: PadAppServices
    private let activity = PadNightSkyActivity.make()
    private var opening: NightSkyPhotoOpening { services.nightSkyOpening }
    private var loadTask: Task<Void, Never>?
    private var workTask: Task<Void, Never>?
    private var sourceScope: ScopedFolderAccess?
    private var outputScope: ScopedFolderAccess?
    /// A folder that is no source. Only the one who picked it may write there.
    private var pickedFolder: ScopedFolderAccess?
    private var destination: Destination?
    private var journey: SkyColorSession.Journey?
    private var capturedPosition: Position?
    private var pendingOpen: (asset: LibraryOpenAsset, position: Position, scope: ScopedFolderAccess?)?
    private var isActive = true
    private var wasBackgrounded = false
    private var editorStack: EditorStack?
    private var restoresAfterWriting = false
    private var preparation: Task<Void, Never>?
    /// The window covers the page, and an alert behind it would be lost.
    private var coversPage = false
    private var waitingAlert: EditorAlert?

    init(services: PadAppServices) { self.services = services }

    var canPresent: Bool { isActive && window == nil && !isClosing && workTask == nil && services.nightSkyOwner == nil }
    var isPresented: Bool { window != nil }
    var position: Position {
        Position(intent: opening.intent, folder: services.library.selection,
                 selection: services.library.selectedPhotoIDs, documentID: services.editor.document?.id)
    }

    func navigationChanged() {
        opening.navigationChanged()
        pendingOpen = nil
    }

    func presentStack(_ photos: [PhotoAsset], from position: Position) {
        let originals = photos.filter { !$0.isVirtualCopy }
        guard canPresent, self.position == position, NightSkyPhotoOpening.canStack(selectionCount: originals.count),
              let id = originals.first?.libraryID, originals.allSatisfy({ $0.libraryID == id }) else {
            if canPresent, self.position == position { showStackProblem(L10n.t("Choose at least three photos from one source.")) }
            return
        }
        if id == .appStorage {
            prepareAppCopyStack(originals, from: position)
            return
        }
        guard let folder = services.library.folder(for: id), folder.isOnline else {
            showUnavailableSource()
            return
        }
        sourceScope = ScopedFolderAccess(url: folder.rootURL)
        presentStack(
            originals.map { ($0, $0.url(inLibraryRootedAt: folder.rootURL)) },
            destination: .external(scope: folder.rootURL), from: position
        )
    }

    private func prepareAppCopyStack(_ photos: [PhotoAsset], from position: Position) {
        services.nightSkyOwner = self
        isClosing = true
        preparation = Task {
            defer {
                preparation = nil
                isClosing = false
                if window == nil { services.nightSkyOwner = nil }
            }
            var items: [(PhotoAsset, URL)] = []
            for photo in photos {
                guard let url = await services.thumbnailSourceURL(for: photo) else {
                    showUnavailableSource()
                    return
                }
                items.append((photo, url))
            }
            guard !Task.isCancelled, self.position == position, isActive else { return }
            presentStack(items, destination: .appStorage, from: position)
        }
    }

    private func presentStack(_ items: [(PhotoAsset, URL)], destination: Destination, from position: Position) {
        let session = StarStackSession(photos: items, previewBytes: 64_000_000)
        present(.stack(session), destination: destination, from: position)
    }

    func chooseOutputFolder(_ url: URL, for session: StarStackSession) {
        guard case .stack(let shown) = window, shown === session, session.phase == .ready else { return }
        outputScope = ScopedFolderAccess(url: url)
        destination = .external(scope: url)
        session.useFolder(url)
    }

    func presentSky(for photo: PhotoAsset, url: URL, from position: Position) {
        guard canPresent, self.position == position else { return }
        if photo.libraryID == .appStorage {
            presentSky(url, destination: .appStorage, hasEdits: photo.hasEdits, from: position)
        } else if let folder = services.library.folder(for: photo.libraryID), folder.isOnline {
            sourceScope = ScopedFolderAccess(url: folder.rootURL)
            presentSky(url, destination: .external(scope: folder.rootURL), hasEdits: photo.hasEdits, from: position)
        } else {
            showUnavailableSource()
        }
    }

    /// The stack in the editor, and the folder that lets the app write beside it.
    private struct EditorStack {
        let url: URL
        let root: URL
        let source: LibraryID?
    }

    /// The new photo goes beside the stack, so the app needs the right to
    /// write there. Looks at the disk, so ask once for each photo.
    func canAdjustSky(_ count: Int?, at url: URL?) async -> Bool {
        editorStack = nil
        let isStack = if let url { await services.canAdjustSky(count, at: url) } else { false }
        guard !Task.isCancelled else { return false }
        guard isStack, let url, let document = services.editor.document, document.workingURL == url else {
            pickedFolder = nil
            return false
        }
        if document.storageMode == .appCopy { return true }
        if let folder = await services.source(of: url) {
            guard !Task.isCancelled else { return false }
            editorStack = EditorStack(url: url, root: folder.rootURL, source: folder.id)
        } else if let root = pickedFolder?.url {
            let isInside = await Task.detached { NightSkyPhotoOpening.relativePath(of: url, in: root) != nil }.value
            guard !Task.isCancelled else { return false }
            if isInside { editorStack = EditorStack(url: url, root: root, source: nil) }
        }
        if editorStack?.source != nil || editorStack == nil { pickedFolder = nil }
        return editorStack != nil
    }

    func documentChanged(isOpen: Bool) {
        if !isOpen { (pickedFolder, editorStack) = (nil, nil) }
    }

    func presentSkyForEditor(_ url: URL) {
        guard canPresent, !services.editor.isPreparingDocument, let document = services.editor.document,
              url == document.workingURL else { return }
        let hasEdits = !services.editor.editor.adjustments.isNeutral
        if document.storageMode == .appCopy {
            presentSky(url, destination: .appStorage, hasEdits: hasEdits, from: position)
        } else {
            guard let stack = editorStack, stack.url == url,
                  stack.source.flatMap({ services.library.folder(for: $0)?.isOnline }) != false,
                  let scope = stack.source == nil ? pickedFolder : ScopedFolderAccess(url: stack.root) else {
                showUnavailableSource()
                return
            }
            sourceScope = scope
            presentSky(url, destination: .external(scope: stack.root), hasEdits: hasEdits, from: position)
        }
    }

    func dismissFinishedStack() { finishedStack = nil }

    func adjustFinishedStack() {
        guard canPresent, !services.editor.isPreparingDocument,
              let finishedStack else { return }
        sourceScope = finishedStack.scope
        let isOpen = services.editor.document?.workingURL == finishedStack.url
        presentSky(finishedStack.url, destination: finishedStack.destination,
                   hasEdits: isOpen && !services.editor.editor.adjustments.isNeutral, from: position)
    }

    private func presentSky(_ url: URL, destination: Destination, hasEdits: Bool = false, from position: Position) {
        let taste = services.userDefaults.data(forKey: SkyColorSession.Taste.storageKey)
            .flatMap { try? JSONDecoder().decode(SkyColorSession.Taste.self, from: $0) }
        let session = services.makeSkyColorSession(url: url, taste: taste ?? .init(), journey: journey)
        session.hasEdits = hasEdits
        present(.sky(session), destination: destination, from: position)
    }

    private func present(_ window: Window, destination: Destination, from position: Position) {
        services.nightSkyOwner = self
        self.window = window
        coversPage = true
        self.destination = destination
        capturedPosition = position
        notice = nil
        finishedStack = nil
        (previewsDiscarded, restoresAfterWriting) = (false, false)
        startReading()
    }

    private func startReading() {
        guard let window else { return }
        let previous = loadTask
        loadTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            switch window {
            case .stack(let session): await session.analyse()
            case .sky(let session): await session.open()
            }
        }
    }

    func startStack(_ session: StarStackSession) {
        guard case .stack(let shown) = window, shown === session, session.canStart,
              let destination, let capturedPosition, isActive, workTask == nil,
              activity.start(keepingAwake: true, onExpiration: { [weak self] in self?.expire() }) else { return }
        notice = nil
        isWriting = true
        session.start()
        workTask = Task {
            defer { finishWork() }
            await session.waitForStacking()
            guard case .finished(let outcome) = session.phase else { return }
            isFinishing = true
            do {
                let product = try await services.prepareNightSkyPhoto(outcome.url, destination: destination)
                if !isClosing {
                    if session.product == .milkyWay {
                        finishedStack = FinishedStack(url: product.url, destination: destination,
                                                     scope: outputScope ?? sourceScope)
                        // For the command in the editor, while the stack is open there.
                        if position == capturedPosition { pickedFolder = outputScope }
                    }
                    openWhenActive(product.asset, from: capturedPosition)
                    close(keepingFinishedStack: true)
                }
            } catch {
                reportHandoffFailure(error, hasAdjustments: false)
                if !isClosing { close() }
            }
        }
    }

    func saveSky(_ session: SkyColorSession) {
        guard case .sky(let shown) = window, shown === session, session.canSave,
              let destination, let capturedPosition, isActive, workTask == nil,
              activity.start(keepingAwake: false, onExpiration: { [weak self] in self?.expire() }) else { return }
        notice = nil
        isWriting = true
        var saved: (URL, PhotoAdjustments)?
        session.didFinish = { saved = ($0, $1) }
        session.save()
        workTask = Task {
            defer {
                session.didFinish = { _, _ in }
                finishWork()
            }
            await session.waitForSaving()
            guard let (url, adjustments) = saved else { return }
            isFinishing = true
            if let data = try? JSONEncoder().encode(session.tasteIncludingSkyLight) {
                services.userDefaults.set(data, forKey: SkyColorSession.Taste.storageKey)
            }
            do {
                let asset = try await opening.prepare({
                    try await services.prepareNightSkyPhoto(url, destination: destination, adjustments: adjustments).asset
                }, for: capturedPosition.intent)
                if let asset, !isClosing { openWhenActive(asset, from: capturedPosition) }
            } catch {
                reportHandoffFailure(error, hasAdjustments: true)
            }
            if !isClosing { close() }
        }
    }

    func close() { close(keepingFinishedStack: false) }

    private func close(keepingFinishedStack: Bool) {
        if window == nil { preparation?.cancel() }
        guard let window, !isClosing else { return }
        isClosing = true
        self.window = nil
        loadTask?.cancel()
        switch window {
        case .stack(let session): session.close()
        case .sky(let session):
            if session.sky != nil || session.journey.place != .unknown { journey = session.journey }
            session.close()
        }

        Task {
            // Keep the source and destination grants until all I/O ends.
            await loadTask?.value
            switch window {
            case .stack(let session): await session.closeAndWait()
            case .sky(let session): await session.closeAndWait()
            }
            await workTask?.value
            loadTask = nil
            sourceScope = nil
            outputScope = nil
            destination = nil
            capturedPosition = nil
            if !keepingFinishedStack { finishedStack = nil }
            services.nightSkyOwner = nil
            isClosing = false
        }
    }

    func sceneChanged(to phase: ScenePhase) {
        isActive = phase == .active
        if phase == .background {
            wasBackgrounded = true
            loadTask?.cancel()
            discardPreviews()
            activity.didEnterBackground()
        }
        guard isActive else { return }
        if wasBackgrounded {
            wasBackgrounded = false
            restorePreviews()
            startReading()
            switch window {
            case .stack(let session): session.checkFolderAgain()
            case .sky(let session): session.checkFolderAgain()
            case nil: break
            }
        }
        if let pendingOpen {
            self.pendingOpen = nil
            withExtendedLifetime(pendingOpen.scope) {
                openWhenActive(pendingOpen.asset, from: pendingOpen.position)
            }
        }
    }

    func discardPreviews() {
        switch window {
        case .stack(let session):
            session.discardPreviews()
        case .sky(let session):
            session.discardPreviews()
        case nil: return
        }
        previewsDiscarded = true
    }

    func restorePreviews() {
        guard previewsDiscarded else { return }
        // Nothing is drawn while a file is being written.
        guard !isWriting else {
            restoresAfterWriting = true
            return
        }
        (previewsDiscarded, restoresAfterWriting) = (false, false)
        switch window {
        case .stack(let session): session.restorePreviews()
        case .sky(let session): session.restorePreviews()
        case nil: break
        }
    }

    private func expire() {
        // A file already committed by a session still needs its index or sidecar.
        switch window {
        case .stack(let session) where session.phase == .stacking: session.stop()
        case .sky(let session) where session.phase == .saving: session.stopSaving()
        default: return
        }
        notice = L10n.t("Background time ran out. Try again with LumaHarbor open.")
    }

    private func finishWork() {
        isFinishing = false
        isWriting = false
        workTask = nil
        activity.finish()
        if restoresAfterWriting { restorePreviews() }
    }

    private func openWhenActive(_ asset: LibraryOpenAsset, from captured: Position) {
        guard position == captured, !services.editor.isPreparingDocument, !services.editor.hasPendingSelection else { return }
        guard isActive else {
            pendingOpen = (asset, captured, outputScope ?? sourceScope)
            return
        }
        services.editor.openLibraryAsset(asset)
    }

    private func showStackProblem(_ message: String) {
        services.library.alert = EditorAlert(title: L10n.t("Stack Night Sky"), message: message)
    }

    func showUnavailableSource() {
        services.library.alert = EditorAlert(
            title: L10n.t("Can't open this photo"), message: L10n.t("This source isn't currently reachable."),
            nextStep: L10n.t("Reconnect the source, then try again.")
        )
    }

    private func reportHandoffFailure(_ error: Error, hasAdjustments: Bool) {
        guard !(error is NightSkyPhotoOpening.NotSaved) else {
            let title = L10n.t(hasAdjustments ? "Sky Colors and Star Map" : "Stack Night Sky")
            show(EditorAlert(title: title, message: L10n.t("The file could not be saved. Check the drive and try again.")))
            return
        }
        let title = hasAdjustments
            ? L10n.t("The brightness and curve of the new photo could not be saved. The photo itself is there.")
            : L10n.t("Couldn't open this photo")
        show(SafeErrorPresentation.alert(title: title, for: error))
    }

    private func show(_ alert: EditorAlert) {
        if coversPage { waitingAlert = alert } else { services.library.alert = alert }
    }

    func windowDidClose() {
        coversPage = window != nil
        guard !coversPage, let alert = waitingAlert else { return }
        waitingAlert = nil
        services.library.alert = alert
    }

}
