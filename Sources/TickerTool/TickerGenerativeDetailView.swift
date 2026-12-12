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

/// Layer 2 content shared by both hosts.
/// Compiles raw dumps (`fullContent`, `details`, `visual`, `blocks`) into a cached,
/// context-adaptive layout with a 1-click `⚡ Enxuto ↔ 📄 Completo` toggle and inline Co-Pilot.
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
    @State private var isCompactMode = false
    @State private var showRawDump = false
    @State private var showEvidenceDrawer = false
    @State private var copiedEvidence = false
    @State private var expandedSectionIDs: Set<String> = []
    @State private var didSeedSections = false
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

    private var decisionHighlights: [TickerDecisionHighlight] {
        TickerAILayerEngine.extractDecisionHighlights(for: item, maxCount: 3)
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
        let highlights = decisionHighlights

        VStack(alignment: .leading, spacing: metrics.space(15)) {
            if !bp.executiveSummary.isEmpty && bp.executiveSummary != bp.humanTitle && bp.executiveSummary != item.text {
                Text(bp.executiveSummary)
                    .font(metrics.font(.headline).weight(.regular))
                    .foregroundStyle(style.primaryText.opacity(0.80))
                    .lineSpacing(metrics.space(3))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if !bp.humanTakeaway.isEmpty && bp.humanTakeaway != bp.executiveSummary &&
                (!item.hasPendingInteraction || bp.isAIRefined) {
                Text(bp.humanTakeaway)
                    .font(metrics.font(.callout).weight(.medium))
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !highlights.isEmpty { decisionHighlightsStrip(highlights) }

            TickerCardActionFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) {
                HStack(spacing: metrics.space(4.5)) {
                    Image(systemName: archetype.symbolName)
                        .font(.system(size: metrics.icon(10), weight: .semibold))
                        .foregroundStyle(activeAccent)
                    Text(archetype.badgeLabel)
                        .font(metrics.font(10, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                }
                .padding(.vertical, metrics.space(3.5))

                if isRefining {
                    HStack(spacing: metrics.space(4)) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                        Text("IA organizando…")
                            .font(metrics.font(9.5, weight: .medium))
                            .foregroundStyle(style.tertiaryText)
                    }
                } else if bp.isAIRefined {
                    HStack(spacing: metrics.space(3.5)) {
                        Image(systemName: "sparkles")
                            .font(.system(size: metrics.icon(9), weight: .semibold))
                        Text("IA · em cache")
                            .font(metrics.font(9.5, weight: .semibold))
                    }
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                    .padding(.horizontal, metrics.space(7))
                    .padding(.vertical, metrics.space(3))
                    .background(Capsule().fill(MiniBoxTheme.signalGreen.opacity(0.12)))
                }

                // Universal 1-click Enxuto ↔ Completo toggle
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showRawDump = false
                        isCompactMode.toggle()
                        onHeightChanged?()
                    }
                } label: {
                    HStack(spacing: metrics.space(3.5)) {
                        Image(systemName: isCompactMode ? "doc.text" : "bolt.fill")
                            .font(.system(size: metrics.icon(9.5), weight: .semibold))
                        Text(isCompactMode ? "Completo" : "Enxuto")
                            .font(metrics.font(10, weight: .semibold))
                    }
                    .foregroundStyle(isCompactMode ? activeAccent : style.secondaryText)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(3.5))
                }
                .buttonStyle(.plain)
                .help(isCompactMode ? "Expandir todas as seções e evidências" : "Reduzir para resumo mínimo de 1 frase")

                if item.hasRichFullContent || item.details != nil {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            isCompactMode = false
                            showRawDump.toggle()
                            onHeightChanged?()
                        }
                    } label: {
                        Text(showRawDump ? "Resumo" : "Original")
                            .font(metrics.font(10.5, weight: .medium))
                            .foregroundStyle(showRawDump ? activeAccent : style.tertiaryText)
                            .padding(.horizontal, metrics.space(7))
                            .padding(.vertical, metrics.space(3.5))
                    }
                    .buttonStyle(.plain)
                    .help("Alternar entre visualização dinâmica e texto bruto original")
                }

                Button {
                    layerEngine.refineBlueprintIfNeeded(for: item, force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: metrics.icon(9.5), weight: .semibold))
                        .foregroundStyle(style.tertiaryText)
                        .frame(width: metrics.controlHeight(22), height: metrics.controlHeight(22))
                }
                .buttonStyle(.plain)
                .help("Recompilar visão dinâmica com Qwen local")
            }

            if showRawDump { rawDumpView }

            let layout = sideBySide && item.interaction != nil
                ? AnyLayout(HStackLayout(alignment: .top, spacing: metrics.space(18)))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: metrics.space(18)))
            layout {
                VStack(alignment: .leading, spacing: metrics.space(14)) {
                    if item.interaction != nil { responseCard }
                    if !isCompactMode && !showRawDump {
                        if !bp.keyFacts.isEmpty { keyFactsGrid(bp.keyFacts) }
                        if let content = item.fullContent, !content.isEmpty {
                            collapsibleEvidenceDrawer(fullContent: content, sections: bp.sections, activeAccent: activeAccent)
                        } else {
                            ForEach(bp.sections) { section in
                                collapsibleSectionCard(section, activeAccent: activeAccent)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                inlineCoPilotPanel(suggestedQuestions: bp.suggestedQuestions, isAIRefined: bp.isAIRefined,
                                   activeAccent: activeAccent).frame(maxWidth: .infinity)
            }
        }
        .task(id: TickerLocalObserverEngine.key(item, context: context)) {
            TickerLocalObserverEngine.prepare(item, context: context, consent: consent)
        }
        .onChange(of: contentHash) { _, _ in
            didSeedSections = false
            showEvidenceDrawer = false
            seedExpandedSectionsIfNeeded()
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
            seedExpandedSectionsIfNeeded()
            layerEngine.refineBlueprintIfNeeded(for: item)
        }
        .onChange(of: item.id) { _, _ in
            didSeedSections = false
            showRawDump = false
            showEvidenceDrawer = false
            seedExpandedSectionsIfNeeded()
            layerEngine.refineBlueprintIfNeeded(for: item)
        }
    }

    private func seedExpandedSectionsIfNeeded() {
        guard !didSeedSections else { return }
        didSeedSections = true
        expandedSectionIDs = Set(blueprint.sections.filter(\.defaultExpanded).map(\.id))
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

    private func collapsibleEvidenceDrawer(
        fullContent: String,
        sections: [TickerBlueprintSection],
        activeAccent: Color
    ) -> some View {
        let lineCount = max(1, fullContent.components(separatedBy: .newlines).count)
        let lineLabel = lineCount == 1 ? "1 linha" : "\(lineCount) linhas"
        let shape = RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(7)) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showEvidenceDrawer.toggle()
                        onHeightChanged?()
                    }
                } label: {
                    HStack(spacing: metrics.space(6.5)) {
                        Image(systemName: showEvidenceDrawer ? "doc.text.fill" : "doc.plaintext")
                            .font(.system(size: metrics.icon(10.5), weight: .semibold))
                            .foregroundStyle(activeAccent)
                        Text("Evidência completa · \(lineLabel)")
                            .font(metrics.font(11.5, weight: .semibold))
                            .foregroundStyle(style.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if sections.count > 1 {
                            Text("\(sections.count) seções")
                                .font(metrics.font(9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(style.tertiaryText)
                                .padding(.horizontal, metrics.space(6))
                                .padding(.vertical, metrics.space(1.5))
                                .background(Capsule().fill(Color.white.opacity(0.06)))
                        }
                        Spacer(minLength: 4)
                        Image(systemName: showEvidenceDrawer ? "chevron.up" : "chevron.down")
                            .font(.system(size: metrics.icon(9.5), weight: .semibold))
                            .foregroundStyle(style.tertiaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    NSPasteboard.general.clearContents()
                    copiedEvidence = NSPasteboard.general.setString(fullContent, forType: .string)
                } label: {
                    HStack(spacing: metrics.space(3.5)) {
                        Image(systemName: copiedEvidence ? "checkmark" : "doc.on.doc")
                            .font(.system(size: metrics.icon(9), weight: .semibold))
                        Text(copiedEvidence ? "Copiado" : "Copiar")
                            .font(metrics.font(9.5, weight: .semibold))
                    }
                    .foregroundStyle(copiedEvidence ? MiniBoxTheme.signalGreen : style.secondaryText)
                    .padding(.horizontal, metrics.space(7.5))
                    .padding(.vertical, metrics.space(3))
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("Copiar evidência completa")
                .task(id: copiedEvidence) {
                    guard copiedEvidence else { return }
                    try? await Task.sleep(for: .milliseconds(1500))
                    if !Task.isCancelled { copiedEvidence = false }
                }
            }
            .padding(.horizontal, metrics.space(10.5))
            .padding(.vertical, metrics.space(8))

            if showEvidenceDrawer {
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 0.75)

                if !sections.isEmpty {
                    VStack(alignment: .leading, spacing: metrics.space(7)) {
                        ForEach(sections) { section in
                            collapsibleSectionCard(section, activeAccent: activeAccent)
                        }
                    }
                    .padding(metrics.space(9))
                } else {
                    Text(fullContent)
                        .font(metrics.font(.mono))
                        .foregroundStyle(style.primaryText.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(metrics.space(10))
                }
            }
        }
        .background(shape.fill(style.surface))
        .clipShape(shape)
    }

    private func keyFactsGrid(_ facts: [TickerBlueprintFact]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 130 * metrics.text), spacing: metrics.space(7))],
            alignment: .leading,
            spacing: metrics.space(7)
        ) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    Text(fact.label.uppercased())
                        .font(metrics.font(8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(style.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(fact.value)
                        .font(metrics.font(11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(style.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, metrics.space(9))
                .padding(.vertical, metrics.space(7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .fill(Color.black.opacity(0.14))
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
        let rawText = [
            "TEXT: \(item.text)",
            item.details.map { "\nDETAILS:\n\($0)" } ?? "",
            item.fullContent.map { "\nFULL_CONTENT:\n\($0)" } ?? ""
        ].joined()

        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack {
                Text("PAYLOAD BRUTO ORIGINAL")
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
            Text(rawText)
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
            form.fieldsOnly = isCompactMode || showRawDump
        }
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
