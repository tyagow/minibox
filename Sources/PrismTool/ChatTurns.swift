import AppKit
import MiniBoxCore
import SwiftUI

struct PrismThinkingDrawer: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let turn: PrismConversationTurn
    @State private var expanded = false
    private var active: Bool { turn.isRunning && turn.thinkingDurationMs == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Button { expanded.toggle() } label: {
                HStack(spacing: metrics.space(8)) {
                    if active {
                        TimelineView(.periodic(from: .now, by: 0.1)) { time in
                            Circle().fill(prismAccent).frame(width: 7, height: 7)
                                .opacity(reduceMotion ? 1 : 0.7 + 0.3 * sin(time.date.timeIntervalSinceReferenceDate * 5))
                            Text("Pensando… (\(seconds(PrismHarnessRunner.elapsedMs(since: turn.thinkingStarted ?? .now))))")
                        }
                    } else {
                        Image(systemName: "sparkles")
                        Text("Raciocínio · \(seconds(turn.thinkingDurationMs ?? 0)) · \(turn.thinkingText.split(whereSeparator: \.isWhitespace).count) palavras")
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small)
                }
                .font(metrics.font(.caption).weight(.medium)).monospacedDigit()
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(4))
                .frame(minHeight: metrics.controlHeight(24))
                .background(ChatStyle.hover, in: Capsule())
                .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.hairline))
                .contentShape(Capsule())
            }.buttonStyle(.plain)
            if expanded {
                ScrollView {
                    Text(verbatim: turn.thinkingText).font(metrics.font(.callout)).foregroundStyle(.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .frame(maxHeight: metrics.space(160))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, metrics.space(12)).overlay(alignment: .leading) { Capsule().fill(prismAccent.opacity(0.5)).frame(width: 2) }
            }
        }
        .onChange(of: active) { if !active { expanded = false } }
    }

    private func seconds(_ ms: Int) -> String {
        String(format: "%.1fs", Double(ms) / 1000).replacingOccurrences(of: ".", with: ",")
    }
}

/// A second question about the last answer.
struct PrismFollowUp: Identifiable {
    let title: String
    let tier: PrismTier
    let prompt: String
    var web = false
    var id: String { title }

    static let essentials = "Só decisões, fatos e riscos"
    static let all = [
        PrismFollowUp(title: "Conferir na web", tier: .quickSummary,
                      prompt: "Verifique e atualize os pontos principais da conversa acima com fontes atuais da web. Destaque o que mudou e cite os links.", web: true),
        PrismFollowUp(title: "Resumir em 3 pontos", tier: .quickSummary,
                      prompt: "Reduza a resposta acima a no máximo 3 pontos práticos, sem enrolação, no mesmo idioma."),
        PrismFollowUp(title: essentials, tier: .quickSummary, prompt: """
            Strip all LLM fluff, filler, hedging, and preamble. Distill the core signal in the SAME language as the input and return ONLY a single fenced ```json block with this exact schema:
            ```json
            {
              "tldr": "One razor-sharp sentence (max 22 words)",
              "decisions": ["Concrete decision that actually requires the user's call"],
              "facts": ["Hard fact, number, date, or concrete change — zero filler"],
              "risks": ["Hidden risk, caveat, edge case, or blind spot buried in the content"]
            }
            ```
            Keep each array to 2–5 crisp, high-signal strings. Use an empty array [] only if genuinely nothing applies.
            """),
        PrismFollowUp(title: "Lista de tarefas", tier: .quickSummary,
                      prompt: "Extraia as tarefas concretas, os responsáveis (se houver) e as perguntas em aberto como uma lista de verificação curta."),
        PrismFollowUp(title: "Comparar em uma tabela", tier: .quickSummary,
                      prompt: "Compare as opções acima em uma tabela Markdown com critérios claros. Termine com a melhor escolha em uma frase."),
        PrismFollowUp(title: "Aprofundar", tier: .agentAction,
                      prompt: "Aprofunde a conversa acima: custos escondidos, casos extremos, números concretos e a recomendação prática mais clara."),
        PrismFollowUp(title: "Traduzir PT ↔ EN", tier: .quickSummary,
                      prompt: "Traduza a resposta acima: de português para inglês natural, ou de inglês para português do Brasil natural.")
    ]
}

extension ChatView {
    // MARK: - Original text

