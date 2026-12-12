import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - Shared Visual Style (HUD palettes + standard windows)

/// Semantic colors for the native visual components, so charts and KPI tiles read crisply
/// over Obsidian Glass, Frosted Light, and regular MiniBox windows alike.
public struct TickerVisualStyle: Sendable {
    public var primaryText: Color
    public var secondaryText: Color
    public var tertiaryText: Color
    public var surface: Color
    public var hairline: Color
    public var gridline: Color

    public init(
        primaryText: Color,
        secondaryText: Color,
        tertiaryText: Color,
        surface: Color,
        hairline: Color,
        gridline: Color
    ) {
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.tertiaryText = tertiaryText
        self.surface = surface
        self.hairline = hairline
        self.gridline = gridline
    }

    /// Semantic system colors that follow the hosting window's appearance.
    public static var system: TickerVisualStyle {
        TickerVisualStyle(
            primaryText: .primary,
            secondaryText: .secondary,
            tertiaryText: Color.secondary.opacity(0.72),
            surface: MiniBoxTheme.subtleFill,
            hairline: MiniBoxTheme.hairline,
            gridline: MiniBoxTheme.hairline
        )
    }

    /// Fixed-contrast colors tuned for the floating HUD glass materials.
    public static func hud(isLight: Bool) -> TickerVisualStyle {
        if isLight {
            return TickerVisualStyle(
                primaryText: Color(white: 0.12),
                secondaryText: Color(white: 0.38),
                tertiaryText: Color(white: 0.52),
                surface: Color.black.opacity(0.045),
                hairline: Color.black.opacity(0.085),
                gridline: Color.black.opacity(0.07)
            )
        }
        return TickerVisualStyle(
            primaryText: Color(white: 0.94),
            secondaryText: Color(white: 0.66),
            tertiaryText: Color(white: 0.48),
            surface: Color.white.opacity(0.055),
            hairline: Color.white.opacity(0.10),
            gridline: Color.white.opacity(0.075)
        )
    }
}

extension TickerVisualPayload {
    /// True when the compact HUD preview has something to render (metrics, a chart, or tags).
    var hasCompactPreviewContent: Bool {
        !metrics.isEmpty || !(series?.points.isEmpty ?? true) || !tags.isEmpty
    }
}

private func tickerFormatNumber(_ value: Double) -> String {
    let magnitude = abs(value)
    if magnitude >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
    if magnitude >= 1_000 { return String(format: "%.1fk", value / 1_000) }
    if value.rounded() == value { return String(format: "%.0f", value) }
    return String(format: "%.1f", value)
}

// MARK: - Wrapping Flow Layout (tags / IOCs)

private struct TickerFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxWidth), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - Native SwiftUI Safe Visual Chart (Zero WebView / Zero Remote JS)

public struct TickerVisualChartView: View {
    @State private var inspection: Int?
    public let series: TickerChartSeries
    public var accent: Color
    public var height: CGFloat
    public var style: TickerVisualStyle
    public var compact: Bool

    public init(
        series: TickerChartSeries,
        accent: Color = TickerTheme.accent,
        height: CGFloat = 126,
        style: TickerVisualStyle = .system,
        compact: Bool = false
    ) {
        self.series = series
        self.accent = accent
        self.height = height
        self.style = style
        self.compact = compact
    }

    private var maxValue: Double {
        let pointMax = series.points.map(\.value).max() ?? 1
        let combined = max(pointMax, series.threshold ?? 0)
        return combined > 0 ? combined * 1.12 : 1
    }

    private var peakPoint: TickerChartPoint? {
        series.points.max(by: { $0.value < $1.value })
    }

    private var latestIsAboveThreshold: Bool {
        series.points.last.map { isAboveThreshold($0.value) } ?? false
    }

    private var lineColor: Color {
        latestIsAboveThreshold ? TickerTheme.breaking : accent
    }

