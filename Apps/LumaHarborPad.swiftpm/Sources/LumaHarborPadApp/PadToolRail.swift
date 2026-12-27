import AdjustmentUI
import Localization
import SwiftUI

/// A rail that keeps each adjustment domain reachable at larger text sizes.
struct PadToolRail: View {
    @Binding var selection: PadInspectorDomain
    let showsFirstEdit: Bool
    var axis: Axis = .vertical

    private struct RailItem: Identifiable {
        let id: PadInspectorDomain
        let symbol: String
        let labelKey: String
    }

    private static let items: [RailItem] = [
        RailItem(id: .firstEdit, symbol: FirstEditPreference.symbol, labelKey: "One-Tap Edit"),
        RailItem(id: .adjust,   symbol: "slider.horizontal.3", labelKey: "Adjustments"),
        RailItem(id: .preset,   symbol: "sparkles",            labelKey: "Presets"),
        RailItem(id: .geometry, symbol: "crop.rotate",         labelKey: "Geometry"),
        RailItem(id: .local,    symbol: "paintbrush.pointed",  labelKey: "Local Adjustments"),
        RailItem(id: .info,     symbol: "info.circle",         labelKey: "Info"),
    ]

    private var visibleItems: [RailItem] {
        Self.items.filter { $0.id != .firstEdit || showsFirstEdit }
    }

    var body: some View {
        Group {
            if axis == .vertical {
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(visibleItems) { item in railButton(item) }
                    }
                }
                .scrollIndicators(.hidden)
            } else {
                HStack(spacing: 0) {
                    ForEach(visibleItems) { item in railButton(item) }
                }
            }
        }
        .padding(axis == .vertical ? .vertical : .horizontal, 8)
        // Keep the rendered rail, including its horizontal padding, inside
        // the 88pt budget used by PadEditorLayoutPolicy.
        .frame(width: axis == .vertical ? 88 : nil)
        .background(.thickMaterial)
    }

    private func railButton(_ item: RailItem) -> some View {
        let isSelected = selection == item.id
        return Button {
            selection = item.id
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.symbol)
                    .imageScale(.small)
                Text(L10n.t(item.labelKey))
                    .font(.footnote.weight(isSelected ? .semibold : .regular))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
            }
            .frame(minWidth: 64, minHeight: 44)
            // Keep the whole stable rail cell tappable, including the
            // wrapped-label area in portrait and Split View layouts.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .background(
            isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor)
            }
        }
        .padding(axis == .vertical ? .horizontal : .vertical, 4)
        .accessibilityLabel(Text(L10n.t(item.labelKey)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The pages of the portrait panel in one row. When the names do not fit side
/// by side, the row scrolls and keeps the open page in view.
struct PadPanelToolRow: View {
    let page: PadPanelPage
    let showsFirstEdit: Bool
    let onSelect: (PadPanelPage) -> Void

    private var pages: [PadPanelPage] {
        PadPanelPage.allCases.filter { $0 != .firstEdit || showsFirstEdit }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                ForEach(pages) { cell($0).frame(maxWidth: .infinity) }
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(pages) { cell($0) }
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: page, initial: true) { _, page in
                    proxy.scrollTo(page, anchor: .center)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func cell(_ item: PadPanelPage) -> some View {
        let isSelected = item == page
        return Button {
            onSelect(item)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.symbol)
                    .font(.system(size: 17))
                    .frame(height: 20)
                Text(L10n.t(item.titleKey))
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 6)
            .frame(minWidth: 56, minHeight: 48)
            // A cell is never narrower than its name.
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity)
            .background(
                isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel(Text(L10n.t(item.titleKey)))
        .accessibilityIdentifier("ipad-inspector-entry-\(item.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
