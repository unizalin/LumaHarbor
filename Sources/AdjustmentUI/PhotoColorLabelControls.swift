import Localization
import PhotoLibraryCore
import SwiftUI

public extension PhotoColorLabel {
    var localizedName: String { L10n.t(rawValue) }

    var swatch: Color {
        switch self {
        case .red: return .red
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        }
    }
}

public struct PhotoColorLabelMark: View {
    private let color: PhotoColorLabel

    public init(_ color: PhotoColorLabel) {
        self.color = color
    }

    var helpText: String { String(format: L10n.t("Color Label: %@"), color.localizedName) }

    public var body: some View {
        Circle()
            .fill(color.swatch)
            .overlay { Circle().strokeBorder(.white, lineWidth: 1) }
            .frame(width: 10, height: 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(color.localizedName))
            .help(helpText)
    }
}

public struct PhotoColorLabelMenu: View {
    public enum Selection: Equatable {
        case uniform(PhotoColorLabel?)
        case mixed
        case unavailable
    }

    private let selection: Selection
    private let minimumTargetSize: CGFloat?
    private let onSelect: (PhotoColorLabel?) -> Void

    public init(
        current: PhotoColorLabel?, minimumTargetSize: CGFloat? = nil, onSelect: @escaping (PhotoColorLabel?) -> Void
    ) {
        self.init(selection: .uniform(current), minimumTargetSize: minimumTargetSize, onSelect: onSelect)
    }

    public init(
        selection: Selection, minimumTargetSize: CGFloat? = nil, onSelect: @escaping (PhotoColorLabel?) -> Void
    ) {
        self.selection = selection
        self.minimumTargetSize = minimumTargetSize
        self.onSelect = onSelect
    }

    public var body: some View {
        Menu {
            Button { onSelect(nil) } label: {
                Label(L10n.t("No Color Label"), systemImage: selection == .uniform(nil) ? "checkmark" : "circle")
            }
            ForEach(PhotoColorLabel.allCases, id: \.self) { color in
                Button { onSelect(color) } label: {
                    Label(color.localizedName, systemImage: selection == .uniform(color) ? "checkmark" : "circle.fill")
                }
            }
        } label: {
            Label {
                Text(title)
            } icon: {
                if case .uniform(let color?) = selection {
                    Image(systemName: "circle.fill").foregroundStyle(color.swatch)
                } else {
                    Image(systemName: "circle")
                }
            }
            .frame(minWidth: minimumTargetSize, minHeight: minimumTargetSize)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(L10n.t("Color Label")))
        .accessibilityValue(Text(accessibilityValue))
    }

    private var title: String {
        switch selection {
        case .uniform(let color?): return color.localizedName
        case .mixed: return L10n.t("Mixed Color Labels")
        case .uniform(nil), .unavailable: return L10n.t("Color Label")
        }
    }

    private var accessibilityValue: String {
        switch selection {
        case .uniform(nil): return L10n.t("No Color Label")
        case .unavailable: return L10n.t("Color Label Unavailable")
        case .uniform, .mixed: return title
        }
    }
}

public struct PhotoColorLabelFilterPicker: View {
    @Binding private var selection: PhotoColorLabelFilter?

    public init(selection: Binding<PhotoColorLabelFilter?>) {
        self._selection = selection
    }

    public var body: some View {
        Picker(L10n.t("Color Label"), selection: $selection) {
            Text(L10n.t("Any Color Label")).tag(nil as PhotoColorLabelFilter?)
            Text(L10n.t("No Color Label")).tag(PhotoColorLabelFilter?.some(.unlabeled))
            ForEach(PhotoColorLabel.allCases, id: \.self) { color in
                Text(color.localizedName).tag(PhotoColorLabelFilter?.some(.color(color)))
            }
        }
    }
}