    private var cornerRadius: CGFloat { compact ? 10 : 12 }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: compact ? 9 : 12) {
            header

            if series.points.count >= 2 {
                VStack(spacing: 6) {
                    plotArea
                        .frame(height: height)
                    if let inspection, series.points.indices.contains(inspection) {
                        let point = series.points[inspection]
                        Text("\(point.label)  ·  \(tickerFormatNumber(point.value)) \(series.unit ?? "")")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(style.primaryText).lineLimit(1)
                    } else {
                        axisRow.frame(minHeight: 14)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(style.tertiaryText)
                    Text("Waiting for time-series data…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(style.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: compact ? 40 : 56)
            }
        }
        .padding(.horizontal, compact ? 12 : 14)
        .padding(.vertical, compact ? 10 : 13)
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(series.title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
                if let unit = series.unit, !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: compact ? 10 : 10.5, weight: .medium))
                        .foregroundStyle(style.tertiaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: compact ? 10 : 14) {
                if let latest = series.points.last {
                    statLabel(
                        "Now",
                        value: tickerFormatNumber(latest.value),
                        color: isAboveThreshold(latest.value) ? TickerTheme.breaking : style.primaryText
                    )
                }
                if !compact || series.threshold == nil, let peak = peakPoint {
                    statLabel(
                        "Peak",
                        value: tickerFormatNumber(peak.value),
                        color: isAboveThreshold(peak.value) ? TickerTheme.breaking : style.secondaryText
                    )
                }
                if let threshold = series.threshold {
                    thresholdLegend(threshold)
                }
            }
            .fixedSize()
        }
    }

    private func statLabel(_ label: String, value: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(style.tertiaryText)
            Text(value)
                .font(.system(size: compact ? 11 : 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }

    private func thresholdLegend(_ threshold: Double) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 12, y: 1))
            }
            .stroke(TickerTheme.breaking.opacity(0.8), style: StrokeStyle(lineWidth: 1.25, dash: [3, 2]))
            .frame(width: 12, height: 2)

            Text("LIMIT")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(style.tertiaryText)
            Text(tickerFormatNumber(threshold))
                .font(.system(size: compact ? 11 : 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.secondaryText)
        }
    }

    // MARK: Plot

    private var plotArea: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            let maxVal = maxValue

            ZStack(alignment: .topLeading) {
                // Calm dashed gridlines
                Path { path in
                    for frac in [0.25, 0.5, 0.75] {
                        let y = (h * frac).rounded() + 0.5
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: w, y: y))
                    }
                }
                .stroke(style.gridline, style: StrokeStyle(lineWidth: 0.75, dash: [2, 3]))

                // Solid baseline
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h - 0.5))
                    path.addLine(to: CGPoint(x: w, y: h - 0.5))
                }
                .stroke(style.hairline, lineWidth: 0.75)

                // Threshold line
                if let threshold = series.threshold, threshold > 0 {
                    let ty = h - CGFloat(min(threshold / maxVal, 1.0)) * h
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: ty))
                        path.addLine(to: CGPoint(x: w, y: ty))
                    }
                    .stroke(TickerTheme.breaking.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }

                if series.chartType == .bars {
                    barChart(width: w, height: h, maxVal: maxVal)
                } else {
                    sparklineChart(width: w, height: h, maxVal: maxVal)
                }

                if let inspection, series.points.indices.contains(inspection) {
                    let bars = series.chartType == .bars
                    let step = (w + (bars ? barSpacing(w) : 0)) / CGFloat(series.points.count - (bars ? 0 : 1))
                    let x = CGFloat(inspection) * step + (bars ? (step - barSpacing(w)) / 2 : 0)
                    Rectangle().fill(style.primaryText.opacity(0.6))
                        .frame(width: 1, height: h).position(x: x, y: h / 2)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard case let .active(point) = phase else { inspection = nil; return }
                let count = CGFloat(series.points.count)
                let index = series.chartType == .bars
                    ? floor((point.x + barSpacing(w) / 2) * count / (w + barSpacing(w)))
                    : (point.x * (count - 1) / w).rounded()
                inspection = min(series.points.count - 1, max(0, Int(index)))
            }
        }
    }

    private func sparklineChart(width w: CGFloat, height h: CGFloat, maxVal: Double) -> some View {
        let count = series.points.count
        let stepX = w / CGFloat(max(count - 1, 1))
        let topInset: CGFloat = 6
        let bottomInset: CGFloat = 2
        let usable = max(h - topInset - bottomInset, 1)
        let coords: [CGPoint] = series.points.enumerated().map { idx, pt in
            let norm = max(0, min(pt.value / maxVal, 1.0))
            return CGPoint(x: CGFloat(idx) * stepX, y: h - bottomInset - CGFloat(norm) * usable)
        }
        let color = lineColor

        return ZStack(alignment: .topLeading) {
            // Soft area fill
            Path { path in
                guard let first = coords.first, let last = coords.last else { return }
                path.move(to: CGPoint(x: first.x, y: h))
                for pt in coords { path.addLine(to: pt) }
                path.addLine(to: CGPoint(x: last.x, y: h))
                path.closeSubpath()
            }
            .fill(
                LinearGradient(
                    colors: [color.opacity(0.22), color.opacity(0.0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            // Crisp line
            Path { path in
                for (i, pt) in coords.enumerated() {
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: compact ? 1.5 : 1.75, lineCap: .round, lineJoin: .round))

            // Only mark points that breach the threshold (keeps the line calm)
            ForEach(Array(coords.enumerated()), id: \.offset) { idx, pt in
                if idx < coords.count - 1, isAboveThreshold(series.points[idx].value) {
                    Circle()
                        .fill(TickerTheme.breaking)
                        .frame(width: 4, height: 4)
                        .position(pt)
                }
            }

            // Latest value marker with soft halo
            if let last = coords.last {
                Circle()
                    .fill(color.opacity(0.22))
                    .frame(width: 12, height: 12)
                    .position(last)
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                    .position(last)
            }
        }
    }

    private func barSpacing(_ width: CGFloat) -> CGFloat {
        let count = max(series.points.count, 1)
        return min(width / CGFloat(count) * 0.3, count > 30 ? 2 : (count > 14 ? 3 : 5))
    }

    private func barChart(width w: CGFloat, height h: CGFloat, maxVal: Double) -> some View {
        let count = max(series.points.count, 1)
        let spacing = barSpacing(w)
        let barW = (w - spacing * CGFloat(count - 1)) / CGFloat(count)
        let radius = min(3, barW / 2)

        return HStack(alignment: .bottom, spacing: spacing) {
            ForEach(Array(series.points.enumerated()), id: \.offset) { idx, pt in
                let norm = max(0.03, min(pt.value / maxVal, 1.0))
                let isLatest = idx == count - 1
                let above = isAboveThreshold(pt.value)
                UnevenRoundedRectangle(
                    topLeadingRadius: radius,
                    bottomLeadingRadius: 1,
                    bottomTrailingRadius: 1,
                    topTrailingRadius: radius,
                    style: .continuous
                )
                .fill(
                    above
                        ? TickerTheme.breaking.opacity(isLatest ? 1 : 0.75)
                        : accent.opacity(isLatest ? 1 : 0.5)
                )
                .frame(width: barW, height: max(3, CGFloat(norm) * (h - 4)))
            }
        }
        .frame(width: w, height: h, alignment: .bottomLeading)
    }

    // MARK: Axis

    private var axisRow: some View {
        let labels = axisLabels
        return HStack(spacing: 0) {
            ForEach(Array(labels.enumerated()), id: \.offset) { idx, label in
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(style.tertiaryText)
                    .lineLimit(1)
                if idx < labels.count - 1 {
                    Spacer(minLength: 4)
                }
            }
        }
    }

    private var axisLabels: [String] {
        let limit = compact ? 4 : 6
        guard series.points.count <= limit else {
            let first = series.points.first?.label ?? ""
            let mid = series.points[series.points.count / 2].label
            let last = series.points.last?.label ?? ""
            return [first, mid, last]
        }
        return series.points.map(\.label)
    }

    private func isAboveThreshold(_ value: Double) -> Bool {
        guard let threshold = series.threshold else { return false }
        return value >= threshold
    }
}

struct TickerVisualEvidence: View {
    let visual: TickerVisualPayload
    let style: TickerVisualStyle
    let accent: Color

    var body: some View {
        if !visual.metrics.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                ForEach(Array(visual.metrics.enumerated()), id: \.offset) { _, metric in
                    detailMetricTile(metric)
                }
            }
            .textSelection(.enabled)
        }
        if let series = visual.series, !series.points.isEmpty {
            TickerVisualChartView(series: series, accent: accent, height: 112, style: style)
        }
        if let diagram = visual.diagramMermaid, !diagram.isEmpty {
            TickerFlowDiagram(source: diagram, accent: accent)
        }
    }

    private func detailMetricTile(_ metric: TickerMetricCard) -> some View {
        let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            Text(metric.label.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.55)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(metric.value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(metric.tone.color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let delta = metric.delta, !delta.isEmpty {
                Text(delta)
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(shape.fill(MiniBoxTheme.subtleFill))
        .overlay(shape.strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75))
    }

}

/// Strictly local Mermaid subset. Reject the whole diagram if any statement cannot be drawn.
struct TickerFlowGraph {
    let direction: String
    let paths: [[String]]

    init?(_ source: String) {
        guard source.utf8.count <= 4096 else { return nil }
        let lines = source.split { $0 == ";" || $0.isNewline }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let header = lines.first?.wholeMatch(of: /(?:graph|flowchart)\s+(LR|RL|TD|TB|BT)/),
              (2...17).contains(lines.count) else { return nil }
        direction = String(header.1)
        var labels = [String: String]()
        var chains = [[String]]()
        var total = 0
        for line in lines.dropFirst() {
            let nodes = line.components(separatedBy: "-->")
            total += nodes.count
            guard nodes.count >= 2, total <= 32 else { return nil }
            var chain = [String]()
            for node in nodes {
                guard let match = node.trimmingCharacters(in: .whitespaces)
                    .wholeMatch(of: /([A-Za-z0-9_][A-Za-z0-9_-]{0,39})(?:\[([^\[\]]{1,80})\]|\(([^()]{1,80})\)|\{([^{}]{1,80})\})?/)
                else { return nil }
                let id = String(match.1)
                if let value = match.2 ?? match.3 ?? match.4 {
                    let label = String(value).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                    guard !label.isEmpty, labels[id] == nil || labels[id] == label else { return nil }
                    labels[id] = label
                }
                chain.append(id)
            }
            chains.append(chain)
        }
        paths = chains.map { $0.map { labels[$0] ?? $0 } }
    }
}

private struct TickerFlowDiagram: View {
    let source: String
    let accent: Color
    @State private var showSource = false
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        let graph = TickerFlowGraph(source)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Fluxo", systemImage: "point.3.connected.trianglepath.dotted")
                Spacer()
                if graph != nil {
                    Button(showSource ? "Ver fluxo" : "Ver fonte") { showSource.toggle() }
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(source, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }.help("Copiar Mermaid")
            }
            .font(metrics.font(.caption).weight(.semibold))
            if let graph, !showSource {
                let horizontal = ["LR", "RL"].contains(graph.direction)
                let reverse = ["RL", "BT"].contains(graph.direction)
                let layout = horizontal ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 5))
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(graph.paths.indices, id: \.self) { index in
                            let nodes = graph.paths[index]
                            layout {
                                ForEach(nodes.indices, id: \.self) { i in
                                    if i > 0 {
                                        Image(systemName: horizontal ? (reverse ? "arrow.left" : "arrow.right")
                                              : (reverse ? "arrow.up" : "arrow.down")).foregroundStyle(accent)
                                    }
                                    Text(nodes[reverse ? nodes.count - 1 - i : i])
                                        .font(metrics.font(.caption).weight(.medium))
                                        .fixedSize()
                                        .padding(8).background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                }
            } else {
                Text(source).font(metrics.font(.mono)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(10).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Compact Visual Preview (for Ambient HUD Popover)

struct TickerCompactVisualPreview: View {
    let visual: TickerVisualPayload
    let accent: Color
    var style: TickerVisualStyle

    init(visual: TickerVisualPayload, accent: Color, style: TickerVisualStyle = .system) {
        self.visual = visual
        self.accent = accent
        self.style = style
    }

    /// Convenience for HUD callers that only know whether their palette is light.
    init(visual: TickerVisualPayload, accent: Color, isLight: Bool) {
        self.init(visual: visual, accent: accent, style: .hud(isLight: isLight))
    }

    private static let maxTags = 8

    private var metrics: [TickerMetricCard] {
        Array(visual.metrics.prefix(4))
    }

    /// 1–3 metrics sit on one row; 4 become a balanced 2×2 grid.
    private var metricRows: [[TickerMetricCard]] {
        let columns = metrics.count == 4 ? 2 : max(1, min(metrics.count, 3))
        return stride(from: 0, to: metrics.count, by: columns).map {
            Array(metrics[$0..<min($0 + columns, metrics.count)])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !metrics.isEmpty {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(Array(metricRows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, metric in
                                metricTile(metric)
                            }
                        }
                    }
                }
            }

            if let series = visual.series, !series.points.isEmpty {
                TickerVisualChartView(series: series, accent: accent, height: 64, style: style, compact: true)
            }

            if !visual.tags.isEmpty {
                TickerFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(visual.tags.prefix(Self.maxTags).enumerated()), id: \.offset) { _, tag in
                        tagChip(tag)
                    }
                    if visual.tags.count > Self.maxTags {
                        tagChip("+\(visual.tags.count - Self.maxTags)")
                    }
                }
            }
        }
    }

    private func metricTile(_ metric: TickerMetricCard) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            Text(metric.label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.55)
                .foregroundStyle(style.tertiaryText)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(metric.value)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(metric.tone == .normal ? style.primaryText : metric.tone.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let delta = metric.delta, !delta.isEmpty {
                    Text(delta)
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    private func tagChip(_ tag: String) -> some View {
        Text(tag)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(style.secondaryText)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(style.surface))
            .overlay(Capsule().strokeBorder(style.hairline, lineWidth: 0.75))
    }
}

// MARK: - War Room Small Building Blocks

private struct WarRoomIconButton: View {
    let symbol: String
    let help: String
    var destructive = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(
                    isHovered
                        ? (destructive ? TickerTheme.breaking : Color.primary)
                        : Color.secondary
                )
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isHovered
                                ? (destructive ? TickerTheme.breaking.opacity(0.12) : MiniBoxTheme.subtleHover)
                                : Color.clear
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) { isHovered = hovering }
        }
    }
}

