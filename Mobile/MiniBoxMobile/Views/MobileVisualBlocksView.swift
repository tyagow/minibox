import MiniBoxSharedCore
import SwiftUI

// Native Obsidian renderers for every `VisualBlockKind` (plan §1 table). Rules kept from the Mac canvas:
// - Every mark opens its exact source span (tap, not hover).
// - A nil quantity is a labeled "desconhecido" slot with no bar; an observed zero keeps its numeral.
// - Contradictions, unknowns and partial-list warnings are shown whatever the lens.
// - Narrow widths reflow every GridLayout into one ordered column.

extension EpistemicTag {
    var label: String {
        switch self {
        case .observed: "Observado"
        case .derived: "Derivado"
        case .inferred: "Inferido"
        }
    }

    var role: MobileObsidian.ActionRole {
        switch self {
        case .observed: .positive
        case .derived: .secondary
        case .inferred: .warning
        }
    }
}

extension SpanRef {
    var lineLabel: String { startLine == endLine ? "linha \(startLine)" : "linhas \(startLine)–\(endLine)" }
}

/// Renders one verified scene. `onProof` opens the Z2 sheet on the given spans.
struct MobileVisualSceneView: View {
    let spec: VisualSceneSpec
    let onProof: ([SpanRef]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            MobileSceneWarnings(spec: spec, onProof: onProof)
            // Single ordered column on the phone: all warnings + up to three verified blocks.
            ForEach(Array(spec.blocks.prefix(3).enumerated()), id: \.offset) { _, block in
                MobileVisualBlockView(block: block, onProof: onProof)
            }
            if spec.collapsedAgreementCount > 0 {
                Text("\(spec.collapsedAgreementCount) em acordo, recolhidos")
                    .font(.footnote)
                    .foregroundStyle(MobileObsidian.muted)
            }
        }
    }
}

