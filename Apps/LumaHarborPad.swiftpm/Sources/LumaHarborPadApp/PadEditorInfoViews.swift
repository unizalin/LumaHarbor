import AdjustmentUI
import EditorCore
import Localization
import PhotoLibraryCore
import RawProcessingCore
import SwiftUI

// MARK: - Info panel helpers

/// Histogram and vectorscope block for the Info domain. Renders the current
/// rendered-preview scopes; shows a localized fallback while they are nil
/// (still computing).
struct PadHistogramBlock: View {
    let histogram: HistogramData?
    let vectorscope: VectorscopeData?

    var body: some View {
        HistogramPanel(histogram: histogram, vectorscope: vectorscope)
    }
}

/// How the RAW file was read. Closed until somebody looks for it.
struct PadRenderDiagnosticsBlock: View {
    let recipe: ResolvedRawRenderRecipe?
    @State private var isExpanded = false

    var body: some View {
        if recipe != nil {
            InspectorLevel1DisclosureGroup(L10n.t("Render Diagnostics"), isExpanded: $isExpanded) {
                RawRenderDiagnosticsPanel(recipe: recipe, showsTitle: false)
            }
        }
    }
}

/// Displays safe EditorMetadataSnapshot fields (no path, bookmark, or signing info).
struct PadMetadataBlock: View {
    let snapshot: EditorMetadataSnapshot
    /// `nil` for a file outside the library, and until the library found it.
    let photo: PhotoAsset?
    @ObservedObject var batchCoordinator: PadBatchAdjustmentCoordinator

    @State private var showsFileInfo = true
    @State private var keywordText: String
    @State private var shownKeywords: [PhotoKeyword]?
    @State private var isSavingKeywords = false
    @State private var message: String?

