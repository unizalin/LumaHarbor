import EditorCore
import Localization
import PhotoLibraryCore
import SwiftUI

/// The number on a burst in the library grid. It opens or closes the burst.
public struct PhotoBurstCountButton: View {
    private let burst: PhotoBurst
    private let isOpen: Bool
    private let toggle: () -> Void

    public init(burst: PhotoBurst, isOpen: Bool, toggle: @escaping () -> Void) {
        self.burst = burst
        self.isOpen = isOpen
        self.toggle = toggle
    }

    public static func title(isOpen: Bool) -> String {
        L10n.t(isOpen ? "Close this burst" : "Show all photos of this burst")
    }

    public var body: some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                Text(isOpen ? L10n.t("Close Group") : String(format: L10n.t("%d photos"), burst.photos.count))
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            #if os(iOS)
            .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Self.title(isOpen: isOpen))
        .accessibilityLabel(Text(Self.title(isOpen: isOpen)))
        .accessibilityValue(Text(String(format: L10n.t("%d photos"), burst.photos.count)))
    }
}

public extension PhotoBurst {
    var nameRange: String { "\(photos[0].baseFilename) – \(photos[photos.count - 1].baseFilename)" }

    var timeRange: String {
        guard let start = photos.first?.metadata.captureDate, let end = photos.last?.metadata.captureDate else { return "" }
        let style = Date.FormatStyle.dateTime.hour().minute().second()
        return start == end ? start.formatted(style) : "\(start.formatted(style)) – \(end.formatted(style))"
    }
}

/// How many cells the photos of the library take once bursts are closed.
public struct PhotoBurstSummary: View {
    @ObservedObject private var grouping: PhotoBurstGrouping
    private let photoCount: Int

    public init(grouping: PhotoBurstGrouping, photoCount: Int) {
        self.grouping = grouping
        self.photoCount = photoCount
    }

    public var body: some View {
        if !grouping.bursts.isEmpty {
            Text(String(format: L10n.t("%d photos shown as %d tiles"), photoCount, grouping.tiles.count))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// How many photos of a closed burst are picked and rejected.
public struct PhotoBurstFlagCounts: View {
    private let picked: Int
    private let rejected: Int

    public init(_ burst: PhotoBurst) {
        picked = burst.count(of: .pick)
        rejected = burst.count(of: .reject)
    }

    public var body: some View {
        if picked + rejected > 0 {
            HStack(spacing: 6) {
                if picked > 0 { count(picked, of: .pick) }
                if rejected > 0 { count(rejected, of: .reject) }
            }
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.thinMaterial, in: Capsule())
        }
    }

    private func count(_ count: Int, of flag: PhotoFlag) -> some View {
        HStack(spacing: 2) {
            PhotoFlagMark(flag)
            Text(count, format: .number)
        }
        .accessibilityElement(children: .combine)
    }
}

public struct PhotoFlagMark: View {
    private let flag: PhotoFlag

    public init(_ flag: PhotoFlag) { self.flag = flag }

    public static func title(_ flag: PhotoFlag) -> String {
        switch flag {
        case .none: return L10n.t("No Flag")
        case .pick: return L10n.t("Pick")
        case .reject: return L10n.t("Reject")
        }
    }

    public var body: some View {
        if flag != .none {
            Image(systemName: flag == .pick ? "flag.fill" : "xmark.octagon.fill")
                .foregroundStyle(flag == .pick ? .green : .red)
                .accessibilityLabel(Text(Self.title(flag)))
        }
    }
}

public extension View {
    /// Draws the thumbnail of a closed burst as a stack, and marks the photos
    /// of an open burst as belonging together.
    @ViewBuilder func photoBurstFrame(isClosed: Bool, isOpen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        if isClosed {
            overlay { shape.strokeBorder(Color.secondary.opacity(0.6)) }
                .background { shape.strokeBorder(Color.secondary.opacity(0.6)).offset(x: 5, y: -5) }
        } else if isOpen {
            overlay { shape.strokeBorder(Color.accentColor.opacity(0.7)) }
        } else {
            self
        }
    }
}