/// Reserved warning lines: contradictions and partial lists are never hidden by a lens.
struct MobileSceneWarnings: View {
    let spec: VisualSceneSpec
    let onProof: ([SpanRef]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xs) {
            ForEach(Array(spec.contradictions.enumerated()), id: \.offset) { _, contradiction in
                Button { onProof([contradiction.span]) } label: {
                    Label {
                        Text("Informado \(contradiction.claimed) · calculado \(contradiction.computed)  \(Text(contradiction.expression).foregroundStyle(MobileObsidian.muted))")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MobileObsidian.amber)
                    .frame(maxWidth: .infinity, minHeight: MobileObsidian.minTouch, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre a linha e o cálculo")
            }
            ForEach(Array(spec.partialWarnings.enumerated()), id: \.offset) { _, warning in
                Button { onProof([warning.span]) } label: {
                    Label("\(warning.label): \(warning.statedTotal) declarados / \(warning.listedCount) listados · +\(warning.unknownCount) não listados",
                          systemImage: "list.bullet.indent")
                        .font(.subheadline)
                        .foregroundStyle(MobileObsidian.amber)
                        .frame(maxWidth: .infinity, minHeight: MobileObsidian.minTouch, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            if let cue = spec.whisperCue, !cue.isEmpty {
                Text(cue)
                    .font(.footnote)
                    .foregroundStyle(MobileObsidian.muted)
            }
        }
    }
}

struct MobileVisualBlockView: View {
    let block: VisualBlock
    let onProof: ([SpanRef]) -> Void

    var body: some View {
        Group {
            switch block.kind {
            case .deltaStrip(let spec): MobileDeltaStripView(spec: spec, onProof: onProof)
            case .exceptionMatrix(let spec): MobileExceptionMatrixView(spec: spec, onProof: onProof)
            case .magnitudeBars(let spec): MobileMagnitudeBarsView(spec: spec, onProof: onProof)
            case .quadrant2D(let spec): MobileQuadrantView(spec: spec, onProof: onProof)
            case .stageSpine(let spec): MobileStageSpineView(spec: spec, onProof: onProof)
            case .flowGraph(let spec): MobileFlowEdgesView(spec: spec, onProof: onProof)
            case .evidenceClaims(let spec): MobileSentencePlayheadView(spec: spec, onProof: onProof)
            }
        }
        .padding(MobileObsidian.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mobileInsetSurface()
    }
}

// MARK: - Delta strip

struct MobileDeltaStripView: View {
    let spec: DeltaStripSpec
    let onProof: ([SpanRef]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            ForEach(Array(spec.tiles.enumerated()), id: \.offset) { _, tile in
                Button { onProof([tile.baseline.span, tile.now.span]) } label: {
                    VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xxs) {
                        Text(tile.now.label)
                            .font(.subheadline)
                            .foregroundStyle(MobileObsidian.muted)
                        HStack(alignment: .firstTextBaseline, spacing: MobileObsidian.Spacing.sm) {
                            Text(tile.baseline.token)
                                .foregroundStyle(MobileObsidian.muted)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(MobileObsidian.muted)
                                .accessibilityLabel("para")
                            Text(tile.now.token)
                                .foregroundStyle(MobileObsidian.ink)
                        }
                        .font(.title3.weight(.semibold).monospacedDigit())
                        HStack(spacing: MobileObsidian.Spacing.xs) {
                            Text(Self.signed(tile.delta, unit: tile.now.unit))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(tile.delta == 0 ? MobileObsidian.muted : MobileObsidian.amber)
                            MobilePill(tile.deltaTag.label, role: tile.deltaTag.role)
                            MobilePill(tile.tag.label, role: tile.tag.role)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: MobileObsidian.minTouch, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Abre as duas linhas de origem")
            }
        }
    }

    static func signed(_ value: Double, unit: String) -> String {
        let magnitude = abs(value)
        let number = magnitude.rounded() == magnitude ? String(format: "%.0f", magnitude) : String(format: "%.1f", magnitude)
        let sign = value > 0 ? "+" : value < 0 ? "−" : "±"
        return "\(sign)\(number)\(unit.isEmpty ? "" : " \(unit)")"
    }
}

// MARK: - Exception matrix

struct MobileExceptionMatrixView: View {
    let spec: ExceptionMatrixSpec
    let onProof: ([SpanRef]) -> Void
    @State private var index = 0
    @State private var showAgreement = false

    var body: some View {
        let exceptions = spec.exceptions
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            if exceptions.isEmpty {
                Text("Nenhuma exceção nos \(spec.rows.count) registros.")
                    .foregroundStyle(MobileObsidian.emerald)
            } else {
                let row = exceptions[min(index, exceptions.count - 1)]
                HStack {
                    Text("Exceção \(min(index, exceptions.count - 1) + 1) de \(exceptions.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MobileObsidian.muted)
                    Spacer()
                    stepper(count: exceptions.count)
                }
                Button { onProof([row.span]) } label: {
                    HStack {
                        Text(row.label).foregroundStyle(MobileObsidian.ink)
                        Spacer()
                        Text(row.status).foregroundStyle(MobileObsidian.coral)
                    }
                    .font(.body.weight(.semibold))
                    .frame(minHeight: MobileObsidian.minTouch)
                }
                .buttonStyle(.plain)
            }
            if spec.unknownCount > 0 {
                Text("+\(spec.unknownCount) não listados")
                    .font(.subheadline)
                    .foregroundStyle(MobileObsidian.amber)
            }
            if spec.collapsedAgreementCount > 0 {
                DisclosureGroup(isExpanded: $showAgreement) {
                    ForEach(Array(spec.rows.filter { !$0.isException }.enumerated()), id: \.offset) { _, row in
                        Button { onProof([row.span]) } label: {
                            HStack {
                                Text(row.label)
                                Spacer()
                                Text(row.status).foregroundStyle(MobileObsidian.muted)
                            }
                            .font(.subheadline)
                            .foregroundStyle(MobileObsidian.ink)
                            .frame(minHeight: MobileObsidian.minTouch)
                        }
                        .buttonStyle(.plain)
                    }
                } label: {
                    Text("\(spec.collapsedAgreementCount) em acordo")
                        .font(.subheadline)
                        .foregroundStyle(MobileObsidian.muted)
                }
                .tint(MobileObsidian.muted)
            }
        }
        .accessibilityAdjustableAction { direction in
            let count = max(spec.exceptions.count, 1)
            switch direction {
            case .increment: index = min(index + 1, count - 1)
            case .decrement: index = max(index - 1, 0)
            @unknown default: break
            }
        }
    }

    private func stepper(count: Int) -> some View {
        HStack(spacing: 0) {
            Button { index = max(index - 1, 0) } label: {
                Image(systemName: "chevron.left").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
            }
            .disabled(index == 0)
            .accessibilityLabel("Exceção anterior")
            Button { index = min(index + 1, count - 1) } label: {
                Image(systemName: "chevron.right").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
            }
            .disabled(index >= count - 1)
            .accessibilityLabel("Próxima exceção")
        }
        .foregroundStyle(MobileObsidian.ink)
    }
}

// MARK: - Magnitude bars

struct MobileMagnitudeBarsView: View {
    let spec: MagnitudeBarsSpec
    let onProof: ([SpanRef]) -> Void

    var body: some View {
        // One common aligned scale across every known bar.
        let maxValue = spec.bars.compactMap { $0.quantity.map { abs($0.value) } }.max() ?? 0
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            ForEach(Array(spec.bars.enumerated()), id: \.offset) { _, bar in
                Button { onProof([bar.span]) } label: {
                    VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xxs) {
                        HStack {
                            Text(bar.label).foregroundStyle(MobileObsidian.ink)
                            Spacer()
                            Text(bar.quantity?.token ?? "desconhecido")
                                .monospacedDigit()
                                .foregroundStyle(bar.isUnknown ? MobileObsidian.amber : MobileObsidian.ink)
                        }
                        .font(.subheadline)
                        GeometryReader { proxy in
                            if let quantity = bar.quantity {
                                let fraction = maxValue > 0 ? abs(quantity.value) / maxValue : 0
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(MobileObsidian.emerald)
                                    .frame(width: max(fraction > 0 ? 2 : 0, proxy.size.width * fraction))
                            } else {
                                MobileHatchedSlot()
                                    .frame(width: proxy.size.width)
                            }
                        }
                        .frame(height: 10)
                    }
                    .frame(minHeight: MobileObsidian.minTouch)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(bar.label): \(bar.quantity?.token ?? "desconhecido")")
            }
        }
    }
}

/// Diagonal hatching for a "desconhecido" slot: a labeled absence, never a zero-length bar.
struct MobileHatchedSlot: View {
    var body: some View {
        Canvas { context, size in
            let path = Path { path in
                var x: CGFloat = -size.height
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += 6
                }
            }
            context.stroke(path, with: .color(MobileObsidian.amber.opacity(0.55)), lineWidth: 1)
        }
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(MobileObsidian.amber.opacity(0.6), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

// MARK: - Quadrant 2D

struct MobileQuadrantView: View {
    let spec: Quadrant2DSpec
    let onProof: ([SpanRef]) -> Void
    @State private var selected: Int?
    @State private var showList = false

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            GeometryReader { proxy in
                let xs = spec.points.map(\.x.value)
                let ys = spec.points.map(\.y.value)
                let xRange = (xs.min() ?? 0)...(max(xs.max() ?? 1, (xs.min() ?? 0) + 1e-9))
                let yRange = (ys.min() ?? 0)...(max(ys.max() ?? 1, (ys.min() ?? 0) + 1e-9))
                ZStack(alignment: .topLeading) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: proxy.size.height))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height))
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: 0, y: proxy.size.height))
                    }
                    .stroke(MobileObsidian.divider, lineWidth: 1)
                    ForEach(Array(spec.points.enumerated()), id: \.offset) { index, point in
                        let x = Self.position(point.x.value, in: xRange) * proxy.size.width
                        let y = (1 - Self.position(point.y.value, in: yRange)) * proxy.size.height
                        Button {
                            selected = index
                            onProof([point.x.span, point.y.span])
                        } label: {
                            Circle()
                                .fill(point.isPareto ? MobileObsidian.emerald : MobileObsidian.muted)
                                .frame(width: selected == index ? 16 : 11, height: selected == index ? 16 : 11)
                                .frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .position(x: x, y: y)
                        .accessibilityLabel("\(point.x.label): \(spec.xAxis) \(point.x.token), \(spec.yAxis) \(point.y.token)")
                    }
                }
            }
            .frame(height: 200)
            .padding(.leading, MobileObsidian.Spacing.xs)
            HStack {
                Text("↑ \(spec.yAxis)")
                Spacer()
                Text("\(spec.xAxis) →")
            }
            .font(.caption)
            .foregroundStyle(MobileObsidian.muted)
            if let selected, spec.points.indices.contains(selected) {
                let point = spec.points[selected]
                Text("\(point.x.label): \(point.x.token) · \(point.y.token)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MobileObsidian.ink)
            }
            // Overlapping points stay reachable as a list.
            DisclosureGroup("Lista de pontos", isExpanded: $showList) {
                ForEach(Array(spec.points.enumerated()), id: \.offset) { index, point in
                    Button {
                        selected = index
                        onProof([point.x.span, point.y.span])
                    } label: {
                        HStack {
                            Text(point.x.label)
                            Spacer()
                            Text("\(point.x.token) · \(point.y.token)").monospacedDigit()
                        }
                        .font(.subheadline)
                        .foregroundStyle(MobileObsidian.ink)
                        .frame(minHeight: MobileObsidian.minTouch)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.subheadline)
            .tint(MobileObsidian.muted)
        }
    }

    static func position(_ value: Double, in range: ClosedRange<Double>) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0.5 }
        return CGFloat(0.08 + 0.84 * (value - range.lowerBound) / span)
    }
}