private struct WarRoomCopyChip: View {
    let text: String

    @State private var isHovered = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            ToastHUD.shared.show(
                title: "Copied",
                subtitle: text,
                symbolName: "doc.on.clipboard.fill",
                accent: MiniBoxTheme.signalGreen
            )
        } label: {
            HStack(spacing: 5) {
                Text(text)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.primary.opacity(0.88))
                    .lineLimit(1)
                if isHovered {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(isHovered ? MiniBoxTheme.subtleHover : MiniBoxTheme.subtleFill))
            .overlay(Capsule().strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Copy \(text)")
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) { isHovered = hovering }
        }
    }
}

private struct WarRoomListRow: View {
    let item: TickerItem
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        let statusColor = item.incidentStatus?.color
            ?? (item.priority == .normal ? TickerTheme.accent : item.priority.accentColor)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                    .padding(.top, 4.5)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if item.hasPendingInteraction {
                            HStack(spacing: 3) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 7.5, weight: .bold))
                                Text("ACTION")
                                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                                    .tracking(0.4)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(MiniBoxTheme.vermilion))
                        } else if item.interaction?.effectiveStatus == .responded {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 8, weight: .semibold))
                                Text("OK")
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            }
                            .foregroundStyle(MiniBoxTheme.signalGreen)
                        } else if let status = item.incidentStatus {
                            Text(status.label)
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(status.color)
                        } else if let badge = item.priority.badgeLabel {
                            Text(badge)
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(item.priority.accentColor)
                        }

                        Text("#\(item.channel)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if item.visual != nil {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }

                        Text(item.shortAgeLabel)
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }

                    Text(TickerAILayerEngine.shared.cleanLayer1Title(for: item))
                        .font(.system(size: 12, weight: (isSelected || !item.isRead) ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(item.source)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(
                    isSelected
                        ? TickerTheme.accent.opacity(0.11)
                        : (isHovered ? MiniBoxTheme.subtleHover : Color.clear)
                )
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(TickerTheme.accent)
                        .frame(width: 3)
                        .padding(.vertical, 10)
                        .offset(x: 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) { isHovered = hovering }
        }
    }
}

