import Localization
import RawProcessingCore
import SwiftUI

/// The text the local panel shows for a selected sky mask (D-018 item 4).
public enum SkyMaskStatusPresentation {
    case checking
    case detected
    case empty(reason: String)
    case invertedWholePhoto

    public init(_ availability: SkyMaskAvailability?, isInverted: Bool = false) {
        switch availability {
        case nil: self = .checking
        case .detected: self = .detected
        case _ where isInverted: self = .invertedWholePhoto
        case .noSkyDetected: self = .empty(reason: L10n.t("No sky was detected in this photo. The sky mask is empty."))
        case .sourceUnavailable: self = .empty(reason: L10n.t("This photo has no sky information. The sky mask is empty."))
        }
    }

    /// How to fill an empty mask by hand: add a Brush component.
    public static var brushHint: String {
        L10n.t("To select the sky by hand, choose Add, then Brush, and paint the sky.")
    }

    public var title: String {
        switch self {
        case .checking: return L10n.t("Looking for sky…")
        case .detected: return L10n.t("Sky detected.")
        case .empty(let reason): return reason
        case .invertedWholePhoto: return L10n.t("No sky was found, so the inverted sky mask covers the whole photo.")
        }
    }

    public var isEmptyMask: Bool {
        if case .empty = self { return true }
        return false
    }

    /// The whole message as VoiceOver reads it.
    public var accessibilityText: String {
        isEmptyMask ? "\(title) \(Self.brushHint)" : title
    }
}

/// Looks up the sky mask for the open photo off the main thread and shows
/// whether it is empty. Shared by the Mac and iPad local panels.
struct SkyMaskStatusView: View {
    let url: URL?
    let isInverted: Bool
    var store: SkyMaskStore = .shared
    @State private var availability: SkyMaskAvailability?
    @State private var loadedURL: URL?

    var body: some View {
        if let url {
            let presentation = SkyMaskStatusPresentation(loadedURL == url ? availability : nil, isInverted: isInverted)
            VStack(alignment: .leading, spacing: 4) {
                Label(presentation.title, systemImage: symbol(for: presentation))
                    .fontWeight(presentation.isEmptyMask ? .semibold : .regular)
                if presentation.isEmptyMask {
                    Text(SkyMaskStatusPresentation.brushHint)
                }
            }
            .font(.caption)
            .foregroundStyle(presentation.isEmptyMask ? .primary : .secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(presentation.accessibilityText))
            .task(id: url) { await load(url) }
        } else {
            EmptyView()
        }
    }

    private func symbol(for presentation: SkyMaskStatusPresentation) -> String {
        switch presentation {
        case .checking: return "hourglass"
        case .detected: return "cloud.sun"
        case .empty, .invertedWholePhoto: return "exclamationmark.triangle"
        }
    }

    private func load(_ url: URL) async {
        let store = self.store
        let result = await Task.detached(priority: .userInitiated) {
            store.availability(for: url)
        }.value
        guard !Task.isCancelled else { return }
        availability = result
        loadedURL = url
    }
}