    init(
        snapshot: EditorMetadataSnapshot,
        photo: PhotoAsset?,
        batchCoordinator: PadBatchAdjustmentCoordinator
    ) {
        self.snapshot = snapshot
        self.photo = photo
        self.batchCoordinator = batchCoordinator
        _keywordText = State(initialValue: Self.text(of: photo?.keywords ?? []))
        _shownKeywords = State(initialValue: photo?.keywords)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // What the user sets for the photo comes first, then what the file says.
            AdjustmentRowGrid {
                ratingControls
                flagControl
            }
            keywordControls
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }
            Divider().padding(.bottom, InspectorHierarchyMetrics.touchGroupGap)
            InspectorLevel1DisclosureGroup(L10n.t("File Info"), isExpanded: $showsFileInfo) {
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 0) {
                    ForEach(fileInfo, id: \.label) { item in
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.label).foregroundStyle(.secondary).fixedSize().frame(minWidth: 96, alignment: .leading)
                                Text(item.value).fixedSize()
                                Spacer(minLength: 0)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label).foregroundStyle(.secondary)
                                Text(item.value).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 4)
                        }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .onChange(of: photo?.keywords) { _, keywords in
            // While the photo is being looked up again, keep what was typed.
            guard let keywords, keywords != shownKeywords else { return }
            shownKeywords = keywords
            keywordText = Self.text(of: keywords)
        }
    }

    private static let columns = [GridItem(.adaptive(minimum: 300), spacing: 24, alignment: .top)]

    private var fileInfo: [(label: String, value: String)] {
        let rows: [(label: String, value: String?)] = [
            (L10n.t("Filename"), snapshot.filename),
            (L10n.t("Format"), snapshot.formatDescription),
            (L10n.t("Dimensions"), snapshot.pixelDimensions),
            (L10n.t("Orientation"), snapshot.orientationDescription),
            (L10n.t("File Size"), snapshot.fileSizeDescription),
            (L10n.t("Camera"), snapshot.cameraDescription),
            (L10n.t("Lens"), snapshot.lensDescription),
            (L10n.t("Focal Length"), snapshot.focalLengthDescription),
            (L10n.t("Aperture"), snapshot.apertureDescription),
            (L10n.t("Shutter"), snapshot.shutterSpeedDescription),
            (L10n.t("ISO"), snapshot.isoDescription),
            (L10n.t("Date"), snapshot.captureDateDescription),
        ]
        return rows.compactMap { row in row.value.map { (row.label, $0) } }
    }

    private static func text(of keywords: [PhotoKeyword]) -> String {
        keywords.map(\.displayValue).joined(separator: ", ")
    }

    @discardableResult
    private func save(orSay failure: String, _ change: (PhotoID) async -> Bool) async -> Bool {
        let succeeded = if let photo { await change(photo.id) } else { false }
        message = succeeded ? nil : failure
        return succeeded
    }

    private var keywordControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                rowLabel(L10n.t("Keywords")).fixedSize().frame(minWidth: 96, alignment: .leading)
                keywordEditor.frame(minWidth: 220, idealWidth: 220)
            }
            VStack(alignment: .leading, spacing: 0) {
                rowLabel(L10n.t("Keywords")).frame(minHeight: 28)
                keywordEditor
            }
        }
        .frame(minHeight: 52)
    }

    private var keywordEditor: some View {
        HStack(spacing: 8) {
            EditorTextField(L10n.t("Keyword"), text: $keywordText)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            saveKeywordsButton
        }
    }

    private var saveKeywordsButton: some View {
        Button {
            saveKeywords()
        } label: {
            Group {
                if isSavingKeywords {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "checkmark")
                }
            }
            .frame(minWidth: 24)
        }
        .buttonStyle(PanelButtonStyle(isProminent: keywordText != Self.text(of: photo?.keywords ?? [])))
        .fixedSize()
        .disabled(isSavingKeywords)
        .accessibilityLabel(Text(L10n.t("Save Keywords")))
    }

    private func rowLabel(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A line with a name and its control at the trailing edge. A narrow
    /// window or a large text size puts the control below the name.
    private func controlRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        let control = control()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                rowLabel(title)
                Spacer(minLength: 0)
                control.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 0) {
                rowLabel(title)
                control
            }
        }
        .frame(minHeight: 48)
    }

    private var ratingControls: some View {
        controlRow(L10n.t("Rating")) {
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { value in ratingButton(value) }
            }
            .padding(.trailing, -12)
        }
    }

    /// The star that shows the current rating takes the rating away.
    private func ratingButton(_ value: Int) -> some View {
        let rating = photo?.rating ?? 0
        let isCurrent = value == rating
        return Button {
            Task {
                await save(orSay: L10n.t("Couldn't save rating")) {
                    await batchCoordinator.setRating(isCurrent ? 0 : value, for: $0)
                }
            }
        } label: {
            Image(systemName: value > rating ? "star" : "star.fill")
                .foregroundStyle(value > rating ? Color.secondary : Color.yellow)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(L10n.t("Rating")) \(value)"))
        .accessibilityHint(Text(isCurrent ? L10n.t("Clears the rating.") : ""))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var flagControl: some View {
        controlRow(L10n.t("Flag")) {
            Picker(L10n.t("Flag"), selection: Binding(get: { shownFlag }, set: setFlag)) {
                ForEach([PhotoFlag.none, .pick, .reject], id: \.self) { flag in
                    Text(flagTitle(flag)).tag(flag)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(minWidth: 220, minHeight: 44)
        }
    }

    private func setFlag(_ flag: PhotoFlag) {
        Task {
            await save(orSay: L10n.t("Couldn't save flag")) {
                await batchCoordinator.setFlag(flag, for: $0)
            }
        }
    }

    private var shownFlag: PhotoFlag { photo?.flag ?? .none }

    private func saveKeywords() {
        isSavingKeywords = true
        let inputs = keywordText
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        Task {
            let succeeded = await save(orSay: L10n.t("Couldn't save keywords")) {
                await batchCoordinator.setKeywords(inputs, for: $0)
            }
            isSavingKeywords = false
            if succeeded { keywordText = inputs.joined(separator: ", ") }
        }
    }

    private func flagTitle(_ flag: PhotoFlag) -> String {
        switch flag {
        case .none: return L10n.t("None")
        case .pick: return L10n.t("Pick")
        case .reject: return L10n.t("Reject")
        }
    }
}
