import Localization
import RawProcessingCore
import SwiftUI

public enum HistogramDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case rgb
    case luminance

    public var id: Self { self }

    fileprivate var localizationKey: String {
        switch self {
        case .rgb: return "RGB"
        case .luminance: return "Luminance"
        }
    }
}

/// Small, reusable histogram presentation for both the Mac inspector and the
/// iPad Info domain. The data still comes from the rendered preview, while the
/// mode switch and clipping readout make the graph useful during exposure work.
///
/// Collapsing/expanding is purely local `@State` (inspector hierarchy/
/// preview spec §5.5): `histogram` itself only ever changes because the
/// caller passed a new value from a delivered preview frame, so toggling
/// `isCollapsed` can never submit a preview or recompute a histogram --
/// there is nothing in this type that could do either.
public struct HistogramPanel: View {
    let histogram: HistogramData?
    let vectorscope: VectorscopeData?
    @State private var mode: HistogramDisplayMode = .rgb
    /// Local view choice: shows the Cb/Cr vectorscope instead of the curve.
    /// Like `isCollapsed`, flipping it never submits a preview.
    @State private var showsVectorscope = false
    @State private var isCollapsed = false

    #if os(iOS)
    private static let plotHeight: CGFloat = 110
    /// The iPad panel is white in the light appearance.
    private static let luminanceColor = Color.gray
    #else
    private static let plotHeight: CGFloat = 132
    private static let luminanceColor = Color.white
    #endif

