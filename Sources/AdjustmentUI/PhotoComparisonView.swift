import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

public struct PhotoComparisonView: View {
    private let selection: PhotoComparisonSelection
    private let load: (PhotoAsset, Int) async throws -> PhotoComparisonPreview
    private let setRating: (Int, PhotoAsset) async throws -> Void
    private let setLabel: (PhotoColorLabel?, PhotoAsset) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PhotoComparisonModel()
    #if os(iOS)
    @State private var touchInput = PhotoComparisonTouchInput()
    #endif

    public init(
        selection: PhotoComparisonSelection,
        load: @escaping (PhotoAsset, Int) async throws -> PhotoComparisonPreview,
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
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(L10n.t("Zoom out")))
            .disabled(model.viewport.scale == 1)

            Button { model.resetZoom() } label: {
                Text(model.viewport.scale, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(L10n.t("Reset Zoom")))
            .accessibilityValue(Text(model.viewport.scale, format: .percent.precision(.fractionLength(0))))

            Button { model.zoom(by: 1.5) } label: {
                Image(systemName: "plus.magnifyingglass")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(L10n.t("Zoom in")))
            .disabled(model.viewport.scale == PhotoComparisonModel.maximumScale)
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Text(L10n.t("Done"))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .keyboardShortcut(.cancelAction)
    }

    private func pane(for photo: PhotoAsset) -> some View {
        #if os(iOS)
        PhotoComparisonPane(photo: photo, model: model, load: load, setRating: setRating, setLabel: setLabel,
                            touchInput: touchInput)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        #else
        PhotoComparisonPane(photo: photo, model: model, load: load, setRating: setRating, setLabel: setLabel)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }
}

private struct PhotoComparisonPane: View {
    let photo: PhotoAsset
    @ObservedObject var model: PhotoComparisonModel
    let load: (PhotoAsset, Int) async throws -> PhotoComparisonPreview
    let setRating: (Int, PhotoAsset) async throws -> Void
    let setLabel: (PhotoColorLabel?, PhotoAsset) async throws -> Void
    #if os(iOS)
    let touchInput: PhotoComparisonTouchInput
    #endif

    @Environment(\.displayScale) private var displayScale
    @State private var rating: Int?
    @State private var label: PhotoColorLabel?
    @State private var hasChangedLabel = false
    @State private var preview: PhotoComparisonPreview?
    @State private var showsFocus = false
    @State private var isSaving = false
    @State private var failure: String?
    @State private var loadFailed = false
    #if !os(iOS)
    @State private var gesture = PhotoComparisonGesture()
    @GestureState private var isGesturing = false
    #endif

    private var name: String { photo.variantName ?? photo.filename }
    private var displayedRating: Int { rating ?? photo.rating }
    private var displayedLabel: PhotoColorLabel? { hasChangedLabel ? label : photo.colorLabel }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let dimension = previewDimension(for: proxy.size)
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
                .task(id: dimension) {
                    await loadPreview(targetPixelDimension: dimension)
                }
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
    }

    private func previewDimension(for size: CGSize) -> Int {
        guard size.width > 0, size.height > 0 else { return 0 }
        #if os(iOS)
        let maximum = 1_536
        #else
        let maximum = 2_048
        #endif
        // Round up in 128-pixel steps to limit redecodes during window resizing.
        let pixels = max(size.width, size.height) * displayScale
        return Int(min(CGFloat(maximum), (pixels / 128).rounded(.up) * 128))
    }

    private func loadPreview(targetPixelDimension: Int) async {
        guard targetPixelDimension > 0 else { return }
        loadFailed = false
        do {
            let result = try await load(photo, targetPixelDimension)
            guard !Task.isCancelled else { return }
            preview = result
        } catch {
            if !Task.isCancelled { loadFailed = true }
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
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isSaving)
        .accessibilityLabel(Text(L10n.t("Rating")))
        .accessibilityValue(Text(ratingTitle(displayedRating)))

        PhotoColorLabelMenu(current: displayedLabel, minimumTargetSize: 44) { value in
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
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(L10n.t("Show Focus Point")))
        .accessibilityAddTraits(showsFocus ? .isSelected : [])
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
                        location: focus, orientation: preview.orientation, geometry: preview.geometry,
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
        #if os(iOS)
        .overlay {
            PhotoComparisonTouchSurface(input: touchInput, model: model, fittedImage: fitted, pane: pane)
                .accessibilityHidden(true)
        }
        #else
        .gesture(
            MagnifyGesture()
                .simultaneously(with: DragGesture(minimumDistance: 3))
                .updating($isGesturing) { _, active, _ in active = true }
                .onChanged { value in
                    gesture.update(
                        model: model,
                        magnification: value.first?.magnification,
                        translation: value.second?.translation,
                        fittedImage: fitted, pane: pane
                    )
                }
        )
        .onChange(of: isGesturing) { _, active in
            if !active { gesture = PhotoComparisonGesture() }
        }
        #endif
    }
}

