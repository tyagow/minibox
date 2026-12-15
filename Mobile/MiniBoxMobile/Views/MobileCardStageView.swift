import MiniBoxSharedCore
import SwiftUI

// Z1 · understand the change in 3 s: one identity/status line, one dominant verified change,
// one reserved warning line, the lens carousel and the decision cue.
// Z2 · verify in 15 s: the proof sheet with the literal quote first.

/// What the proof sheet should open on.
struct MobileProofFocus: Identifiable, Equatable {
    let id = UUID()
    let cardID: UUID
    let spans: [SpanRef]
    var reading = false
}

struct MobileCardOverview: View {
    let card: MobileRadarCard
    var readAll: (() -> Void)?
    @Environment(MobileRadarStore.self) private var store
    @ScaledMetric(relativeTo: .title2) private var titleSize = 24
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let reading = MobileCardReading(card: card, evidence: store.evidence[card.id])
        phoneHeader(reading)
        factRows(reading.rows)
    }

    private func phoneHeader(_ reading: MobileCardReading) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                MobileSourceLine(card: card)
                Spacer(minLength: 0)
                if let readAll {
                    Button(action: readAll) {
                        Text("Ler tudo").font(.footnote.weight(.semibold)).foregroundStyle(Veto.mint)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.fixedSize()
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            Text(reading.headline).font(.system(size: titleSize, weight: .bold)).accessibilityAddTraits(.isHeader)
            if !reading.summary.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "sparkles").font(.system(size: 16)).foregroundStyle(Veto.coral)
                    Text(reading.summary).lineLimit(type.isAccessibilitySize ? nil : 3).font(.subheadline).foregroundStyle(Veto.pearl)
                }
            }
            if let warning = reading.warning {
                Text(warning).foregroundStyle(Veto.amber).font(.subheadline.bold())
            }
            if !reading.metrics.isEmpty {
                MobileMetricStrip(facts: reading.metrics).padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func factRows(_ rows: [MobileCardReading.Fact]) -> some View {
        if !rows.isEmpty {
            VStack(spacing: 0) {
                VetoLine()
                ForEach(rows) { row in
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                         : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        HStack(spacing: 7) {
                            Image(systemName: row.symbol).font(.system(size: 15)).foregroundStyle(Veto.mist).frame(width: 18)
                            Text(row.label).font(.footnote.weight(.semibold))
                        }
                        .frame(width: type.isAccessibilitySize ? nil : 122, alignment: .leading)
                        Text(row.value).lineLimit(type.isAccessibilitySize ? nil : 3).font(.caption).foregroundStyle(Veto.pearl)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    VetoLine()
                }
            }
        }
    }
}

struct MobileCardStageView: View {
    enum Layout { case phone, pad }

    let card: MobileRadarCard
    let layout: Layout
    let onProof: (MobileProofFocus) -> Void
    /// Phone: opens the full text. Nil falls back to the proof sheet in reading mode.
    var onReadAll: (() -> Void)? = nil
    /// False when the full-screen reader already shows "Ler tudo" in its top bar.
    var readAllInHeader = true

