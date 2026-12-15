import AppKit
import MiniBoxCore
import SwiftUI

/// A promoted reading follows its own item even as the main window changes selection.
struct TickerDesktopReading: View {
    let item: TickerItem
    let controller: TickerHUDController
    let palette: TickerHUDPalette

    @discardableResult
    static func show(item: TickerItem, controller: TickerHUDController, palette: TickerHUDPalette,
                     scale: MiniBoxScaleMetrics) -> FluidPanel {
        MiniBoxDesktopCard.show(id: item.id, key: "minibox.ticker.readingFrame", title: "Radar · " + item.source, scale: scale) {
            TickerDesktopReading(item: item, controller: controller, palette: palette)
        }
    }

    var body: some View {
        let current = controller.store.items.first { $0.id == item.id } ?? item
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 16) {
                TickerReadingView(item: current, controller: controller, palette: palette, scrollProxy: proxy, desktop: true)
                TickerConversationView(controller: controller, palette: palette, item: current)
                if current.interaction?.response != nil {
                    TickerDeliveryStatus(store: controller.store, palette: palette, item: current)
                }
            }
        }
        .buttonStyle(.plain)
        .tickerTheaterShortcut(controller, itemID: item.id)
    }
}

/// One message, from the headline to the rendered Markdown proof and structured cards.
/// The conversation about it comes after, in `TickerConversationView`.
struct TickerReadingView: View {
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    var scrollProxy: ScrollViewProxy? = nil
    var readingSpace: Namespace.ID?
    var desktop = false
    var suppressDetachedLens: FluidLensKind? = nil
    var suppressDecisionSheet: Bool = false
    /// Modo Livre supplies its own header.
    var calmAntiSlop: Bool = false
    var onOriginalExpandedChange: ((Bool) -> Void)? = nil
    /// Compact Modo Livre card with little height: the sentence playhead is hidden so its dots never clip.
    var isHeightConstrained: Bool = false
    @State private var hoveringSummary = false
    @State private var delta: MiniBoxStoryDiff?
    @State private var showUnchanged = false
    @State private var segments: [SentencePlayheadSegment] = []
    @State private var proof: SentenceProofAnchor?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var mode: TickerReadingMode { reader.mode(item) }
    private var showOriginalMarkdown: Bool { mode == .original }
    @State private var copied = false
    @State private var sceneHistory: VisualSceneReframeHistory?
    @State private var compiledSceneKey = ""

    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var reading: MiniBoxReading? { reader.reading(for: item) }
    private var canAnswer: Bool { item.isAnswerablePendingInteraction }

    private var richBody: String { item.reportBody }

    /// Teatro opens from the top bar of every Radar window and from ⌘⇧T, never from inside a reading: inside Teatro a
    /// pill here reopened Teatro and lost the depth and the question. Only a desk card, which has no top bar, keeps one.
    private var theaterAction: (() -> Void)? { Self.showsTheaterEntry(desktop: desktop) ? { controller.openTheater(item) } : nil }
    static func showsTheaterEntry(desktop: Bool) -> Bool { desktop }

