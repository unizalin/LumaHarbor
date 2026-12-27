import Foundation
import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI
import UniformTypeIdentifiers

struct PadExportOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var options: PadExportOptions
    let isBatch: Bool
    let onExport: () -> Void
    @State private var maximumDimensionText: String
    @State private var dpiText: String

    init(options: Binding<PadExportOptions>, isBatch: Bool = false, onExport: @escaping () -> Void) {
        self._options = options
        self.isBatch = isBatch
        self.onExport = onExport
        self._maximumDimensionText = State(initialValue: options.wrappedValue.maximumDimension.map(String.init) ?? "")
        let dpiText = options.wrappedValue.dpi.flatMap { value -> String? in
            guard value.isFinite else { return nil }
            let text = String(value)
            return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
        }
        self._dpiText = State(initialValue: dpiText ?? "")
    }

    private var isDPIInputValid: Bool {
        dpiText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || PadAdjustmentPolicy.parseDecimal(dpiText) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L10n.t("Format")) {
                    Picker(L10n.t("Format"), selection: $options.format) {
                        ForEach(ExportFormat.allCases, id: \.self) { format in
                            Text(format.displayName).tag(format)
                        }
                    }

                    if options.format.usesQuality {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L10n.t("Quality"))
                                Spacer()
                                Text("\(Int(options.qualityPercentage.rounded()))%")
                                    .monospacedDigit()
                            }
                            Slider(value: $options.quality, in: 0...1, step: 0.01)
                        }
                    }

                    if options.format.supportsBitDepthChoice {
                        Picker(L10n.t("Bit Depth"), selection: $options.bitDepth) {
                            ForEach(ExportBitDepth.allCases, id: \.self) { depth in
                                Text(depth.displayName).tag(depth)
                            }
                        }
                    }
                }

                Section(L10n.t("Size")) {
                    EditorTextField(L10n.t("Longest Side in Pixels"), text: $maximumDimensionText, numeric: true)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    Text(L10n.t("Leave blank to keep the full resolution."))
                        .editorSupportingText()
                }

                Section(L10n.t("DPI")) {
                    EditorTextField(L10n.t("DPI"), text: $dpiText, numeric: true)
                        #if os(iOS)
                        .keyboardType(.numbersAndPunctuation)
                        #endif
                    Text(L10n.t(isDPIInputValid ? "Leave blank to use the encoder default." : "Enter a valid DPI."))
                        .editorSupportingText()
                }

                Section(L10n.t("EXIF")) {
                    Picker(L10n.t("EXIF"), selection: $options.exifRetentionPolicy) {
                        ForEach(ExifRetentionPolicy.allCases, id: \.self) { policy in
                            Text(policy.displayName).tag(policy)
                        }
                    }
                }

                if !isBatch {
                    Section(L10n.t("Collision")) {
                        Picker(L10n.t("Collision"), selection: $options.collisionPolicy) {
                            ForEach(ExportCollisionPolicy.allCases, id: \.self) { policy in
                                Text(policy.displayName).tag(policy)
                            }
                        }
                    }
                }
            }
            .navigationTitle(isBatch ? L10n.t("Export Photos") : L10n.t("Export"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isBatch ? L10n.t("Choose Folder…") : L10n.t("Export")) {
                        commitOptionalFields()
                        onExport()
                    }
                    .disabled(!isDPIInputValid)
                }
            }
        }
    }

    private func commitOptionalFields() {
        let dimension = Int(maximumDimensionText.trimmingCharacters(in: .whitespacesAndNewlines))
        options.setMaximumDimension(dimension)
        options.setDPI(PadAdjustmentPolicy.parseDecimal(dpiText))
    }
}

/// Where the user has saved the current export.
enum PadExportDestination: Hashable {
    case files
    case photos
}

/// What the user leaves: only the result card, or the whole editor.
enum PadExportExit {
    case card
    case editor
}

