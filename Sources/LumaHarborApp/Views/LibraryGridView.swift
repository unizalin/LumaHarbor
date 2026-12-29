import AdjustmentUI
import AppKit
import EditorCore
import PhotoLibraryCore
import Localization
import SwiftUI

/// The browser grid. Cells appear as the scan finds them (spec §6.1).
struct LibraryGridView: View {
    @EnvironmentObject private var model: LibraryViewModel
    @State private var isShowingAdvancedFilters = false
    @State private var editingKeywordsPhoto: PhotoAsset?
    @AppStorage("GroupBursts") private var groupsBursts = true
    @AppStorage(EditedThumbnails.settingKey) private var showsEditedThumbnails = true

    private var columns: [GridItem] {
        [GridItem(
            .adaptive(minimum: model.gridDensity.minimumWidth, maximum: model.gridDensity.maximumWidth),
            spacing: 16
        )]
    }

    private var gridScrollView: some View {
        ScrollView {
            if model.visiblePhotos.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
            } else {
                PhotoBurstSummary(grouping: model.burstGrouping, photoCount: model.visiblePhotos.count)
                    .padding([.horizontal, .top], 16)
                LazyVGrid(columns: columns, spacing: 16) {
                    LibraryGridTiles(grouping: model.burstGrouping, editingKeywordsPhoto: $editingKeywordsPhoto)
                }
                .padding(16)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            let count = model.newPhotoIDs.count
            if count > 0 {
                NewPhotosBanner(count: count, showsOnlyNew: $model.showsOnlyNewPhotos, dismiss: model.dismissNewPhotos)
            }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            gridScrollView
                .onChange(of: model.pendingScrollAnchor, initial: true) { _, anchor in
                    guard let anchor, let tile = model.burstGrouping.tileID(showing: anchor) else { return }
                    proxy.scrollTo(tile, anchor: .center)
                    model.acknowledgeScrollToAnchor()
                }
        }
        .onChange(of: groupsBursts, initial: true) { _, isOn in model.burstGrouping.isEnabled = isOn }
        .background(Color(nsColor: .underPageBackgroundColor))
        .navigationTitle(model.selectedLibrary?.displayName ?? "LumaHarbor")
        .searchable(text: $model.searchText, placement: .toolbar, prompt: Text(L10n.t("Search by filename")))
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                if model.isSelecting {
                    Button {
                        model.selectAllVisible()
                    } label: {
                        CaptionedToolbarLabel(L10n.t("All"), systemImage: "checkmark.circle")
                    }
                    .captionedToolbarControl()
                    .help(L10n.t("Select all visible photos"))

                    Text(selectionSummary)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    Button {
                        model.editSelectedPhotos()
                    } label: {
                        CaptionedToolbarLabel(L10n.t("Edit Selected"), caption: L10n.t("Edit"), systemImage: "slider.horizontal.3")
                    }
                    .captionedToolbarControl()
                    .disabled(model.selectedPhotoIDs.isEmpty)
                    .help(L10n.t("Open a selected photo for editing"))

                    Button(role: .destructive) {
                        model.clearSelection()
                    } label: {
                        CaptionedToolbarLabel(L10n.t("Clear"), systemImage: "xmark.circle")
                    }
                    .captionedToolbarControl()
                    .disabled(model.selectedPhotoIDs.isEmpty)
                    .help(L10n.t("Clear the selection"))

                    Button(L10n.t("Done")) {
                        model.finishSelection()
                    }
                } else {
                    Button {
                        model.beginSelection()
                    } label: {
                        CaptionedToolbarLabel(L10n.t("Select"), systemImage: "checkmark.circle")
                    }
                    .captionedToolbarControl()
                    .help(L10n.t("Select several photos at once"))
                }
            }

            ToolbarItem(placement: .automatic) {
                if model.selectedPhotoIDs.count == 2 {
                    Button(action: model.compareSelectedPhotos) {
                        CaptionedToolbarLabel(L10n.t("Compare Photos"), caption: L10n.t("Compare"), systemImage: "rectangle.split.2x1")
                    }
                    .captionedToolbarControl()
                    .help(L10n.t("Compare the two selected photos side by side"))
                }
            }