    @Environment(MobileRadarStore.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: layout == .phone ? 8 : 17) {
            if layout == .phone {
                MobileHeadlineView(card: card, readAll: readAllInHeader ? {
                    if let onReadAll { onReadAll() } else { onProof(MobileProofFocus(cardID: card.id, spans: [], reading: true)) }
                } : nil)
                .padding(.horizontal, 7)
            } else {
                identityLine
                dominantChange
            }
            if let warning {
                Text(warning).font(.footnote.weight(.semibold)).foregroundStyle(Veto.amber)
            }
            if store.scenes[card.id] != nil {
                if layout == .phone {
                    DisclosureGroup("Explorar a prova") { lenses }.font(.subheadline)
                } else {
                    lenses
                }
            } else if let error = store.evidenceErrors[card.id] {
                Label(error, systemImage: "icloud.slash").font(.subheadline).foregroundStyle(Veto.amber)
                if layout == .pad, let summary = card.summary {
                    Text(summary).font(.body).foregroundStyle(Veto.ink)
                }
            } else if store.evidence[card.id] == nil {
                ProgressView("Lendo a prova…").tint(Veto.mist)
            }
            if let sheet = card.decisionSheet, !sheet.items.isEmpty, card.isAnswerable(at: .now) {
                if layout == .pad {
                    MobileDecisionSheetSection(card: card, sheet: sheet)
                } else {
                    Label("\(sheet.items.count) decisões · \(sheet.items.filter(\.isHighStakes).count) de alto impacto",
                          systemImage: "checklist").font(.footnote).foregroundStyle(Veto.amber)
                }
            }
            if let mock = card.visualMock {
                MobileVisualMockDeckView(card: card, mock: mock)
            }
            MobileConversationHistory(cardID: card.id, preview: layout == .phone)
            if let receipt = store.receipts[card.id] ?? card.receiptPhase {
                MobileReceiptTrack(phase: receipt)
            }
        }
        .padding(layout == .pad ? 22 : 0)
        .padding(.horizontal, layout == .phone ? 15 : 0)
        .frame(maxWidth: layout == .pad ? 900 : .infinity, alignment: .leading)
        .task(id: "\(card.id)|\(card.revision)") { await store.loadEvidence(for: card) }
    }

    @ViewBuilder private var lenses: some View {
        if let history = store.scenes[card.id] {
            MobileLensCarousel(spec: history.current.spec, active: history.current.activeLens,
                               canUndo: history.canUndo,
                               onSelect: { lens in Task { await store.selectLens(lens, for: card.id) } },
                               onUndo: { store.undoLens(for: card.id) })
            MobileVisualSceneView(spec: history.current.spec) { spans in
                onProof(MobileProofFocus(cardID: card.id, spans: spans))
            }
            if history.current.tier == .tier1SemanticReframe {
                MobilePill("Lente da sua IA · Inferido · verificada nas linhas", systemImage: "sparkles", role: .warning)
            }
        }
    }

    private var identityLine: some View {
        HStack(spacing: Veto.Spacing.xs) {
            Text(card.source)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Veto.ink)
                .lineLimit(1)
            Text("· \(MobileStatusLine.age(from: card.updatedAt, now: .now))")
                .font(.subheadline)
                .foregroundStyle(Veto.mist)
            Spacer(minLength: Veto.Spacing.xs)
            let question = card.question(at: .now)
            if question == .answerable || question == .expired || question == .noOptions {
                MobilePill(question == .answerable ? "Decisão" : question.label ?? "",
                           systemImage: question == .answerable ? "hand.raised.fill"
                                      : question == .expired ? "clock.badge.xmark" : "checklist.unchecked",
                           role: question == .answerable ? .warning : .secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var dominantChange: some View {
        let headline = store.scenes[card.id]?.current.spec.headline
        return Text(headline?.isEmpty == false ? headline! : card.title)
            .font(layout == .pad ? .title.weight(.semibold) : .title2.weight(.semibold))
            .foregroundStyle(Veto.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var warning: String? {
        let spec = store.scenes[card.id]?.current.spec
        // Expired and option-less rounds say so beside Arquivar (MobileQuestionStatus), not as a warning here.
        if let expires = card.expiresAt, card.isAnswerable(at: .now) {
            let minutes = Int(expires.timeIntervalSinceNow / 60)
            if minutes < 15 { return "Expira em \(max(minutes, 1)) min" }
        }
        if let spec, !spec.contradictions.isEmpty { return "\(spec.contradictions.count) conflito(s) entre valores" }
        if let spec, !spec.partialWarnings.isEmpty { return "Lista incompleta" }
        return nil
    }
}

// MARK: - Lens carousel

/// Lens chips from `spec.suggestedLenses` only: no phantom pages. The strip owns swipes in its band.
struct MobileLensCarousel: View {
    let spec: VisualSceneSpec
    let active: VisualLensID
    let canUndo: Bool
    let onSelect: (VisualLensID) -> Void
    let onUndo: () -> Void

    var body: some View {
        let lenses = spec.suggestedLenses
        HStack(spacing: Veto.Spacing.xs) {
            Button { step(-1, lenses) } label: {
                Image(systemName: "chevron.left").frame(width: Veto.minTouch, height: Veto.minTouch)
            }
            .disabled(lenses.firstIndex { $0.id == active } ?? 0 == 0)
            .accessibilityLabel("Lente anterior")
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Veto.Spacing.xs) {
                        ForEach(lenses, id: \.id) { lens in
                            Button { onSelect(lens.id) } label: {
                                Text(lens.label.isEmpty ? Self.name(lens.id) : lens.label)
                                    .font(.subheadline.weight(lens.id == active ? .semibold : .regular))
                                    .foregroundStyle(lens.id == active ? Veto.darkInk : Veto.ink)
                                    .padding(.horizontal, Veto.Spacing.md)
                                    .frame(minHeight: Veto.minTouch)
                                    .background(lens.id == active ? Veto.ActionRole.primaryMint.surface
                                                                  : Veto.inset, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .id(lens.id)
                            .accessibilityAddTraits(lens.id == active ? .isSelected : [])
                        }
                    }
                }
                .onChange(of: active) { _, lens in proxy.scrollTo(lens, anchor: .center) }
            }
            Button { step(1, lenses) } label: {
                Image(systemName: "chevron.right").frame(width: Veto.minTouch, height: Veto.minTouch)
            }
            .disabled((lenses.firstIndex { $0.id == active } ?? 0) >= lenses.count - 1)
            .accessibilityLabel("Próxima lente")
            if canUndo {
                Button(action: onUndo) {
                    Image(systemName: "arrow.uturn.backward").frame(width: Veto.minTouch, height: Veto.minTouch)
                }
                .accessibilityLabel("Desfazer lente")
                .keyboardShortcut("z", modifiers: .command)
            }
        }
        .foregroundStyle(Veto.ink)
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            step(direction == .increment ? 1 : -1, lenses)
        }
    }

    private func step(_ delta: Int, _ lenses: [LensOption]) {
        guard let current = lenses.firstIndex(where: { $0.id == active }) else { return }
        let next = min(max(current + delta, 0), lenses.count - 1)
        if next != current { onSelect(lenses[next].id) }
    }

    static func name(_ lens: VisualLensID) -> String {
        switch lens {
        case .auto: "Automático"
        case .compare: "Comparar"
        case .bars: "Barras"
        case .quadrant: "Duas dimensões"
        case .matrix: "Só exceções"
        case .spine: "Etapas"
        case .claims: "Frases"
        case .score: "Placar"
        case .choice: "Decisão"
        case .steps: "Passos"
        }
    }
}

// MARK: - Z2 proof sheet

/// Literal quote first, then source, time, revision, line range and epistemic badge,
/// then the full selectable dossier with the focused lines marked.
struct MobileProofSheet: View {
    let card: MobileRadarCard
    let spans: [SpanRef]
    var reading = false
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if reading {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            let evidence = store.evidence[card.id]
                            MobileSourceLine(card: card)
                            let body = evidence?.body ?? card.summary ?? card.title
                            if body != card.title {
                                MobileMarkdown(card.title).font(.title2.bold())
                            }
                            MobileMarkdown(body)
                            if evidence == nil {
                                Text("O texto completo ainda não chegou do Mac.").foregroundStyle(Veto.mist)
                            }
                            MobileConversationHistory(cardID: card.id)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                    }
                } else if let evidence = store.evidence[card.id] {
                    content(evidence)
                } else {
                    ContentUnavailableView("Prova indisponível offline",
                                           systemImage: "icloud.slash",
                                           description: Text("Ações de alto impacto ficam bloqueadas até a prova carregar."))
                }
            }
            .background(VetoStage())
            .navigationTitle(reading ? "Texto completo" : "Prova")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .tint(.white)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground { VetoStage() }
    }

    private func content(_ evidence: MobileEvidence) -> some View {
        let document = IndexedSourceDocument(text: evidence.body)
        let lines = document.messages.first?.lines ?? []
        let focused = Set(spans.flatMap { span in Array(span.startLine...max(span.startLine, span.endLine)) })
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Veto.Spacing.md) {
                    ForEach(Array(spans.enumerated()), id: \.offset) { _, span in
                        VStack(alignment: .leading, spacing: Veto.Spacing.xs) {
                            Text(document.slice(for: span).map { "“\($0)”" } ?? "Trecho não encontrado nesta revisão.")
                                .font(.body)
                                .foregroundStyle(Veto.ink)
                                .textSelection(.enabled)
                            HStack(spacing: Veto.Spacing.xs) {
                                MobilePill(EpistemicTag.observed.label, role: EpistemicTag.observed.role)
                                Text(span.lineLabel).font(.caption.monospacedDigit()).foregroundStyle(Veto.mist)
                            }
                        }
                        .padding(Veto.Spacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .vetoGlass()
                    }
                    if spans.count == 2 {
                        Label("A diferença entre os dois trechos é Derivada: calculada aqui, não escrita na fonte.",
                              systemImage: "function")
                            .font(.footnote)
                            .foregroundStyle(Veto.mist)
                    }
                    metadata(evidence)
                    Text("Dossiê completo")
                        .font(.headline)
                        .foregroundStyle(Veto.ink)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { offset, line in
                            let number = offset + 1
                            HStack(alignment: .firstTextBaseline, spacing: Veto.Spacing.sm) {
                                Text("\(number)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Veto.mist)
                                    .frame(minWidth: 32, alignment: .trailing)
                                    .accessibilityHidden(true)
                                Text(line.isEmpty ? " " : line)
                                    .font(.callout.monospaced())
                                    .foregroundStyle(Veto.ink)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 2)
                            .background(focused.contains(number) ? Veto.ActionRole.warning.surface : Color.clear)
                            .id(number)
                        }
                    }
                    .padding(Veto.Spacing.sm)
                    .vetoGlass()
                }
                .padding(Veto.Spacing.lg)
            }
            .onAppear {
                if let first = spans.first?.startLine { proxy.scrollTo(first, anchor: .center) }
            }
        }
    }

    private func metadata(_ evidence: MobileEvidence) -> some View {
        VStack(alignment: .leading, spacing: Veto.Spacing.xxs) {
            row("Fonte", evidence.sourceLabel)
            if let captured = evidence.capturedAt {
                row("Hora", captured.formatted(date: .abbreviated, time: .shortened))
            }
            row("Revisão", evidence.revision)
            row("Digest", String(evidence.digest.prefix(12)))
        }
        .font(.footnote)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Veto.mist).frame(width: 72, alignment: .leading)
            Text(value).foregroundStyle(Veto.ink).textSelection(.enabled)
        }
    }
}