    var sourceDrawer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                Text(sourceLabel).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                if let data = session.ingested.imagePNGData, let image = NSImage(data: data) {
                    // The picture at the column's full width, up to a reading height, never a thumbnail. The one
                    // "Expandir" at its corner, or a double click, opens it in the viewer at the whole screen.
                    let pixels = MiniBoxViewerItem.pixelSize(of: image)
                    let width = Self.inlinePictureWidth(pixels: pixels, column: readingWidth, maxHeight: metrics.space(ChatStyle.Thread.pictureHeight))
                    Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(maxWidth: width)
                        .clipShape(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            MiniBoxExpandButton { openVisual(ChatVisualViewer.sourceImageID) }
                                .padding(metrics.space(MiniBoxTheme.Space.s2))
                        }
                        .onTapGesture(count: 2) { openVisual(ChatVisualViewer.sourceImageID) }
                        .accessibilityLabel(sourceLabel)
                }
                if session.hasOriginalSourceText {
                    Text(verbatim: session.ingested.text).font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: readingWidth, alignment: .leading)
            .padding(.horizontal, metrics.space(16)).padding(.vertical, metrics.space(12))
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: metrics.space(ChatStyle.Thread.pictureHeight + 60))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: pageWidth)
        // A rounded card like every other surface on the glass, never a full-width band.
        .background(MiniBoxGlassAwareFill(solid: ChatStyle.control, glass: MiniBoxTheme.GlassShell.card),
                    in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            .strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
        // No gap of its own below: the page's top gap (pageGap) is the one space between the card and the page.
        .padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
    }

    // MARK: - Conversation

    @ViewBuilder
    var contentArea: some View {
        if session.turns.isEmpty {
            if !session.hasSource {
                welcome
            } else {
                if session.imageStudio != nil {
                    // The Estúdio's chat talks about the picture; it never triages it like a Radar card.
                    VStack(spacing: metrics.space(12)) {
                        Text("Pergunte sobre a imagem ou peça uma ideia de edição.").foregroundStyle(MiniBoxTheme.Obsidian.muted)
                            .multilineTextAlignment(.center)
                        Button("Descrever a imagem") {
                            session.run(tier: .quickSummary, instruction: "Descreva esta imagem em poucas frases e diga o que daria para melhorar nela.",
                                        displayPrompt: "Descrever a imagem")
                        }.buttonStyle(ChatPrimaryButton())
                    }.font(metrics.font(.body)).miniBoxGlassTile(accent: prismAccent)
                } else {
                    VStack(spacing: metrics.space(12)) {
                        Text("Pronto para ler: " + sourceLabel).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        Button("Resumir") { session.run(tier: .quickSummary, includeVault: true) }.buttonStyle(ChatPrimaryButton())
                    }.font(metrics.font(.body)).miniBoxGlassTile(accent: prismAccent)
                }
            }
        } else {
            PrismStickyScroll(anchor: "prism-thread-bottom", turn: session.turns.last, count: session.turns.count, focus: window.focusTurn,
                              pageWidth: pageWidth) {
                VStack(alignment: .leading, spacing: metrics.space(ChatStyle.Thread.turnGap)) {
                    ForEach(session.turns) { turn in
                        turnCard(turn, isLatest: turn.id == session.turns.last?.id)
                            .overlay { ChatTurnFocusRing(focus: window.focusTurn, turn: turn.id) }
                            .id(turn.id)
                    }
                }
                .frame(maxWidth: readingWidth, alignment: .leading)
                .padding(.horizontal, metrics.space(ChatStyle.Thread.pageInset))
                .padding(.vertical, metrics.space(ChatStyle.Thread.pageInset))
                // The page keeps its margin from the list and the window edge in a narrow window, like the composer.
                .padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))
                .frame(maxWidth: .infinity)
            }
            .background { threadPage }
            // The scroll view starts where the page starts: a turn scrolled up fades under the page's top edge instead
            // of showing above it on the window glass.
            .padding(.top, metrics.space(ChatStyle.Thread.pageGap))
        }
    }

    /// One page under the whole conversation on the glass, so every answer reads on the same surface. A standalone
    /// window paints nothing here: its solid canvas is already the page.
    private var threadPage: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
        return shape.fill(MiniBoxGlassAwareFill(solid: .clear, glass: MiniBoxTheme.GlassShell.card))
            .overlay { if isGlassShell { shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75) } }
            .frame(maxWidth: pageWidth)
            .padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))
            .frame(maxWidth: .infinity)
    }

    /// The main window has room for a greeting above the field. The floating one stays only a field.
    @ViewBuilder private var welcome: some View {
        if isMain {
            VStack(spacing: metrics.space(10)) {
                // The greeting's glyph heads its words and grows with them, once: metrics.font already carries the text
                // scale (it was font(icon(26)), text × density, 51 pt at 1.44× XL over a 32 pt title).
                Image(systemName: session.isEphemeral ? "theatermasks.fill" : "bubble.left.fill")
                    .font(metrics.font(26)).foregroundStyle(session.isEphemeral ? PrismChatMode.web.color : prismAccent)
                Text(session.isEphemeral ? "Conversa anônima" : "O que você quer saber?")
                    .font(metrics.font(22, weight: .semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink).multilineTextAlignment(.center)
                if let folder = session.workspaceDisplayName {
                    // The folder this chat reads, in words, with what the AI may do there.
                    Label("Na pasta \(folder) · \(session.isFullPowerWorkspaceActive ? "pode editar" : "só leitura")", systemImage: "folder.fill")
                        .font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                }
            }
            // One quiet card for the whole greeting, only on glass where the desktop shows through. Before, each line had
            // its own plate and read as highlighted text.
            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s5)).padding(.vertical, metrics.space(MiniBoxTheme.Space.s4))
            .background {
                RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
                    .fill(MiniBoxGlassAwareFill(solid: .clear, glass: MiniBoxTheme.GlassShell.card))
            }
            .padding(metrics.space(16))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        } else { Color.clear }
    }

    /// One turn, in reading order: the question as a bubble on the right, then the answer as plain text under it.
    func turnCard(_ turn: PrismConversationTurn, isLatest: Bool) -> some View {
        let segments = turn.segments
        let plain = segments.allSatisfy { if case .prose = $0 { true } else { false } }
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)

        return VStack(alignment: .leading, spacing: metrics.space(ChatStyle.Thread.answerGap)) {
            if let visiblePrompt = turn.displayPrompt ?? turn.prompt {
                let rich = turn.promptSegments.contains(where: { if case .prose = $0 { false } else { true } })
                ChatBubbleRow(indent: metrics.space(ChatStyle.Thread.bubbleIndent)) {
                    Group {
                        if rich {
                            PrismRichMarkdownView(segments: turn.promptSegments, isRunning: false,
                                                  onStudio: { openSegment(turn, index: $0, inPrompt: true) })
                        } else {
                            Text(visiblePrompt).font(metrics.font(.body)).foregroundStyle(MiniBoxTheme.Obsidian.ink).lineSpacing(3)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s4)).padding(.vertical, metrics.space(MiniBoxTheme.Space.s2))
                    .background(isGlassShell ? MiniBoxTheme.GlassShell.selected : (session.isEphemeral ? PrismChatMode.web.color : prismAccent).opacity(0.15),
                                in: shape)
                    .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.hairline))
                }
            }

            response(turn, isLatest: isLatest, plain: plain)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { hoveredTurnID = turn.id } else if hoveredTurnID == turn.id { hoveredTurnID = nil }
        }
    }

    private func response(_ turn: PrismConversationTurn, isLatest: Bool, plain: Bool) -> some View {
        let segments = turn.segments
        return VStack(alignment: .leading, spacing: metrics.space(ChatStyle.Thread.answerGap)) {
            if let error = turn.error, !turn.isInterrupted {
                failure(error, turn)
            } else {
                if !turn.webSources.isEmpty { sources(turn.webSources) }
                if turn.isRunning, !turn.steps.isEmpty { steps(turn) }
                // A finished summary stands alone. The reasoning is there to follow along, or in the full text.
                if !turn.thinkingText.isEmpty, turn.isRunning || readingMode == .classic || turn.calmBrief == nil {
                    PrismThinkingDrawer(turn: turn)
                }
                if turn.isRunning && ((turn.markdown.isEmpty && turn.thinkingText.isEmpty) || isStreamingJSON(turn)) {
                    // The live step already says what happens, so the status shows only when it adds something.
                    if isStreamingJSON(turn) || turn.steps.last.map({ $0 + "…" }) != turn.status {
                        HStack(spacing: metrics.space(9)) {
                            ProgressView().controlSize(.small)
                            Text(isStreamingJSON(turn) ? "Separando o que importa…" : turn.status.isEmpty ? "Pensando…" : turn.status)
                                .font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        }
                    }
                } else if !turn.isRunning, plain, let report = turn.deSlopReport {
                    PrismDeSlopView(report: report)
                } else if !turn.isRunning, readingMode != .classic, plain, session.imageStudio == nil, let brief = turn.calmBrief {
                    PrismCalmBriefView(brief: brief, mode: readingMode, accent: prismAccent)
                } else {
                    PrismRichMarkdownView(segments: segments, isRunning: turn.isRunning,
                                          isHealing: session.healingTurnIDs.contains(turn.id),
                                          onStudio: { openSegment(turn, index: $0) }) { source, message in
                        session.healMermaidIfNeeded(turnID: turn.id, brokenSource: source, errorMessage: message)
                    }
                }
                if let notice = turn.fallbackNotice {
                    Text(notice).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.signalAmber)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if turn.isInterrupted { retryButton("Interrompido. Tentar de novo", turn) }
                if let history = visualLensHistories[turn.id], !turn.isRunning {
                    MiniBoxVisualCanvasView(
                        spec: history.current.spec,
                        document: history.current.document,
                        activeLens: history.current.activeLens,
                        canUndoReframe: history.canUndo,
                        isTheaterMode: false,
                        accent: prismAccent,
                        onSelectLens: { lens in
                            var updated = history
                            updated.selectLens(lens)
                            visualLensHistories[turn.id] = updated
                        },
                        onUndoReframe: {
                            var updated = history
                            _ = updated.undo()
                            visualLensHistories[turn.id] = updated
                        },
                        onToggleTheater: {
                            let title = (turn.displayPrompt ?? turn.prompt ?? "Síntese visual")
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            MiniBoxVisualTheaterWindowController.shared.open(
                                sessionKey: turn.id,
                                title: title.isEmpty ? "Síntese visual" : title,
                                initialHistory: history,
                                accent: prismAccent,
                                scale: metrics,
                                onUpdateHistory: { updated in
                                    visualLensHistories[turn.id] = updated
                                },
                                onAskFollowUp: { excerpt in
                                    let quote = "Sobre este trecho: \"\(excerpt)\" — "
                                    session.commandText = session.commandText.isEmpty ? quote : (session.commandText + "\n" + quote)
                                    isCommandFocused = true
                                }
                            )
                        },
                        onAskFollowUp: { excerpt in
                            let quote = "Sobre este trecho: \"\(excerpt)\" — "
                            session.commandText = session.commandText.isEmpty ? quote : (session.commandText + "\n" + quote)
                            isCommandFocused = true
                        }
                    )
                }
                if !turn.isRunning && !turn.markdown.isEmpty {
                    answerActions(turn, isLatest: isLatest, isHovered: hoveredTurnID == turn.id)
                }
            }
        }
    }

    private func failure(_ message: String, _ turn: PrismConversationTurn) -> some View {
        let token = MiniBoxTheme.actionToken(for: .destructive)
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            Label("Não consegui responder", systemImage: "exclamationmark.triangle.fill")
                .font(metrics.font(.headline)).foregroundStyle(token.foregroundColor)
            Text(message).font(metrics.font(.body)).foregroundStyle(MiniBoxTheme.Obsidian.ink).lineSpacing(3)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: metrics.space(8)) {
                Button { session.retryTurn(turn) } label: { Label("Tentar de novo", systemImage: "arrow.clockwise") }
                    .buttonStyle(ChatPrimaryButton()).disabled(session.isRunning)
                Button("Trocar modelo") { window.showModelSwitcherPopover = true }.buttonStyle(ChatActionButton()).help("⌘M")
            }
        }
        .padding(metrics.space(16)).frame(maxWidth: .infinity, alignment: .leading)
        .background(token.backgroundColor, in: shape).overlay(shape.strokeBorder(token.borderColor))
    }

    func retryButton(_ title: String, _ turn: PrismConversationTurn) -> some View {
        Button { session.retryTurn(turn) } label: { Label(title, systemImage: "arrow.clockwise") }
            .buttonStyle(ChatPressStyle()).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .disabled(session.isRunning)
    }

    /// The user sees each search and each page while it happens.
    func steps(_ turn: PrismConversationTurn) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            ForEach(Array(turn.steps.enumerated()), id: \.offset) { index, step in
                let isLive = index == turn.steps.count - 1 && turn.markdown.isEmpty && turn.thinkingText.isEmpty
                Label(step, systemImage: step.hasPrefix("Lendo") ? "doc.text.magnifyingglass" : "globe.americas.fill")
                    .symbolEffect(.pulse, isActive: isLive && !reduceMotion)
                    .foregroundStyle(isLive ? PrismChatMode.web.color : MiniBoxTheme.Obsidian.muted)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .font(metrics.font(.callout)).lineLimit(1)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: turn.steps.count)
    }

    func sources(_ sources: [PrismWebSource]) -> some View {
        var seen = Set<String>()
        let sites = sources.filter { seen.insert($0.domain).inserted }
        return FlowWrapRow(spacing: metrics.space(8), alignment: .leading) {
            Text("Fontes").foregroundStyle(MiniBoxTheme.Obsidian.muted)
            ForEach(sites) { source in
                Button(source.domain) { if let url = URL(string: source.url) { NSWorkspace.shared.open(url) } }
                    .buttonStyle(ChatPressStyle()).underline().foregroundStyle(MiniBoxTheme.Obsidian.ink).help(source.title + "\n" + source.url)
            }
        }.font(metrics.font(.caption))
    }

    func answerActions(_ turn: PrismConversationTurn, isLatest: Bool, isHovered: Bool) -> some View {
        let text = turn.deSlopReport?.formattedMarkdown ?? turn.markdown
        let id = turn.id.uuidString
        var actions = [
            ChatActionItem(id: id + ".copy", symbol: "doc.on.doc", title: "Copiar") { copyText(text, title: "Resposta copiada") }
        ]
        if isGlassShell {
            actions.append(ChatActionItem(id: id + ".detach", symbol: "rectangle.portrait.and.arrow.right",
                                          title: "Destacar resposta na mesa") {
                MiniBoxDesktopCard.show(id: turn.id, key: session.isEphemeral ? nil : "minibox.prism.answerFrame",
                                        title: session.isEphemeral ? "Conversa anônima" : turn.displayPrompt ?? turn.prompt ?? "Chat",
                                        scale: metrics) {
                    if let report = turn.deSlopReport {
                        PrismDeSlopView(report: report)
                    } else {
                        PrismRichMarkdownView(segments: turn.segments, isRunning: false)
                    }
                }
            })
        }
        // A voice that cannot speak is hidden, never drawn as a dimmed speaker.
        if canListen {
            actions.append(ChatActionItem(id: id + ".listen", symbol: "speaker.wave.2", title: "Ouvir", color: PrismChatMode.web.color) { listen(text) })
        }
        actions.append(ChatActionItem(id: id + ".diagram", symbol: "wand.and.stars", title: "Ver em diagrama", color: PrismChatMode.visual.color,
                                      isDisabled: session.isRunning) { transform(.diagrama, text: text) })
        if text.count >= 140 {
            let isVisualOn = visualLensHistories[turn.id] != nil
            actions.append(.init(
                id: id + ".lenses",
                symbol: "square.grid.2x2",
                title: isVisualOn ? "Ocultar lentes" : "Lentes",
                color: MiniBoxTheme.signalGreen,
                isOn: isVisualOn
            ) {
                if isVisualOn {
                    visualLensHistories.removeValue(forKey: turn.id)
                } else {
                    let title = (turn.displayPrompt ?? turn.prompt ?? "Síntese visual").trimmingCharacters(in: .whitespacesAndNewlines)
                    let compiled = VisualSceneCompiler.compileTier0(title: title, body: text)
                    visualLensHistories[turn.id] = VisualSceneReframeHistory(current: compiled)
                }
            })
        }
        if PrismChatArtifact.isLong(turn) {
            // The whole answer as text on the stage. "Expandir" names only a visual's viewer.
            actions.append(.init(id: id + ".aside", symbol: "doc.plaintext", title: "Ler em página grande", color: prismAccent,
                                 isOn: session.studioID == .document(turn.id)) { session.studioID = .document(turn.id) })
        }
        actions += [
            ChatActionItem(id: id + ".retry", symbol: "arrow.clockwise", title: "Refazer", isDisabled: session.isRunning) { session.retryTurn(turn) },
            ChatActionItem(id: id + ".radar", symbol: "dot.radiowaves.left.and.right", title: "Mandar ao Radar",
                           color: MiniBoxTheme.PlaceAccent.radar.color) { sendTakeaway(turn) }
        ]
        if !session.isEphemeral {
            actions.append(.init(id: id + ".memory", symbol: "bookmark", title: "Salvar na memória", color: PrismChatMode.deep.color) {
                guard let snippet = turn.extractMemorySnippet() else { return }
                session.addMemoryNote(snippet)
                ToastHUD.shared.show(title: "Salvo na memória", symbolName: "bookmark.fill", accent: prismAccent)
            })
        }
        // The Estúdio's chat shows every answer as plain chat text, so it has no reading modes.
        let reading = turn.calmBrief == nil || session.imageStudio != nil ? [] : PrismReadingMode.allCases.map { mode in
            ChatActionItem(id: id + mode.rawValue, symbol: mode.symbolName, title: mode.label, hint: mode.description,
                           color: PrismChatMode.deep.color, isOn: readingMode == mode, isExclusive: true, calmWhenOn: true) { readingModeRaw = mode.rawValue }
        }
        // Resting icons use the secondary text ink (muted), so every action passes 4.5:1 without hover.
        let restingColor = isHovered ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            // Wraps in a narrow column (the Estúdio's drawer) instead of pushing past its edge.
            FlowWrapRow(spacing: metrics.space(6), alignment: .leading) {
                // One icon per piece, so even the icons wrap at 1.44× in a 360 pt window (W16K). The reading modes stay
                // one bar: their selection glides between them.
                FlowWrapRow(spacing: metrics.space(2), alignment: .leading) {
                    ForEach(actions) { item in
                        ChatGhostActionBar(groups: [[item]], hovered: $window.hoveredTool, iconSize: 28, restingForeground: restingColor)
                    }
                }
                if !reading.isEmpty {
                    ChatGhostActionBar(groups: [reading], hovered: $window.hoveredTool, iconSize: 28, restingForeground: restingColor)
                        .padding(.leading, metrics.space(4))
                }
                if isLatest {
                    // A clean gap, not a rule, separates "Continuar" from the icon row.
                    followUps(restingColor: restingColor).padding(.leading, metrics.space(6))
                }
            }
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: isHovered)
            if isLatest, turn.fallbackNotice == nil, let timing = turn.metrics ?? turn.speedLabel {
                Text(timing).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.faint).lineLimit(1)
            }
            if session.loadedFromCache, isLatest {
                Button { chat.show(chat.conversation(about: session.ingested, refresh: true), in: window) } label: {
                    Label("Resposta guardada. Refazer do zero", systemImage: "bolt.fill")
                }.buttonStyle(ChatActionButton())
            }
        }
    }

    private func followUps(restingColor: Color) -> some View {
        ChatFollowUpMenuButton(
            items: PrismFollowUp.all,
            isDisabled: session.isRunning,
            restingColor: restingColor,
            onSelect: run
        )
    }

    func run(_ item: PrismFollowUp) {
        session.commandText = ""
        session.run(tier: item.tier, instruction: item.prompt, displayPrompt: item.title, useWebSearch: item.web, includeVault: true)
    }

    /// The raw JSON of a structured answer never shows on screen.
    func isStreamingJSON(_ turn: PrismConversationTurn) -> Bool {
        guard turn.displayPrompt == PrismFollowUp.essentials || (turn.prompt == nil && turn.tier == .quickSummary) else { return false }
        let text = turn.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("{") || text.hasPrefix("```")
    }

}

