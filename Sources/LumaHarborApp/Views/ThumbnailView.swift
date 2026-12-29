import EditorCore
import AppKit
import Localization
import PhotoLibraryCore
import AdjustmentUI
import SwiftUI

/// One cached thumbnail.
///
/// Loading lives in the cell rather than the view model so scrolling only ever
/// decodes what is actually on screen (spec §11).
struct ThumbnailView: View {
    let photo: PhotoAsset
    let sourceURL: URL?
    let isOnline: Bool
    let provider: ThumbnailProvider?
    @ObservedObject var saves: PhotoSaveCounts

    @AppStorage(EditedThumbnails.settingKey) private var showsEdits = true
    @State private var image: NSImage?
    @State private var didFail = false
    @State private var lastRequest: ThumbnailRequest?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(nsColor: .quaternarySystemFill))

            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else if didFail {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: request) {
            await load(request)
        }
    }

    private var request: ThumbnailRequest { ThumbnailRequest(photo, showsEdits: showsEdits, saves: saves) }

    private struct Unreachable: Error {}

    private func load(_ request: ThumbnailRequest) async {
        guard let provider, !Task.isCancelled else { return }
        let last = lastRequest
        lastRequest = request
        if last?.photoID != photo.id { image = nil }
        didFail = false
        if image != nil, request.isNewEdit(after: last) {
            try? await Task.sleep(for: ThumbnailRequest.pauseAfterEdit)
            guard !Task.isCancelled else { return }
        }

        do {
            // Spec §6.1: an offline library still shows whatever is already cached.
            try await provider.load(
                photo, showsEdits: request.isEdited, version: request.version,
                sourceURL: { [isOnline, sourceURL, photo] in
                    guard isOnline, let sourceURL, photo.status != .unsupported else { throw Unreachable() }
                    return sourceURL
                },
                show: { data in
                    guard !Task.isCancelled else { return }
                    image = NSImage(data: data)
                    didFail = image == nil
                }
            )
        } catch is Unreachable {
            guard !Task.isCancelled else { return }
            // An older picture may show something else than the user wants.
            image = nil
            didFail = photo.status == .unsupported || photo.status == .failed
        } catch {
            guard !Task.isCancelled else { return }
            image = nil
            didFail = true
        }
    }
}

/// Grid cell: preview, filename, capture time and failure state (spec §6.1).
struct PhotoGridCell: View {
    let photo: PhotoAsset
    let sourceURL: URL?
    let isOnline: Bool
    let isSelected: Bool
    /// Phase 3 Task 3.3: part of the current batch sync target set (a
    /// Cmd-click), distinct from `isSelected` (the one actually open in the
    /// editor) -- a photo can be both at once.
    let isBatchSelected: Bool
    let provider: ThumbnailProvider?
    let saves: PhotoSaveCounts
    var burst: PhotoBurst?
    /// The photo is one of several cells of an open burst.
    var isInOpenBurst = false
    var toggleBurst: () -> Void = {}
    var isNew = false

    private var closedBurst: PhotoBurst? { isInOpenBurst ? nil : burst }

    var colorLabelMark: PhotoColorLabelMark? {
        photo.colorLabel.map(PhotoColorLabelMark.init)
    }

    var body: some View {
        let fileHelp = photo.statusMessage ?? photo.relativePath
        VStack(alignment: .leading, spacing: 4) {
            ThumbnailView(
                photo: photo,
                sourceURL: sourceURL,
                isOnline: isOnline,
                provider: provider,
                saves: saves
            )
            .opacity(isInOpenBurst && photo.flag == .reject ? 0.35 : 1)
            .frame(height: 150)
            .photoBurstFrame(isClosed: closedBurst != nil, isOpen: isInOpenBurst)
            .help(fileHelp)
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    if closedBurst?.photos.contains(where: \.hasEdits) ?? photo.hasEdits {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption2)
                            .padding(4)
                            .background(.thinMaterial, in: Circle())
                            .help(L10n.t("This photo has saved adjustments"))
                    }
                    if let burst, !isInOpenBurst || burst.id == photo.id {
                        PhotoBurstCountButton(burst: burst, isOpen: isInOpenBurst, toggle: toggleBurst)
                    }
                }
                .padding(4)
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 4) {
                    if isBatchSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .help(L10n.t("Included in the current batch selection"))
                    }
                    if isNew { NewPhotoMark() }
                    if let count = photo.metadata.stackedPhotoCount { StarStackMark(count) }
                }
                .padding(4)
            }
            .overlay(alignment: .bottomTrailing) {
                // Phase 3 Task 3.5: distinct from the two badges above --
                // this is about the photo's own identity (a virtual copy of
                // some original, sharing its RAW file), not a transient
                // selection/edit state, hence its own corner.
                if photo.isVirtualCopy {
                    Image(systemName: "doc.on.doc.fill")
                        .font(.caption2)
                        .padding(4)
                        .background(.thinMaterial, in: Circle())
                        .padding(4)
                        .help(L10n.t("Virtual copy"))
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let closedBurst {
                    PhotoBurstFlagCounts(closedBurst)
                        .padding(4)
                } else if photo.rating > 0 || photo.flag != .none || photo.colorLabel != nil {
                    HStack(spacing: 4) {
                        if let colorLabelMark {
                            colorLabelMark
                        }
                        if photo.rating > 0 || photo.flag != .none {
                            HStack(spacing: 4) {
                                if photo.rating > 0 {
                                    Label("\(photo.rating)", systemImage: "star.fill")
                                        .foregroundStyle(Color.photoRating)
                                }
                                if photo.flag != .none {
                                    Image(systemName: photo.flag == .pick ? "flag.fill" : "xmark.octagon.fill")
                                        .foregroundStyle(photo.flag == .pick ? .green : .red)
                                }
                            }
                            .help(L10n.t("Photo rating and flag"))
                        }
                    }
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(.thinMaterial, in: Capsule())
                    .padding(4)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color.clear,
                        lineWidth: 3
                    )
            }

            // Phase 3 Task 3.5: an unnamed copy still falls back to the
            // shared filename -- true, but disambiguated on screen by the
            // badge above, not by a synthesized name this scope doesn't ask
            // for.
            Text(closedBurst?.nameRange ?? photo.variantName ?? photo.filename)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(fileHelp)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(statusColor)
                .lineLimit(1)
                .help(fileHelp)
        }
    }

    private var subtitle: String {
        if let closedBurst { return closedBurst.timeRange }
        if let message = photo.statusMessage { return message }
        guard let date = photo.metadata.captureDate else {
            return L10n.t("No capture time")
        }
        return Self.dateFormatter.string(from: date)
    }

    private var statusColor: Color {
        switch photo.status {
        case .unsupported, .needsConfirmation: return .orange
        case .failed: return .red
        case .ready, .pending: return .secondary
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
