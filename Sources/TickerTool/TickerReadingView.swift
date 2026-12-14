import AppKit
import MiniBoxCore
import SwiftUI

/// One message, from the headline to the rendered Markdown proof and structured cards.
/// The conversation about it comes after, in `TickerConversationView`.
struct TickerReadingView: View {
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    var suppressDetachedLens: FluidLensKind? = nil
    var suppressDecisionSheet: Bool = false
    /// Modo Livre calm anti-slop mode: renders the compiled `VetoPresentation` first and collapses raw sender prose behind "Original".
    var calmAntiSlop: Bool = false
    var onOriginalExpandedChange: ((Bool) -> Void)? = nil
    /// Compact Modo Livre card with little height: the sentence playhead is hidden so its dots never clip.
    var isHeightConstrained: Bool = false
    @State private var delta: MiniBoxStoryDiff?
    @State private var showUnchanged = false
    @State private var segments: [SentencePlayheadSegment] = []
    @State private var proof: SentenceProofAnchor?
    @State private var showRawSource = false
    @State private var showOriginalMarkdown = false
    @State private var copied = false
    @State private var sceneHistory: VisualSceneReframeHistory?
    @State private var compiledSceneKey = ""

    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var reading: MiniBoxReading? { reader.reading(for: item) }
    private var canAnswer: Bool { item.isAnswerablePendingInteraction }

    private var richBody: String {
        let title = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let details = item.details?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let full = item.fullContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var parts: [String] = []
        if !details.isEmpty, details != title, !full.contains(details) {
            parts.append(details)
        }
        if !full.isEmpty, full != title {
            parts.append(full)
        }
        return parts.joined(separator: "\n\n")
    }

    private var original: String {
        [item.text, item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n\n")
    }

    private var hasNonMockVisualOrReadOnlyBlocks: Bool {
        let hasBlocks = item.interaction?.blocks.contains(where: { !$0.isInput }) == true
        guard let v = item.visual else { return hasBlocks }
        let hasChart = v.series != nil && suppressDetachedLens != .chart
        let hasDiagram = v.diagramMermaid != nil && suppressDetachedLens != .diagram
        // Avoid duplicating KPI cards when living visual canvas or VetoPresentation already rendered structured metrics in calm mode.
        let showMetrics = !v.metrics.isEmpty && suppressDetachedLens != .metrics && !(calmAntiSlop && (shouldShowLivingVisualCanvas || effectivePresentation != nil))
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
                    evidence: item.evidence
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

    /// A card that lists decisions in prose but has no native decision buttons.
    @ViewBuilder
    private var passiveDecisionSection: some View {
        if !suppressDecisionSheet, let hint = TickerPassiveDecisionAdapter.analyze(item) {
            TickerPassiveDecisionAdapterView(hint: hint, source: item.source, palette: palette) { reply in
                store.decisions.draft(for: item).inputText = reply
            }
        }
    }

    @ViewBuilder
    private var decisionSheetSection: some View {
        if !suppressDecisionSheet, let parsed = item.interaction?.decisionSheet {
            let draft = store.decisions.draft(for: item)
            let sheet = Self.decisionSheet(from: parsed)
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
                    title: "Protótipo aberto na Lente ao lado (\(mock.variants.count) \(mock.variants.count == 1 ? "opção" : "opções"))",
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
                    onToggleTheater: {
                        TickerTheaterWindowController.shared.open(item: item, controller: controller)
                    }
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
                    title: "Protótipo ao vivo aberto na Lente ao lado",
                    symbol: "globe"
                )
            } else {
                MiniBoxLocalPrototypeStageView(
                    links: links,
                    onOpenExternal: { NSWorkspace.shared.open($0) },
                    onToggleTheater: {
                        TickerTheaterWindowController.shared.open(item: item, controller: controller)
                    }
                )
            }
        }
    }