private struct ChatFollowUpMenuButton: View {
    @Environment(\.miniboxScale) private var metrics
    let items: [PrismFollowUp]
    let isDisabled: Bool
    let restingColor: Color
    let onSelect: (PrismFollowUp) -> Void
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        Menu {
            ForEach(items) { item in Button(item.title) { onSelect(item) } }
        } label: {
            Label("Continuar", systemImage: "arrow.turn.down.right")
                .font(metrics.font(.callout).weight(.medium))
                .foregroundStyle(isHovering ? MiniBoxTheme.Obsidian.ink : restingColor)
                .padding(.horizontal, metrics.space(8))
                .frame(minHeight: metrics.controlHeight(28))
                .background(isHovering ? ChatStyle.hover : .clear, in: shape)
                .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1)
        .help("Uma segunda pergunta sobre esta resposta")
        .accessibilityLabel("Continuar")
        .accessibilityHint("Uma segunda pergunta sobre esta resposta")
        .onHover { isHovering = $0 }
    }
}

/// The question bubble on the right of the column. It keeps up to `indent` free on its left, but never more than a
/// quarter of the column, so a narrow window at 1.44× text still gives the words most of the line (W16K).
struct ChatBubbleRow: Layout {
    var indent: CGFloat

    /// The room left of the bubble in a column `width` wide.
    static func indent(_ indent: CGFloat, column width: CGFloat) -> CGFloat { min(indent, (width * 0.25).rounded()) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let bubble = subviews.first else { return .zero }
        guard let width = proposal.width, width.isFinite else {
            let size = bubble.sizeThatFits(.unspecified)
            return CGSize(width: size.width + indent, height: size.height)
        }
        let size = bubble.sizeThatFits(.init(width: max(0, width - Self.indent(indent, column: width)), height: nil))
        return CGSize(width: width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bubble = subviews.first else { return }
        let room = max(0, bounds.width - Self.indent(indent, column: bounds.width))
        let size = bubble.sizeThatFits(.init(width: room, height: nil))
        let width = min(size.width, room)
        bubble.place(at: CGPoint(x: bounds.maxX - width, y: bounds.minY), proposal: .init(width: width, height: size.height))
    }
}

struct FlowWrapRow: Layout {
    /// Where a row narrower than the bounds sits.
    enum RowAlignment { case leading, center }