#if os(iOS)
private struct PhotoComparisonTouchSurface: UIViewRepresentable {
    let input: PhotoComparisonTouchInput
    let model: PhotoComparisonModel
    let fittedImage: CGSize
    let pane: CGSize

    func makeUIView(context: Context) -> Canvas {
        let view = Canvas()
        view.isMultipleTouchEnabled = true
        view.surface = self
        return view
    }

    func updateUIView(_ view: Canvas, context: Context) { view.surface = self }

    static func dismantleUIView(_ view: Canvas, coordinator: ()) {
        view.removeTouches(view.activeTouches)
        view.surface = nil
    }

    final class Canvas: UIView {
        var surface: PhotoComparisonTouchSurface?
        private(set) var activeTouches: Set<UITouch> = []

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            activeTouches.formUnion(touches)
            surface?.input.add(touches, from: self)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            surface?.input.update()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { removeTouches(touches) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { removeTouches(touches) }

        func removeTouches(_ touches: Set<UITouch>) {
            guard !touches.isEmpty else { return }
            activeTouches.subtract(touches)
            surface?.input.remove(touches)
        }
    }
}

/// Both canvases feed one contact set. A canvas with active touches supplies the pan geometry.
@MainActor
private final class PhotoComparisonTouchInput {
    private var touches: Set<UITouch> = []
    private weak var anchor: PhotoComparisonTouchSurface.Canvas?
    private var gesture = PhotoComparisonTouchGesture<ObjectIdentifier>()

    func add(_ added: Set<UITouch>, from canvas: PhotoComparisonTouchSurface.Canvas) {
        if touches.isEmpty { anchor = canvas }
        touches.formUnion(added)
        update()
    }

    func remove(_ removed: Set<UITouch>) {
        touches.subtract(removed)
        update()
        if touches.isEmpty {
            anchor = nil
            gesture = PhotoComparisonTouchGesture()
        }
    }

    func update() {
        if anchor?.activeTouches.isDisjoint(with: touches) != false || anchor?.surface == nil {
            anchor = touches.lazy.compactMap { touch -> PhotoComparisonTouchSurface.Canvas? in
                guard let canvas = touch.view as? PhotoComparisonTouchSurface.Canvas,
                      canvas.surface != nil, canvas.activeTouches.contains(touch) else { return nil }
                return canvas
            }.first
        }
        guard let surface = anchor?.surface else { return }
        let contacts: [ObjectIdentifier: CGPoint] = Dictionary(uniqueKeysWithValues: touches.compactMap { touch in
            switch touch.phase {
            case .ended, .cancelled: return nil
            default: return (ObjectIdentifier(touch), touch.location(in: nil))
            }
        })
        gesture.update(contacts: contacts, model: surface.model, fittedImage: surface.fittedImage, pane: surface.pane)
    }
}
#endif
