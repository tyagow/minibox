import AppKit
import MiniBoxCore
import SwiftUI

struct TickerDetailHeader: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let store: TickerStore
    let draft: TickerDecisionSession.Draft
    let context: TickerConnectedContext?
    let onArchive: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            if context?.sources.isEmpty == false { source }
            HStack(alignment: .top, spacing: 6) {
                if context?.sources.isEmpty != false { source.padding(.vertical, metrics.space(5)) }
                Spacer(minLength: 0)
                if let context {
                    TickerContextPicker(item: item, store: store, draft: draft, context: context)
                        .fixedSize(horizontal: context.sources.isEmpty, vertical: true)
                }
                Button(action: onArchive) {
                    ViewThatFits(in: .horizontal) {
                        Label("Arquivar", systemImage: "archivebox").fixedSize()
                        Image(systemName: "archivebox")
                    }
                    .padding(.horizontal, metrics.space(9)).padding(.vertical, metrics.space(5))
                    .background(.primary.opacity(0.08), in: Capsule())
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.15)))
                }
                .accessibilityLabel("Arquivar")
                .help("Arquivar (E)")
            }
        }
        .font(metrics.font(.caption).weight(.semibold))
    }

    private var source: some View {
        Text(item.source + "  ·  #" + item.channel).lineLimit(1).foregroundStyle(.secondary)
            .help(item.source + " · #" + item.channel)
    }
}