// MARK: - Expandable War Room & Closed Stream Console

@MainActor
public struct TickerWarRoomView: View {
    @Bindable private var store: TickerStore
    @Bindable private var streamManager: TickerRemoteStreamManager
    @Bindable private var templateStore: TickerTemplateStore
    @Bindable private var urgencyStore: TickerUrgencyStore
    @Bindable private var config: TickerConfigStore

    @State private var selectedItemID: UUID?
    @State private var statusFilter: WarRoomFilter = .all
    @State private var channelFilter: String? = nil
    @State private var searchQuery = ""
    @State private var showAddStreamSheet = false
    @State private var showProtocolSpec = false
    @State private var showTemplatesPopover = false
    @State private var showUrgencyPopover = false

    private enum WarRoomFilter: String, CaseIterable, Identifiable {
        case needsAction = "Ações"
        case all = "All"
        case active = "Active"
        case blocked = "Blocked"
        case visuals = "With Visuals"

        var id: String { rawValue }
    }

    public init(
        store: TickerStore = .shared,
        streamManager: TickerRemoteStreamManager = .shared,
        templateStore: TickerTemplateStore = .shared,
        urgencyStore: TickerUrgencyStore = .shared,
        config: TickerConfigStore = .shared
    ) {
        self.store = store
        self.streamManager = streamManager
        self.templateStore = templateStore
        self.urgencyStore = urgencyStore
        self.config = config
    }

    private func matches(_ item: TickerItem, filter: WarRoomFilter) -> Bool {
        switch filter {
        case .needsAction:
            return item.hasPendingInteraction && !store.returns.isWaiting(item)
        case .all:
            return true
        case .active:
            return (item.incidentStatus?.isActiveIncident == true) || item.priority == .breaking
        case .blocked:
            return item.incidentStatus == .blocked || item.incidentStatus == .resolved
        case .visuals:
            return item.visual != nil && !(item.visual?.isEmpty ?? true)
        }
    }

    private func count(for filter: WarRoomFilter) -> Int {
        store.activeItems.filter { matches($0, filter: filter) }.count
    }

    private var warRoomItems: [TickerItem] {
        var list = store.activeItems.filter { matches($0, filter: statusFilter) }

        if let channelFilter {
            list = list.filter { $0.channel == channelFilter }
        }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmed.isEmpty {
            list = list.filter { item in
                item.text.lowercased().contains(trimmed)
                    || item.channel.lowercased().contains(trimmed)
                    || item.source.lowercased().contains(trimmed)
                    || (item.details?.lowercased().contains(trimmed) ?? false)
                    || (item.visual?.tags.contains(where: { $0.lowercased().contains(trimmed) }) ?? false)
            }
        }
        return list
    }

    private var selectedItem: TickerItem? {
        if let selectedItemID, let found = warRoomItems.first(where: { $0.id == selectedItemID }) {
            return found
        }
        return warRoomItems.first
    }

    private var activeIncidentCount: Int {
        store.activeItems.filter { $0.incidentStatus?.isActiveIncident == true }.count
    }

