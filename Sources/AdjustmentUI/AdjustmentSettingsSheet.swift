import Localization
import PhotoLibraryCore
import SwiftUI

public enum AdjustmentTransferAction: String, Identifiable, Sendable {
    case copy
    case paste
    case sync

    public var id: Self { self }

    private var titleKey: String {
        switch self {
        case .copy: "Copy Adjustments"
        case .paste: "Paste Adjustments"
        case .sync: "Sync Settings"
        }
    }

    var title: String { L10n.t(titleKey) }

    var actionLabel: String {
        switch self {
        case .copy: L10n.t("Copy")
        case .paste: L10n.t("Paste")
        case .sync: L10n.t("Sync")
        }
    }
}

/// The same settings and preferences drive explicit sync, copy and paste.
public struct AdjustmentSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<AdjustmentSyncGroup>
    @State private var sourceID: PhotoID?

    private let action: AdjustmentTransferAction
    private let available: Set<AdjustmentSyncGroup>
    private let sources: [PhotoAsset]
    private let targetIDs: Set<PhotoID>
    private let defaults: UserDefaults
    private let loadThumbnail: ((PhotoAsset) async -> Data?)?
    private let onConfirm: (Set<AdjustmentSyncGroup>, PhotoID?) -> Void

    public init(
        action: AdjustmentTransferAction,
        available: Set<AdjustmentSyncGroup> = AdjustmentSyncGroup.all,
        sources: [PhotoAsset] = [],
        preferredSource: PhotoID? = nil,
        targetIDs: Set<PhotoID> = [],
        defaults: UserDefaults = .standard,
        loadThumbnail: ((PhotoAsset) async -> Data?)? = nil,
        onConfirm: @escaping (Set<AdjustmentSyncGroup>, PhotoID?) -> Void
    ) {
        self.action = action
        self.available = available
        self.sources = sources
        self.targetIDs = targetIDs
        self.defaults = defaults
        self.loadThumbnail = loadThumbnail
        self.onConfirm = onConfirm
        _selection = State(initialValue: AdjustmentSyncGroup.selection(in: defaults).intersection(available))
        let initialSource = sources.first { $0.id == preferredSource } ?? sources.first
        _sourceID = State(initialValue: initialSource?.id)
    }

    public var body: some View {
        #if os(macOS)
        panelBody
        #else
        touchBody
        #endif
    }

    private func isSelected(_ group: AdjustmentSyncGroup) -> Binding<Bool> {
        Binding(
            get: { selection.contains(group) },
            set: { checked in
                if checked { selection.insert(group) } else { selection.remove(group) }
            }
        )
    }

    private var canConfirm: Bool {
        !selection.isEmpty && (action != .sync || (sourceID != nil && changedPhotoCount > 0))
    }

    private func confirm() {
        AdjustmentSyncGroup.remember(selection, in: defaults)
        dismiss()
        onConfirm(selection, sourceID)
    }

    #if os(macOS)
    private var panelBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(action.title)
                .panelTitle(.page)
                .accessibilityAddTraits(.isHeader)
                .padding()

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if sources.count > 1 {
                        let picker = Picker(L10n.t("Source Photo"), selection: $sourceID) {
                            ForEach(sources) { photo in
                                Text(photo.variantName ?? photo.filename).tag(Optional(photo.id))
                            }
                        }
                        picker
                    } else if let source = sources.first {
                        LabeledContent(L10n.t("Source Photo"), value: source.variantName ?? source.filename)
                    }
                    if action == .sync {
                        LabeledContent(L10n.t("Photos That Will Change")) {
                            Text(changedPhotoCount, format: .number).monospacedDigit()
                        }
                    }

                    ForEach(AdjustmentSyncGroup.allCases, id: \.self) { group in
                        Toggle(group.label, isOn: isSelected(group))
                        .toggleStyle(.checkbox)
                        .disabled(!available.contains(group))
                    }

                    HStack {
                        Button(L10n.t("Check All")) { selection = available }
                        Button(L10n.t("Check None")) { selection.removeAll() }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }

            Divider()

            HStack {
                Spacer()
                Button(role: .cancel) { dismiss() } label: { Text(L10n.t("Cancel")) }
                    .keyboardShortcut(.cancelAction)
                Button(action: confirm) { Text(action.actionLabel) }
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }
            .padding()
        }
        .frame(minWidth: 380, minHeight: 490)
    }
    #else
    private var touchBody: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let source = sources.first(where: { $0.id == sourceID }) {
                        sourceCard(source).padding(.bottom, 12)
                    }
                    ForEach(AdjustmentSyncGroup.allCases, id: \.self) { group in
                        Divider()
                        Toggle(isOn: isSelected(group)) {
                            let summary = Text(group.contentSummary).font(.footnote).foregroundStyle(.secondary)
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) {
                                    Text(group.label).fixedSize()
                                    Spacer(minLength: 0)
                                    summary.fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.label)
                                    summary
                                }
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .toggleStyle(RoundCheckStyle())
                        .disabled(!available.contains(group))
                    }
                    Divider()
                    HStack(spacing: 24) {
                        Button { selection = available } label: { footerLabel(L10n.t("Check All")) }
                        Button { selection.removeAll() } label: { footerLabel(L10n.t("Check None")) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: confirm) {
                    Text(confirmTitle).fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentFill)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(.bar)
            }
            .navigationTitle(action.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("Cancel")) { dismiss() }
                }
            }
        }
    }

    private var confirmTitle: String {
        guard action == .sync, changedPhotoCount > 0 else { return action.actionLabel }
        return changedPhotoCount == 1
            ? L10n.t("Sync to 1 Photo") : String(format: L10n.t("Sync to %d Photos"), changedPhotoCount)
    }

    /// Says which photo gives its settings and how many receive them. With
    /// more photos to choose from, a tap picks another one.
    @ViewBuilder
    private func sourceCard(_ source: PhotoAsset) -> some View {
        if sources.count > 1 {
            Menu {
                Picker(L10n.t("Source Photo"), selection: $sourceID) {
                    ForEach(sources) { photo in
                        Text(photo.variantName ?? photo.filename).tag(Optional(photo.id))
                    }
                }
            } label: {
                sourceCardLabel(source, showsChoice: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(L10n.t("Source Photo")))
        } else {
            sourceCardLabel(source, showsChoice: false)
        }
    }

    private func sourceCardLabel(_ source: PhotoAsset, showsChoice: Bool) -> some View {
        HStack(spacing: 14) {
            if let loadThumbnail {
                SourceThumbnail(photo: source, load: loadThumbnail)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: L10n.t("Copy from %@"), source.variantName ?? source.filename))
                    .fontWeight(.semibold)
                Text(changedPhotoCount == 1
                    ? L10n.t("Applies to 1 other photo")
                    : String(format: L10n.t("Applies to %d other photos"), changedPhotoCount))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if showsChoice {
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    #endif

    private var changedPhotoCount: Int { Self.changedPhotoCount(targets: targetIDs, source: sourceID) }

    /// The source never changes, and without a source nothing does.
    static func changedPhotoCount(targets: Set<PhotoID>, source: PhotoID?) -> Int {
        source.map { targets.subtracting([$0]).count } ?? 0
    }

    #if os(iOS)
    private func footerLabel(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
    #endif
}

#if os(iOS)
private struct RoundCheckStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(configuration.isOn ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                configuration.label
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

private struct SourceThumbnail: View {
    let photo: PhotoAsset
    let load: (PhotoAsset) async -> Data?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(uiColor: .quaternarySystemFill)
            if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) }
        }
        .frame(width: 84, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
        .task(id: photo.id) {
            image = nil
            let data = await load(photo)
            // A slow answer for the photo before must not replace this one.
            guard !Task.isCancelled else { return }
            image = data.flatMap(UIImage.init(data:))
        }
    }
}
#endif