// MARK: - Stage spine

struct MobileStageSpineView: View {
    let spec: StageSpineSpec
    let onProof: ([SpanRef]) -> Void

    var body: some View {
        let saturated = spec.saturatedStage?.name
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(spec.stages.enumerated()), id: \.offset) { index, stage in
                Button { onProof([stage.span]) } label: {
                    HStack(alignment: .center, spacing: MobileObsidian.Spacing.sm) {
                        VStack(spacing: 0) {
                            Rectangle().fill(index == 0 ? .clear : MobileObsidian.divider).frame(width: 2)
                            Circle()
                                .fill(stage.name == saturated ? MobileObsidian.amber : MobileObsidian.emerald)
                                .frame(width: 12, height: 12)
                            Rectangle().fill(index == spec.stages.count - 1 ? .clear : MobileObsidian.divider).frame(width: 2)
                        }
                        .frame(width: 14)
                        Text(stage.name)
                            .foregroundStyle(MobileObsidian.ink)
                        Spacer()
                        Text(stage.load?.token ?? "desconhecido")
                            .monospacedDigit()
                            .foregroundStyle(stage.load == nil ? MobileObsidian.amber
                                             : stage.name == saturated ? MobileObsidian.amber : MobileObsidian.muted)
                    }
                    .font(.subheadline)
                    .frame(minHeight: MobileObsidian.minTouch)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Etapa \(index + 1), \(stage.name): \(stage.load?.token ?? "carga desconhecida")"
                                    + (stage.name == saturated ? ", gargalo" : ""))
            }
        }
    }
}

