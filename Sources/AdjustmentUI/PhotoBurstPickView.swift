import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI

/// Shows one photo of a burst at a time, large, to pick the good ones.
public struct PhotoBurstPickView: View {
    @ObservedObject private var picker: PhotoBurstPicker
    @ObservedObject private var grouping: PhotoBurstGrouping
    /// Whether the grid holds all photos, so that the number of bursts is final.
    private let knowsAllPhotos: Bool
    private let load: (PhotoAsset, Int) async throws -> PhotoComparisonPreview
    private let loadThumbnail: (PhotoAsset) async -> Data?
    private let loadFaceCheck: (PhotoAsset) async -> FaceCheck?
    private let edit: (PhotoAsset) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    /// Outlives each photo, so the zoomed spot stays the same in the next one.
    @StateObject private var zoom = PhotoComparisonModel()
    @State private var previews: [PhotoID: Preview] = [:]
    @State private var thumbnails: [PhotoID: CGImage] = [:]
    @State private var unavailable: Set<PhotoID> = []
    /// Off, because too few photos were at hand to show that hints are right.
    @AppStorage("ShowsBurstHints") private var showsHints = false
    @AppStorage("BurstStripShowsFaces") private var showsFaces = false
    @State private var faceChecks: [PhotoID: FaceCheck] = [:]
    /// Waits for the last flags before the editor opens.
    @State private var openingEditor: Task<Void, Never>?
    @State private var gesture = PhotoComparisonGesture()
    @GestureState private var isGesturing = false

    private struct Preview {
        let image: CGImage
        let requestedPixels: Int
    }

    private struct FaceRequest: Equatable {
        let photoIDs: [PhotoID]
        let isNeeded: Bool
    }

    private struct Request: Equatable {
        let photoID: PhotoID
        let pixels: Int
    }

    public init(
        picker: PhotoBurstPicker,
        grouping: PhotoBurstGrouping,
        knowsAllPhotos: Bool = true,
        load: @escaping (PhotoAsset, Int) async throws -> PhotoComparisonPreview,
        loadThumbnail: @escaping (PhotoAsset) async -> Data?,
        loadFaceCheck: @escaping (PhotoAsset) async -> FaceCheck?,
        edit: @escaping (PhotoAsset) -> Void
    ) {
        self.picker = picker
        self.grouping = grouping
        self.knowsAllPhotos = knowsAllPhotos
        self.load = load
        self.loadThumbnail = loadThumbnail
        self.loadFaceCheck = loadFaceCheck
        self.edit = edit
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { proxy in
                canvas(in: proxy.size)
                    .task(id: Request(photoID: picker.photo.id, pixels: pixels(for: proxy.size))) {
                        await loadPreviews(pixels: pixels(for: proxy.size), base: basePixels(for: proxy.size))
                    }
            }
            stripOptions
            strip
            controls
                .buttonStyle(.bordered)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            Text(picker.failure ?? note)
                .font(.caption)
                .foregroundStyle(picker.failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                .multilineTextAlignment(.center)
                .padding([.horizontal, .bottom], 12)
        }
        .onReceive(grouping.$bursts) { picker.add($0) }
        .onChange(of: picker.burst.id, initial: true) { _, id in
            // Looks for the bursts that follow.
            grouping.rowAppeared(id)
        }
        .onChange(of: picker.visit) {
            zoom.resetZoom()
            previews = [:]
            thumbnails = thumbnails.filter { picker.burst.contains($0.key) }
            faceChecks = faceChecks.filter { picker.burst.contains($0.key) }
        }
        .task(id: FaceRequest(photoIDs: picker.burst.photos.map(\.id), isNeeded: showsHints || showsFaces)) {
            guard showsHints || showsFaces else { return }
            for photo in picker.burst.photos where faceChecks[photo.id] == nil {
                let check = await loadFaceCheck(photo)
                guard !Task.isCancelled else { return }
                faceChecks[photo.id] = check
            }
        }
        .onDisappear { openingEditor?.cancel() }
    }

    private var note: String {
        let reject = L10n.t("Reject only marks a photo. It does not delete it.")
        return showsHints ? L10n.t("Hints can be wrong. The app never picks or rejects a photo by itself.") + " " + reject : reject
    }

    private var hints: [PhotoID: PhotoBurstHint] { showsHints ? PhotoBurstHint.hints(for: faceChecks.filter { picker.burst.contains($0.key) }) : [:] }

    // MARK: - Parts

