import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI
import UIKit

/// One grid cell: thumbnail, edited badge, filename, capture date —
/// the iPad counterpart to the Mac app's `PhotoGridCell`/`ThumbnailView`
/// (`Sources/LumaHarborApp/Views/ThumbnailView.swift`), using `UIImage`/
/// `Image(uiImage:)` instead of AppKit's `NSImage`. Follows the same
/// cached-then-live-fetch pattern: `provider.load` answers from the cache first
/// (works even while offline) and needs the file only after that.
///
/// The fetch task runs only while the cell is part of the view tree --
/// `.task(id:)` is cancelled by SwiftUI itself once a `LazyVGrid` scrolls
/// the cell out and `ForEach`'s `Identifiable` conformance drops it -- and
/// the cache entry stays pinned for that entire visible lifetime, not just
/// while `load()` itself is in flight. `provider.withVisiblePin(photoID:operation:)`
/// owns the whole pin/load/unpin ordering as one atomic contract, matching
/// the "protect what's on screen, not what's off it" cache contract
/// `ThumbnailProvider.pin(photoID:)` documents, so this cell never composes
/// pin/load/unpin by hand (Codex pre-landing review, Task 7 round -- twice:
/// an earlier version unpinned the moment `load()` returned, via a separate
/// `.onDisappear`-triggered task with no ordering guarantee against `pin`
/// at all; the next version fixed that but ran `pin` and `load` as
/// concurrent `async let` siblings with no guarantee `pin` landed before
/// `load` could decode and store, defeating `DiskCache`'s own "pin before
/// store" contract).
struct PadThumbnailCell: View {
    let photo: PhotoAsset
    let isBatchSelected: Bool
    let isSelectionMode: Bool
    /// Whether this photo's *source* is currently reachable -- `true` for
    /// every App-copy photo (always local by construction), or the
    /// resolved `LibraryFolder.isOnline` for everything else.
    let isOnline: Bool
    let sourceDisplayName: String
    /// `nil` when the source is fully ready; otherwise the same short,
    /// non-color status text the sidebar already shows for this source
    /// (e.g. "Offline", "Read-only", "Needs Access").
    let sourceStatusMessage: String?
    let provider: ThumbnailProvider
    @ObservedObject var saves: PhotoSaveCounts
    /// Compact presentation used by the editor filmstrip. It keeps the same
    /// cache and offline semantics as the library grid while using a stable
    /// 72pt thumbnail slot.
    var compact: Bool = false
    /// Set when the cell stands for a closed burst.
    var closedBurst: PhotoBurst?
    /// The photo is one of several cells of an open burst.
    var isInOpenBurst = false
    /// The grid puts the burst button in the top right corner.
    var showsBurstButton = false
    var isNew = false
    /// Resolves the file this cell should decode from, lazily -- called
    /// only once the cell is actually visible and has no cached bytes
    /// already, not precomputed for every row up front.
    let resolveSourceURL: @Sendable (PhotoAsset) async -> URL?

    @AppStorage(EditedThumbnails.settingKey) private var showsEdits = true
    @State private var image: UIImage?
    @State private var failureKind: FailureKind?
    @State private var lastRequest: ThumbnailRequest?

    private var request: ThumbnailRequest { ThumbnailRequest(photo, showsEdits: showsEdits, saves: saves) }