    private var blockedCount: Int {
        store.activeItems.filter { $0.incidentStatus == .blocked || $0.incidentStatus == .resolved }.count
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            topStatusBar
            privateStreamsSection
            warRoomWorkspace
        }
        .sheet(isPresented: $showAddStreamSheet) {
            AddRemoteStreamSheet(
                streamManager: streamManager,
                initialInvite: streamManager.pendingInvite
            ) {
                streamManager.pendingInvite = nil
                showAddStreamSheet = false
            }
        }
        .onAppear {
            if urgencyStore.consumeWarRoomNeedsActionFilter() {
                statusFilter = .needsAction
                selectedItemID = store.foregroundDecisions.first?.id
            } else if selectedItemID == nil {
                selectedItemID = warRoomItems.first?.id
            }
            if let interactionID = selectedItem?.interaction?.interactionID {
                TickerResponseBroker.shared.markViewed(interactionID: interactionID, store: store)
            }
            if streamManager.pendingInvite != nil {
                showAddStreamSheet = true
            }
        }
        .onChange(of: urgencyStore.pendingWarRoomNeedsActionFilter) { _, requested in
            if requested, urgencyStore.consumeWarRoomNeedsActionFilter() {
                withAnimation(MiniBoxTheme.hoverAnimation) {
                    statusFilter = .needsAction
                    selectedItemID = store.foregroundDecisions.first?.id
                }
            }
        }
        .onChange(of: streamManager.pendingInvite) { _, invite in
            if invite != nil {
                showAddStreamSheet = true
            }
        }
    }

    // MARK: - Top War Room Status Bar

    private var topStatusBar: some View {
        let shieldColor = activeIncidentCount > 0 ? TickerTheme.breaking : MiniBoxTheme.signalGreen
        let connected = streamManager.connectedStreamCount

        return MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 16, elevated: true) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(shieldColor.opacity(0.13))
                        Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(shieldColor)
                    }
                    .frame(width: 34, height: 34)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("AI Mission Control & War Room")
                                .font(.system(size: 15, weight: .semibold))
                            liveBadge(connected: connected)
                        }
                        Text("Decida cards interativos de agentes AI com Prism Rápido inline, gerencie templates reutilizáveis e monitore streams criptografados.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 16)

                    HStack(spacing: 8) {
                        MiniAppActionButton(
                            urgencyStore.dndEnabled ? "DND Ativo" : "Urgência & Som",
                            symbolName: urgencyStore.dndEnabled ? "bell.slash.fill" : "bell.badge",
                            variant: .secondary,
                            size: .compact
                        ) {
                            showUrgencyPopover.toggle()
                        }
                        .popover(isPresented: $showUrgencyPopover, arrowEdge: .bottom) {
                            TickerQuickUrgencyPopover(
                                config: config,
                                urgencyStore: urgencyStore,
                                onClose: { showUrgencyPopover = false }
                            )
                        }

                        MiniAppActionButton(
                            "Templates",
                            symbolName: "square.grid.2x2",
                            variant: .secondary,
                            size: .compact
                        ) {
                            showTemplatesPopover.toggle()
                        }
                        .popover(isPresented: $showTemplatesPopover, arrowEdge: .bottom) {
                            templatesManagerPopover
                        }

                        MiniAppActionButton(
                            "Run Drill",
                            symbolName: "waveform.path.ecg",
                            variant: .secondary,
                            size: .compact
                        ) {
                            streamManager.runLocalWarRoomDrill()
                            selectedItemID = store.activeItems.first?.id
                            ToastHUD.shared.show(
                                title: "War Room Drill Started",
                                subtitle: "Watch live DETECTED → BLOCKED transition + charts",
                                symbolName: "shield.lefthalf.filled",
                                accent: TickerTheme.accent
                            )
                        }

                        MiniAppActionButton(
                            "Connect Server",
                            symbolName: "lock.shield",
                            variant: .primary,
                            size: .compact
                        ) {
                            showAddStreamSheet = true
                        }
                    }
                    .fixedSize()
                }

                HStack(spacing: 10) {
                    let pendingCount = store.foregroundDecisions.count
                    statTile(
                        "Ações pendentes",
                        value: "\(pendingCount)",
                        symbol: "bolt.horizontal.circle.fill",
                        tint: pendingCount > 0 ? MiniBoxTheme.vermilion : nil
                    )
                    statTile(
                        "Active incidents",
                        value: "\(activeIncidentCount)",
                        symbol: "exclamationmark.shield",
                        tint: activeIncidentCount > 0 ? TickerTheme.breaking : nil
                    )
                    statTile(
                        "Blocked / resolved",
                        value: "\(blockedCount)",
                        symbol: "checkmark.shield",
                        tint: blockedCount > 0 ? MiniBoxTheme.signalGreen : nil
                    )
                    statTile(
                        "Live streams",
                        value: "\(connected)/\(streamManager.streams.count)",
                        symbol: "antenna.radiowaves.left.and.right",
                        tint: connected > 0 ? MiniBoxTheme.signalGreen : nil
                    )
                }
            }
        }
    }

    private func liveBadge(connected: Int) -> some View {
        let isLive = connected > 0
        let color: Color = isLive ? MiniBoxTheme.signalGreen : .secondary
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(isLive ? "\(connected) LIVE · TLS" : "LOCAL · STANDBY")
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.4)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(isLive ? MiniBoxTheme.signalGreen.opacity(0.12) : MiniBoxTheme.subtleFill))
    }

    private func statTile(_ label: String, value: String, symbol: String, tint: Color?) -> some View {
        let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint ?? Color.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint ?? Color.primary)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(MiniBoxTheme.subtleFill))
        .overlay(shape.strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75))
    }

    // MARK: - Private Streams & Per-Engineer Opt-In Channels

    private var privateStreamsSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader(
                "Closed Remote Streams",
                count: streamManager.streams.isEmpty ? nil : streamManager.streams.count
            ) {
                Button {
                    withAnimation(MiniBoxTheme.hoverAnimation) {
                        showProtocolSpec.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showProtocolSpec ? "chevron.up" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(showProtocolSpec ? "Hide Server API" : "Backend Endpoints")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(TickerTheme.accent)
                }
                .buttonStyle(.plain)
            }

            if showProtocolSpec {
                backendIntegrationCard
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if streamManager.streams.isEmpty {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 16, elevated: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            Circle().fill(MiniBoxTheme.subtleFill)
                            Image(systemName: "lock.rotation")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 30, height: 30)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("No private server connected yet")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("Use Connect Server for a private HTTPS stream or Run Drill for a preview. Read-only token storage · \(TickerSecretStorage.displayName).")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineSpacing(1.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(streamManager.streams) { stream in
                        remoteStreamCard(stream)
                    }
                }
            }
        }
    }

    private func remoteStreamCard(_ stream: TickerRemoteStream) -> some View {
        let state = streamManager.connectionState(for: stream.id)
        let received = streamManager.receivedCountByStream[stream.id] ?? 0
        let statusColor: Color = {
            switch state {
            case .connected: return MiniBoxTheme.signalGreen
            case .connecting, .reconnecting: return MiniBoxTheme.signalAmber
            case .authError, .configError: return TickerTheme.breaking
            case .disconnected: return .secondary
            }
        }()
        let channelIDs = Array(Set(stream.availableChannels.map(\.id)).union(stream.subscribedChannels)).sorted()

        return MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 14, elevated: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    ZStack {
                        Circle().fill(statusColor.opacity(0.18)).frame(width: 14, height: 14)
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(stream.name)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            Text(state.label)
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.4)
                                .foregroundStyle(statusColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(statusColor.opacity(0.13)))

                            if stream.baseURL.hasPrefix("https://") {
                                streamMetaChip("TLS", symbol: "lock.fill")
                            }
                            if streamManager.hasToken(for: stream.id) {
                                streamMetaChip(TickerSecretStorage.displayName, symbol: "key.fill")
                            }
                        }
                        HStack(spacing: 6) {
                            Text(stream.baseURL)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text("\(received) events")
                                .font(.system(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 2) {
                        WarRoomIconButton(symbol: "person.badge.plus", help: "Copy token-free team invite link") {
                            let uri = TickerRemoteStreamInvite.shareSetupURI(for: stream)
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(uri, forType: .string)
                            ToastHUD.shared.show(
                                title: "Team Invite Link Copied",
                                subtitle: "Safe to share in Slack — your personal token is excluded",
                                symbolName: "person.badge.plus",
                                accent: MiniBoxTheme.signalGreen
                            )
                        }
                        WarRoomIconButton(symbol: "arrow.clockwise", help: "Reconnect stream") {
                            streamManager.connect(streamID: stream.id)
                        }
                        WarRoomIconButton(symbol: "trash", help: "Disconnect & remove server", destructive: true) {
                            streamManager.removeStream(id: stream.id)
                        }
                    }
                }

                if let err = state.detailMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text(err)
                            .font(.system(size: 11))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(TickerTheme.breaking)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(TickerTheme.breaking.opacity(0.08))
                    )
                }

                // Per-engineer opt-in channel toggles
                if !channelIDs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CHANNELS")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(.secondary)
                        TickerFlowLayout(spacing: 6, lineSpacing: 6) {
                            ForEach(channelIDs, id: \.self) { ch in
                                let optedIn = stream.subscribeAllChannels || stream.subscribedChannels.contains(ch)
                                Button {
                                    streamManager.setChannelOptIn(streamID: stream.id, channel: ch, optedIn: !optedIn)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: optedIn ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 10))
                                        Text("#\(ch)")
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    }
                                    .foregroundStyle(optedIn ? TickerTheme.accent : Color.secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(optedIn ? TickerTheme.accent.opacity(0.12) : MiniBoxTheme.subtleFill)
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            optedIn ? TickerTheme.accent.opacity(0.28) : MiniBoxTheme.hairline,
                                            lineWidth: 0.75
                                        )
                                    )
                                    .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .help(optedIn ? "Opt out of #\(ch)" : "Opt into #\(ch)")
                            }
                        }
                    }
                }
            }
        }
    }

    private func streamMetaChip(_ title: String, symbol: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(MiniBoxTheme.subtleFill))
    }

    private var backendIntegrationCard: some View {
        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 14, elevated: false) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Drop-In Backend Endpoints · MiniBox Secure Stream Protocol v1")
                    .font(.system(size: 12, weight: .semibold))
                Text("""
                GET  <base>/channels                  → { "channels": [{ "id": "waf-attacks", "name": "WAF Attacks" }] }
                GET  <base>/events?channels=a,b       → { "events": [ { text, channel, priority, status, dedupe_key, details, visual } ] }
                GET  <base>/stream?channels=a,b       → text/event-stream (event: item | dismiss | heartbeat, supports Last-Event-ID)
                Auth: Authorization: Bearer <read-only-subscriber-token> (HTTPS required · \(TickerSecretStorage.displayName))
                """)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.88))
                .lineSpacing(2)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                        .fill(MiniBoxTheme.subtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                        .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75)
                )
                Text("Full FastAPI & Node/Express reference snippets are in docs/SECURE_STREAM_PROTOCOL.md.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Split Master-Detail War Room Workspace

    private var warRoomWorkspace: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                filterSegments
                Spacer(minLength: 12)
                searchField
            }

            HStack(alignment: .top, spacing: 14) {
                // Left Pane: Incident & Intel Feed List
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 6, elevated: true) {
                    if warRoomItems.isEmpty {
                        VStack(spacing: 10) {
                            ZStack {
                                Circle().fill(MiniBoxTheme.subtleFill)
                                Image(systemName: "checkmark.shield")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 40, height: 40)
                            Text("No matching alerts")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("Run Drill above to preview live attack telemetry & defense visuals.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, minHeight: 380)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(warRoomItems) { item in
                                    WarRoomListRow(item: item, isSelected: selectedItem?.id == item.id) {
                                        selectedItemID = item.id
                                        store.markRead(id: item.id, isRead: true)
                                        if let interactionID = item.interaction?.interactionID {
                                            TickerResponseBroker.shared.markViewed(
                                                interactionID: interactionID,
                                                store: store
                                            )
                                        }
                                    }
                                }
                            }
                            .padding(2)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(minHeight: 380, maxHeight: 520)
                    }
                }
                .frame(width: 312)

                // Right Pane: Rich Visual Incident Inspector
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 0, elevated: true) {
                    if let item = selectedItem {
                        incidentDetailPane(item)
                    } else {
                        VStack(spacing: 10) {
                            ZStack {
                                Circle().fill(MiniBoxTheme.subtleFill)
                                Image(systemName: "chart.xyaxis.line")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 40, height: 40)
                            Text("Select an alert to inspect live charts, metrics, and the defense timeline.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, minHeight: 380)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var filterSegments: some View {
        HStack(spacing: 2) {
            ForEach(WarRoomFilter.allCases) { filter in
                let active = statusFilter == filter
                let n = count(for: filter)
                let isNeedsActionBadge = (filter == .needsAction && n > 0)
                Button {
                    withAnimation(MiniBoxTheme.hoverAnimation) { statusFilter = filter }
                } label: {
                    HStack(spacing: 5) {
                        Text(filter == .needsAction ? "\(filter.rawValue) (\(n))" : filter.rawValue)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        if filter != .needsAction && n > 0 {
                            Text("\(n)")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(active ? TickerTheme.accent : Color.secondary.opacity(0.8))
                        }
                    }
                    .foregroundStyle(
                        isNeedsActionBadge && !active
                            ? MiniBoxTheme.vermilion
                            : (active ? Color.primary : Color.secondary)
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(active ? MiniBoxTheme.cardSurface : Color.clear)
                            .shadow(color: .black.opacity(active ? 0.10 : 0), radius: 1.5, y: 0.5)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(MiniBoxTheme.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75)
        )
        .fixedSize()
    }

    // MARK: - Templates Manager Popover

    private var templatesManagerPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TickerTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Card Templates")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("\(templateStore.allTemplates.count) templates disponíveis (built-in + custom)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showTemplatesPopover = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(templateStore.allTemplates) { template in
                        templatePreviewCard(template)
                    }
                }
            }
            .frame(maxHeight: 380)
        }
        .padding(14)
        .frame(width: 420)
    }

    private func templatePreviewCard(_ template: TickerCardTemplate) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 7) {
                Text(template.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)

                Text(template.id)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(TickerTheme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(TickerTheme.accent.opacity(0.12)))

                Text(template.isBuiltIn ? "Built-in" : "Custom")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(template.isBuiltIn ? .secondary : MiniBoxTheme.signalGreen)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule().fill(
                            template.isBuiltIn
                                ? MiniBoxTheme.subtleFill
                                : MiniBoxTheme.signalGreen.opacity(0.13)
                        )
                    )

                Spacer(minLength: 4)

                Button {
                    spawnTemplatePreviewItem(template)
                    showTemplatesPopover = false
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("Testar")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(TickerTheme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(TickerTheme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("Criar um card de teste usando o template '\(template.id)'")

                if !template.isBuiltIn {
                    Button {
                        templateStore.deleteCustomTemplate(id: template.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(TickerTheme.breaking)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(TickerTheme.breaking.opacity(0.11)))
                    }
                    .buttonStyle(.plain)
                    .help("Excluir template customizado")
                }
            }

            if !template.description.isEmpty {
                Text(template.description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                if !template.blocks.isEmpty {
                    let blockNames = template.blocks.map(\.blockType).joined(separator: ", ")
                    Text("Blocos: \(blockNames)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !template.actions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(template.actions) { action in
                            Text(action.label)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(action.style == .primary ? .white : .primary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill(
                                        action.style == .primary
                                            ? MiniBoxTheme.vermilion
                                            : (action.style == .destructive
                                                ? TickerTheme.breaking.opacity(0.15)
                                                : MiniBoxTheme.subtleFill)
                                    )
                                )
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(shape.fill(MiniBoxTheme.subtleFill))
        .overlay(shape.strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75))
    }

    private func spawnTemplatePreviewItem(_ template: TickerCardTemplate) {
        let interaction = TickerInteractionState(
            templateID: template.id,
            provenance: "Template Preview · \(template.name)",
            ownerPrincipalID: "local",
            expiresAt: Date().addingTimeInterval(3600),
            actions: template.actions,
            blocks: template.blocks,
            input: template.input
        )
        if let created = store.post(
            text: "Preview: \(template.name)",
            details: template.description.isEmpty ? nil : template.description,
            source: "Template Studio",
            channel: "agents",
            priority: template.defaultPriority,
            interaction: interaction
        ) {
            statusFilter = .needsAction
            selectedItemID = created.id
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Filter incidents, channels, IOCs…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 250)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(MiniBoxTheme.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75)
        )
    }

    private func sectionLabel(_ title: String, trailing: String? = nil) -> some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func incidentDetailPane(_ item: TickerItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    detailHeader(item)

                    // Interactive Dynamic Widget Card (Approval, Decision, Diff Review, Checklists, Inputs & Receipt)
                    if item.interaction != nil {
                        TickerDynamicCardView(
                            item: item,
                            style: .system,
                            compact: false,
                            store: store
                        )
                    }

                    // Inline Quick Prism AI Assistant (uses MiniBoxCore's shared runner — zero PrismTool import)
                    TickerInlinePrismPanel(item: item, style: .system)

                    if item.interaction == nil, let visual = item.visual {
                        TickerVisualEvidence(visual: visual, style: .system, accent: TickerTheme.accent)
                    }

                    // Copyable IOC / Rule / Endpoint Tags
                    if let tags = item.visual?.tags, !tags.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            sectionLabel("IOCs · Rules · Targets", trailing: "click to copy")
                            TickerFlowLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                                    WarRoomCopyChip(text: tag)
                                }
                            }
                        }
                    }

                    // Details Summary
                    if let details = item.details, !details.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            sectionLabel("Situation")
                            Text(details)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary.opacity(0.88))
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // Defense Action Timeline
                    if let timeline = item.visual?.timeline, !timeline.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            sectionLabel("Defense Timeline", trailing: "\(timeline.count) steps")
                            timelineView(timeline)
                        }
                    }

                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 0.75)

            detailActionBar(item)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
        }
        .frame(minHeight: 380, maxHeight: 520)
    }

    private func detailHeader(_ item: TickerItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let status = item.incidentStatus {
                    HStack(spacing: 4) {
                        Image(systemName: status.symbolName)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(status.label)
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(0.5)
                    }
                    .foregroundStyle(status.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(status.color.opacity(0.13)))
                }

                Text("#\(item.channel)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text("·")
                    .foregroundStyle(.tertiary)

                Text(item.source)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button {
                    openTickerItemInPiQuickChat(item)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.horizontal.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Pi")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(TickerTheme.accent)
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(TickerTheme.accent.opacity(0.13)))
                    .overlay(Capsule().strokeBorder(TickerTheme.accent.opacity(0.32), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .help("Investigar e agir neste item com o Quick Chat (⚡ Pi)")

                Text(item.updatedAt.formatted(date: .omitted, time: .standard))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }

            Text(item.text)
                .font(.system(size: 17, weight: .semibold))
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func timelineView(_ timeline: [TickerTimelineEntry]) -> some View {
        let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(timeline.enumerated()), id: \.offset) { idx, step in
                let isLast = idx == timeline.count - 1
                HStack(alignment: .top, spacing: 10) {
                    Text(step.timestamp)
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: 56, alignment: .trailing)
                        .padding(.top, 1)

                    VStack(spacing: 3) {
                        Circle()
                            .fill(step.status?.color ?? TickerTheme.accent)
                            .frame(width: 8, height: 8)
                            .padding(.top, 4)
                        if !isLast {
                            Rectangle()
                                .fill(MiniBoxTheme.hairlineStrong)
                                .frame(width: 1)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .frame(width: 10)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(step.actor)
                                .font(.system(size: 11.5, weight: .semibold))
                            if let status = step.status {
                                Text(status.label)
                                    .font(.system(size: 9, weight: .bold))
                                    .tracking(0.4)
                                    .foregroundStyle(status.color)
                            }
                        }
                        Text(step.summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.bottom, isLast ? 0 : 14)

                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(MiniBoxTheme.subtleFill))
        .overlay(shape.strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75))
    }

    private func detailActionBar(_ item: TickerItem) -> some View {
        HStack(spacing: 8) {
            MiniAppActionButton(
                "Analyze in Prism",
                symbolName: "sparkles",
                variant: .primary,
                size: .compact
            ) {
                let sent = MiniBoxHandoff.shared.sendTextForPrism(sitrepEntity(for: item))
                if !sent {
                    ToastHUD.shared.show(
                        title: "Prism Unavailable",
                        subtitle: "Enable Prism in MiniBox Settings",
                        symbolName: "exclamationmark.triangle",
                        accent: TickerTheme.urgent
                    )
                }
            }

            MiniAppActionButton(
                "Copy Sitrep",
                symbolName: "doc.on.doc",
                variant: .secondary,
                size: .compact
            ) {
                let sitrep = buildSitrepText(for: item)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(sitrep, forType: .string)
                ToastHUD.shared.show(
                    title: "Incident Sitrep Copied",
                    subtitle: "#\(item.channel)",
                    symbolName: "doc.on.clipboard.fill",
                    accent: MiniBoxTheme.signalGreen
                )
            }

            MiniAppEntityShareMenu(kind: .text, excludingAppID: "ticker") {
                sitrepEntity(for: item)
            }

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                if let url = item.url {
                    WarRoomIconButton(symbol: "arrow.up.right.square", help: "Open source link") {
                        NSWorkspace.shared.open(url)
                    }
                }
                WarRoomIconButton(
                    symbol: item.isPinned ? "pin.fill" : "pin",
                    help: item.isPinned ? "Unpin from ticker" : "Pin to ticker"
                ) {
                    store.togglePin(id: item.id)
                }
            }
        }
    }

    private func sitrepEntity(for item: TickerItem) -> MiniBoxEntity {
        MiniBoxEntity.text(
            buildSitrepText(for: item),
            title: item.text,
            urlString: item.urlString,
            sourceAppID: "ticker",
            sourceName: "War Room · #\(item.channel)"
        )
    }

    private func buildSitrepText(for item: TickerItem) -> String {
        var parts: [String] = []
        let statusTag = item.incidentStatus.map { "[\($0.label)] " } ?? ""
        parts.append("\(statusTag)\(item.text)")
        parts.append("Channel: #\(item.channel) | Source: \(item.source)")
        if let details = item.details {
            parts.append("\n\(details)")
        }
        if let metrics = item.visual?.metrics, !metrics.isEmpty {
            let line = metrics.map { "\($0.label): \($0.value)\($0.delta.map { " (\($0))" } ?? "")" }.joined(separator: " | ")
            parts.append("\nMetrics: \(line)")
        }
        if let timeline = item.visual?.timeline, !timeline.isEmpty {
            let log = timeline.map { "- [\($0.timestamp)] \($0.actor): \($0.summary)" }.joined(separator: "\n")
            parts.append("\nTimeline:\n\(log)")
        }
        if let mermaid = item.visual?.diagramMermaid {
            parts.append("\n```mermaid\n\(mermaid)\n```")
        }
        return parts.joined(separator: "\n")
    }
}

