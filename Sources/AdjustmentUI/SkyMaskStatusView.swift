import Localization
import RawProcessingCore
import SwiftUI

/// The text the local panel shows for a selected sky mask (D-018 item 4).
public enum SkyMaskStatusPresentation {
    case checking
    case detected
    case empty(reason: String)
    case failed
    case invertedWholePhoto

    public init(_ availability: SkyMaskAvailability?, isInverted: Bool = false) {
        switch availability {
        case nil: self = .checking
        case .detected: self = .detected
        case .detectionFailed: self = .failed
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
        case .failed: return L10n.t("Sky detection failed. Try again.")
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

/// Presents the editor’s current sky detection state on Mac and iPad.
struct SkyMaskStatusView: View {
    let url: URL?
    let isInverted: Bool
    var availability: SkyMaskAvailability? = nil
    var onRetry: (() -> Void)?
    var retryEnabled = true

    var body: some View {
        if url != nil {
            let presentation = SkyMaskStatusPresentation(availability, isInverted: isInverted)
            VStack(alignment: .leading, spacing: 4) {
                Label(presentation.title, systemImage: symbol(for: presentation))
                    .fontWeight(presentation.isEmptyMask ? .semibold : .regular)
                if presentation.isEmptyMask {
                    Text(SkyMaskStatusPresentation.brushHint)
                }
                if case .failed = presentation, let onRetry {
                    Button(L10n.t("Try again"), action: onRetry)
                        .disabled(!retryEnabled)
                        .frame(minHeight: 44)
                }
            }
            .font(.caption)
            .foregroundStyle(presentation.isEmptyMask ? .primary : .secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(presentation.accessibilityText))
        } else {
            EmptyView()
        }
    }

    private func symbol(for presentation: SkyMaskStatusPresentation) -> String {
        switch presentation {
        case .checking: return "hourglass"
        case .detected: return "cloud.sun"
        case .empty, .failed, .invertedWholePhoto: return "exclamationmark.triangle"
        }
    }

}