    var spacing: CGFloat = MiniBoxTheme.Space.s2
    /// The Chat reads from the left edge, so its rows start there; the Estúdio's chip rows stay centered.
    var alignment: RowAlignment = .center

    /// The x where a row of `rowWidth` starts inside bounds that begin at `minX` and are `width` wide.
    static func rowStart(rowWidth: CGFloat, minX: CGFloat, width: CGFloat, alignment: RowAlignment) -> CGFloat {
        switch alignment {
        case .leading: minX
        case .center: minX + max(0, (width - rowWidth) / 2)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 520
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var widestRow: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: maxWidth, height: nil))
            if rowWidth > 0 && rowWidth + spacing + size.width > maxWidth {
                widestRow = max(widestRow, rowWidth)
                totalHeight += rowHeight + spacing
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth = rowWidth > 0 ? rowWidth + spacing + size.width : size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        widestRow = max(widestRow, rowWidth)
        totalHeight += rowHeight
        return CGSize(width: min(maxWidth, widestRow), height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var rows: [[(LayoutSubview, CGSize)]] = [[]]
        var currentWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: bounds.width, height: nil))
            if !rows[rows.count - 1].isEmpty && currentWidth + spacing + size.width > bounds.width {
                rows.append([(subview, size)])
                currentWidth = size.width
            } else {
                rows[rows.count - 1].append((subview, size))
                currentWidth = currentWidth > 0 ? currentWidth + spacing + size.width : size.width
            }
        }

        var y = bounds.minY
        for row in rows {
            let rowTotalWidth = row.reduce(CGFloat(0)) { $0 + $1.1.width } + CGFloat(max(0, row.count - 1)) * spacing
            let rowMaxHeight = row.map(\.1.height).max() ?? 0
            var x = Self.rowStart(rowWidth: rowTotalWidth, minX: bounds.minX, width: bounds.width, alignment: alignment)
            for (subview, size) in row {
                subview.place(
                    at: CGPoint(x: x, y: y + (rowMaxHeight - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += rowMaxHeight + spacing
        }
    }
}

/// The turn a search opened glows for a moment, so the eye finds the words.
struct ChatTurnFocusRing: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let focus: ChatTurnFocus?
    let turn: UUID
    @State private var isLit = false

    var body: some View {
        RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            .strokeBorder(prismAccent.opacity(isLit ? 0.7 : 0), lineWidth: 1.5)
            .padding(-metrics.space(8))
            .allowsHitTesting(false)
            .task(id: focus?.token) {
                guard focus?.turn == turn else { isLit = false; return }
                isLit = true
                try? await Task.sleep(for: .milliseconds(1600))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { isLit = false }
            }
    }
}