            ToolbarItem(placement: .automatic) {
                if model.canStackStars {
                    Button(action: model.presentStarStack) {
                        CaptionedToolbarLabel(L10n.t("Stack Night Sky"), caption: L10n.t("Stack"), systemImage: "square.3.layers.3d")
                    }
                    .captionedToolbarControl()
                    .help(L10n.t("Stack three or more photos of the same night sky"))
                }
            }

            ToolbarItem(placement: .automatic) {
                if model.canAdjustSkyColors {
                    Button(action: model.presentSkyColors) {
                        CaptionedToolbarLabel(L10n.t("Sky Colors and Star Map"), caption: L10n.t("Sky Colors"), systemImage: SkyMapButton.symbol)
                    }
                    .captionedToolbarControl()
                    .help(L10n.t("Take the colors of this stack from its stars and see the star map"))
                }
            }

            ToolbarItem(placement: .automatic) {
                if model.selectedPhotoIDs.count > 1 {
                    Button(L10n.t("Sync Settings…")) { model.adjustmentTransferAction = .sync }
                        .disabled(model.isSyncingSettings)
                }
            }

            ToolbarItem(placement: .automatic) {
                Button {
                    groupsBursts.toggle()
                } label: {
                    CaptionedToolbarLabel(
                        L10n.t("Group Bursts"), caption: L10n.t("Bursts"),
                        systemImage: groupsBursts ? "square.stack.fill" : "square.stack",
                        symbolColor: groupsBursts ? .accentColor : nil
                    )
                }
                .captionedToolbarControl()
                .accessibilityAddTraits(groupsBursts ? .isSelected : [])
                .help(L10n.t("Show similar photos taken right after each other as one group"))
            }

            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker(L10n.t("Sort"), selection: $model.sort) {
                        Text(L10n.t("Newest First")).tag(PhotoSort.captureDateDescending)
                        Text(L10n.t("Oldest First")).tag(PhotoSort.captureDateAscending)
                        Text(L10n.t("Filename A-Z")).tag(PhotoSort.filenameAscending)
                        Text(L10n.t("Filename Z-A")).tag(PhotoSort.filenameDescending)
                    }
                } label: {
                    CaptionedToolbarLabel(L10n.t("Sort"), systemImage: "arrow.up.arrow.down")
                }
                .captionedToolbarControl()
                .help(L10n.t("Choose the order of the photos"))
            }

            ToolbarItem(placement: .automatic) {
                Menu {
                    Button {
                        model.clearCatalogFilters()
                    } label: {
                        Label(L10n.t("All Photos"), systemImage: "line.3.horizontal.decrease.circle")
                    }
                    Divider()
                    PhotoRatingFilterPicker(selection: $model.ratingFilter)
                    PhotoColorLabelFilterPicker(selection: $model.colorLabelFilter)
                    Menu(L10n.t("Flag")) {
                        Button(L10n.t("Any Flag")) { model.flagFilter = nil }
                        Button(L10n.t("Pick")) { model.flagFilter = .pick }
                        Button(L10n.t("Reject")) { model.flagFilter = .reject }
                        Button(L10n.t("No Flag")) { model.flagFilter = PhotoFlag.none }
                    }
                    Menu(L10n.t("Edits")) {
                        Button(L10n.t("Any Edit State")) { model.hasEditsFilter = nil }
                        Button(L10n.t("Has Edits")) { model.hasEditsFilter = true }
                        Button(L10n.t("No Edits")) { model.hasEditsFilter = false }
                    }
                    Divider()
                    Button {
                        isShowingAdvancedFilters = true
                    } label: {
                        Label(L10n.t("Advanced Filters"), systemImage: "slider.horizontal.3")
                    }
                } label: {
                    CaptionedToolbarLabel(filterLabel, caption: L10n.t("Filter"), systemImage: "line.3.horizontal.decrease.circle")
                }
                .captionedToolbarControl()
                .help(L10n.t("Filter photos by curation state"))
            }

            ToolbarItem(placement: .automatic) {
                Button {
                    editingKeywordsPhoto = model.selectedPhoto
                } label: {
                    CaptionedToolbarLabel(L10n.t("Edit Keywords"), caption: L10n.t("Keywords"), systemImage: "tag")
                }
                .captionedToolbarControl()
                .disabled(model.selectedPhoto == nil)
                .help(L10n.t("Edit keywords for the selected photo"))
            }

            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker(L10n.t("Thumbnail Size"), selection: $model.gridDensity) {
                        Text(L10n.t("Compact")).tag(MacGridDensity.compact)
                        Text(L10n.t("Default")).tag(MacGridDensity.standard)
                        Text(L10n.t("Large")).tag(MacGridDensity.large)
                    }
                    Divider()
                    Toggle(L10n.t("Show Photos as Edited"), isOn: $showsEditedThumbnails)
                } label: {
                    CaptionedToolbarLabel(L10n.t("Thumbnail Size"), caption: L10n.t("Thumbnails"), systemImage: "square.grid.2x2")
                }
                .captionedToolbarControl()
                .help(L10n.t("Change how the thumbnails look"))
            }

            ToolbarItem(placement: .automatic) {
                Button {
                    model.isShowingBatchExportSheet = true
                } label: {
                    CaptionedToolbarLabel(L10n.t("Batch Export…"), caption: L10n.t("Export"), systemImage: "square.and.arrow.up.on.square")
                }
                .captionedToolbarControl()
                .disabled(model.selectedPhotoIDs.isEmpty)
                .help(L10n.t("Export every selected photo"))
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    model.startScan()
                } label: {
                    CaptionedToolbarLabel(L10n.t("Rescan"), systemImage: "arrow.clockwise")
                }
                .captionedToolbarControl()
                .disabled(!(model.selectedLibrary?.isOnline ?? false))
                .help(L10n.t("Scan this folder again"))
            }
        }
        .sheet(isPresented: $isShowingAdvancedFilters) {
            LibraryFilterSheet()
                .environmentObject(model)
        }
        .sheet(item: $editingKeywordsPhoto) { photo in
            PhotoKeywordEditorSheet(photo: photo) { inputs in
                model.setKeywordsForPhoto(photo.id, inputs: inputs)
            }
        }
    }

    private var selectionSummary: String {
        String(format: L10n.t("%d selected"), model.selectedPhotoIDs.count)
    }

    private var filterLabel: String {
        let count = [
            model.ratingFilter != nil,
            model.colorLabelFilter != nil,
            model.flagFilter != nil,
            model.hasEditsFilter != nil,
            model.formatFilter != nil,
            model.cameraFilter != nil,
            model.lensFilter != nil,
            model.captureDateStartFilter != nil || model.captureDateEndFilter != nil,
            model.keywordFilter != nil
        ].filter { $0 }.count
        return count == 0 ? L10n.t("Filter") : "\(L10n.t("Filter")) (\(count))"
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 10) {
            if !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
                Text(L10n.t("No photos match this search"))
                    .font(.headline)
                Text(model.hasCatalogFilters
                    ? L10n.t("Try a different filename, or clear the search or the filters.")
                    : L10n.t("Try a different filename, or clear the search to see all photos."))
                    .foregroundStyle(.secondary)
            } else if model.hasCatalogFilters {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
                Text(L10n.t("No photos match these filters"))
                    .font(.headline)
                Text(L10n.t("Clear the filters to see every photo here."))
                    .foregroundStyle(.secondary)
            } else if let progress = model.scanProgress, !progress.isFinished {
                ProgressView()
                Text(L10n.t("Scanning for RAW files…"))
                    .foregroundStyle(.secondary)
            } else if model.selectedLibrary?.isOnline == false {
                Image(systemName: "externaldrive.badge.xmark")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
                Text(L10n.t("This drive isn't connected"))
                    .font(.headline)
                Text(L10n.t("Reconnect it to browse and edit these photos."))
                    .foregroundStyle(.secondary)
            } else {
                Text(L10n.t("No RAW files found in this folder"))
                    .font(.headline)
                Text(L10n.t("LumaHarbor looks for camera RAW files such as Sony .ARW."))
                    .foregroundStyle(.secondary)
            }
            if model.hasCatalogFilters {
                Button(L10n.t("Clear Filters")) { model.clearCatalogFilters() }
            }
        }
    }
}