struct PadSingleExportStatusCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let isExporting: Bool
    let exportedURL: URL?
    let isSavingToPhotos: Bool
    let savedTo: Set<PadExportDestination>
    let onSaveToFiles: () -> Void
    let onSaveToPhotos: () -> Void
    let onDone: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let cardWidth = min(max(proxy.size.width - 24, 1), isExporting ? 300 : 520)
            let contentWidth = max(cardWidth - 36, 1)

            ZStack {
                ViewThatFits(in: .vertical) {
                    cardContent(width: contentWidth)
                    ScrollView(.vertical) {
                        cardContent(width: contentWidth)
                    }
                    .scrollIndicators(.visible)
                    .frame(maxHeight: max(proxy.size.height - 24, 1))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(width: cardWidth)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                .overlay {
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(Color(.separator), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cardContent(width: CGFloat) -> some View {
        content
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var content: some View {
        if isExporting {
            HStack(spacing: 12) {
                ProgressView()
                Text(L10n.t("Exporting"))
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(L10n.t("Exporting")))
        } else if let exportedURL {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if savedTo.isEmpty {
                        statusRow("Ready, not saved yet", symbol: "exclamationmark.circle.fill", tint: .orange)
                    }
                    if savedTo.contains(.files) {
                        statusRow("Saved to Files", symbol: "checkmark.circle.fill", tint: .green)
                    }
                    if savedTo.contains(.photos) {
                        statusRow("Saved to Photos", symbol: "checkmark.circle.fill", tint: .green)
                    }
                }
                Text(exportedURL.lastPathComponent)
                    .font(.callout.monospaced())
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(exportedURL.lastPathComponent))

                ViewThatFits(in: .horizontal) {
                    if !dynamicTypeSize.isAccessibilitySize {
                        actionButtons(for: exportedURL)
                        actionButtonsInRows(for: exportedURL)
                    }
                    actionButtonsInColumn(for: exportedURL)
                }
            }
        }
    }

    private func statusRow(_ key: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
            Text(L10n.t(key))
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func actionButtons(for url: URL) -> some View {
        HStack(spacing: 8) {
            saveToFilesButton
            shareButton(for: url)
            saveToPhotosButton
            doneButton
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func actionButtonsInRows(for url: URL) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                saveToFilesButton
                shareButton(for: url)
            }
            HStack(spacing: 8) {
                saveToPhotosButton
                doneButton
            }
        }
    }

    @ViewBuilder
    private func actionButtonsInColumn(for url: URL) -> some View {
        VStack(spacing: 8) {
            saveToFilesButton
            shareButton(for: url)
            saveToPhotosButton
            doneButton
        }
        .frame(maxWidth: .infinity)
    }

    private var saveToFilesButton: some View {
        Button(action: onSaveToFiles) {
            Label(L10n.t("Save to Files"), systemImage: "folder")
                .frame(minWidth: 44, minHeight: 44)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.bordered)
    }

    private func shareButton(for url: URL) -> some View {
        ShareLink(item: url) {
            Label(L10n.t("Share"), systemImage: "square.and.arrow.up")
                .frame(minWidth: 44, minHeight: 44)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.bordered)
    }

    private var saveToPhotosButton: some View {
        Button(action: onSaveToPhotos) {
            if isSavingToPhotos {
                ProgressView()
                    .controlSize(.small)
                    .frame(minWidth: 44, minHeight: 44)
            } else {
                Label(L10n.t("Save to Photos"), systemImage: "photo.badge.plus")
                    .frame(minWidth: 44, minHeight: 44)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(isSavingToPhotos)
        .buttonStyle(.bordered)
    }

    private var doneButton: some View {
        Button(action: onDone) {
            Text(L10n.t("Done"))
                .frame(minWidth: 44, minHeight: 44)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.accentFill)
    }
}

@MainActor
struct PadBatchExportSheet: View {
    private enum Phase {
        case options
        case exporting(BatchExportProgress)
        case finished(BatchExportProgress)
    }

    @Environment(\.dismiss) private var dismiss
    let photoIDs: [PhotoID]
    let exporter: PadBatchExporter
    let batchCoordinator: PadBatchAdjustmentCoordinator

    @State private var options = PadExportOptions()
    @State private var isPickingFolder = false
    @State private var folderPicker = FolderPickerHandoff()
    @State private var phase = Phase.options
    @State private var exportTask: Task<Void, Never>?
    @State private var isCancelling = false

    var body: some View {
        let pickerID = folderPicker.id
        ZStack {
            switch phase {
            case .options:
                PadExportOptionsSheet(options: $options, isBatch: true) {
                    folderPicker = FolderPickerHandoff()
                    isPickingFolder = true
                }
            case .exporting(let progress):
                exportStatus(progress, isExporting: true)
            case .finished(let progress):
                exportStatus(progress, isExporting: false)
            }
        }
        .sheet(isPresented: $isPickingFolder, onDismiss: {
            handleFolderPicker(.dismissed, id: pickerID)
        }) {
            FolderDocumentPicker(
                onPick: { handleFolderPicker(.picked($0), id: pickerID) },
                onCancel: { handleFolderPicker(.cancelled, id: pickerID) }
            )
        }
        .interactiveDismissDisabled(exportTask != nil)
        .onDisappear { exportTask?.cancel() }
    }

    private func handleFolderPicker(_ event: FolderPickerHandoff.Event, id: UUID) {
        guard folderPicker.id == id else { return }
        let directory = folderPicker.receive(event)
        isPickingFolder = false
        guard let directory else { return }

        let initialProgress = BatchExportProgress(totalCount: photoIDs.count)
        guard initialProgress.totalCount > 0 else {
            phase = .finished(initialProgress)
            return
        }

        phase = .exporting(initialProgress)
        let chosenOptions = options
        exportTask = Task {
            await batchCoordinator.waitForPendingAutomaticSync()
            let result = await exporter.run(photoIDs: photoIDs, to: directory, options: chosenOptions) { update in
                await MainActor.run { phase = .exporting(update) }
            }
            phase = .finished(result)
            exportTask = nil
        }
    }

    private func exportStatus(_ progress: BatchExportProgress, isExporting: Bool) -> some View {
        NavigationStack {
            Form {
                if progress.totalCount == 0 {
                    Text(L10n.t("No photos to export. Select photos in the library and try again."))
                } else if isExporting {
                    ProgressView(value: Double(progress.completedCount), total: Double(progress.totalCount)) {
                        Text(isCancelling ? L10n.t("Cancelling Export…") : L10n.t("Exporting"))
                    } currentValueLabel: {
                        Text("\(progress.completedCount.formatted()) / \(progress.totalCount.formatted())")
                            .monospacedDigit()
                    }
                } else {
                    Section(L10n.t("Export Results")) {
                        LabeledContent(L10n.t("Total Photos"), value: progress.totalCount.formatted())
                        LabeledContent(L10n.t("Succeeded"), value: progress.succeededCount.formatted())
                        LabeledContent(L10n.t("Failed"), value: progress.failedCount.formatted())
                        if progress.skippedCount > 0 {
                            LabeledContent(L10n.t("Photos Skipped"), value: progress.skippedCount.formatted())
                        }
                        if progress.cancelledCount > 0 {
                            LabeledContent(L10n.t("Cancelled"), value: progress.cancelledCount.formatted())
                        }
                    }
                    if let failure = progress.firstFailure {
                        Section {
                            Text(failure)
                            Text(L10n.t("Check source access and the export folder, then try again."))
                                .editorSupportingText()
                        }
                    }
                }
            }
            .navigationTitle(L10n.t("Export Photos"))
            .toolbar {
                if isExporting {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.t("Cancel")) {
                            isCancelling = true
                            exportTask?.cancel()
                        }
                        .disabled(isCancelling)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.t("Done")) { dismiss() }
                    }
                }
            }
        }
    }
}

/// Wraps an already-exported photo file so SwiftUI's `fileExporter` can
/// hand it to the system Files picker (spec §5.5.1's "Save to Files")
/// without this view re-encoding or re-deriving anything: the bytes were
/// already produced by `PhotoExporter` in `exportFullResolution()`, and
/// `fileWrapper(configuration:)` below just reads them back off disk.
struct ExportedPhotoFileDocument: FileDocument {
    /// Never actually read back through this type -- `fileExporter` only
    /// writes -- but the protocol requires a non-empty answer for the
    /// picker to treat this as an exportable kind at all.
    static var readableContentTypes: [UTType] { [.jpeg, .heic, .png, .tiff] }
    static var writableContentTypes: [UTType] { [.jpeg, .heic, .png, .tiff] }

    let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: fileURL, options: .immediate)
    }
}
