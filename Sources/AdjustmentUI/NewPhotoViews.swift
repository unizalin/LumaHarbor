import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

/// Says how many photos were added since the user last looked.
public struct NewPhotosBanner: View {
    private let count: Int
    @Binding private var showsOnlyNew: Bool
    private let dismiss: () -> Void

    public init(count: Int, showsOnlyNew: Binding<Bool>, dismiss: @escaping () -> Void) {
        self.count = count
        _showsOnlyNew = showsOnlyNew
        self.dismiss = dismiss
    }

    public static func title(_ count: Int) -> String {
        count == 1 ? L10n.t("1 new photo") : String(format: L10n.t("%d new photos"), count)
    }

    public var body: some View {
        HStack(spacing: 12) {
            Text(Self.title(count))
                .font(.callout.weight(.medium))
            Spacer(minLength: 8)
            Button(L10n.t(showsOnlyNew ? "Show All" : "Show Only New")) { showsOnlyNew.toggle() }
                .minimumHitArea()
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .accessibilityLabel(Text(L10n.t("Clear the marks of new photos")))
            }
            .buttonStyle(.borderless)
            .minimumHitArea()
            .help(L10n.t("Clear the marks of new photos"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.15))
        .background(.bar)
    }
}

/// Marks a photo in the grid as new.
public struct NewPhotoMark: View {
    public init() {}

    public var body: some View {
        Text(L10n.t("New photo mark"))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.blue, in: Capsule())
    }
}

/// The number of new photos next to the name of a folder.
public struct NewPhotoCount: View {
    private let count: Int

    public init(_ count: Int) { self.count = count }

    public var body: some View {
        if count > 0 {
            Text(verbatim: "+\(count)")
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.blue, in: Capsule())
                .accessibilityLabel(Text(NewPhotosBanner.title(count)))
        }
    }
}

public struct LibraryUpdateLabel: View {
    private let status: LibraryUpdater.Status?

    public init(_ status: LibraryUpdater.Status?) { self.status = status }

    public var body: some View {
        if let status {
            HStack(spacing: 6) {
                if status == .updating { ProgressView().controlSize(.small) }
                Text(title(status))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func title(_ status: LibraryUpdater.Status) -> String {
        switch status {
        case .updating: return L10n.t("Updating…")
        case .updated: return L10n.t("Just updated")
        case .upToDate: return L10n.t("Up to date")
        }
    }
}

private extension View {
    @ViewBuilder func minimumHitArea() -> some View {
        #if os(iOS)
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #else
        self
        #endif
    }
}
