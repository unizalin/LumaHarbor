import Localization
import SwiftUI

/// The color-band selector: a swatch and the full localized name for each of
/// the eight bands. Shared by the HSL and black-and-white mixers. Selecting a
/// band is pure UI state; this view never touches `EditorSession`.
struct HSLBandGridSelector: View {
    @Binding var selection: HSLBandID
    let isModified: (HSLBandID) -> Bool

    var body: some View {
        #if os(iOS)
        AdaptiveWidthContainer { width in
            let columns = Array(
                repeating: GridItem(.flexible(), spacing: 8),
                count: HSLBandSelectorModel.columnCount(forAvailableWidth: width)
            )
            LazyVGrid(columns: columns, spacing: 8) { buttons }
        }
        #else
        // All eight in one row, or in two rows where the names are long.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) { buttons }
            Grid(horizontalSpacing: 0, verticalSpacing: 4) {
                GridRow { buttons(for: HSLBandSelectorModel.allBands.prefix(4), shrinksNames: true) }
                GridRow { buttons(for: HSLBandSelectorModel.allBands.suffix(4), shrinksNames: true) }
            }
        }
        #endif
    }

    private var buttons: some View { buttons(for: HSLBandSelectorModel.allBands[...]) }

    private func buttons(for bands: ArraySlice<HSLBandID>, shrinksNames: Bool = false) -> some View {
        ForEach(bands) { band in
            let isSelected = selection == band
            Button {
                selection = band
            } label: {
                face(of: band, isSelected: isSelected, shrinksName: shrinksNames)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L10n.t(band.labelKey)))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityValue(Text(isModified(band) ? L10n.t("Modified") : L10n.t("Neutral")))
        }
    }

    #if os(iOS)
    private func face(of band: HSLBandID, isSelected: Bool, shrinksName: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(band.displayColor)
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
            Text(L10n.t(band.labelKey))
                .font(.callout)
                // Four columns at 340pt leave each cell intentionally
                // compact. Let the full localized name wrap to two lines
                // instead of silently replacing it with an ellipsis.
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            if isModified(band) {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
    }
    #else
    private func face(of band: HSLBandID, isSelected: Bool, shrinksName: Bool) -> some View {
        VStack(spacing: 3) {
            Circle()
                .fill(band.displayColor)
                .frame(width: 16, height: 16)
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.primary : .clear, lineWidth: 1.5))
                .overlay(alignment: .topTrailing) {
                    if isModified(band) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6).accessibilityHidden(true)
                    }
                }
            Text(L10n.t(band.labelKey))
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: !shrinksName, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 40)
        .contentShape(Rectangle())
    }
    #endif
}

extension HSLBandID {
    /// Approximate hue swatch for the grid -- purely a visual aid, never
    /// used as the sole way to communicate selection (spec §5.2:
    /// "distinguishable without color alone").
    var displayColor: Color {
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .aqua: return .cyan
        case .blue: return .blue
        case .purple: return .purple
        case .magenta: return Color(red: 0.85, green: 0.15, blue: 0.65)
        }
    }
}
