import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// Shared provenance panel used by the Mac and iPad Info pages. It is
/// observational: rendering values are owned by EditorSession and this view
/// never changes the recipe or adjustment state.
public struct RawRenderDiagnosticsPanel: View {
    private let recipe: ResolvedRawRenderRecipe?
    @Binding private var isExpanded: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 132

    public init(recipe: ResolvedRawRenderRecipe?, isExpanded: Binding<Bool>) {
        self.recipe = recipe
        _isExpanded = isExpanded
    }

    public var body: some View {
        if let recipe {
            InspectorLevel1DisclosureGroup(L10n.t("Render Diagnostics"), isExpanded: $isExpanded) {
                ForEach(RawRenderDiagnosticsPresenter.rows(for: recipe)) { row in
                    let isStacked = dynamicTypeSize >= .xxLarge
                    let layout = isStacked
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                    layout {
                        Text(L10n.t(row.labelKey))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: isStacked ? nil : labelWidth, alignment: .leading)
                        Text(row.displayValue)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panelNoteFont()
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(row.identifier)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}
