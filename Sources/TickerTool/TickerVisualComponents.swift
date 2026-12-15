import MiniBoxCore
import SwiftUI

// MARK: - Shared Visual Style (HUD + standard windows)

/// Semantic colors for the native visual components, so charts and KPI tiles read crisply
/// over the Obsidian HUD and regular MiniBox windows alike.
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
}

private func tickerFormatNumber(_ value: Double) -> String {
    let magnitude = abs(value)
    if magnitude >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
    if magnitude >= 1_000 { return String(format: "%.1fk", value / 1_000) }
    if value.rounded() == value { return String(format: "%.0f", value) }
    return String(format: "%.1f", value)
}

// MARK: - Lower-is-better zero verdict

/// Decides when a metric reads as "nothing went wrong": a zero on a lower-is-better measure
/// (regressões, falhas, erros, alertas …). Such a zero is drawn as a checkmark, never as an empty bar.
enum TickerMetricVerdict {
    static let lowerIsBetterStems = [
        "regress", "falha", "falhou", "erro", "error", "fail", "bug", "incident", "alerta", "alert", "bloque", "block",
        "violaç", "violac", "risco", "vulnerab", "crash", "aviso", "warning", "pendênc", "pendenc", "timeout", "flaky",
        "rejeit", "reject", "quebr", "broken", "conflit", "conflict", "latência", "latencia", "latency", "retry",
    ]

    static func isLowerBetter(_ label: String) -> Bool {
        let folded = label.lowercased()
        return lowerIsBetterStems.contains { folded.contains($0) }
    }

    /// The leading number of a value like `0`, `0,0`, `0 %` or `0 falhas`. A ratio (`0/12`) is not a plain number.
    static func leadingNumber(_ value: String) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let numberPart = trimmed.prefix { $0.isNumber || $0 == "." || $0 == "," || $0 == "-" || $0 == "+" }
        guard !numberPart.isEmpty else { return nil }
        let rest = trimmed.dropFirst(numberPart.count)
        guard !rest.contains("/") else { return nil }
        return Double(numberPart.replacingOccurrences(of: ",", with: "."))
    }

    /// True for `0` on a lower-is-better label, in the label itself or in the unit after the number.
    static func isCleanZero(label: String, value: String) -> Bool {
        guard leadingNumber(value) == 0 else { return false }
        return isLowerBetter(label) || isLowerBetter(value)
    }

    static func isCleanZero(_ metric: TickerMetricCard) -> Bool {
        isCleanZero(label: metric.label, value: metric.value)
    }
}

// MARK: - Calm KPI tile