    private var header: some View {
        HStack {
            Button {
                // Now, because the screen disappears only after its animation.
                openingEditor?.cancel()
                dismiss()
            } label: { buttonFace(L10n.t("Back to Library")) }
                .keyboardShortcut(.cancelAction)
            Spacer()
            VStack(spacing: 2) {
                if knowsAllPhotos, grouping.isComplete {
                    Text(String(format: L10n.t("Burst %d of %d"), picker.number, picker.total)).font(.headline)
                }
                Text(L10n.t("Click or tap the photo to zoom. The position stays when you change photos."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            Button {
                let photo = picker.photo
                openingEditor = Task {
                    await picker.finishSaving()
                    guard !Task.isCancelled else { return }
                    dismiss()
                    edit(photo)
                }
            } label: { buttonFace(L10n.t("Edit This Photo")) }
                .disabled(openingEditor != nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func canvas(in pane: CGSize) -> some View {
        let photo = picker.photo
        let image = previews[photo.id]?.image ?? thumbnails[photo.id]
        ZStack {
            Color.black
            if let image {
                zoomable(image, in: pane)
            } else if unavailable.contains(photo.id) {
                Text(L10n.t("Photo preview unavailable")).foregroundStyle(.white)
            }
            if previews[photo.id] == nil, !unavailable.contains(photo.id) {
                ProgressView().tint(.white)
            }
        }
        .clipped()
        .overlay(alignment: .top) { status.padding(.top, 12).allowsHitTesting(false) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(photo.filename))
    }

    private var status: some View {
        HStack(spacing: 10) {
            Text("\(picker.index + 1) / \(picker.burst.photos.count)")
            if let date = picker.photo.metadata.captureDate {
                Text(date, format: .dateTime.hour().minute().second())
            }
            let flag = picker.flag(of: picker.photo)
            HStack(spacing: 4) {
                PhotoFlagMark(flag)
                Text(PhotoFlagMark.title(flag))
            }
            if let hint = hints[picker.photo.id] {
                Text(hint.text).foregroundStyle(.yellow)
            }
        }
        .monospacedDigit()
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.black.opacity(0.7), in: Capsule())
    }

    private func zoomable(_ image: CGImage, in pane: CGSize) -> some View {
        let fit = min(pane.width / CGFloat(max(1, image.width)), pane.height / CGFloat(max(1, image.height)))
        let fitted = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
        return ZStack {
            Image(decorative: image, scale: 1)
                .resizable()
                .frame(width: fitted.width, height: fitted.height)
                .scaleEffect(zoom.viewport.scale)
                .offset(zoom.viewport.offset(fittedImage: fitted, pane: pane))
        }
        .frame(width: pane.width, height: pane.height)
        .contentShape(Rectangle())
        .onTapGesture { point in zoom.toggleZoom(at: point, fittedImage: fitted, pane: pane) }
        .simultaneousGesture(
            MagnifyGesture()
                .simultaneously(with: DragGesture(minimumDistance: 3))
                .updating($isGesturing) { _, active, _ in active = true }
                .onChanged { value in
                    gesture.update(
                        model: zoom, magnification: value.first?.magnification, translation: value.second?.translation,
                        fittedImage: fitted, pane: pane
                    )
                }
        )
        .onChange(of: isGesturing) { _, active in
            if !active { gesture = PhotoComparisonGesture() }
        }
    }

    private var stripOptions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                facesPicker
                hintsToggle.fixedSize()
            }
            VStack(spacing: 8) {
                facesPicker
                hintsToggle
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var facesPicker: some View {
        Picker(L10n.t("Small photos"), selection: $showsFaces) {
            Text(L10n.t("Whole Photo")).tag(false)
            Text(L10n.t("Faces Only")).tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var hintsToggle: some View {
        Toggle(L10n.t("Hints for closed eyes and blur (not verified)"), isOn: $showsHints)
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
    }

    private var strip: some View {
        // A short burst sits in the middle, a long one scrolls.
        ViewThatFits(in: .horizontal) {
            stripItems
            ScrollViewReader { proxy in
                ScrollView(.horizontal) { stripItems }
                    .onChange(of: picker.photo.id, initial: true) { _, id in proxy.scrollTo(id) }
            }
        }
        .frame(height: showsFaces ? 156 : 96)
        .task(id: picker.burst.photos.map(\.id)) {
            for photo in picker.burst.photos where thumbnails[photo.id] == nil && !Task.isCancelled {
                thumbnails[photo.id] = await loadThumbnail(photo).flatMap(Self.image(from:))
            }
        }
    }

    private var stripItems: some View {
        let hints = hints
        return HStack(spacing: 8) {
            ForEach(Array(picker.burst.photos.enumerated()), id: \.element.id) { index, photo in
                stripItem(photo, number: index + 1, hint: hints[photo.id])
            }
        }
        .padding(.horizontal, 16)
    }

    private func stripItem(_ photo: PhotoAsset, number: Int, hint: PhotoBurstHint?) -> some View {
        let isCurrent = photo.id == picker.photo.id
        let flag = picker.flag(of: photo)
        let image = (showsFaces ? faceChecks[photo.id]?.facesImage : nil) ?? thumbnails[photo.id]
        let height: CGFloat = showsFaces ? 140 : 80
        let width = showsFaces ? image.map { height * CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? height : height
        return Button { picker.show(photo) } label: {
            ZStack {
                Color.black
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .opacity(flag == .reject ? 0.35 : 1)
                }
            }
            .frame(width: min(max(width, 80), 240), height: height)
            .overlay(alignment: .topLeading) {
                if let hint {
                    Text(hint.shortText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.yellow)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.75), in: Capsule())
                        .padding(4)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if flag != .none {
                    PhotoFlagMark(flag)
                        .font(.caption)
                        .padding(4)
                        .background(.thinMaterial, in: Capsule())
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isCurrent ? Color.accentColor : .clear, lineWidth: 3)
            }
        }
        .buttonStyle(.plain)
        .id(photo.id)
        .accessibilityLabel(Text("\(number) / \(picker.burst.photos.count)"))
        .accessibilityValue(Text([PhotoFlagMark.title(flag), hint?.text].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                stepButtons
                flagButtons
                burstButtons
            }
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    stepButtons
                    flagButtons
                }
                HStack(spacing: 8) { burstButtons }
            }
            VStack(spacing: 8) {
                HStack(spacing: 8) { stepButtons }
                HStack(spacing: 8) { flagButtons }
                HStack(spacing: 8) { burstButtons }
            }
        }
    }

    @ViewBuilder private var stepButtons: some View {
        Button { picker.goBack() } label: { buttonFace(L10n.t("Previous Photo"), key: "←") }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .disabled(!picker.canGoBack)
        Button { picker.goForward() } label: { buttonFace(L10n.t("Next Photo"), key: "→") }
            .keyboardShortcut(.rightArrow, modifiers: [])
            .disabled(!picker.canGoForward)
    }

    @ViewBuilder private var flagButtons: some View {
        Button { picker.setFlag(.pick) } label: { buttonFace(L10n.t("Pick"), key: "P", flag: .pick) }
            .keyboardShortcut("p", modifiers: [])
        Button { picker.setFlag(.reject) } label: { buttonFace(L10n.t("Reject"), key: "X", flag: .reject) }
            .keyboardShortcut("x", modifiers: [])
        Button { picker.setFlag(.none) } label: { buttonFace(L10n.t("Clear Flag"), key: "U") }
            .keyboardShortcut("u", modifiers: [])
    }

    @ViewBuilder private var burstButtons: some View {
        Button { picker.pickOnlyCurrent() } label: { buttonFace(L10n.t("Pick This, Reject Others")) }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentFill)
        Button { picker.undo() } label: { buttonFace(L10n.t("Undo")) }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!picker.canUndo)
        Button { picker.goToNextBurst() } label: { buttonFace(L10n.t("Next Burst")) }
            .disabled(!picker.hasNextBurst)
    }

    private func buttonFace(_ title: String, key: String? = nil, flag: PhotoFlag = .none) -> some View {
        HStack(spacing: 5) {
            if flag != .none { PhotoFlagMark(flag).accessibilityHidden(true) }
            Text(title).lineLimit(1)
            #if os(macOS)
            if let key {
                Text(key).font(.caption.monospaced()).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            #endif
        }
        #if os(iOS)
        .frame(minWidth: 44, minHeight: 44)
        #endif
        .contentShape(Rectangle())
    }

    // MARK: - Images

    private func basePixels(for size: CGSize) -> Int {
        guard size.width > 0, size.height > 0 else { return 0 }
        #if os(iOS)
        let maximum: CGFloat = 1_536
        #else
        let maximum: CGFloat = 2_048
        #endif
        // Round up in 128-pixel steps to limit redecodes during window resizing.
        return Int(min(maximum, (max(size.width, size.height) * displayScale / 128).rounded(.up) * 128))
    }

    /// Zoomed in, a larger copy shows whether the photo is sharp.
    private func pixels(for size: CGSize) -> Int {
        basePixels(for: size) * (zoom.viewport.scale > 1 ? 2 : 1)
    }

    private func loadPreviews(pixels: Int, base: Int) async {
        guard pixels > 0 else { return }
        let photos = picker.burst.photos
        let index = picker.index
        await loadPreview(of: photos[index], pixels: pixels)
        // The neighbours are ready before the next key press. Others are let
        // go, because each copy takes tens of megabytes.
        let neighbours = [index + 1, index - 1].filter(photos.indices.contains)
        let kept = Set((neighbours + [index]).map { photos[$0].id })
        guard !Task.isCancelled else { return }
        previews = previews.filter { kept.contains($0.key) }
        for neighbour in neighbours where !Task.isCancelled {
            await loadPreview(of: photos[neighbour], pixels: base)
        }
    }

    private func loadPreview(of photo: PhotoAsset, pixels: Int) async {
        guard (previews[photo.id]?.requestedPixels ?? 0) < pixels else { return }
        do {
            let preview = try await load(photo, pixels)
            guard !Task.isCancelled else { return }
            previews[photo.id] = Preview(image: preview.image.cgImage, requestedPixels: pixels)
            unavailable.remove(photo.id)
        } catch {
            guard !Task.isCancelled, previews[photo.id] == nil else { return }
            unavailable.insert(photo.id)
        }
    }

    static func image(from data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}