/// The cells of the grid. Its own view, so that a new group redraws the grid
/// and not the whole window.
private struct LibraryGridTiles: View {
    @EnvironmentObject private var model: LibraryViewModel
    @ObservedObject var grouping: PhotoBurstGrouping
    @Binding var editingKeywordsPhoto: PhotoAsset?

    var body: some View {
        ForEach(grouping.tiles) { tile in
            Group {
                switch tile {
                case .photo(let photo, let burst): photoCell(photo, in: burst)
                case .burst(let burst): burstCell(burst)
                }
            }
            .onAppear { grouping.rowAppeared(tile.id) }
        }
    }

    private func burstCell(_ burst: PhotoBurst) -> some View {
        PhotoGridCell(
            photo: burst.cover,
            sourceURL: sourceURL(for: burst.cover),
            isOnline: model.selectedLibrary?.isOnline ?? false,
            isSelected: false,
            isBatchSelected: burst.photos.allSatisfy { model.selectedPhotoIDs.contains($0.id) },
            provider: model.thumbnailProvider,
            saves: model.saveCounts,
            burst: burst,
            toggleBurst: { grouping.setExpanded(true, burst) },
            isNew: burst.photos.contains(where: model.updater.isNew)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if model.isSelecting, NSEvent.modifierFlags.contains(.shift) {
                model.selectRange(to: burst)
            } else if model.isSelecting || NSEvent.modifierFlags.contains(.command) {
                model.toggleMultiSelect(burst)
            } else {
                model.pickFromBurst(burst)
            }
        }
        .contextMenu {
            Button { model.pickFromBurst(burst) } label: {
                Label(L10n.t("Choose from This Burst"), systemImage: "flag")
            }
            Button { grouping.setExpanded(true, burst) } label: {
                Label(PhotoBurstCountButton.title(isOpen: false), systemImage: "square.stack")
            }
        }
    }

