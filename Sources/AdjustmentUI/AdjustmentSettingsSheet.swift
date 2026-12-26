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
    private let onConfirm: (Set<AdjustmentSyncGroup>, PhotoID?) -> Void

    public init(
        action: AdjustmentTransferAction,
        available: Set<AdjustmentSyncGroup> = AdjustmentSyncGroup.all,
        sources: [PhotoAsset] = [],
        preferredSource: PhotoID? = nil,
        targetIDs: Set<PhotoID> = [],
        defaults: UserDefaults = .standard,
        onConfirm: @escaping (Set<AdjustmentSyncGroup>, PhotoID?) -> Void
    ) {
        self.action = action
        self.available = available
        self.sources = sources
        self.targetIDs = targetIDs
        self.defaults = defaults
        self.onConfirm = onConfirm
        _selection = State(initialValue: AdjustmentSyncGroup.selection(in: defaults).intersection(available))
        let initialSource = sources.first { $0.id == preferredSource } ?? sources.first
        _sourceID = State(initialValue: initialSource?.id)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(action.title)
                .font(.headline)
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
                        #if os(macOS)
                        picker
                        #else
                        // Outside a form, iOS shows a picker without its name.
                        LabeledContent(L10n.t("Source Photo")) { picker }
                            .frame(minHeight: 44)
                        #endif
                    } else if let source = sources.first {
                        LabeledContent(L10n.t("Source Photo"), value: source.variantName ?? source.filename)
                    }
                    if action == .sync {
                        LabeledContent(L10n.t("Photos That Will Change")) {
                            Text(changedPhotoCount, format: .number).monospacedDigit()
                        }
                    }

                    ForEach(AdjustmentSyncGroup.allCases, id: \.self) { group in
                        Toggle(group.label, isOn: Binding(
                            get: { selection.contains(group) },
                            set: { checked in
                                if checked { selection.insert(group) }
                                else { selection.remove(group) }
                            }
                        ))
                        .toggleStyle(SyncCheckboxStyle())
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
                #if os(macOS)
                Spacer()
                #endif
                Button(role: .cancel) { dismiss() } label: { footerLabel(L10n.t("Cancel")) }
                    .keyboardShortcut(.cancelAction)
                #if !os(macOS)
                Spacer()
                #endif
                Button {
                    AdjustmentSyncGroup.remember(selection, in: defaults)
                    dismiss()
                    onConfirm(selection, sourceID)
                } label: { footerLabel(action.actionLabel) }
                .keyboardShortcut(.defaultAction)
                .disabled(selection.isEmpty || (action == .sync && (sourceID == nil || changedPhotoCount == 0)))
            }
            .padding()
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 490)
        #endif
    }

    private var changedPhotoCount: Int { Self.changedPhotoCount(targets: targetIDs, source: sourceID) }

    /// The source never changes, and without a source nothing does.
    static func changedPhotoCount(targets: Set<PhotoID>, source: PhotoID?) -> Int {
        source.map { targets.subtracting([$0]).count } ?? 0
    }

    private func footerLabel(_ title: String) -> some View {
        Text(title)
            #if !os(macOS)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            #endif
    }
}

private struct SyncCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        Toggle(isOn: configuration.$isOn) { configuration.label }
            .toggleStyle(.checkbox)
        #else
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                configuration.label
                Spacer()
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
        #endif
    }
}