    private enum FailureKind: Error {
        case offline
        case error
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            thumbnailSlot
                .opacity(isInOpenBurst && photo.flag == .reject ? 0.35 : 1)
                .photoBurstFrame(isClosed: closedBurst != nil, isOpen: isInOpenBurst)
                .overlay(alignment: showsBurstButton ? .bottomTrailing : .topTrailing) {
                    if closedBurst?.photos.contains(where: \.hasEdits) ?? photo.hasEdits {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption2)
                            .padding(4)
                            .background(.thinMaterial, in: Circle())
                            .padding(4)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let count = photo.metadata.stackedPhotoCount {
                        HStack(spacing: 4) {
                            if let color = photo.colorLabel { PhotoColorLabelMark(color) }
                            StarStackMark(count)
                        }
                        .padding(6)
                    } else if let closedBurst {
                        PhotoBurstFlagCounts(closedBurst)
                            .padding(6)
                    } else {
                        if let color = photo.colorLabel { PhotoColorLabelMark(color).padding(6) }
                    }
                }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        if isSelectionMode {
                            Image(systemName: isBatchSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, isBatchSelected ? Color.accentColor : .white)
                                .padding(6)
                                .background(.black.opacity(0.45), in: Circle())
                        }
                        if isNew { NewPhotoMark() }
                    }
                    .padding(6)
                }

            nameLine
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 6) {
                Text(captionText)
                if !compact, closedBurst == nil, photo.flag != .none {
                    HStack(spacing: 2) {
                        PhotoFlagMark(photo.flag)
                        Text(PhotoFlagMark.title(photo.flag))
                    }
                    .fixedSize()
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        // Global constraint: every interactive element has at least a
        // 44×44 pt hit region -- a cell is always at least this size even
        // at the smallest grid-density preference.
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityValue(Text(isSelectionMode && isBatchSelected ? L10n.t("selected") : ""))
        .task(id: request) {
            await provider.withVisiblePin(photoID: photo.id) {
                await load(request)
            }
        }
    }

    /// The grid's thumbnails keep one shape, so they grow with the chosen size.
    @ViewBuilder
    private var thumbnailSlot: some View {
        if compact {
            thumbnail.frame(height: 72).frame(maxWidth: .infinity)
        } else {
            Color.clear.aspectRatio(4 / 3, contentMode: .fit).overlay { thumbnail }
        }
    }

    /// The name, and the rating at the trailing edge. A small cell has room
    /// for one star and the number.
    @ViewBuilder
    private var nameLine: some View {
        let name = Text(closedBurst?.nameRange ?? photo.filename)
        if !compact, photo.rating > 0, closedBurst == nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    name.fixedSize()
                    Spacer(minLength: 4)
                    HStack(spacing: 0) {
                        ForEach(0..<photo.rating, id: \.self) { _ in Image(systemName: "star.fill") }
                    }
                    .font(.caption2)
                    .foregroundStyle(Color.photoRating)
                }
                HStack(spacing: 4) {
                    name
                    Spacer(minLength: 4)
                    HStack(spacing: 2) {
                        Image(systemName: "star.fill").foregroundStyle(Color.photoRating)
                        Text(photo.rating, format: .number)
                    }
                    .fixedSize()
                }
            }
        } else {
            name
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(uiColor: .quaternarySystemFill))

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else if let failureKind {
                // Never color alone: an icon plus caption text names the
                // exact state (offline vs. a genuine decode/read error).
                VStack(spacing: 4) {
                    Image(systemName: failureKind == .offline ? "wifi.slash" : "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Text(failureKind == .offline ? L10n.t("Offline") : L10n.t("Couldn't load"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func load(_ request: ThumbnailRequest) async {
        guard !Task.isCancelled else { return }
        let last = lastRequest
        lastRequest = request
        if last?.photoID != photo.id { image = nil }
        failureKind = nil
        if image != nil, request.isNewEdit(after: last) {
            try? await Task.sleep(for: ThumbnailRequest.pauseAfterEdit)
            guard !Task.isCancelled else { return }
        }

        do {
            // Spec §6.1: an offline source still shows whatever is already
            // cached, and the cache always answers before the drive is ever
            // touched.
            try await provider.load(
                photo, showsEdits: request.isEdited, version: request.version,
                sourceURL: { [photo, isOnline, resolveSourceURL] in
                    if photo.status == .unsupported || photo.status == .failed { throw FailureKind.error }
                    guard isOnline else { throw FailureKind.offline }
                    guard let url = await resolveSourceURL(photo) else { throw FailureKind.error }
                    return url
                },
                show: { data in
                    guard !Task.isCancelled else { return }
                    image = UIImage(data: data)
                    failureKind = image == nil ? .error : nil
                }
            )
        } catch {
            guard !Task.isCancelled else { return }
            // An older picture may show something else than the user wants.
            image = nil
            failureKind = error as? FailureKind ?? .error
        }
    }

    private var captionText: String {
        if let message = photo.statusMessage { return message }
        if let sourceStatusMessage { return sourceStatusMessage }
        if let closedBurst { return closedBurst.timeRange }
        guard let date = photo.metadata.captureDate else {
            return L10n.t("No capture time")
        }
        let isThisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return (isThisYear ? Self.dayFormatter : Self.yearFormatter).string(from: date)
    }

    /// Every new visible piece of state this cell can show, joined into one
    /// label: filename, capture date when available, the source's display
    /// name, its connection/error status, and whether the photo has saved
    /// edits -- per Task 7 Step 4's accessibility contract.
    private var accessibilityLabel: String {
        var components = [closedBurst?.nameRange ?? photo.filename]
        if let closedBurst {
            components.append(String(format: L10n.t("%d photos"), closedBurst.photos.count))
            for flag in [PhotoFlag.pick, .reject] where closedBurst.count(of: flag) > 0 {
                components.append("\(PhotoFlagMark.title(flag)) \(closedBurst.count(of: flag))")
            }
        } else {
            if photo.rating > 0 { components.append("\(L10n.t("Rating")) \(photo.rating)") }
            if photo.flag != .none { components.append(PhotoFlagMark.title(photo.flag)) }
        }
        if let count = photo.metadata.stackedPhotoCount { components.append(String(format: L10n.t("Stack of %d"), count)) }
        if let date = photo.metadata.captureDate {
            components.append(Self.dateFormatter.string(from: date))
        }
        components.append(sourceDisplayName)
        if let message = photo.statusMessage {
            components.append(message)
        } else if let sourceStatusMessage {
            components.append(sourceStatusMessage)
        }
        if let color = photo.colorLabel {
            components.append(color.localizedName)
        }
        if photo.hasEdits {
            components.append(L10n.t("Edited"))
        }
        if isNew {
            components.append(L10n.t("New photo mark"))
        }
        if isSelectionMode && isBatchSelected {
            components.append(L10n.t("selected"))
        }
        return components.joined(separator: ", ")
    }

    // Short under the photo, and in full for VoiceOver.
    private static let dayFormatter = shortFormatter("Mdjmm")
    private static let yearFormatter = shortFormatter("yMdjmm")

    private static func shortFormatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