// MARK: - Flow edges

/// Literal verified edge rows on mobile (no desktop diagram view).
struct MobileFlowEdgesView: View {
    let spec: FlowGraphSpec
    let onProof: ([SpanRef]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xs) {
            ForEach(Array(spec.edges.enumerated()), id: \.offset) { _, edge in
                Button { onProof([edge.span]) } label: {
                    HStack(spacing: MobileObsidian.Spacing.xs) {
                        Text(edge.from).foregroundStyle(MobileObsidian.ink)
                        Text("— \(edge.verb) →").foregroundStyle(MobileObsidian.emerald)
                        Text(edge.to).foregroundStyle(MobileObsidian.ink)
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: MobileObsidian.minTouch, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Sentence playhead

/// One verbatim claim at thumb height with its position; previous/next and VoiceOver adjustable.
struct MobileSentencePlayheadView: View {
    let spec: EvidenceClaimsSpec
    let onProof: ([SpanRef]) -> Void
    @State private var index = 0

    var body: some View {
        let count = spec.claims.count
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            if count > 0 {
                let claim = spec.claims[min(index, count - 1)]
                Button { onProof([claim.span]) } label: {
                    Text("“\(claim.quote)”")
                        .font(.body)
                        .foregroundStyle(claim.isUnsupported ? MobileObsidian.amber : MobileObsidian.ink)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                HStack {
                    Text("\(min(index, count - 1) + 1)/\(count) · \(claim.span.lineLabel)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MobileObsidian.muted)
                    if claim.isUnsupported { MobilePill("Sem suporte", role: .warning) }
                    Spacer()
                    Button { index = max(index - 1, 0) } label: {
                        Image(systemName: "backward.end.fill").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                    }
                    .disabled(index == 0)
                    .accessibilityLabel("Frase anterior")
                    Button { index = min(index + 1, count - 1) } label: {
                        Image(systemName: "forward.end.fill").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                    }
                    .disabled(index >= count - 1)
                    .accessibilityLabel("Próxima frase")
                }
                .foregroundStyle(MobileObsidian.ink)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = min(index + 1, max(count - 1, 0))
            case .decrement: index = max(index - 1, 0)
            @unknown default: break
            }
        }
    }
}