    private func photoCell(_ photo: PhotoAsset, in burst: PhotoBurst?) -> some View {
        PhotoGridCell(
            photo: photo,
            sourceURL: sourceURL(for: photo),
            isOnline: model.selectedLibrary?.isOnline ?? false,
            isSelected: model.selectedPhotoID == photo.id,
            isBatchSelected: model.selectedPhotoIDs.contains(photo.id),
            provider: model.thumbnailProvider,
            saves: model.saveCounts,
            burst: burst,
            isInOpenBurst: burst != nil,
            toggleBurst: { if let burst { grouping.setExpanded(false, burst) } },
            isNew: model.updater.isNew(photo)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if model.isSelecting {
                if NSEvent.modifierFlags.contains(.shift) {
                    model.selectRange(to: photo.id)
                } else {
                    model.toggleMultiSelect(photo.id)
                }
            } else if NSEvent.modifierFlags.contains(.command) {
                model.toggleMultiSelect(photo.id)
            } else if let burst {
                model.pickFromBurst(burst, startingAt: photo.id)
            } else {
                model.requestSelectPhoto(photo.id)
            }
        }
        .contextMenu {
            if let burst {
                Button { grouping.setExpanded(false, burst) } label: {
                    Label(PhotoBurstCountButton.title(isOpen: true), systemImage: "square.stack")
                }
            }
            PhotoColorLabelMenu(current: photo.colorLabel) {
                model.setColorLabel($0, for: [photo])
            }
            Button {
                editingKeywordsPhoto = photo
            } label: {
                Label(L10n.t("Edit Keywords"), systemImage: "tag")
            }

            // Phase 3 Task 3.5: available on any photo,
            // original or copy -- a copy of a copy still
            // points its own `variantOf` directly at
            // whatever was duplicated, not at some "root".
            Button {
                Task { await model.duplicateAsVirtualCopy(photo) }
            } label: {
                Label(L10n.t("Duplicate as Virtual Copy"), systemImage: "doc.on.doc")
            }
            if photo.isVirtualCopy {
                Button(role: .destructive) {
                    Task { await model.deleteVirtualCopy(photo) }
                } label: {
                    Label(L10n.t("Delete Virtual Copy"), systemImage: "trash")
                }
            }
        }
    }

    private func sourceURL(for photo: PhotoAsset) -> URL? {
        guard let root = model.selectedLibrary?.rootURL else { return nil }
        return photo.url(inLibraryRootedAt: root)
    }
}
