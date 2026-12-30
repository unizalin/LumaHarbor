import EditorCore
import Localization
import RawProcessingCore
import SwiftUI

/// Switches the map of the stars in the editor. It is only there for stacks of
/// the night sky.
public struct SkyMapButton: View {
    public static let symbol = "point.3.connected.trianglepath.dotted"
    @ObservedObject private var map: SkyMapState

    public init(map: SkyMapState) { self.map = map }

    public var body: some View {
        if map.status != .unavailable {
            Button { map.isOn.toggle() } label: {
                CaptionedToolbarLabel(L10n.t("Star Map"), systemImage: Self.symbol, symbolColor: map.isOn ? .accentColor : nil)
            }
            .captionedToolbarControl()
            .help(L10n.t("Show or hide star names, constellation lines and the middle of the Milky Way. They are never exported."))
            .accessibilityAddTraits(map.isOn ? .isSelected : [])
        }
    }
}

/// The map over the photo in the editor, with every tool but the crop.
///
/// The view around it follows the editor, and this one only gets what is on
/// screen at that moment. When it followed the editor on its own, the photo
/// below it was not drawn again.
public struct SkyMapLayer: View {
    @ObservedObject private var map: SkyMapState
    private let isAway: Bool
    private let sourceSize: CGSize
    private let adjustments: PhotoAdjustments
    private let viewSize: CGSize
    private let imageFrame: CGRect
    @AppStorage(SkyChartParts.namesKey) private var showsNames = true
    @AppStorage(SkyChartParts.figuresKey) private var showsFigures = true
    @AppStorage(SkyChartParts.milkyWayKey) private var showsMilkyWay = true

    /// - Parameter imageFrame: Where the photo is now, zoomed and moved.
    public init(map: SkyMapState, editor: EditorSession, viewSize: CGSize, imageFrame: CGRect) {
        self.map = map
        isAway = Self.isAway(toolMode: editor.toolMode, compareMode: editor.compareMode, isShowingOriginal: editor.isShowingOriginal)
        let size = editor.photo?.metadata.uprightPixelSize
        sourceSize = CGSize(width: size?.width ?? 0, height: size?.height ?? 0)
        adjustments = editor.previewAdjustments ?? editor.displayedAdjustments
        self.viewSize = viewSize
        self.imageFrame = imageFrame
    }

    /// While cropping, and beside or below the original, the photo is not where
    /// the map would draw.
    static func isAway(toolMode: EditorToolMode, compareMode: EditorSession.CompareMode, isShowingOriginal: Bool) -> Bool {
        toolMode == .crop || compareMode != .single || isShowingOriginal
    }

    public var body: some View {
        if map.isOn, !isAway, sourceSize.width > 0 {
            switch map.status {
            case .shown(let chart):
                SkyChartOverlay(
                    chart: chart, parts: SkyChartParts(names: showsNames, figures: showsFigures, milkyWay: showsMilkyWay).orAll,
                    sourceSize: sourceSize, geometry: adjustments.geometry, lens: adjustments.lensCorrection,
                    imageFrame: imageFrame
                )
                .frame(width: viewSize.width, height: viewSize.height)
                .clipped()
            case .looking: message(L10n.t("Looking for stars that are known…"))
            case .unknown: message(L10n.t("These stars could not be recognized, so there is no star map."))
            case .unavailable, .available: EmptyView()
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.thinMaterial, in: Capsule())
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
    }
}
