import ImageIO
import Localization
import SwiftUI

/// The approved artwork. `Resources/Brand/README.md` tells where each version belongs.
public enum BrandArtwork: String, CaseIterable, Sendable {
    case displaySymbol = "BrandDisplaySymbol"
    case displayWordmark = "BrandDisplayWordmark"
    case appSymbol = "BrandAppSymbol"
    case appWordmark = "BrandAppWordmark"

    func image(for colorScheme: ColorScheme) -> CGImage? {
        let name = "\(rawValue)-\(colorScheme == .dark ? "dark" : "light")"
        guard let url = Self.resourceBundle.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// See `L10n.resourceBundle`. Without its artwork the app still works.
    private static let resourceBundle: Bundle = {
        #if LUMAHARBOR_APP_BUNDLE
        return Bundle.main.resourceURL
            .flatMap { Bundle(url: $0.appendingPathComponent("LumaHarbor_AdjustmentUI.bundle")) } ?? .main
        #else
        return .module
        #endif
    }()
}

/// The symbol above the wordmark. It shrinks in a narrow window.
struct BrandHeader: View {
    @Environment(\.colorScheme) private var colorScheme
    let symbol: BrandArtwork
    let symbolWidth: CGFloat
    let wordmark: BrandArtwork
    let wordmarkWidth: CGFloat

    var body: some View {
        VStack(spacing: 20) {
            artwork(symbol, width: symbolWidth)
            artwork(wordmark, width: wordmarkWidth)
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Rinascura"))
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func artwork(_ artwork: BrandArtwork, width: CGFloat) -> some View {
        if let image = artwork.image(for: colorScheme) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(idealWidth: width, maxWidth: width)
                // A window that measures its content would press the picture flat.
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The library before it has its first source.
public struct BrandFirstRun<Actions: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    private let message: String
    private let actions: Actions

    public init(message: String, @ViewBuilder actions: () -> Actions) {
        self.message = message
        self.actions = actions()
    }

    public var body: some View {
        ViewThatFits(in: .vertical) {
            column
            ScrollView { column.frame(maxWidth: .infinity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark
            ? Color(red: 0.063, green: 0.078, blue: 0.110) : Color(red: 0.969, green: 0.957, blue: 0.933))
    }

    private var column: some View {
        VStack(spacing: 24) {
            BrandHeader(symbol: .appSymbol, symbolWidth: 148, wordmark: .appWordmark, wordmarkWidth: 264)
            Text(message)
                .foregroundStyle(Color.primary.opacity(0.72))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            actions
        }
        .padding(24)
    }
}

/// What the About window shows on both platforms.
public struct AboutAppContent: View {
    private let version: String?

    public init(bundle: Bundle = .main) {
        version = Self.versionText(bundle.infoDictionary ?? [:])
    }

    public var body: some View {
        VStack(spacing: 14) {
            BrandHeader(symbol: .displaySymbol, symbolWidth: 132, wordmark: .displayWordmark, wordmarkWidth: 240)
            Text(L10n.t("Bring images to light."))
                .multilineTextAlignment(.center)
            if let version {
                Text(version)
                    .panelNoteFont()
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity)
    }

    static func versionText(_ info: [String: Any]) -> String? {
        guard let version = info["CFBundleShortVersionString"] as? String else { return nil }
        let number = (info["CFBundleVersion"] as? String).map { "\(version) (\($0))" } ?? version
        return String(format: L10n.t("Version %@"), number)
    }
}