// MARK: - Connect Closed Defense Server Sheet

private struct AddRemoteStreamSheet: View {
    @Bindable var streamManager: TickerRemoteStreamManager
    var initialInvite: TickerRemoteStreamInvite? = nil
    let onDismiss: () -> Void

    @State private var name = "SOC War Room"
    @State private var baseURL = "https://"
    @State private var subscriberToken = ""
    @State private var allowInsecureLocalhost = false
    @State private var subscribeAllChannels = true
    @State private var discoveredChannels: [TickerRemoteChannelInfo] = []
    @State private var selectedChannels: Set<String> = []
    @State private var minPriority: TickerPriority = .normal
    @State private var isProbing = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    // Optional 1-click AWS Secrets Manager helper (uses local AWS CLI; nothing hardcoded)
    @State private var showAWSImport = false
    @State private var awsSecretID = ""
    @State private var awsRegion = "us-east-1"
    @State private var awsSubscriberName = NSUserName()
    @State private var isFetchingAWSToken = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TickerTheme.accent)
                Text("Connect Closed Defense Stream")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Button("Cancel") { onDismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }

            // 1-Click Quick-Connect Bar for easy team onboarding
            HStack(spacing: 8) {
                Button {
                    pasteInviteFromClipboard()
                } label: {
                    Label("Paste Invite / Link", systemImage: "doc.on.clipboard")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showAWSImport.toggle()
                    }
                } label: {
                    Label("Fetch from AWS Secret", systemImage: "key.icloud")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }

            if showAWSImport {
                VStack(alignment: .leading, spacing: 8) {
                    Text("AWS SECRETS MANAGER (USES YOUR LOCAL AWS CLI SESSION)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)

                    TextField("Secret ID (e.g. prod/active-defense/minibox-feed-subscriber-tokens)", text: $awsSecretID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))

                    HStack(spacing: 8) {
                        TextField("Region (us-east-1)", text: $awsRegion)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 120)

                        TextField("Your subscriber name (e.g. tiago)", text: $awsSubscriberName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))

                        Button(isFetchingAWSToken ? "Fetching…" : "Fetch Token") {
                            Task { await fetchTokenFromAWS() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isFetchingAWSToken || awsSecretID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(MiniBoxTheme.subtleFill)
                )
            }

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("STREAM NAME")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    TextField("e.g. Company SOC War Room", text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("SERVER BASE URL (HTTPS REQUIRED)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    TextField("https://soc.internal.company.com/minibox-feed", text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("READ-ONLY SUBSCRIBER TOKEN (STORED IN MACOS KEYCHAIN)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        SecureField("Bearer token (read-only scope)", text: $subscriberToken)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Button("Paste") {
                            if let clip = NSPasteboard.general.string(forType: .string)?
                                .trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                let clean = clip.hasPrefix("Bearer ")
                                    ? String(clip.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
                                    : clip
                                subscriberToken = clean
                            }
                        }
                        .controlSize(.small)
                    }
                }

                HStack {
                    Toggle("Allow HTTP for localhost dev (127.0.0.1 only)", isOn: $allowInsecureLocalhost)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))

                    Spacer()

                    Button(isProbing ? "Testing…" : "Test & Discover Channels") {
                        Task { await probeChannels() }
                    }
                    .disabled(isProbing || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Picker("Minimum Severity", selection: $minPriority) {
                    ForEach(TickerPriority.allCases) { p in
                        Text(p.rawValue.capitalized).tag(p)
                    }
                }
                .pickerStyle(.segmented)

                if !discoveredChannels.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Subscribe to all channels", isOn: $subscribeAllChannels)
                            .font(.system(size: 11.5, weight: .medium))

                        if !subscribeAllChannels {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(discoveredChannels) { ch in
                                        Toggle(isOn: Binding(
                                            get: { selectedChannels.contains(ch.id) },
                                            set: { on in
                                                if on { selectedChannels.insert(ch.id) } else { selectedChannels.remove(ch.id) }
                                            }
                                        )) {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text("#\(ch.id) — \(ch.name)")
                                                    .font(.system(size: 11.5, weight: .medium))
                                                if let desc = ch.description {
                                                    Text(desc)
                                                        .font(.system(size: 10))
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
                                        .toggleStyle(.checkbox)
                                    }
                                }
                            }
                            .frame(maxHeight: 110)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(MiniBoxTheme.subtleFill))
                        }
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(TickerTheme.breaking)
                }
            }

            HStack {
                Spacer()
                Button("Connect & Subscribe") {
                    connectStream()
                }
                .buttonStyle(.borderedProminent)
                .disabled(baseURL.trimmingCharacters(in: .whitespacesAndNewlines).count < 9)
            }
        }
        .padding(18)
        .frame(width: 500)
        .onAppear {
            if let initialInvite {
                applyInvite(initialInvite)
            }
        }
    }

    private func applyInvite(_ invite: TickerRemoteStreamInvite) {
        if let n = invite.name, !n.isEmpty { name = n }
        if let u = invite.baseURL, !u.isEmpty { baseURL = u }
        if let t = invite.token, !t.isEmpty { subscriberToken = t }
        if let p = invite.minPriority { minPriority = p }
        if let chs = invite.channels, !chs.isEmpty {
            subscribeAllChannels = false
            selectedChannels = Set(chs)
        }
        if invite.allowInsecureLocalhost {
            allowInsecureLocalhost = true
        }
        if let sec = invite.awsSecretID, !sec.isEmpty {
            awsSecretID = sec
            showAWSImport = true
        }
        if let reg = invite.awsRegion, !reg.isEmpty {
            awsRegion = reg
        }
        if let sub = invite.subscriberName, !sub.isEmpty {
            awsSubscriberName = sub
        }
        statusMessage = "Invite loaded — review settings and click Connect & Subscribe."
        if baseURL.count > 10 && !subscriberToken.isEmpty {
            Task { await probeChannels() }
        }
    }

    private func pasteInviteFromClipboard() {
        errorMessage = nil
        guard let clip = NSPasteboard.general.string(forType: .string),
              let invite = TickerRemoteStreamInvite.parse(clip) else {
            errorMessage = "Clipboard does not contain a MiniBox invite link, JSON snippet, HTTPS URL, or Bearer token."
            return
        }
        applyInvite(invite)
    }

    private func fetchTokenFromAWS() async {
        isFetchingAWSToken = true
        errorMessage = nil
        statusMessage = nil
        defer { isFetchingAWSToken = false }

        do {
            let tok = try await TickerRemoteStreamInvite.fetchTokenFromAWSSecretsManager(
                secretID: awsSecretID,
                region: awsRegion,
                subscriberName: awsSubscriberName.isEmpty ? nil : awsSubscriberName
            )
            subscriberToken = tok
            statusMessage = "Fetched read-only token from AWS Secrets Manager. Storage on save · \(TickerSecretStorage.displayName)."
            if baseURL.count > 10 {
                await probeChannels()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func probeChannels() async {
        isProbing = true
        errorMessage = nil
        statusMessage = nil
        defer { isProbing = false }

        do {
            let channels = try await streamManager.discoverChannels(
                baseURL: baseURL,
                token: subscriberToken,
                allowInsecureLocalhost: allowInsecureLocalhost
            )
            discoveredChannels = channels
            selectedChannels = Set(channels.map(\.id))
            statusMessage = channels.isEmpty
                ? "Authenticated cleanly (no channels listed yet — will listen to all)."
                : "Connected! Discovered \(channels.count) opt-in channels."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func connectStream() {
        errorMessage = nil
        do {
            var created = try streamManager.addStream(
                name: name,
                baseURL: baseURL,
                subscriberToken: subscriberToken,
                subscribeAllChannels: subscribeAllChannels,
                subscribedChannels: Array(selectedChannels),
                minPriority: minPriority,
                allowInsecureLocalhost: allowInsecureLocalhost
            )
            if !discoveredChannels.isEmpty {
                created.availableChannels = discoveredChannels
                try? streamManager.updateStream(created)
            }
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