/// One KPI: sentence-case label in faint `#9AA3B2`, the number in 22 pt semibold rounded monospaced digits.
/// A clean zero on a lower-is-better metric reads as a green checkmark instead of an empty number.
struct TickerKPITile: View {
    @Environment(\.miniboxScale) private var metrics
    let metric: TickerMetricCard
    let style: TickerVisualStyle

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        let clean = TickerMetricVerdict.isCleanZero(metric)
        VStack(alignment: .leading, spacing: metrics.space(4)) {
            Text(metric.label)
                .font(metrics.font(11.5, weight: .medium))
                .foregroundStyle(style.tertiaryText)
                .lineLimit(1)
            if clean {
                HStack(spacing: metrics.space(6)) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(metrics.iconFont(17, weight: .semibold))
                    Text(metric.value)
                        .font(metrics.font(22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(MiniBoxTheme.signalGreen)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(metric.value) \(metric.label), tudo certo")
            } else {
                Text(metric.value)
                    .font(metrics.font(22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(metric.tone == .normal ? style.primaryText : metric.tone.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if let delta = metric.delta, !delta.isEmpty {
                Text(delta)
                    .font(metrics.font(11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, metrics.space(12))
        .padding(.vertical, metrics.space(10))
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }
}

// MARK: - Native SwiftUI Safe Visual Chart (Zero WebView / Zero Remote JS)

public struct TickerVisualChartView: View {
    @Environment(\.miniboxScale) private var metrics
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

    private var cornerRadius: CGFloat { MiniBoxTheme.Radius.card }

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
                            .font(metrics.font(11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(style.primaryText).lineLimit(1)
                    } else {
                        axisRow.frame(minHeight: 14)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(metrics.font(11, weight: .medium))
                        .foregroundStyle(style.tertiaryText)
                    Text("Aguardando a série de dados…")
                        .font(metrics.font(11.5))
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
                    .font(metrics.font(compact ? 11.5 : 12.5, weight: .semibold))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
                if let unit = series.unit, !unit.isEmpty {
                    Text(unit)
                        .font(metrics.font(compact ? 10 : 10.5, weight: .medium))
                        .foregroundStyle(style.tertiaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: compact ? 10 : 14) {
                if let latest = series.points.last {
                    statLabel(
                        "agora",
                        value: tickerFormatNumber(latest.value),
                        color: isAboveThreshold(latest.value) ? TickerTheme.breaking : style.primaryText
                    )
                }
                if !compact || series.threshold == nil, let peak = peakPoint {
                    statLabel(
                        "pico",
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
            Text(label)
                .font(metrics.font(11, weight: .medium))
                .foregroundStyle(style.tertiaryText)
            Text(value)
                .font(metrics.font(compact ? 11 : 12, weight: .semibold, design: .rounded))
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

            Text("limite")
                .font(metrics.font(11, weight: .medium))
                .foregroundStyle(style.tertiaryText)
            Text(tickerFormatNumber(threshold))
                .font(metrics.font(compact ? 11 : 12, weight: .semibold, design: .rounded))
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
                if pt.value == 0 && zeroIsClean {
                    Image(systemName: "checkmark")
                        .font(.system(size: min(11, max(7, barW * 0.8)), weight: .bold))  // fixed: glyph sized to the chart bar it marks
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                        .frame(width: barW, height: 12, alignment: .bottom)
                        .accessibilityLabel("\(pt.label): zero")
                } else {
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
        }
        .frame(width: w, height: h, alignment: .bottomLeading)
    }

    // MARK: Axis

    private var axisRow: some View {
        let labels = axisLabels
        return HStack(spacing: 0) {
            ForEach(Array(labels.enumerated()), id: \.offset) { idx, label in
                Text(label)
                    .font(metrics.font(9.5, weight: .medium))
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

    /// A series with a limit, or named like "regressões", is lower-is-better: its zero is good news.
    private var zeroIsClean: Bool {
        series.threshold != nil || TickerMetricVerdict.isLowerBetter(series.title) || TickerMetricVerdict.isLowerBetter(series.unit ?? "")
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
    var suppressKind: FluidLensKind? = nil

    var body: some View {
        if suppressKind != .metrics, !visual.metrics.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                ForEach(Array(visual.metrics.enumerated()), id: \.offset) { _, metric in
                    detailMetricTile(metric)
                }
            }
            .textSelection(.enabled)
        }
        if suppressKind != .chart, let series = visual.series, !series.points.isEmpty {
            TickerVisualChartView(series: series, accent: accent, height: 112, style: style)
        }
        if suppressKind != .diagram, let diagram = visual.diagramMermaid, !diagram.isEmpty {
            TickerDiagram(source: diagram, accent: accent)
        }
    }

    private func detailMetricTile(_ metric: TickerMetricCard) -> some View {
        TickerKPITile(metric: metric, style: style)
    }
}

/// The same native drawing as in Chat. Text that is not a complete diagram stays text.
struct TickerDiagram: View {
    @Environment(\.miniboxScale) private var metrics
    let source: String
    let accent: Color

    var body: some View {
        if source.utf8.count <= 8192, let diagram = MiniBoxDiagram(mermaid: source) {
            MiniBoxDiagramView(diagram, source: source, accent: accent)
        } else {
            Text(source).font(metrics.font(.mono)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(metrics.space(10)).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
        }
    }
}