    public init(histogram: HistogramData?, vectorscope: VectorscopeData? = nil) {
        self.histogram = histogram
        self.vectorscope = vectorscope
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if isCollapsed {
                // The clipping readout stays visible in both scope modes.
                if let histogram {
                    clippingSummary(histogram)
                }
            } else if showsVectorscope {
                vectorscopeContent
            } else if let histogram {
                Canvas { context, size in
                    draw(histogram, mode: mode, in: &context, size: size)
                }
                // Keep the plot area stable in the inspector so a narrow iPad
                // column cannot collapse the Canvas or clip its final bin.
                .frame(minHeight: 96, idealHeight: Self.plotHeight, maxHeight: Self.plotHeight)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(Text(L10n.t("Histogram")))

                clippingSummary(histogram)
            } else {
                Text(L10n.t("No histogram available yet"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    @ViewBuilder
    private var vectorscopeContent: some View {
        if let vectorscope {
            VectorscopeView(vectorscope: vectorscope)
                // Square plot; capped so it never dominates the inspector.
                .frame(maxWidth: 220, maxHeight: 220)
                .padding(6)
                .frame(maxWidth: .infinity)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        } else {
            Text(L10n.t("No vectorscope available yet"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                headerButton
                Spacer(minLength: 8)
                if !showsVectorscope {
                    modePicker
                        .frame(maxWidth: 190)
                }
                scopeToggle
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    headerButton
                    Spacer(minLength: 8)
                    scopeToggle
                }
                if !showsVectorscope {
                    modePicker
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// Icon-only toggle between the histogram curve and the vectorscope, so
    /// the RGB / Luminance picker keeps its two segments on a narrow column.
    private var scopeToggle: some View {
        Button {
            showsVectorscope.toggle()
        } label: {
            Image(systemName: "circle.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(showsVectorscope ? Color.accentColor : Color.secondary)
                .frame(
                    minWidth: AdjustmentControlMetrics.actionMinimumHeight,
                    minHeight: AdjustmentControlMetrics.actionMinimumHeight
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L10n.t("Vectorscope")))
        .accessibilityAddTraits(showsVectorscope ? .isSelected : [])
        .help(L10n.t("Vectorscope"))
    }

    private var headerButton: some View {
        Button {
            isCollapsed.toggle()
        } label: {
            #if os(iOS)
            // The picker is at the trailing edge, so only a closed histogram
            // shows the arrow, next to its name.
            TouchSectionHeader(title: L10n.t("Histogram"), isExpanded: isCollapsed ? false : nil).fixedSize()
            #else
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .foregroundStyle(.secondary)
                Label(L10n.t("Histogram"), systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))
            }
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(isCollapsed ? L10n.t("Expand Histogram") : L10n.t("Collapse Histogram")))
        .help(isCollapsed ? L10n.t("Expand Histogram") : L10n.t("Collapse Histogram"))
        .frame(minHeight: 44)
    }

    private var modePicker: some View {
        Picker(L10n.t("Histogram"), selection: $mode) {
            ForEach(HistogramDisplayMode.allCases) { item in
                Text(L10n.t(item.localizationKey)).tag(item)
            }
        }
        .pickerStyle(.segmented)
        // The panel header already shows the same word.
        .labelsHidden()
        .frame(minHeight: AdjustmentControlMetrics.actionMinimumHeight)
    }

    @ViewBuilder
    private func clippingSummary(_ histogram: HistogramData) -> some View {
        let clipping = HistogramPresentationMetrics.clippingCounts(histogram)
        if clipping.shadows > 0 || clipping.highlights > 0 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    clippingLabel(shadows: clipping.shadows, highlights: clipping.highlights)
                }
                VStack(alignment: .leading, spacing: 4) {
                    clippingLabel(shadows: clipping.shadows, highlights: clipping.highlights)
                }
            }
            .font(.caption2)
        }
    }

    @ViewBuilder
    private func clippingLabel(shadows: Int, highlights: Int) -> some View {
        if shadows > 0 {
            Label("\(L10n.t("Shadows clipped")) \(shadows)", systemImage: "triangle.fill")
                .foregroundStyle(.blue)
        }
        if highlights > 0 {
            Label("\(L10n.t("Highlights clipped")) \(highlights)", systemImage: "triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    private func draw(
        _ histogram: HistogramData,
        mode: HistogramDisplayMode,
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        switch mode {
        case .rgb:
            draw(histogram.red, color: .red, in: &context, size: size)
            draw(histogram.green, color: .green, in: &context, size: size)
            draw(histogram.blue, color: .blue, in: &context, size: size)
        case .luminance:
            draw(HistogramPresentationMetrics.luminanceBins(histogram), color: Self.luminanceColor, in: &context, size: size)
        }
    }

    private func draw(
        _ bins: [Int],
        color: Color,
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        guard size.width > 0, size.height > 0 else { return }
        let heights = HistogramPresentationMetrics.displayHeights(for: bins)
        guard !heights.isEmpty else { return }

        let inset = min(CGFloat(1), min(size.width, size.height) / 2)
        let plotWidth = max(size.width - (inset * 2), 0)
        let plotHeight = max(size.height - (inset * 2), 0)
        let denominator = CGFloat(max(heights.count - 1, 1))
        var curve = Path()
        curve.move(to: CGPoint(x: inset, y: size.height - inset))
        for (index, height) in heights.enumerated() {
            let x = inset + plotWidth * CGFloat(index) / denominator
            let y = inset + plotHeight * (1 - height)
            curve.addLine(to: CGPoint(x: x, y: y))
        }
        curve.addLine(to: CGPoint(x: size.width - inset, y: size.height - inset))
        curve.closeSubpath()

        // A translucent fill preserves the familiar histogram look while the
        // contour keeps low-frequency detail visible against a dark canvas.
        context.fill(curve, with: .color(color.opacity(0.28)))

        var outline = Path()
        for (index, height) in heights.enumerated() {
            let x = inset + plotWidth * CGFloat(index) / denominator
            let y = inset + plotHeight * (1 - height)
            if index == 0 {
                outline.move(to: CGPoint(x: x, y: y))
            } else {
                outline.addLine(to: CGPoint(x: x, y: y))
            }
        }
        context.stroke(outline, with: .color(color.opacity(0.82)), lineWidth: 1)
    }
}

public enum HistogramPresentationMetrics {
    public static func luminanceBins(_ histogram: HistogramData) -> [Int] {
        let count = min(histogram.red.count, min(histogram.green.count, histogram.blue.count))
        return (0..<count).map { index in
            let red = Double(histogram.red[index])
            let green = Double(histogram.green[index])
            let blue = Double(histogram.blue[index])
            let weighted = (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
            return Int(weighted)
        }
    }

    public static func clippingCounts(_ histogram: HistogramData) -> (shadows: Int, highlights: Int) {
        guard !histogram.red.isEmpty, !histogram.green.isEmpty, !histogram.blue.isEmpty else {
            return (0, 0)
        }
        let shadows = max(histogram.red[0], max(histogram.green[0], histogram.blue[0]))
        let highlights = max(
            histogram.red[histogram.red.count - 1],
            max(histogram.green[histogram.green.count - 1], histogram.blue[histogram.blue.count - 1])
        )
        return (shadows, highlights)
    }

    /// Returns normalized bar heights suitable for a compact histogram plot.
    ///
    /// RAW previews often contain a large clipped shadow/highlight spike. A
    /// linear `count / max` mapping makes every other tonal region appear flat
    /// in that case, especially in the narrow iPad inspector. Log compression
    /// retains ordering and the peak while keeping those regions readable.
    public static func displayHeights(for bins: [Int]) -> [CGFloat] {
        guard !bins.isEmpty else { return [] }
        let sanitized = bins.map { max($0, 0) }
        guard let peak = sanitized.max(), peak > 0 else {
            return Array(repeating: 0, count: sanitized.count)
        }

        let logPeak = log1p(Double(peak))
        guard logPeak.isFinite, logPeak > 0 else {
            return Array(repeating: 0, count: sanitized.count)
        }
        return sanitized.map { count in
            let normalized = log1p(Double(count)) / logPeak
            return CGFloat(min(max(normalized, 0), 1))
        }
    }
}
