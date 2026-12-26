import PhotoLibraryCore
import SwiftUI

/// The strip under the preview. Selecting here is what exercises the
/// stale-preview rules in spec §9, so it stays a plain list of cheap cells.
struct FilmstripView: View {
    @EnvironmentObject private var model: LibraryViewModel

    /// The open photo and its place, which changes when photos before it come or go.
    private struct OpenPhoto: Equatable {
        var id: PhotoID
        var place: Int
    }

    var body: some View {
        let photos = model.filmstripPhotos
        let openPhoto = photos.firstIndex { $0.id == model.selectedPhotoID }.map { OpenPhoto(id: photos[$0].id, place: $0) }
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                LazyHStack(spacing: 8) {
                    ForEach(photos) { photo in
                        ThumbnailView(
                            photo: photo,
                            sourceURL: sourceURL(for: photo),
                            isOnline: model.selectedLibrary?.isOnline ?? false,
                            provider: model.thumbnailProvider,
                            saves: model.saveCounts
                        )
                        .frame(width: 120, height: 84)
                        .overlay {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(
                                    model.selectedPhotoID == photo.id
                                        ? Color.accentColor
                                        : Color.clear,
                                    lineWidth: 3
                                )
                        }
                        .id(photo.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            model.requestSelectPhoto(photo.id)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .onChange(of: openPhoto, initial: true) { oldValue, newValue in
                guard let newValue else { return }
                withAnimation(oldValue?.id == newValue.id ? nil : .easeInOut(duration: 0.2)) {
                    proxy.scrollTo(newValue.id, anchor: .center)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func sourceURL(for photo: PhotoAsset) -> URL? {
        guard let root = model.selectedLibrary?.rootURL else { return nil }
        return photo.url(inLibraryRootedAt: root)
    }
}
