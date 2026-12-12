import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

public struct PhotoComparisonView: View {
    private let selection: PhotoComparisonSelection
    private let load: (PhotoAsset) async throws -> PhotoComparisonPreview
    private let setRating: (Int, PhotoAsset) async throws -> Void
    private let setLabel: (PhotoColorLabel?, PhotoAsset) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PhotoComparisonModel()

    public init(
        selection: PhotoComparisonSelection,
        load: @escaping (PhotoAsset) async throws -> PhotoComparisonPreview,
        setRating: @escaping (Int, PhotoAsset) async throws -> Void,
        setLabel: @escaping (PhotoColorLabel?, PhotoAsset) async throws -> Void
    ) {
        self.selection = selection
        self.load = load
        self.setRating = setRating
        self.setLabel = setLabel
    }

    public var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    title
                    Spacer()
                    zoomControls
                    closeButton
                }
                VStack(alignment: .leading) {
                    HStack {
                        title
                        Spacer()
                        closeButton
                    }
                    zoomControls
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            HStack(spacing: 0) {
                pane(for: selection.first)
                Divider()
                pane(for: selection.second)
            }
        }
    }

    private var title: some View {
        Text(L10n.t("Compare Photos"))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private var zoomControls: some View {
        HStack(spacing: 4) {
            Button { model.zoom(by: 1 / 1.5) } label: {
                Image(systemName: "minus.magnifyingglass")
                    .frame(minWidth: 34, minHeight: 34)
                    .accessibilityLabel(Text(L10n.t("Zoom out")))
            }
            .disabled(model.viewport.scale == 1)

            Button { model.resetZoom() } label: {
                Text(model.viewport.scale, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .accessibilityLabel(Text(L10n.t("Reset Zoom")))
                    .accessibilityValue(Text(model.viewport.scale, format: .percent.precision(.fractionLength(0))))
            }

            Button { model.zoom(by: 1.5) } label: {
                Image(systemName: "plus.magnifyingglass")
                    .frame(minWidth: 34, minHeight: 34)
                    .accessibilityLabel(Text(L10n.t("Zoom in")))
            }
            .disabled(model.viewport.scale == PhotoComparisonModel.maximumScale)
        }
    }

    private var closeButton: some View {
        Button(L10n.t("Done")) { dismiss() }
            .keyboardShortcut(.cancelAction)
    }

    private func pane(for photo: PhotoAsset) -> some View {
        PhotoComparisonPane(photo: photo, model: model, load: load, setRating: setRating, setLabel: setLabel)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PhotoComparisonPane: View {
    let photo: PhotoAsset
    @ObservedObject var model: PhotoComparisonModel
    let load: (PhotoAsset) async throws -> PhotoComparisonPreview
    let setRating: (Int, PhotoAsset) async throws -> Void
    let setLabel: (PhotoColorLabel?, PhotoAsset) async throws -> Void

    @State private var rating: Int?
    @State private var label: PhotoColorLabel?
    @State private var hasChangedLabel = false
    @State private var preview: PhotoComparisonPreview?
    @State private var showsFocus = false
    @State private var isSaving = false
    @State private var failure: String?
    @State private var loadFailed = false
    @State private var gestureBaseline: PhotoComparisonViewport?
    @GestureState private var isGesturing = false

    private var name: String { photo.variantName ?? photo.filename }
    private var displayedRating: Int { rating ?? photo.rating }
    private var displayedLabel: PhotoColorLabel? { hasChangedLabel ? label : photo.colorLabel }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ZStack {
                    Color.black
                    if let preview {
                        canvas(preview, in: proxy.size)
                    } else if loadFailed {
                        Text(L10n.t("Photo preview unavailable"))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(8)
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                }
                .clipped()
            }
            Text(name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .padding(.top, 8)

            ViewThatFits(in: .horizontal) {
                HStack { curationControls }
                VStack { curationControls }
            }
            .padding(8)
            if let failure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding([.horizontal, .bottom], 8)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(name))
        .task(id: photo.id) {
            do {
                let result = try await load(photo)
                guard !Task.isCancelled else { return }
                preview = result
            } catch {
                if !Task.isCancelled { loadFailed = true }
            }
        }
    }

    @ViewBuilder
    private var curationControls: some View {
        Menu {
            ForEach(0...5, id: \.self) { value in
                Button {
                    save(errorTitle: L10n.t("Couldn't save rating")) {
                        try await setRating(value, photo)
                        rating = value
                    }
                } label: {
                    Label(ratingTitle(value), systemImage: displayedRating == value ? "checkmark" : "star")
                }
            }
        } label: {
            Label(ratingTitle(displayedRating), systemImage: displayedRating == 0 ? "star" : "star.fill")
                .lineLimit(1)
        }
        .disabled(isSaving)
        .accessibilityLabel(Text(L10n.t("Rating")))
        .accessibilityValue(Text(ratingTitle(displayedRating)))

        PhotoColorLabelMenu(current: displayedLabel) { value in
            save(errorTitle: L10n.t("Couldn't save color label")) {
                try await setLabel(value, photo)
                label = value
                hasChangedLabel = true
            }
        }
        .disabled(isSaving)

        Button {
            showsFocus.toggle()
        } label: {
            Image(systemName: showsFocus ? "scope" : "viewfinder")
                .accessibilityLabel(Text(L10n.t("Show Focus Point")))
                .accessibilityAddTraits(showsFocus ? .isSelected : [])
        }
        .disabled(!FocusPointOverlayPolicy.isToggleAvailable(focusLocation: preview?.focusLocation))
        .help(FocusPointOverlayPolicy.toggleHelp(focusLocation: preview?.focusLocation))
    }

    private func ratingTitle(_ value: Int) -> String {
        value == 0 ? L10n.t("Unrated") : String(value)
    }

    private func save(errorTitle: String, operation: @escaping @MainActor () async throws -> Void) {
        guard !isSaving else { return }
        isSaving = true
        failure = nil
        Task {
            defer { isSaving = false }
            do {
                try await operation()
            } catch {
                failure = errorTitle
            }
        }
    }

    private func canvas(_ preview: PhotoComparisonPreview, in pane: CGSize) -> some View {
        let pixels = preview.image.pixelSize
        let fit = min(pane.width / max(1, pixels.width), pane.height / max(1, pixels.height))
        let fitted = CGSize(width: pixels.width * fit, height: pixels.height * fit)
        let imageFrame = CGRect(origin: .zero, size: fitted)
        let offset = model.viewport.offset(fittedImage: fitted, pane: pane)
        return ZStack {
            ZStack {
                Image(decorative: preview.image.cgImage, scale: 1)
                    .resizable()
                if showsFocus, let focus = preview.focusLocation {
                    FocusPointOverlayView(
                        location: focus, orientation: photo.metadata.orientation, geometry: preview.geometry,
                        imageFrame: imageFrame, viewportScale: model.viewport.scale
                    )
                }
            }
            .frame(width: fitted.width, height: fitted.height)
            .scaleEffect(model.viewport.scale)
            .offset(offset)
        }
        .frame(width: pane.width, height: pane.height)
        .contentShape(Rectangle())
        .gesture(
            MagnifyGesture()
                .simultaneously(with: DragGesture(minimumDistance: 3))
                .updating($isGesturing) { _, active, _ in active = true }
                .onChanged { value in
                    let baseline = gestureBaseline ?? model.viewport
                    gestureBaseline = baseline
                    model.applyGesture(
                        from: baseline,
                        magnification: value.first?.magnification ?? 1,
                        translation: value.second?.translation ?? .zero,
                        fittedImage: fitted, pane: pane
                    )
                }
        )
        .onChange(of: isGesturing) { _, active in
            if !active { gestureBaseline = nil }
        }
    }
}
