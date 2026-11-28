import AdjustmentUI
import Localization
import SwiftUI

struct ExportSizeFields: View {
    @Binding var widthText: String
    @Binding var heightText: String
    @Binding var dpiText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            numericRow(L10n.t("Max Width"), prompt: L10n.t("No limit"), text: $widthText)
            numericRow(L10n.t("Max Height"), prompt: L10n.t("No limit"), text: $heightText)
            numericRow(L10n.t("DPI"), prompt: L10n.t("Default"), text: $dpiText)
        }
        .font(.body)
    }

    private func numericRow(_ label: String, prompt: String, text: Binding<String>) -> some View {
        LabeledContent {
            EditorTextField(label, text: text, prompt: prompt, numeric: true)
                .frame(width: 152)
        } label: {
            Text(label)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