    private func detachedPrototypeNotice(title: String, symbol: String) -> some View {
        HStack(spacing: metrics.space(8)) {
            Image(systemName: symbol)
                .font(.system(size: metrics.icon(12), weight: .semibold))
                .foregroundStyle(MiniBoxTheme.signalGreen)
            Text(title)
                .font(metrics.font(12, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
            Spacer(minLength: 0)
            Button {
                TickerTheaterWindowController.shared.open(item: item, controller: controller)
            } label: {
                Label("Teatro", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(metrics.font(11.5, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                    .padding(.horizontal, metrics.space(9))
                    .padding(.vertical, metrics.space(4))
                    .background(MiniBoxTheme.signalGreen.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, metrics.space(12))
        .padding(.vertical, metrics.space(8))
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
                .strokeBorder(MiniBoxTheme.signalGreen.opacity(0.25), lineWidth: 0.75)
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
            case .deltaStrip, .exceptionMatrix, .magnitudeBars, .quadrant2D, .stageSpine, .flowGraph:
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
                onToggleTheater: {
                    TickerTheaterWindowController.shared.open(item: item, controller: controller)
                },
                onAskFollowUp: { excerpt in
                    let prefix = draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let quote = "Sobre este trecho: \"\(excerpt)\" — "
                    draft.inputText = prefix.isEmpty ? quote : (prefix + "\n" + quote)
                }
            )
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
        guard !richBody.isEmpty else { return nil }
        let title = controller.engine.cleanLayer1Title(for: item, followsThread: false)
        let synth = VetoPresentationCompiler.synthesizeDeterministic(title: title, body: richBody, isDecision: canAnswer)
        return synth.hasStructuredBody ? synth : nil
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
                    .font(.system(size: metrics.icon(12), weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.signalAmber)
                    .padding(.top, 2)
                Text("Este alerta de \(item.source) chegou só como aviso, sem botões de decisão.")
                    .font(metrics.font(12, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, metrics.space(12))
            .padding(.vertical, metrics.space(9))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MiniBoxTheme.signalAmber.opacity(0.10), in: RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
                    .strokeBorder(MiniBoxTheme.signalAmber.opacity(0.32), lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
        }
    }

    private var showFullReport: Bool { delta == nil || showUnchanged }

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
        if let delta {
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
            .background(palette.line, in: RoundedRectangle(cornerRadius: metrics.corner(10)))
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
        VStack(alignment: .leading, spacing: metrics.space(calmAntiSlop ? 16 : 14)) {
            storyHeader
            summary
            if Self.showsSentencePlayhead(segmentCount: segments.count, perspective: perspective,
                                          showFullReport: showFullReport, isHeightConstrained: isHeightConstrained) {
                TickerSentencePlayheadView(segments: segments, highlightedProof: proof) { proof = $0 }
                    .id(TickerReader.key(item))
                if let proof {
                    proofStrip(proof)
                }
            }
            if perspective == .sentences, !segments.isEmpty {
                sentencesLens
            }
            missingRemote2WayNotice
            if calmAntiSlop {
                if canAnswer { missing }
                decisionSheetSection
                passiveDecisionSection
                visualMockSection
                localPrototypeSection
                if shouldShowLivingVisualCanvas {
                    livingVisualCanvasSection
                } else if item.interaction?.decisionSheet == nil, let presentation = effectivePresentation {
                    VetoPresentationView(presentation: presentation, palette: palette)
                }
                if hasVisualOrReadOnlyBlocks {
                    TickerDynamicCardView(
                        item: item,
                        style: palette.visualStyle,
                        store: store,
                        section: .evidenceOnly,
                        suppressDetachedLens: suppressDetachedLens
                    )
                }
                if hasInputBlocks {
                    TickerDynamicCardView(item: item, style: palette.visualStyle, store: store, section: .inputsOnly)
                }
                if showFullReport { calmOriginalDisclosure }
            } else {
                if richBody.isEmpty, let facts = reading?.facts, !facts.isEmpty {
                    factGrid(facts)
                }
                if canAnswer { missing }
                decisionSheetSection
                passiveDecisionSection
                visualMockSection
                localPrototypeSection
                if shouldShowLivingVisualCanvas {
                    livingVisualCanvasSection
                }
                // Natural top-to-bottom page flow: visual evidence -> Markdown page -> interactive inputs above buttons.
                if hasVisualOrReadOnlyBlocks {
                    TickerDynamicCardView(
                        item: item,
                        style: palette.visualStyle,
                        store: store,
                        section: .evidenceOnly,
                        suppressDetachedLens: suppressDetachedLens
                    )
                }
                if showFullReport, !richBody.isEmpty {
                    renderedBody
                }
                if hasInputBlocks {
                    TickerDynamicCardView(item: item, style: palette.visualStyle, store: store, section: .inputsOnly)
                }
                footerTools
            }
        }
        .foregroundStyle(palette.primaryText)
        .onChange(of: perspective) { _, lens in applyPerspective(lens) }
        .task(id: TickerReader.key(item)) {
            let stories = controller.storyController
            stories.update(controller.visibleItems)
            delta = nil
            showUnchanged = false
            proof = nil
            if let story = stories.story(for: item.id) {
                let changes = stories.baselineDiff(for: story.id)
                delta = changes?.hasMaterialChange == true ? changes : nil
                if controller.state.isUserEditing, controller.state.selectedItemID == item.id { stories.markSeen(story) }
            }
            segments = SentencePlayheadExtractor.extract(title: item.text, summary: reading?.sentence,
                                                          details: item.details, fullContent: item.fullContent)
            reader.read(item)
            let key = TickerReader.key(item)
            if compiledSceneKey != key, !richBody.isEmpty {
                let title = controller.engine.cleanLayer1Title(for: item, followsThread: false)
                let initial = VisualSceneCompiler.compileTier0(title: title, body: richBody)
                compiledSceneKey = key
                sceneHistory = VisualSceneReframeHistory(current: initial)
            }
            applyPerspective(perspective)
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
        switch lens {
        case .original:
            if calmAntiSlop {
                if !richBody.isEmpty, !showOriginalMarkdown {
                    showOriginalMarkdown = true
                    onOriginalExpandedChange?(true)
                }
            } else {
                showRawSource = true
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
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(10)) {
                    Text("\(index + 1)")
                        .font(metrics.font(11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.tertiaryText)
                        .frame(minWidth: metrics.space(16), alignment: .trailing)
                    Text(segment.sentence)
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
        let shape = RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
        return HStack(alignment: .top, spacing: metrics.space(10)) {
            Rectangle()
                .fill(TickerTheme.radar)
                .frame(width: 2)
            VStack(alignment: .leading, spacing: metrics.space(4)) {
                Text(Self.proofFieldLabel(anchor.field))
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(palette.tertiaryText)
                Text(verbatim: anchor.quote)
                    .font(metrics.font(13.5, weight: .medium))
                    .foregroundStyle(palette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, metrics.space(8))
        .padding(.trailing, metrics.space(10))
        .background(TickerTheme.radar.opacity(0.10), in: shape)
        .clipShape(shape)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Trecho de origem: \(anchor.quote)")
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

    /// Keep the sender's headline whenever there is a real body or a decision; use the AI reading for bare updates.
    private var headlineText: String {
        let title = controller.engine.cleanLayer1Title(for: item, followsThread: false)
        return (item.interaction != nil || !richBody.isEmpty) ? title : (reading?.sentence ?? title)
    }

    private var summary: some View {
        let isQuestion = item.interaction != nil
        let hasBody = !richBody.isEmpty
        let headline = headlineText
        let showQuickDigest: Bool = {
            guard let sentence = reading?.sentence.trimmingCharacters(in: .whitespacesAndNewlines),
                  !sentence.isEmpty,
                  sentence.lowercased() != headline.lowercased() else { return false }
            return isQuestion || richBody.count > 260
        }()
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            if !calmAntiSlop {
                HStack(spacing: metrics.space(8)) {
                    (Text(item.source + " · ") + Text(item.updatedAt, style: .time)).lineLimit(1)
                        .foregroundStyle(palette.tertiaryText).help("#" + item.channel)
                    if item.streamID != nil, item.isAnswerablePendingInteraction {
                        Text("Pede confirmação")
                            .font(metrics.font(10.5, weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.signalGreen)
                            .padding(.horizontal, metrics.space(7))
                            .padding(.vertical, metrics.space(2))
                            .background(MiniBoxTheme.signalGreen.opacity(0.14), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if !isQuestion && reader.placement(item) == .goodToKnow {
                        Button {
                            let rule = reader.filterSimilar(to: item)
                            ToastHUD.shared.show(
                                title: "Regra salva no filtro",
                                subtitle: rule.text,
                                symbolName: "line.3.horizontal.decrease.circle",
                                accent: MiniBoxTheme.signalAmber
                            )
                        } label: {
                            Label("Filtrar parecidos", systemImage: "line.3.horizontal.decrease")
                        }
                        .foregroundStyle(palette.tertiaryText)
                        .help("Cria uma regra visível em Ajustes → Radar")
                    }
                    Button { controller.archiveItem(item) } label: { Label("Arquivar", systemImage: "archivebox") }
                        .foregroundStyle(palette.tertiaryText).help("Arquivar (E)")
                }
                .font(metrics.font(.caption))
            }
            Text(headline)
                .font(isGlass ? metrics.font(MiniBoxTheme.GlassShell.title, weight: .medium, design: controller.config.fontStyle.fontDesign)
                              : metrics.font(24, weight: .semibold, design: controller.config.fontStyle.fontDesign))
                .tracking(-0.4)
                .lineSpacing(metrics.space(2)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if showQuickDigest, let reading {
                // Editorial prose, no rule beside it.
                Text(reading.sentence)
                    .font(metrics.font(isGlass ? MiniBoxTheme.GlassShell.body : 15, weight: .regular))
                    .foregroundStyle(palette.secondaryText)
                    .lineSpacing(metrics.space(3))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if reader.placement(item) == .filtered {
                HStack(spacing: metrics.space(8)) {
                    Text("Filtrada: " + (reading?.reason ?? "rotina"))
                    Button("Trazer de volta") { reader.setRescued(true, item) }.foregroundStyle(.mint)
                }.font(metrics.font(.caption)).foregroundStyle(palette.secondaryText)
            } else if let note, !hasBody {
                Text(note).font(metrics.font(.caption)).foregroundStyle(palette.tertiaryText)
            }
        }
    }

    private var note: String? {
        if let reading {
            return reading.isPartial ? "Mensagem muito longa: sua IA leu só o começo e o fim." : nil
        }
        if reader.isReading(item) { return "Sua IA local está lendo…" }
        return reader.hasFailed(item) ? "Sua IA local não respondeu." : nil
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
                    Text(fact.value).fontWeight(.medium).monospacedDigit().foregroundStyle(palette.primaryText)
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
                    .foregroundStyle(MiniBoxTheme.signalAmber)
                if reader.hasAsked(item) { Text("Sua IA já pediu para \(item.source).").foregroundStyle(palette.secondaryText) }
            }.font(metrics.font(.callout)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Rendered Markdown body

    @ViewBuilder private var renderedBody: some View {
        // One continuous page: no outer card and no stroke. A hairline separates it from visuals or forms above.
        VStack(alignment: .leading, spacing: metrics.space(12)) {
            if hasVisualOrReadOnlyBlocks || hasInputBlocks {
                Rectangle().fill(palette.line).frame(height: 1)
            }
            MiniBoxMarkdownView(markdown: richBody, accent: TickerTheme.radar)
                .padding(.vertical, metrics.space(2))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Quiet Anti-Slop Original Disclosure (Modo Livre)

    @ViewBuilder private var calmOriginalDisclosure: some View {
        let text = original
        let lines = max(1, richBody.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count)
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack(spacing: metrics.space(14)) {
                if !richBody.isEmpty {
                    Button {
                        showOriginalMarkdown.toggle()
                        onOriginalExpandedChange?(showOriginalMarkdown)
                    } label: {
                        HStack(spacing: metrics.space(5)) {
                            Image(systemName: showOriginalMarkdown ? "chevron.down" : "chevron.right")
                                .font(.system(size: metrics.icon(10), weight: .semibold))
                            Text(lines == 1 ? "Original · 1 linha" : "Original · \(lines) linhas")
                        }
                        .foregroundStyle(palette.tertiaryText)
                    }
                }
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copied ? MiniBoxTheme.signalGreen : palette.tertiaryText)
                }
                if item.interaction == nil && reader.placement(item) == .goodToKnow {
                    Button {
                        let rule = reader.filterSimilar(to: item)
                        ToastHUD.shared.show(
                            title: "Regra salva no filtro",
                            subtitle: rule.text,
                            symbolName: "line.3.horizontal.decrease.circle",
                            accent: MiniBoxTheme.signalAmber
                        )
                    } label: {
                        Label("Filtrar parecidos", systemImage: "line.3.horizontal.decrease")
                            .foregroundStyle(palette.tertiaryText)
                    }
                }
                Spacer(minLength: 0)
            }
            .font(metrics.font(11.5, weight: .medium))

            if showOriginalMarkdown, !richBody.isEmpty {
                VStack(alignment: .leading, spacing: metrics.space(12)) {
                    Rectangle().fill(palette.line).frame(height: 1)
                    MiniBoxMarkdownView(markdown: richBody, accent: TickerTheme.radar)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Quiet utilities (copy + optional raw source)

    @ViewBuilder private var footerTools: some View {
        let text = original
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(12)) {
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copied ? MiniBoxTheme.signalGreen : palette.tertiaryText)
                }
                .help("Copiar o texto original")

                if !richBody.isEmpty {
                    Button { showRawSource.toggle() } label: {
                        HStack(spacing: metrics.space(5)) {
                            Image(systemName: showRawSource ? "chevron.down" : "chevron.right").imageScale(.small)
                            Text(lines == 1 ? "Texto bruto" : "Texto bruto (\(lines) linhas)")
                        }
                        .foregroundStyle(palette.tertiaryText)
                    }
                }
                Spacer(minLength: 0)
            }
            .font(metrics.font(11.5, weight: .medium))

            if showRawSource {
                Text(verbatim: text)
                    .font(metrics.font(.mono))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(metrics.space(12))
                    .background(palette.card, in: RoundedRectangle(cornerRadius: metrics.corner(9)))
            }
        }
    }
}
