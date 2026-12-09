import Localization
import PresetCore
import SwiftUI

public struct PresetImportResultsView: View {
    public let result: PresetImportResult

    public init(result: PresetImportResult) {
        self.result = result
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if result.failed > 0 {
                Text(String(format: L10n.t("Imported %d of %d files."), result.imported.count, result.imported.count + result.failed))
                    .foregroundStyle(.secondary)
            } else {
                Text(String(format: L10n.t("Imported %d presets."), result.imported.count))
                    .foregroundStyle(.secondary)
            }

            if !result.imported.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(result.imported) { summary in
                            PresetImportSummaryRow(summary: summary)
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

public struct PresetImportSummaryRow: View {
    public let summary: PresetImportSummary

    public init(summary: PresetImportSummary) {
        self.summary = summary
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(summary.name)
                .font(.callout.weight(.semibold))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { counts }
                VStack(alignment: .leading, spacing: 4) { counts }
            }
            .font(.callout)

            if hasFields {
                DisclosureGroup(L10n.t("Field Details")) {
                    VStack(alignment: .leading, spacing: 8) {
                        fieldList(L10n.t("Applied %d"), names: summary.applied)
                        fieldList(L10n.t("Approximated %d"), names: summary.approximated)
                        fieldList(L10n.t("Preserved only %d"), names: summary.preservedOnly)
                        fieldList(L10n.t("Unsupported %d"), names: summary.unsupported)
                        fieldList(L10n.t("Excluded %d"), names: summary.excluded)
                    }
                    .padding(.top, 4)
                }
                .font(.callout)
            }
        }
    }

    private var hasFields: Bool {
        !summary.applied.isEmpty || !summary.approximated.isEmpty
            || !summary.preservedOnly.isEmpty || !summary.unsupported.isEmpty || !summary.excluded.isEmpty
    }

    @ViewBuilder private var counts: some View {
        Text(String(format: L10n.t("Applied %d"), summary.applied.count))
        Text(String(format: L10n.t("Approximated %d"), summary.approximated.count))
        Text(String(format: L10n.t("Unsupported %d"), summary.unsupported.count + summary.preservedOnly.count))
    }

    @ViewBuilder
    private func fieldList(_ format: String, names: [String]) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: format, names.count))
                    .fontWeight(.semibold)
                ForEach(names.indices, id: \.self) { index in
                    Text(verbatim: summary.isXMP ? names[index] : L10n.t(names[index]))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