/// Shared HUD and docked detail. The response dock remains outside this scrollable content.
internal struct TickerGenerativeDetailView: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let style: TickerVisualStyle
    let accent: Color
    let onHeightChanged: (() -> Void)?

    let store: TickerStore
    var onActionCommitted: ((TickerCardAction, TickerUserResponse) -> Void)?
    var sideBySide = false
    @State private var observer = TickerLocalObserverEngine.shared
    @State private var voice = TickerVoiceInputController(onDeviceOnly: true)
    @Bindable var draft: TickerDecisionSession.Draft
    let context: String
    private var consent: TickerInferenceConsent {
        .init(draft: draft, store: store, expectedContext: item.hasPendingInteraction ? context : nil)
    }
    let onDeferred: () -> Void
    @State private var layerEngine = TickerAILayerEngine.shared
    private enum Layer: String, CaseIterable {
        case summary = "L1 · Resumo"
        case blocks = "L2 · Visual & Blocos"
        case raw = "Bruto"
    }
    @State private var selection: Layer?
    private var layer: Layer {
        selection ?? (item.interaction?.blocks.isEmpty == false || item.visual?.isEmpty == false ? .blocks : .summary)
    }
    @State private var expandedSectionIDs: Set<String> = []
    @State private var hostWindowBox = TickerHostWindowBox()

    private var blueprint: TickerDynamicBlueprint {
        layerEngine.blueprint(for: item)
    }

    private var decisionArchetype: TickerDecisionArchetype {
        TickerDecisionArchetype.classify(for: item)
    }

    private var effectiveAccent: Color {
        item.priority == .breaking ? TickerTheme.breaking : decisionArchetype.accentColor
    }

    private var contentHash: String {
        TickerAILayerEngine.contentHash(for: item)
    }

    private var isRefining: Bool {
        layerEngine.refiningHashes.contains(contentHash)
    }

    private var coPilotTurns: [TickerCoPilotTurn] {
        layerEngine.coPilotTurns(for: item, context: context)
    }

    private var isCoPilotBusy: Bool {
        layerEngine.isCoPilotBusy(for: item, context: context)
    }

    var body: some View {
        let bp = blueprint
        let archetype = decisionArchetype
        let activeAccent = effectiveAccent
        let structure = layerEngine.structuredView(for: item, hash: bp.contentHash)

        VStack(alignment: .leading, spacing: metrics.space(12)) {
            layerSwitcher
            if layer == .raw {
                rawDumpView
            } else {
                statusBar(archetype, activeAccent, bp)
                if !structure.metrics.isEmpty { decisionHighlightsStrip(structure.metrics) }
                if layer == .summary { summaryCard(structure, bp, activeAccent) }
            }

            let layout = sideBySide && layer == .blocks && item.interaction != nil
                ? AnyLayout(HStackLayout(alignment: .top, spacing: metrics.space(18)))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: metrics.space(14)))
            layout {
                VStack(alignment: .leading, spacing: metrics.space(12)) {
                    // Keep every required input mounted even when the evidence is collapsed.
                    if item.interaction != nil { responseCard }
                    if layer == .blocks {
                        if item.interaction == nil, let visual = item.visual {
                            TickerVisualEvidence(visual: visual, style: style, accent: activeAccent)
                        }
                        if !structure.blocks.isEmpty { automaticBlocks(structure) }
                        ForEach(structure.sections) { section in
                            collapsibleSectionCard(section, activeAccent: activeAccent)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if layer == .blocks {
                    inlineCoPilotPanel(suggestedQuestions: bp.suggestedQuestions, isAIRefined: bp.isAIRefined,
                                       activeAccent: activeAccent).frame(maxWidth: .infinity)
                }
            }
        }
        .onChange(of: layer) { _, next in
            if next != .blocks { voice.stopListening(commitFinal: false) }
            onHeightChanged?()
        }
        .task(id: TickerLocalObserverEngine.key(item, context: context)) {
            TickerLocalObserverEngine.prepare(item, context: context, consent: consent)
        }
        .onChange(of: contentHash) { _, _ in
            expandedSectionIDs.removeAll()
            layerEngine.refineBlueprintIfNeeded(for: item)
            draft.observerQuestion = ""
            voice.stopListening(commitFinal: false)
            layerEngine.clearCoPilot(for: item)
        }
        .background(TickerHostWindowBinder(box: hostWindowBox))
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
            // Only stop dictation when the notification targets THIS hosting window (or global nil),
            // leaving unrelated windows alone.
            if note.object == nil || (note.object as? NSWindow) === hostWindowBox.window {
                voice.stopListening(commitFinal: false)
            }
        }
        .onDisappear {
            voice.stopListening(commitFinal: false)
            voice.onTranscript = nil
        }
        .onAppear {
            voice.onTranscript = { text, _ in draft.observerQuestion = text }
            expandedSectionIDs.removeAll()
            layerEngine.refineBlueprintIfNeeded(for: item)
        }
        .onChange(of: item.id) { _, _ in
            selection = nil
            expandedSectionIDs.removeAll()
            layerEngine.refineBlueprintIfNeeded(for: item)
        }
    }

    private var layerSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(Layer.allCases, id: \.self) { option in
                let active = layer == option
                Button { selection = option } label: {
                    Text(option.rawValue)
                        .font(metrics.font(11.5, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .padding(.horizontal, 5)
                        .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(27))
                        .foregroundStyle(active ? Color.black : style.primaryText)
                        .background(active ? Color.mint : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3).background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(style.hairline))
    }

    private func statusBar(_ archetype: TickerDecisionArchetype, _ color: Color, _ bp: TickerDynamicBlueprint) -> some View {
        HStack(spacing: metrics.space(6)) {
            Label(archetype.badgeLabel, systemImage: archetype.symbolName)
                .foregroundStyle(color).padding(.horizontal, 9).padding(.vertical, 5)
                .background(color.opacity(0.12), in: Capsule())
            Spacer(minLength: 0)
            if isRefining { ProgressView().controlSize(.mini) }
            else if bp.isAIRefined { Label("Qwen local", systemImage: "sparkles").foregroundStyle(.mint) }
            Button { layerEngine.refineBlueprintIfNeeded(for: item, force: true) } label: {
                Image(systemName: "arrow.clockwise").frame(width: 24, height: 24)
            }.help("Recompilar visão dinâmica com Qwen local")
        }.font(metrics.font(10.5, weight: .semibold))
    }

    private func summaryCard(_ view: TickerAILayerEngine.StructuredView, _ bp: TickerDynamicBlueprint,
                             _ color: Color) -> some View {
        var bullets = view.bullets
        if bp.isAIRefined {
            let line = TickerAILayerEngine.sanitizeHighlightText(bp.humanTakeaway, maxLength: 105)
            if !line.isEmpty && !bullets.contains(line) { bullets.insert(line, at: 0) }
        }
        return VStack(alignment: .leading, spacing: metrics.space(9)) {
            ForEach(bullets.prefix(3), id: \.self) { bullet in
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(9)) {
                    Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(color)
                    Text(verbatim: bullet).font(metrics.font(.body)).foregroundStyle(style.primaryText)
                        .lineLimit(2).textSelection(.enabled)
                }
            }
            if !view.blocks.isEmpty {
                Button { selection = .blocks } label: {
                    Label("Ver blocos extraídos (\(view.blocks.count))", systemImage: "rectangle.grid.1x2")
                        .font(metrics.font(.caption).weight(.semibold)).foregroundStyle(.mint)
                }
            }
        }
    }

    private func automaticBlocks(_ view: TickerAILayerEngine.StructuredView) -> some View {
        var card = TickerDynamicCardView(item: item, style: style, store: store)
        card.inferredBlocks = view.blocks
        return card
    }

    private func decisionHighlightsStrip(_ highlights: [TickerDecisionHighlight]) -> some View {
        TickerCardActionFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) {
            ForEach(highlights) { highlight in
                let toneColor = highlight.tone == .neutral ? style.secondaryText : highlight.tone.color
                HStack(spacing: metrics.space(5)) {
                    Image(systemName: highlight.symbolName)
                        .font(.system(size: metrics.icon(9.5), weight: .semibold))
                        .foregroundStyle(toneColor)
                    Text(highlight.label)
                        .font(metrics.font(10.5, weight: .medium))
                        .foregroundStyle(style.secondaryText)
                    Text(highlight.value)
                        .font(metrics.font(10.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(style.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, metrics.space(8.5))
                .padding(.vertical, metrics.space(4.5))
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous)
                        .fill(highlight.tone == .neutral ? style.surface : highlight.tone.color.opacity(0.09))
                )
            }
        }
    }

    private func collapsibleSectionCard(_ section: TickerBlueprintSection, activeAccent: Color) -> some View {
        let isExpanded = expandedSectionIDs.contains(section.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    if isExpanded {
                        expandedSectionIDs.remove(section.id)
                    } else {
                        expandedSectionIDs.insert(section.id)
                    }
                    onHeightChanged?()
                }
            } label: {
                HStack(spacing: metrics.space(7)) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: metrics.icon(9.5), weight: .bold))
                        .foregroundStyle(activeAccent)
                        .frame(width: metrics.icon(12))
                    VStack(alignment: .leading, spacing: metrics.space(1.5)) {
                        Text(section.title)
                            .font(metrics.font(11.8, weight: .semibold))
                            .foregroundStyle(style.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if !isExpanded && !section.summary.isEmpty {
                            Text(section.summary)
                                .font(metrics.font(10.5))
                                .foregroundStyle(style.tertiaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, metrics.space(10))
                .padding(.vertical, metrics.space(8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 0.75)
                    .padding(.horizontal, metrics.space(10))

                (section.isCode ? Text(verbatim: section.body) : TickerEditorialText.markdown(section.body))
                    .font(section.isCode ? metrics.font(.mono) : metrics.font(11.8))
                    .foregroundStyle(style.primaryText.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, metrics.space(11))
                    .padding(.vertical, metrics.space(9))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
                .fill(Color.black.opacity(0.14))
        )
    }

    private var rawDumpView: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            if let full = item.fullContent { rawSource("full_content", full) }
            if let details = item.details { rawSource("details", details) }
            rawSource("text", item.text)
        }
    }

    private func rawSource(_ field: String, _ rawText: String) -> some View {
        let lines = rawText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack {
                Text(field).font(metrics.font(.mono).bold())
                Text(lines == 1 ? "1 linha" : "\(lines) linhas")
                    .font(metrics.font(9, weight: .bold, design: .monospaced))
                    .foregroundStyle(style.tertiaryText)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rawText, forType: .string)
                } label: {
                    Label("Copiar", systemImage: "doc.on.doc")
                        .font(metrics.font(10, weight: .medium))
                        .foregroundStyle(style.secondaryText)
                }
                .buttonStyle(.plain)
            }
            Text(verbatim: rawText)
                .fixedSize(horizontal: false, vertical: true)
                .font(metrics.font(11, design: .monospaced))
                .foregroundStyle(style.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(metrics.space(9))
                .background(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).fill(Color.black.opacity(0.24)))
        }
        .padding(metrics.space(10))
        .background(RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous).fill(style.surface))
    }

    private var responseCard: some View {
        var form = TickerDynamicCardView(item: item, style: style, store: store,
                                         onActionCommitted: onActionCommitted, onHeightChanged: onHeightChanged)
        form.embedded = true
        if item.hasPendingInteraction && item.streamID == nil {
            form.section = .evidence
        }
        form.fieldsOnly = layer != .blocks
        form.onDeferred = onDeferred
        return form
    }

    private func stage(_ text: String) {
        draft.stage(text, for: item)
        onHeightChanged?()
    }

    private func inlineCoPilotPanel(
        suggestedQuestions: [String],
        isAIRefined: Bool,
        activeAccent: Color
    ) -> some View {
        let archetypePills = TickerAILayerEngine.observerQuickPrompts(for: item)
        let preferredPills = (isAIRefined && !suggestedQuestions.isEmpty) ? suggestedQuestions : archetypePills
        let contextLead = draft.references.isEmpty ? [] : ["Onde eles discordam?"]
        let quickPills = Array((contextLead + preferredPills).prefix(3))
        let brief = observer.brief(for: item, context: context)
        let busy = observer.pending.contains(TickerLocalObserverEngine.key(item, context: context))
        return VStack(alignment: .leading, spacing: metrics.space(9)) {
            TickerCardActionFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) {
                Label("Observador local", systemImage: "sparkles")
                    .font(metrics.font(.headline))
                    .foregroundStyle(style.primaryText)
                if busy { ProgressView().controlSize(.mini) }
                Text(brief.refined ? "Qwen local" : "Prévia local")
                    .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(brief.refined ? MiniBoxTheme.signalGreen : style.secondaryText)
                    .padding(.horizontal, metrics.space(6.5))
                    .padding(.vertical, metrics.space(2))
                    .background(Capsule().fill(brief.refined ? MiniBoxTheme.signalGreen.opacity(0.12) : Color.white.opacity(0.06)))
                Button {
                    openTickerItemInPiQuickChat(item)
                } label: {
                    Label("Prism · Pi", systemImage: "bolt.fill")
                        .font(metrics.font(10, weight: .semibold))
                        .foregroundStyle(style.secondaryText)
                        .padding(.horizontal, metrics.space(7))
                        .padding(.vertical, metrics.space(2.5))
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }.buttonStyle(.plain).help("Abrir no Prism com o cartão e o contexto ativo, sem enviar")
            }
            Text(brief.intent).font(metrics.font(.body).weight(.medium)).textSelection(.enabled)
            if let risk = brief.risk {
                HStack(alignment: .top, spacing: metrics.space(6)) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: metrics.icon(10.5), weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.signalAmber)
                        .padding(.top, metrics.space(1.5))
                    Text(risk)
                        .font(metrics.font(.callout))
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                Text("Resposta sugerida")
                    .font(metrics.font(.caption).weight(.semibold))
                    .foregroundStyle(style.secondaryText)
                Text(brief.draft)
                    .font(metrics.font(.callout))
                    .textSelection(.enabled)
                if item.hasPendingInteraction {
                    Button { stage(brief.draft) } label: {
                        Label("Usar como resposta 2-way", systemImage: "square.and.pencil")
                            .font(metrics.font(.caption).weight(.semibold)).foregroundStyle(activeAccent)
                            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(6))
                            .background(activeAccent.opacity(0.13), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Preenche o rascunho para sua revisão — nunca envia automaticamente")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !item.hasPendingInteraction { MiniBoxContextBar(draft: $draft.observerQuestion) }

            if !coPilotTurns.isEmpty {
                VStack(alignment: .leading, spacing: metrics.space(6)) {
                    ForEach(coPilotTurns.suffix(6)) { turn in
                        let isHuman = turn.role == .human
                        HStack(alignment: .top, spacing: metrics.space(6)) {
                            if isHuman { Spacer(minLength: 20) }
                            VStack(alignment: isHuman ? .trailing : .leading, spacing: metrics.space(2)) {
                                Text(isHuman ? "Você" : "Qwen local")
                                    .font(metrics.font(9, weight: .bold))
                                    .foregroundStyle(isHuman ? activeAccent : style.tertiaryText)
                                Text(turn.text)
                                    .font(metrics.font(11.5))
                                    .foregroundStyle(style.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            .padding(.horizontal, metrics.space(9))
                            .padding(.vertical, metrics.space(6))
                            .background(
                                RoundedRectangle(cornerRadius: metrics.corner(8.5), style: .continuous)
                                    .fill(isHuman ? activeAccent.opacity(0.14) : Color.black.opacity(0.18))
                            )
                            if !isHuman { Spacer(minLength: 20) }
                        }
                    }
                }
                HStack {
                    Button("Limpar") { layerEngine.clearCoPilot(for: item) }
                    Spacer()
                    if item.hasPendingInteraction, let last = coPilotTurns.last, last.role == .agent,
                       !last.text.hasPrefix("Qwen local indisponível") {
                        Button("Usar como resposta 2-way") { stage(last.text) }
                    }
                }.controlSize(.small)
            }

            // One-click context-aware Local Qwen Observer quick-ask pills (strictly local, never auto-submits)
            if !quickPills.isEmpty {
                TickerCardActionFlowLayout(spacing: metrics.space(5.5), lineSpacing: metrics.space(5.5)) {
                    ForEach(quickPills, id: \.self) { q in
                        Button {
                            layerEngine.askCoPilot(about: item, question: q, context: context, consent: consent)
                        } label: {
                            HStack(spacing: metrics.space(4)) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: metrics.icon(8.5), weight: .semibold))
                                    .foregroundStyle(activeAccent)
                                Text(q)
                                    .font(metrics.font(10.5, weight: .medium))
                                    .foregroundStyle(style.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, metrics.space(8.5))
                            .padding(.vertical, metrics.space(4.5))
                            .background(Capsule().fill(Color.white.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                        .disabled(isCoPilotBusy)
                        .help("Perguntar ao Qwen local (nunca envia resposta ao agente)")
                    }
                }
            }

            if let error = voice.state.errorMessage {
                Text(error).font(metrics.font(.caption)).foregroundStyle(.orange)
            }
            HStack(spacing: metrics.space(7)) {
                Button { voice.toggleListening() } label: {
                    Image(systemName: voice.state.isListening ? "stop.circle.fill" : "mic.fill")
                        .foregroundStyle(voice.state.isListening ? Color.orange : style.secondaryText)
                }.buttonStyle(.plain).help("Ditar pergunta no dispositivo")
                TextField("Perguntar à IA local…", text: $draft.observerQuestion)
                    .textFieldStyle(.plain)
                    .font(metrics.font(12))
                    .foregroundStyle(style.primaryText)
                    .onSubmit {
                        submitCoPilotQuestion()
                    }
                if isCoPilotBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.8)
                } else {
                    Button {
                        submitCoPilotQuestion()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: metrics.icon(16)))
                            .foregroundStyle(draft.observerQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? style.tertiaryText : activeAccent)
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.observerQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(6.5))
            .background(RoundedRectangle(cornerRadius: metrics.corner(8.5), style: .continuous).fill(Color.black.opacity(0.22)))
        }
        .foregroundStyle(style.primaryText)
        .fixedSize(horizontal: false, vertical: true)
        .padding(metrics.space(11))
        .background(RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous).fill(style.surface.opacity(0.85)))
    }

    private func submitCoPilotQuestion() {
        let q = draft.observerQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isCoPilotBusy else { return }
        voice.stopListening(commitFinal: false)
        draft.observerQuestion = ""
        layerEngine.askCoPilot(about: item, question: q, context: context, consent: consent)
    }
}
