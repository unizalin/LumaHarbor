import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

struct PadEditorFilmstrip: View {
        let photos: [PhotoAsset]
        let currentPhotoID: PhotoID?
        @ObservedObject var library: PadLibraryModel
        let services: PadAppServices
        let onSelect: (PhotoAsset) -> Void

        /// The open photo and its place, which changes when photos around it come or go.
        private struct OpenPhoto: Equatable {
            var id: PhotoID
            var place: Int
            var count: Int
        }

        var body: some View {
            let openPhoto = photos.firstIndex { $0.id == currentPhotoID }.map {
                OpenPhoto(id: photos[$0].id, place: $0, count: photos.count)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(photos) { photo in
                            let folder = library.folder(for: photo.libraryID)
                            PadThumbnailCell(
                                photo: photo,
                                isBatchSelected: false,
                                isSelectionMode: false,
                                isOnline: photo.libraryID == .appStorage || folder?.isOnline == true,
                                sourceDisplayName: folder?.displayName ?? L10n.t("This iPad"),
                                sourceStatusMessage: filmstripStatus(for: folder),
                                provider: services.thumbnailProvider,
                                saves: library.saveCounts,
                                compact: true,
                                resolveSourceURL: { photo in
                                    await services.thumbnailSourceURL(for: photo)
                                }
                            )
                            // Keeps the text clear of the frame around the open photo.
                            .padding(.horizontal, 5)
                            // The strip has a fixed height, so its two lines cannot grow.
                            .dynamicTypeSize(...DynamicTypeSize.large)
                            .frame(width: 116, height: 112)
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(
                                        photo.id == currentPhotoID ? Color.accentColor : .clear,
                                        lineWidth: 3
                                    )
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { onSelect(photo) }
                            .accessibilityAddTraits(photo.id == currentPhotoID ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .onChange(of: openPhoto, initial: true) { _, photo in
                    if let photo { proxy.scrollTo(photo.id, anchor: .center) }
                }
            }
            .frame(height: 128)
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) { Divider() }
            .accessibilityLabel(Text(L10n.t("Filmstrip")))
        }

        private func filmstripStatus(for folder: LibraryFolder?) -> String? {
            guard let folder else { return nil }
            switch folder.connectionState {
            case .ready: return nil
            case .readOnly: return L10n.t("Read-only")
            case .offline: return L10n.t("Offline")
            case .needsAuthorization: return L10n.t("Needs access")
            }
        }
    }