    private var original: String {
        [item.text, item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n\n")
    }

    private var hasNonMockVisualOrReadOnlyBlocks: Bool {
        let hasBlocks = item.interaction?.blocks.contains(where: { !$0.isInput }) == true
        guard let v = item.visual else { return hasBlocks }
        let hasChart = v.series != nil && suppressDetachedLens != .chart
        let hasDiagram = v.diagramMermaid != nil && suppressDetachedLens != .diagram
        // Avoid duplicating KPI cards when living visual canvas or VetoPresentation already rendered structured metrics in calm mode.
        let showMetrics = !v.metrics.isEmpty && suppressDetachedLens != .metrics && !(calmAntiSlop && richBody.isEmpty && effectivePresentation != nil)
        let hasExtra = !v.timeline.isEmpty || !v.tags.isEmpty || v.imageURL != nil
        return hasBlocks || hasChart || hasDiagram || showMetrics || hasExtra
    }

    private var hasVisualOrReadOnlyBlocks: Bool {
        hasNonMockVisualOrReadOnlyBlocks
    }

    static func sandboxMock(from parsed: TickerParsedVisualMock) -> MiniBoxVisualMock? {
        let mappedVariants: [MiniBoxVisualMockVariant] = parsed.variants.compactMap { v in
            switch v.payload {
            case .html(let markup):
                return MiniBoxVisualMockVariant(id: v.id, label: v.label, kind: .html, content: markup, notes: v.notes)
            case .svg(let markup):
                return MiniBoxVisualMockVariant(id: v.id, label: v.label, kind: .svg, content: markup, notes: v.notes)
            case .imageBase64(let dataBase64, _, _):
                return MiniBoxVisualMockVariant(id: v.id, label: v.label, kind: .imageBase64, content: dataBase64, notes: v.notes)
            case .imageFile(let storedPath, _, _, _):
                return MiniBoxVisualMockVariant(id: v.id, label: v.label, kind: .imageFile, filePath: storedPath, notes: v.notes)
            }
        }
        guard (1...4).contains(mappedVariants.count) else { return nil }
        return MiniBoxVisualMock(
            reviewID: parsed.mockID,
            revision: 1,
            title: parsed.title,
            viewportWidth: parsed.viewport.width,
            viewportHeight: parsed.viewport.height,
            allowPins: parsed.allowPins,
            variants: mappedVariants
        )
    }

    static func pinsBinding(for draft: TickerDecisionSession.Draft, mock: MiniBoxVisualMock) -> Binding<[MiniBoxVisualPin]> {
        Binding<[MiniBoxVisualPin]>(
            get: {
                draft.visualPins.map { pin in
                    MiniBoxVisualPin(
                        id: "\(pin.variantID)-\(pin.number)",
                        number: pin.number,
                        variantID: pin.variantID,
                        xPct: pin.xPct * 100,
                        yPct: pin.yPct * 100,
                        viewportX: Int((pin.xPct * Double(mock.viewportWidth)).rounded()),
                        viewportY: Int((pin.yPct * Double(mock.viewportHeight)).rounded()),
                        note: pin.comment
                    )
                }
            },
            set: { updated in
                draft.visualPins = updated.map { pin in
                    TickerParsedVisualPin(
                        number: pin.number,
                        variantID: pin.variantID,
                        xPct: pin.xPct / 100.0,
                        yPct: pin.yPct / 100.0,
                        comment: pin.note
                    )
                }
            }
        )
    }

    static func decisionSheet(from parsed: TickerParsedDecisionSheet) -> MiniBoxDecisionSheet {
        MiniBoxDecisionSheet(
            title: parsed.title,
            summary: parsed.summary,
            preselectNormalRecommendations: parsed.preselectNormalRecommendations,
            items: parsed.items.map { item in
                MiniBoxDecisionItem(
                    id: item.id,
                    title: item.title,
                    recommendation: item.recommendation,
                    meaning: item.meaning,
                    ifAccept: item.ifAccept,
                    ifOpposite: item.ifOpposite,
                    acceptLabel: item.acceptLabel,
                    oppositeLabel: item.oppositeLabel,
                    stakes: item.stakes == .high ? .high : .normal,
                    evidence: item.evidence,
                    marksRecommendedTile: item.withoutRecommendation != true
                )
            }
        )
    }

    static func decisionAnswersBinding(for draft: TickerDecisionSession.Draft) -> Binding<[String: MiniBoxDecisionAnswer]> {
        Binding<[String: MiniBoxDecisionAnswer]>(
            get: {
                var out: [String: MiniBoxDecisionAnswer] = [:]
                for (id, ans) in draft.decisionAnswers {
                    let mappedChoice: MiniBoxDecisionChoice = switch ans.choice {
                    case .accept: .accept
                    case .opposite: .opposite
                    case .change: .change
                    }
                    out[id] = MiniBoxDecisionAnswer(choice: mappedChoice, note: ans.note)
                }
                return out
            },
            set: { updated in
                var out: [String: TickerDecisionItemAnswer] = [:]
                for (id, ans) in updated {
                    let mappedChoice: TickerDecisionChoice = switch ans.choice {
                    case .accept: .accept
                    case .opposite: .opposite
                    case .change: .change
                    }
                    out[id] = TickerDecisionItemAnswer(choice: mappedChoice, note: ans.note)
                }
                draft.decisionAnswers = out
                draft.commitFeedback = nil
            }
        )
    }

    /// A card that lists decisions in prose but has no native decision buttons: MiniBox shows them as a native sheet.
    @ViewBuilder
    private var passiveDecisionSection: some View {
        if !suppressDecisionSheet, let hint = TickerPassiveDecisionAdapter.analyze(item) {
            TickerConvertedDecisionsView(item: item, sheet: TickerPassiveDecisionAdapter.convertedSheet(for: hint),
                                         controller: controller, palette: palette, draft: store.decisions.draft(for: item))
        }
    }

    /// After the answer, the quiet line still says the sheet came from the agent's text.
    @ViewBuilder
    private var convertedAnsweredNotice: some View {
        if item.interaction?.response?.convertedDecisions.isEmpty == false {
            Text(TickerPassiveDecisionAdapter.convertedNotice(source: item.source))
                .font(metrics.font(11.5))
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var decisionSheetSection: some View {
        if !suppressDecisionSheet, let parsed = item.interaction?.decisionSheet {
            let draft = store.decisions.draft(for: item)
            let sheet = Self.decisionSheet(from: parsed)
            convertedAnsweredNotice
            MiniBoxDecisionSheetView(
                sheet: sheet,
                answers: Self.decisionAnswersBinding(for: draft),
                isTheaterMode: false,
                accent: controller.config.accentSwatch.color
            )
            .disabled(!canAnswer)
            .opacity(canAnswer ? 1.0 : 0.85)
        }
    }

    private var localPrototypeLinks: [MiniBoxLocalPrototypeLink] {
        guard item.visual?.visualMock == nil, item.isTrustedForLocalPrototype else { return [] }
        return MiniBoxLocalPrototypeDetector.extractLinks(
            urlString: item.urlString,
            details: item.details,
            fullContent: item.fullContent
        )
    }

    @ViewBuilder
    private var visualMockSection: some View {
        if let parsed = item.visual?.visualMock, let mock = Self.sandboxMock(from: parsed) {
            if suppressDetachedLens == .visualMock {
                detachedPrototypeNotice(
                    title: "Protótipo aberto ao lado (\(mock.variants.count) \(mock.variants.count == 1 ? "opção" : "opções"))",
                    symbol: "rectangle.on.rectangle.angled"
                )
            } else {
                let draft = store.decisions.draft(for: item)
                let selectedBinding = Binding<String>(
                    get: { draft.selectedVisualVariantID ?? mock.variants.first?.id ?? "" },
                    set: { draft.selectedVisualVariantID = $0 }
                )
                MiniBoxVisualMockReviewView(
                    mock: mock,
                    selectedVariantID: selectedBinding,
                    pins: Self.pinsBinding(for: draft, mock: mock),
                    isStageMode: false,
                    onToggleTheater: theaterAction
                )
            }
        }
    }

    @ViewBuilder
    private var localPrototypeSection: some View {
        let links = localPrototypeLinks
        if !links.isEmpty {
            if suppressDetachedLens == .localPrototype {
                detachedPrototypeNotice(
                    title: "Protótipo ao vivo aberto ao lado",
                    symbol: "globe"
                )
            } else {
                MiniBoxLocalPrototypeStageView(
                    links: links,
                    onOpenExternal: { NSWorkspace.shared.open($0) },
                    onToggleTheater: theaterAction
                )
            }
        }
    }

    private func detachedPrototypeNotice(title: String, symbol: String) -> some View {
        HStack(spacing: metrics.space(8)) {
            Image(systemName: symbol)
                .font(metrics.iconFont(12, weight: .semibold))
                .foregroundStyle(RadarGlass.metric)
            Text(title)
                .font(metrics.font(12, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
            Spacer(minLength: 0)
            if let theaterAction {
                Button(action: theaterAction) {
                    Label(TickerTheaterEntry.title, systemImage: TickerTheaterEntry.symbol)
                        .font(metrics.font(11.5, weight: .semibold))
                        .foregroundStyle(RadarGlass.metric)
                        .padding(.horizontal, metrics.space(9))
                        .padding(.vertical, metrics.space(4))
                        .background(RadarGlass.metric.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, metrics.space(12))
        .padding(.vertical, metrics.space(8))
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .strokeBorder(RadarGlass.metric.opacity(0.25), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
    }

    private var compiledVisualScene: VisualSceneCompilationResult? {
        guard !richBody.isEmpty, compiledSceneKey == TickerReader.key(item) else { return nil }
        return sceneHistory?.current
    }

    private var shouldShowLivingVisualCanvas: Bool {
        guard let result = compiledVisualScene, result.metrics.passesAntiSlopGate else { return false }
        if !result.spec.contradictions.isEmpty || !result.spec.partialWarnings.isEmpty { return true }
        if result.spec.suggestedLenses.count >= 2 { return true }
        return result.spec.blocks.contains { block in
            switch block.kind {
            case .deltaStrip, .exceptionMatrix, .magnitudeBars, .quadrant2D, .stageSpine, .flowGraph,
                 .scoreRing, .choiceCards, .stepTrack:
                return true
            case .evidenceClaims:
                return false
            }
        }
    }

    @ViewBuilder
    private var livingVisualCanvasSection: some View {
        if shouldShowLivingVisualCanvas, let current = compiledVisualScene {
            let draft = store.decisions.draft(for: item)
            MiniBoxVisualCanvasView(
                spec: Self.canvasSpec(current.spec, readingHeadline: headlineText, calm: calmAntiSlop),
                document: current.document,
                activeLens: current.activeLens,
                canUndoReframe: sceneHistory?.canUndo == true,
                isTheaterMode: false,
                accent: controller.config.accentSwatch.color,
                onSelectLens: { lens in
                    var history = sceneHistory ?? VisualSceneReframeHistory(current: current)
                    history.selectLens(lens)
                    compiledSceneKey = TickerReader.key(item)
                    sceneHistory = history
                },
                onUndoReframe: {
                    var history = sceneHistory ?? VisualSceneReframeHistory(current: current)
                    _ = history.undo()
                    compiledSceneKey = TickerReader.key(item)
                    sceneHistory = history
                },
                onToggleTheater: theaterAction,
                onAskFollowUp: { excerpt in
                    let prefix = draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let quote = "Sobre este trecho: \"\(excerpt)\" — "
                    draft.inputText = prefix.isEmpty ? quote : (prefix + "\n" + quote)
                }
            )
            .environment(\.miniboxCanvasAnswer, controller.visualCanvasAnswer(for: item, draft: draft,
                                                                              animation: reduceMotion ? nil : MiniBoxTheme.Motion.settle))
        }
    }

    /// The reading view already shows the headline in 24 pt. The canvas repeats it above its lens switcher
    /// (Barras / Frases / Teatro) only when it says something new; in Modo Livre it never repeats.
    static func canvasSpec(_ spec: VisualSceneSpec, readingHeadline: String, calm: Bool) -> VisualSceneSpec {
        let normalize = { (text: String) in
            text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
        }
        guard calm || normalize(spec.headline) == normalize(readingHeadline) else { return spec }
        var calmSpec = spec
        calmSpec.headline = ""
        return calmSpec
    }

    private var hasInputBlocks: Bool {
        item.interaction?.blocks.contains(where: \.isInput) == true
    }

    private var effectivePresentation: VetoPresentation? {
        if let compiled = reading?.presentation, compiled.hasStructuredBody {
            return compiled
        }
        if let facts = reading?.facts, !facts.isEmpty {
            return VetoPresentation(
                kind: canAnswer ? .decision : .brief,
                facts: facts.map { .init(name: $0.name, value: $0.value) }
            )
        }
        return nil
    }

    private var needsDecisionWithoutRemoteActions: Bool {
        guard item.streamID != nil else { return false }
        let hasInteractiveActions = item.interaction?.actions.isEmpty == false
        guard !hasInteractiveActions else { return false }
        let hay = [item.text, item.details ?? "", item.fullContent ?? ""].joined(separator: " ").uppercased()
        if hay.contains("PENDING APPROVAL: NONE") || hay.contains("PENDING APPROVAL: 0") || hay.contains("AGUARDANDO APROVAÇÃO: 0") {
            return false
        }
        return hay.contains("[NEEDS DECISION]")
            || hay.contains("NEEDS DECISION")
            || hay.contains("[ACTION NEEDED]")
            || hay.contains("ACTION NEEDED")
            || hay.contains("PENDING APPROVAL")
            || hay.contains("PRECISA DE DECISÃO")
            || hay.contains("AGUARDANDO APROVAÇÃO")
    }

    @ViewBuilder
    private var missingRemote2WayNotice: some View {
        // The passive decision banner already explains the missing buttons; one notice is enough.
        if needsDecisionWithoutRemoteActions, TickerPassiveDecisionAdapter.analyze(item) == nil {
            HStack(alignment: .top, spacing: metrics.space(8)) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(metrics.iconFont(12, weight: .semibold))
                    .foregroundStyle(RadarGlass.amber)
                    .padding(.top, 2)
                Text("Este alerta de \(item.source) chegou só como aviso, sem botões de decisão.")
                    .font(metrics.font(12, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, metrics.space(12))
            .padding(.vertical, metrics.space(9))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RadarGlass.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                    .strokeBorder(RadarGlass.amber.opacity(0.32), lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
        }
    }

    private var showFullReport: Bool { showOriginalMarkdown && (delta == nil || showUnchanged) }

    @ViewBuilder private var storyHeader: some View {
        let stories = controller.storyController
        if let story = stories.story(for: item.id) {
            let showsSwitcher = story.substantiveEventIDs.count > 1
            // The ×N fold badge shows even when the story has one branch, so Leitura matches the Radar row.
            if showsSwitcher || story.noiseFoldBadge != nil {
                HStack(spacing: metrics.space(8)) {
                    if let badge = story.noiseFoldBadge {
                        noiseFoldBadge(badge, folded: story.foldedEventIDs.count)
                    }
                    if showsSwitcher {
                        let branches = stories.pendingBranches(for: story.id)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: metrics.space(6)) {
                                ForEach(branches) { branch in
                                    storyButton(branch.eventID, title: branch.title)
                                }
                                ForEach(story.events.filter { !$0.hasPendingDecision && !story.foldedEventIDs.contains($0.id) }) { event in
                                    storyButton(event.id, title: event.title)
                                }
                            }
                        }
                    }
                }
            }
        }
        if let delta, showOriginalMarkdown {
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                Button { showUnchanged.toggle() } label: {
                    Label(showUnchanged ? "Só o que mudou" : "O que mudou",
                          systemImage: showUnchanged ? "chevron.up" : "chevron.down")
                        .font(metrics.font(.callout).weight(.semibold))
                }
                .help(showUnchanged ? "Ocultar texto anterior" : "Mostrar relatório completo")
                if delta.priorityEscalated { Text("Prioridade aumentou") }
                if !delta.newDecisionBranches.isEmpty { Text("Novas decisões: \(delta.newDecisionBranches.count)") }
                Text(verbatim: delta.addedLines.joined(separator: "\n")).textSelection(.enabled)
            }
            .font(metrics.font(.callout))
            .padding(metrics.space(10)).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.line, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card)))
        }
    }

    private func noiseFoldBadge(_ badge: String, folded: Int) -> some View {
        let label = folded == 1 ? "1 aviso repetido agrupado" : "\(folded) avisos repetidos agrupados"
        return Text(badge)
            .font(metrics.font(11.5, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(palette.secondaryText)
            .padding(.horizontal, metrics.space(8))
            .frame(minHeight: metrics.controlHeight(24))
            .background(palette.line, in: Capsule())
            .fixedSize()
            .help(label)
            .accessibilityLabel(label)
    }

    @ViewBuilder private func storyButton(_ eventID: String, title: String) -> some View {
        if let id = UUID(uuidString: eventID), let target = store.activeItems.first(where: { $0.id == id }) {
            Button { controller.open(target) } label: {
                Text(title).lineLimit(1).frame(maxWidth: metrics.space(220))
                    .padding(.horizontal, metrics.space(10)).frame(minHeight: metrics.controlHeight(28))
                    .background(id == item.id ? palette.raised : palette.line, in: Capsule())
            }
            .font(metrics.font(.callout)).buttonStyle(.plain).help(title)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(14)) {
            highlights
            if showFullReport { document }
            if mode == .summary || mode == .original { attachments }
            else if mode == .decision { decisionSheetSection; passiveDecisionSection }
        }
        .foregroundStyle(palette.primaryText)
        .onChange(of: showOriginalMarkdown) { _, value in
            if value { showUnchanged = true }
            onOriginalExpandedChange?(value)
        }
        .task(id: TickerReader.key(item)) {
            await reader.prepare(item)
            guard !Task.isCancelled else { return }
            compileVisualSceneIfNeeded()
            guard !reader.hasFailed(item) else { return }
            let items = controller.displayItems
            guard let current = items.firstIndex(where: { $0.id == item.id }) else { return }
            for next in items.dropFirst(current + 1).prefix(2) {
                guard !Task.isCancelled else { return }
                await reader.prepare(next, idle: true)
            }
        }
        .onChange(of: perspective) { _, lens in applyPerspective(lens) }
        .task(id: TickerReader.key(item)) {
            reader.read(item, prioritize: true)
            let stories = controller.storyController
            await stories.update(controller.visibleItems)
            guard !Task.isCancelled else { return }
            delta = nil
            showUnchanged = true
            proof = nil
            if let story = stories.story(for: item.id) {
                let changes = stories.baselineDiff(for: story.id)
                delta = changes?.hasMaterialChange == true ? changes : nil
                if controller.state.isUserEditing, controller.state.selectedItemID == item.id { stories.markSeen(story) }
            }
            // A lens remembered for this sender used to open the whole original on every card (W16X). Only a lens
            // said aloud for this card applies on open; the original stays one click away.
            if let live = controller.handsFree.activePerspectives[item.id] { applyPerspective(live) }
        }
        .task(id: showFullReport ? TickerReader.key(item) : nil) {
            guard showFullReport else { return }
            let digest = reader.digest(for: item)
            // The section outline replaces the sentence scrubber for structured documents.
            let structured = digest?.hasOutline == true || digest?.hasTable == true
                || richBody.contains("```") || richBody.contains("~~~")
                || reader.index(item).chapters.contains { $0.compactCode != nil }
            if !structured {
                segments = SentencePlayheadExtractor.extract(title: item.text, summary: reading?.sentence,
                                                              details: item.details, fullContent: item.fullContent)
            } else {
                segments = []
            }
            compileVisualSceneIfNeeded()
            if mode == .original { applyPerspective(perspective) }
        }
    }

    /// Builds the visual canvas once per report version, so the Resumo can show it without opening the Original.
    private func compileVisualSceneIfNeeded() {
        let key = TickerReader.key(item)
        guard compiledSceneKey != key, !richBody.isEmpty else { return }
        // A document table already has its own complete, navigable rendering.
        guard reader.digest(for: item)?.hasTable != true,
              !reader.index(item).chapters.contains(where: { $0.compactCode != nil }) else { return }
        compiledSceneKey = key
        sceneHistory = VisualSceneReframeHistory(current: VisualSceneCompiler.compileTier0(title: headlineText, body: richBody))
    }

    /// W16X: a card with a body or a question opens on step 1, the brief. The chapters (step 2) and the original
    /// (step 3) show only when asked for. A bare note is its own headline and has no steps.
    private var showsSteps: Bool { !richBody.isEmpty || item.interaction != nil }
    private var step: TickerReadingStep { showsSteps ? reader.step(item) : .context }

    private func choose(_ next: TickerReadingStep) {
        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { reader.setStep(next, for: item) }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: metrics.space(isGlass ? 6 : 12)) {
            summary
                .contentShape(Rectangle())
                .onHover { hoveringSummary = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveringSummary)
            if showsSteps {
                TickerReadingBriefView(brief: TickerReadingBrief.make(for: item, reading: reading, digest: reader.digest(for: item)))
                    .padding(.top, metrics.space(4))
                TickerReadingStepButtons(step: step, hasOriginal: !richBody.isEmpty, choose: choose)
            }
            if step >= .context {
                // The animated cards (Placar, Decisão, Passos and the other lenses) open with "Mais contexto".
                if mode == .summary { livingVisualCanvasSection }
                if TickerReadingMode.summary.available(for: item) {
                    TickerReadingLayers(item: item, controller: controller, proxy: scrollProxy, desktop: desktop)
                        .id(TickerReader.key(item))
                }
            }
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                missingRemote2WayNotice
                if canAnswer { missing }
                if richBody.isEmpty, mode == .summary, item.interaction != nil || item.visual != nil {
                    if calmAntiSlop, item.interaction?.decisionSheet == nil, let presentation = effectivePresentation {
                        VetoPresentationView(presentation: presentation, palette: palette)
                    } else if let facts = reading?.facts, !facts.isEmpty {
                        factGrid(facts)
                    }
                }
                if hasInputBlocks {
                    TickerDynamicCardView(item: item, style: palette.visualStyle, store: store, section: .inputsOnly)
                }
                storyHeader
            }
        }
    }

    private var document: some View {
        VStack(alignment: .leading, spacing: metrics.space(14)) {
            if Self.showsSentencePlayhead(segmentCount: segments.count, perspective: perspective,
                                          showFullReport: showFullReport, isHeightConstrained: isHeightConstrained) {
                TickerSentencePlayheadView(segments: segments, highlightedProof: proof) { proof = $0 }
                    .id(TickerReader.key(item))
                if let proof { proofStrip(proof) }
            }
            if perspective == .sentences, !segments.isEmpty {
                sentencesLens
            } else {
                let index = reader.index(item)
                ForEach(index.chapters) { chapter in
                    TickerReadingPassage(markdown: index.markdown(chapter, full: true))
                        .id("chapter-\(chapter.id)")
                        .onGeometryChange(for: Bool.self) { proxy in
                            let frame = proxy.frame(in: .scrollView)
                            return frame.minY <= 100 && frame.maxY > 100
                        } action: { visible in
                            if visible { reader.visit(item, chapter: chapter.id) }
                        }
                }
            }
            livingVisualCanvasSection
        }
    }

    @ViewBuilder private var attachments: some View {
        decisionSheetSection
        passiveDecisionSection
        visualMockSection
        localPrototypeSection
        if hasVisualOrReadOnlyBlocks {
            TickerDynamicCardView(item: item, style: palette.visualStyle, store: store,
                                  section: .evidenceOnly, suppressDetachedLens: suppressDetachedLens)
        }
    }

    // MARK: - Voice-to-Lens perspective

    /// The live voice lens, or the remembered one for this sender and report kind.
    private var perspective: VisualLensPerspective? { controller.handsFree.effectivePerspective(for: item) }

    /// The dots need 4 sentences to mean something, add nothing when "Frases" already lists them,
    /// and clip when a compact card has no height to spare.
    static func showsSentencePlayhead(segmentCount: Int, perspective: VisualLensPerspective?,
                                      showFullReport: Bool, isHeightConstrained: Bool) -> Bool {
        showFullReport && segmentCount >= 4 && perspective != .sentences && !isHeightConstrained
    }

    /// The canvas lens for a voice lens, used only when the compiled scene offers it.
    static func canvasLens(for perspective: VisualLensPerspective) -> VisualLensID? {
        switch perspective {
        case .table, .compare: .compare
        case .bars: .bars
        case .timeline, .diagram: .spine
        case .risks: .matrix
        case .diff, .sentences, .theater, .original: nil
        }
    }

    /// Applies a voice or remembered lens; a lens the card cannot show leaves the automatic view in place.
    private func applyPerspective(_ lens: VisualLensPerspective?) {
        guard let lens else { return }
        if !richBody.isEmpty, !showOriginalMarkdown {
            reader.select(.original, for: item)
            showUnchanged = true
        }
        switch lens {
        case .original: showUnchanged = true
        case .sentences:
            showUnchanged = true
            if segments.isEmpty {
                segments = SentencePlayheadExtractor.extract(title: item.text, summary: reading?.sentence,
                                                              details: item.details, fullContent: item.fullContent)
            }
        case .diff:
            showUnchanged = false
        default:
            guard let target = Self.canvasLens(for: lens), let current = compiledVisualScene,
                  current.spec.suggestedLenses.contains(where: { $0.id == target }),
                  current.activeLens != target else { return }
            var history = sceneHistory ?? VisualSceneReframeHistory(current: current)
            history.selectLens(target)
            sceneHistory = history
        }
    }

    /// "Frases" lens: the sender's own sentences, one per line, in reading order.
    private var sentencesLens: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            // Markdown markers stay in the source; the reader sees the sentence only.
            let readable = segments.map { MiniBoxPlainText.line($0.sentence) }.filter { !$0.isEmpty }
            ForEach(Array(readable.enumerated()), id: \.offset) { index, sentence in
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(10)) {
                    Text("\(index + 1)")
                        .font(metrics.font(11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.tertiaryText)
                        .frame(minWidth: metrics.space(16), alignment: .trailing)
                    Text(sentence)
                        .font(metrics.font(14, weight: .regular))
                        .foregroundStyle(palette.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Frases do relatório")
    }

    /// The exact source sentence under the playhead, tinted so the eye finds the proof at once.
    private func proofStrip(_ anchor: SentenceProofAnchor) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        return HStack(alignment: .top, spacing: metrics.space(10)) {
            Rectangle()
                .fill(RadarGlass.amber)
                .frame(width: 2)
            VStack(alignment: .leading, spacing: metrics.space(4)) {
                Text(Self.proofFieldLabel(anchor.field))
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(palette.tertiaryText)
                Text(verbatim: MiniBoxPlainText.line(anchor.quote))
                    .font(metrics.font(13.5, weight: .medium))
                    .foregroundStyle(palette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, metrics.space(8))
        .padding(.trailing, metrics.space(10))
        .background(RadarGlass.amber.opacity(0.10), in: shape)
        .clipShape(shape)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Trecho de origem: \(MiniBoxPlainText.line(anchor.quote))")
    }

    static func proofFieldLabel(_ field: SentenceProofAnchor.Field) -> String {
        switch field {
        case .title: "Título"
        case .summary: "Resumo"
        case .details: "Detalhes"
        case .fullContent: "Relatório completo"
        }
    }

    // MARK: - What matters

    /// For a bare note the original headline is the entire message.
    private var headlineText: String {
        if richBody.isEmpty, item.interaction == nil { return item.text }
        return controller.engine.cleanLayer1Title(for: item, followsThread: false)
    }

    private var summary: some View {
        let isQuestion = item.interaction != nil
        let headline = TickerReadingIndex.plain(headlineText)
        return VStack(alignment: .leading, spacing: metrics.space(4)) {
            if !calmAntiSlop {
                HStack(spacing: metrics.space(6)) {
                    if isGlass {
                        let placement = reader.placement(item)
                        Circle().fill(placement == .needsYou ? RadarGlass.edge : placement.color)
                            .frame(width: 10, height: 10).radarTransition(item.id, in: readingSpace)
                    }
                    // W16X: "quem · de onde · quando", the same line as on the Foco cards.
                    TickerCardOriginView(item: item, size: 13, color: palette.secondaryText)
                    if canAnswer {
                        Text("Precisa de você").foregroundStyle(RadarGlass.amber).fixedSize()
                    }
                    if item.streamID != nil, !canAnswer, item.hasPendingInteraction {
                        Text("Pede confirmação")
                            .font(metrics.font(10.5, weight: .semibold))
                            .foregroundStyle(RadarGlass.metric)
                            .padding(.horizontal, metrics.space(7))
                            .padding(.vertical, metrics.space(2))
                            .background(RadarGlass.metric.opacity(0.14), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if !isQuestion && reader.placement(item) == .goodToKnow {
                        Button {
                            let rule = reader.filterSimilar(to: item)
                            ToastHUD.shared.show(
                                title: "Regra salva no filtro",
                                subtitle: rule.text,
                                symbolName: "line.3.horizontal.decrease.circle",
                                accent: RadarGlass.amber
                            )
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease").frame(width: 30, height: 30)
                        }
                        .foregroundStyle(palette.tertiaryText)
                        .miniBoxIconLabel(name: "Filtrar mensagens parecidas", side: .bottom)
                    }
                    Button {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(original, forType: .string)
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 30, height: 30)
                    }.miniBoxIconLabel(name: copied ? "Copiado" : "Copiar mensagem", side: .bottom)
                    // A desk card is glass too, but has no place bar: it keeps its own Arquivar and source tools.
                    if isGlass && !desktop {
                        TickerCardSourceTools(controller: controller, item: item)
                            .opacity(hoveringSummary ? 1 : 0)
                            .allowsHitTesting(hoveringSummary)
                            .accessibilityHidden(false)
                    } else {
                        Button { controller.archiveItem(item) } label: { Label("Arquivar", systemImage: "archivebox") }
                            .foregroundStyle(palette.tertiaryText).miniBoxTooltip("Arquivar · E", side: .bottom)
                    }
                }
                .font(metrics.font(.caption))
            }
            HStack(alignment: .top) {
                Text(headline)
                    .font(metrics.font(24, weight: .semibold, design: controller.config.fontStyle.fontDesign))
                    .tracking(-0.4)
                    .lineLimit(richBody.isEmpty && item.interaction == nil ? nil : 2).minimumScaleFactor(0.78)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
                if !isGlass || desktop { TickerCardSourceTools(controller: controller, item: item) }
            }
            // With steps the brief says what happened; the lead sentence would only repeat it.
            if !showsSteps, mode == .summary, !richBody.isEmpty, let digest = reader.digest(for: item) {
                let index = reader.index(item)
                let lead = index.extract.sentence
                let text = digest.sentence == headline || digest.sentence.isEmpty ? lead : digest.sentence
                if !lead.isEmpty, lead != headline, index.chapters.first?.technical != true {
                    Text(text).font(metrics.font(18)).foregroundStyle(RadarGlass.secondary)
                        .lineLimit(2, reservesSpace: true).minimumScaleFactor(0.93).contentTransition(.opacity)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: text)
                }
            }
            if reader.placement(item) == .filtered {
                HStack(spacing: metrics.space(8)) {
                    Label(reader.filterExplanation(item), systemImage: "line.3.horizontal.decrease")
                        .foregroundStyle(RadarGlass.filtered).textSelection(.enabled)
                    TickerPill(title: "Mostrar") { reader.setRescued(true, item) }
                }.font(metrics.font(.caption)).foregroundStyle(palette.secondaryText)
            }
        }
    }

    /// Plain rows split by `white 0.07` hairlines: label in faint `#9AA3B2`, value in ink, medium, monospaced digits.
    private func factGrid(_ facts: [MiniBoxReading.Fact]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: metrics.space(16), verticalSpacing: metrics.space(8)) {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                if index > 0 {
                    Rectangle().fill(palette.line).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                }
                GridRow {
                    Text(fact.name).foregroundStyle(palette.tertiaryText)
                    Text(fact.value).fontWeight(.medium).monospacedDigit().foregroundStyle(RadarGlass.metric)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(metrics.font(13.5))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var missing: some View {
        let gaps = reading?.missing ?? []
        if controller.lacksContext(item) {
            VStack(alignment: .leading, spacing: metrics.space(3)) {
                Text(gaps.isEmpty ? "\(item.source) mandou só a pergunta, sem contexto." : "Falta: " + gaps.joined(separator: " · "))
                    .foregroundStyle(RadarGlass.amber)
                if reader.hasAsked(item) { Text("Sua IA já pediu para \(item.source).").foregroundStyle(palette.secondaryText) }
            }.font(metrics.font(.callout)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension TickerHUDController {
    /// The answers the Decisão lens may send for this card, or nil for a report, which asks nothing.
    func visualCanvasAnswer(for item: TickerItem, draft: TickerDecisionSession.Draft, animation: Animation?) -> VisualCanvasAnswer? {
        guard item.isAnswerablePendingInteraction, let actions = item.interaction?.actions, !actions.isEmpty else { return nil }
        return VisualCanvasAnswer(choices: actions.map { .init(id: $0.id, label: $0.label) }) { [weak self] id in
            self?.answerFromVisual(id, for: item, draft: draft, animation: animation)
        }
    }

    /// An answer chosen in the visual canvas takes the path of the card's own buttons: an answer that needs a note
    /// or a confirmation waits in the answer bar, and a plain choice gets the undo window before it is sent.
    @discardableResult
    func answerFromVisual(_ actionID: String, for item: TickerItem, draft: TickerDecisionSession.Draft,
                          animation: Animation? = nil) -> Bool {
        guard item.isAnswerablePendingInteraction, !draft.isSuperseded, !draft.isSendingRemote,
              let action = item.interaction?.actions.first(where: { $0.id == actionID }) else { return false }
        if action.requiresInput {
            draft.pendingInputActionID = action.id
            return true
        }
        if action.requiresConfirmation || item.streamID != nil {
            draft.prepare(.init(actionID: action.id, note: draft.inputText, confidenceLabel: ""), for: item)
            return true
        }
        if scheduleChoice(action, for: item, draft: draft, confirmed: false, animation: animation) { return true }
        commitChoice(action, for: item, draft: draft)
        return true
    }
}

