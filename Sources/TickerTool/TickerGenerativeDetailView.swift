import AppKit
import MiniBoxCore
import SwiftUI

/// Layer 2 Generative UI surface rendered inside the Ticker Detail / Inspect window.
/// Compiles raw dumps (`fullContent`, `details`, `visual`, `blocks`) into a cached,
/// context-adaptive layout with a 1-click `⚡ Enxuto ↔ 📄 Completo` toggle and inline Co-Pilot.
internal struct TickerGenerativeDetailView: View {
    let item: TickerItem
    let style: TickerVisualStyle
    let accent: Color
    let onHeightChanged: (() -> Void)?

    let store: TickerStore
    var onActionCommitted: ((TickerCardAction, TickerUserResponse) -> Void)?
    @State private var observer = TickerLocalObserverEngine.shared
    @State private var voice = TickerVoiceInputController(onDeviceOnly: true)
    @State private var staged: TickerStagedReply?
    @State private var layerEngine = TickerAILayerEngine.shared
    @State private var isCompactMode = false
    @State private var showRawDump = false
    @State private var expandedSectionIDs: Set<String> = []
    @State private var coPilotDraft = ""
    @State private var didSeedSections = false
    @State private var hostWindowBox = TickerHostWindowBox()

    private var blueprint: TickerDynamicBlueprint {
        layerEngine.blueprint(for: item)
    }

    private var contentHash: String {
        TickerAILayerEngine.contentHash(for: item)
    }

    private var isRefining: Bool {
        layerEngine.refiningHashes.contains(contentHash)
    }

    private var coPilotTurns: [TickerCoPilotTurn] {
        layerEngine.coPilotTurns(for: item)
    }

    private var isCoPilotBusy: Bool {
        layerEngine.isCoPilotBusy(for: item)
    }

    var body: some View {
        let bp = blueprint

        VStack(alignment: .leading, spacing: 11) {
            // Top Generative Layer Bar: Archetype + Cache/AI status + Enxuto/Completo + Raw toggle
            HStack(spacing: 6) {
                HStack(spacing: 4.5) {
                    Image(systemName: bp.archetype.symbolName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(bp.archetype.badgeLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(accent.opacity(0.14)))
                .overlay(Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 0.7))

                if isRefining {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                        Text("IA organizando…")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(style.tertiaryText)
                    }
                } else if bp.isAIRefined {
                    HStack(spacing: 3.5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                        Text("IA · em cache")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(MiniBoxTheme.signalGreen.opacity(0.12)))
                }

                Spacer(minLength: 4)

                // Universal 1-click Enxuto ↔ Completo toggle
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isCompactMode.toggle()
                        onHeightChanged?()
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: isCompactMode ? "doc.text" : "bolt.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(isCompactMode ? "Completo" : "Enxuto")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(isCompactMode ? accent : style.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(isCompactMode ? accent.opacity(0.16) : style.surface))
                    .overlay(Capsule().strokeBorder(isCompactMode ? accent.opacity(0.38) : style.hairline, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .help(isCompactMode ? "Expandir todas as seções e evidências" : "Reduzir para resumo mínimo de 1 frase")

                if item.hasRichFullContent || item.details != nil {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showRawDump.toggle()
                            onHeightChanged?()
                        }
                    } label: {
                        Text(showRawDump ? "UI Dinâmica" : "Bruto")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(showRawDump ? accent : style.tertiaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(style.surface))
                            .overlay(Capsule().strokeBorder(style.hairline, lineWidth: 0.65))
                    }
                    .buttonStyle(.plain)
                    .help("Alternar entre visualização dinâmica e texto bruto original")
                }

                Button {
                    layerEngine.refineBlueprintIfNeeded(for: item, force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(style.tertiaryText)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(style.surface))
                }
                .buttonStyle(.plain)
                .help("Recompilar visão dinâmica com Qwen local")
            }

            // Executive Summary Card (ALWAYS concise — Layer 2 calm anchor)
            VStack(alignment: .leading, spacing: 5) {
                Text(bp.executiveSummary)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(style.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if isCompactMode {
                    Text(bp.humanTakeaway)
                        .font(.system(size: 11))
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(style.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(style.hairline, lineWidth: 0.7)
            )

            if !isCompactMode {
                if showRawDump {
                    rawDumpView
                } else {
                    // Structured Facts Grid (automatically extracted from dump/details)
                    if !bp.keyFacts.isEmpty {
                        keyFactsGrid(bp.keyFacts)
                    }

                    // Collapsible Sections compiled from `fullContent` / `details`
                    if !bp.sections.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(bp.sections) { section in
                                collapsibleSectionCard(section)
                            }
                        }
                    }
                }

            }

            inlineCoPilotPanel(suggestedQuestions: bp.suggestedQuestions)
            if item.interaction != nil {
                responseCard
            }
        }
        .task(id: TickerLocalObserverEngine.key(item, context: MiniBoxContextVault.shared.injection.text)) {
            TickerLocalObserverEngine.prepare(item)
        }
        .onChange(of: contentHash) { _, _ in
            didSeedSections = false
            seedExpandedSectionsIfNeeded()
            layerEngine.refineBlueprintIfNeeded(for: item)
            staged = nil
            coPilotDraft = ""
            voice.stopListening(commitFinal: false)
            layerEngine.clearCoPilot(for: item)
        }
        .background(TickerHostWindowBinder(box: hostWindowBox))
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
            // Only stop dictation when the notification targets THIS hosting window (or global nil),
            // never interrupting unrelated standalone Ticker Inspect windows!
            if note.object == nil || (note.object as? NSWindow) === hostWindowBox.window {
                voice.stopListening(commitFinal: false)
            }
        }
        .onDisappear {
            voice.stopListening(commitFinal: false)
            voice.onTranscript = nil
        }
        .onAppear {
            voice.onTranscript = { text, _ in coPilotDraft = text }
            seedExpandedSectionsIfNeeded()
            layerEngine.refineBlueprintIfNeeded(for: item)
        }
        .onChange(of: item.id) { _, _ in
            didSeedSections = false
            showRawDump = false
            seedExpandedSectionsIfNeeded()
            layerEngine.refineBlueprintIfNeeded(for: item)
        }
    }

