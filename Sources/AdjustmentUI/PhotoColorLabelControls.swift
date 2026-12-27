import Localization
import PhotoLibraryCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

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

public extension Color {
    /// The stars of a rating. Yellow alone is hard to see on a white page.
    /// Yellow stays the color of favorites.
    static let photoRating = Color.orange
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

        func symbol(for color: PhotoColorLabel?) -> String {
            if self == .uniform(color) {
                return color == nil ? "checkmark" : "checkmark.circle.fill"
            }
            return color == nil ? "circle" : "circle.fill"
        }
    }

    #if os(iOS)
    // A native menu can discard SwiftUI foreground styles. Supply an
    // original-color image so the menu does not apply its template tint.
    static func swatchImage(for color: PhotoColorLabel, selection: Selection) -> UIImage? {
        UIImage(systemName: selection.symbol(for: color))?
            .withTintColor(UIColor(color.swatch), renderingMode: .alwaysOriginal)
    }
    #endif

    private let selection: Selection
    private let minimumTargetSize: CGFloat?
    private let showsCaption: Bool
    private let isNamedRow: Bool
    private let onSelect: (PhotoColorLabel?) -> Void

    /// - Parameter isNamedRow: The row already names the menu, so a photo
    ///   without a color shows "No Color Label", and the menu fills the row.
    public init(
        current: PhotoColorLabel?, minimumTargetSize: CGFloat? = nil, showsCaption: Bool = false, isNamedRow: Bool = false,
        onSelect: @escaping (PhotoColorLabel?) -> Void
    ) {
        self.init(
            selection: .uniform(current), minimumTargetSize: minimumTargetSize, showsCaption: showsCaption,
            isNamedRow: isNamedRow, onSelect: onSelect
        )
    }

    public init(
        selection: Selection, minimumTargetSize: CGFloat? = nil, showsCaption: Bool = false, isNamedRow: Bool = false,
        onSelect: @escaping (PhotoColorLabel?) -> Void
    ) {
        self.selection = selection
        self.minimumTargetSize = minimumTargetSize
        self.showsCaption = showsCaption
        self.isNamedRow = isNamedRow
        self.onSelect = onSelect
    }

    public var body: some View {
        Menu {
            Button { onSelect(nil) } label: {
                Label(L10n.t("No Color Label"), systemImage: selection.symbol(for: nil))
            }
            ForEach(PhotoColorLabel.allCases, id: \.self) { color in
                Button { onSelect(color) } label: {
                    #if os(iOS)
                    Label {
                        Text(color.localizedName)
                    } icon: {
                        if let icon = Self.swatchImage(for: color, selection: selection) {
                            Image(uiImage: icon).renderingMode(.original)
                        } else {
                            Image(systemName: selection.symbol(for: color))
                        }
                    }
                    #else
                    Label(color.localizedName, systemImage: selection == .uniform(color) ? "checkmark" : "circle.fill")
                    #endif
                }
            }
        } label: {
            Group {
                if showsCaption {
                    CaptionedToolbarLabel(title, systemImage: currentColor == nil ? "circle" : "circle.fill", symbolColor: currentColor?.swatch)
                } else {
                    Label {
                        Text(title)
                    } icon: {
                        if case .uniform(let color?) = selection {
                            Image(systemName: "circle.fill").foregroundStyle(color.swatch)
                        } else {
                            Image(systemName: "circle")
                        }
                    }
                }
            }
            .frame(
                minWidth: minimumTargetSize, maxWidth: isNamedRow ? .infinity : nil, minHeight: minimumTargetSize,
                alignment: isNamedRow ? .leading : .center
            )
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(L10n.t("Color Label")))
        .accessibilityValue(Text(accessibilityValue))
    }

    private var currentColor: PhotoColorLabel? {
        if case .uniform(let color) = selection { return color }
        return nil
    }

    private var title: String {
        switch selection {
        case .uniform(let color?): return color.localizedName
        case .mixed: return L10n.t("Mixed Color Labels")
        case .uniform(nil) where isNamedRow: return L10n.t("No Color Label")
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