    private func seedExpandedSectionsIfNeeded() {
        guard !didSeedSections else { return }
        didSeedSections = true
        expandedSectionIDs = Set(blueprint.sections.filter(\.defaultExpanded).map(\.id))
    }

    private func keyFactsGrid(_ facts: [TickerBlueprintFact]) -> some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)],
            alignment: .leading,
            spacing: 7
        ) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.label.uppercased())
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(style.tertiaryText)
                        .lineLimit(1)
                    Text(fact.value)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(style.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(style.hairline, lineWidth: 0.65)
                )
            }
        }
    }

    private func collapsibleSectionCard(_ section: TickerBlueprintSection) -> some View {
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
                HStack(spacing: 7) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(accent)
                        .frame(width: 12)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(section.title)
                            .font(.system(size: 11.8, weight: .semibold))
                            .foregroundStyle(style.primaryText)
                            .lineLimit(1)
                        if !isExpanded && !section.summary.isEmpty {
                            Text(section.summary)
                                .font(.system(size: 10.5))
                                .foregroundStyle(style.tertiaryText)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Rectangle()
                    .fill(style.hairline)
                    .frame(height: 0.75)
                    .padding(.horizontal, 10)

                (section.isCode ? Text(verbatim: section.body) : TickerEditorialText.markdown(section.body))
                    .font(section.isCode ? .system(size: 11, design: .monospaced) : .system(size: 11.8))
                    .foregroundStyle(style.primaryText.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(style.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(style.hairline, lineWidth: 0.65)
        )
    }

    private var rawDumpView: some View {
        let rawText = [
            "TEXT: \(item.text)",
            item.details.map { "\nDETAILS:\n\($0)" } ?? "",
            item.fullContent.map { "\nFULL_CONTENT:\n\($0)" } ?? ""
        ].joined()

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("PAYLOAD BRUTO ORIGINAL")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(style.tertiaryText)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rawText, forType: .string)
                } label: {
                    Label("Copiar", systemImage: "doc.on.doc")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(style.secondaryText)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.vertical, showsIndicators: true) {
                Text(rawText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(style.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(9)
            }
            .frame(maxHeight: 220)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.24)))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(style.surface))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(style.hairline, lineWidth: 0.7))
    }

    private var responseCard: some View {
        var form = TickerDynamicCardView(item: item, style: style, store: store,
                                         onActionCommitted: onActionCommitted, onHeightChanged: onHeightChanged)
        form.observerDraft = staged
        form.embedded = onActionCommitted == nil
        return form
    }

    private func stage(_ text: String) {
        staged = TickerStagedReply(item: item, text: text)
        onHeightChanged?()
    }

    private func inlineCoPilotPanel(suggestedQuestions: [String]) -> some View {
        let context = MiniBoxContextVault.shared.injection.text
        let brief = observer.brief(for: item, context: context)
        let busy = observer.pending.contains(TickerLocalObserverEngine.key(item, context: context))
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Label("Observador local", systemImage: "sparkles").font(.headline)
                if busy { ProgressView().controlSize(.mini) }
                Text(brief.refined ? "Qwen" : "Prévia").font(.caption).foregroundStyle(style.secondaryText)
                Spacer()
                Button {
                    openTickerItemInPiQuickChat(item)
                } label: {
                    Label("Prism · Pi", systemImage: "bolt.fill")
                }.buttonStyle(.plain).help("Abrir no Prism com o cartão e o contexto ativo, sem enviar")
            }
            Text(brief.intent).font(.body.weight(.medium)).textSelection(.enabled)
            if let risk = brief.risk {
                Label(risk, systemImage: "exclamationmark.circle")
                    .foregroundStyle(style.secondaryText).font(.callout)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Resposta sugerida").font(.caption.weight(.semibold)).foregroundStyle(style.secondaryText)
                Text(brief.draft).font(.callout).textSelection(.enabled)
                if item.hasPendingInteraction {
                    Button("Usar como resposta 2-way") { stage(brief.draft) }.controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(9)
            .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            MiniBoxContextBar(draft: $coPilotDraft)

            if !coPilotTurns.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(coPilotTurns.suffix(6)) { turn in
                        HStack(alignment: .top, spacing: 6) {
                            if turn.role == .human { Spacer(minLength: 20) }
                            Text(turn.text)
                                .font(.system(size: 11.5))
                                .foregroundStyle(style.primaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(turn.role == .human ? accent.opacity(0.16) : style.surface)
                                )
                            if turn.role == .agent { Spacer(minLength: 20) }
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
            } else if !suggestedQuestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(suggestedQuestions, id: \.self) { q in
                            Button {
                                layerEngine.askCoPilot(about: item, question: q)
                            } label: {
                                Text(q)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(style.secondaryText)
                                    .padding(.horizontal, 8.5)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(style.surface))
                                    .overlay(Capsule().strokeBorder(style.hairline, lineWidth: 0.65))
                            }
                            .buttonStyle(.plain)
                            .disabled(isCoPilotBusy)
                        }
                    }
                }
            }

            if let error = voice.state.errorMessage {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            HStack(spacing: 7) {
                Button { voice.toggleListening() } label: {
                    Image(systemName: voice.state.isListening ? "stop.circle.fill" : "mic.fill")
                        .foregroundStyle(voice.state.isListening ? Color.orange : style.secondaryText)
                }.buttonStyle(.plain).help("Ditar pergunta no dispositivo")
                TextField("Perguntar à IA local…", text: $coPilotDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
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
                            .font(.system(size: 16))
                            .foregroundStyle(coPilotDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? style.tertiaryText : accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(coPilotDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.20)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(style.hairline, lineWidth: 0.7))
        }
        .foregroundStyle(style.primaryText)
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(style.surface.opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(style.hairline, lineWidth: 0.7))
    }

    private func submitCoPilotQuestion() {
        let q = coPilotDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isCoPilotBusy else { return }
        voice.stopListening(commitFinal: false)
        coPilotDraft = ""
        layerEngine.askCoPilot(about: item, question: q)
    }
}
