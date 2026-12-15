import AppKit
import MiniBoxCore
import SwiftUI

/// The bottom of an open message, in two crisp rows.
/// Row 1: the field, the `Sua IA | agente` toggle, the private model lock, the mic and send.
/// Row 2: the primary mint decision, the secondary ghost actions, and a quiet status caption.
/// Return always does something: the selected AI answers, or the words go to the sender. Only a button decides.
struct TickerDock: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var isGlass
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let item: TickerItem
    @Bindable var draft: TickerDecisionSession.Draft
    /// Modo Livre opens with the field visible. The user can collapse it for this card.
    var progressiveHoverComposer: Bool = false
    var onDrawerExpandedChange: ((Bool) -> Void)? = nil
    @State private var host = TickerHostWindowBox()
    @State private var showModelName = false
    @State private var drawerRevealed = false
    @State private var drawerPinnedOpen = true
    @FocusState private var focused: TickerDecisionSession.Draft.Field?

    private var store: TickerStore { controller.store }
    private var voice: TickerVoiceInputController { controller.decisionVoice }
    private var privateQuestion: Bool {
        controller.reader.mode(item) == .ask
    }
    private var isOpen: Bool { item.isAnswerablePendingInteraction }
    private var text: String { draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Decisions sent as prose are answered in their sheet, which has its own send button. The agent's passive
    /// "Enviar dúvida" would be a second send for the same card; the field still writes to the agent.
    private var actions: [TickerCardAction] {
        guard isOpen, TickerPassiveDecisionAdapter.analyze(item) == nil else { return [] }
        return item.interaction?.actions ?? []
    }
    /// A template may also offer a separate, explicit submit action.
    private var replyAction: TickerCardAction? { TickerDecisionSession.Draft.replyAction(in: actions) }
    private var prepared: TickerCardAction? { actions.first { $0.id == draft.preparedActionID } }
    /// A choice waiting in its undo window: it takes the place of the buttons until it is sent or undone.
    private var waiting: TickerPendingChoice? { controller.choiceUndo.pending[item.id] }
    /// In a card with A/B/C/D options: which option each action chooses (`pick_b` ↔ `b`).
    private var variantMap: [String: String] {
        TickerVariantActionMatch.map(actions: actions, variants: TickerVariantActionMatch.variants(of: item))
    }
    private var shownVariantID: String? {
        draft.selectedVisualVariantID ?? item.visual?.visualMock?.variants.first?.id
    }
    /// The action of the option on screen: tab B lights "B · …".
    private var highlightedActionID: String? {
        guard let shown = shownVariantID else { return nil }
        return variantMap.first { $0.value == shown }?.key
    }

    var body: some View {
        if controller.sentID == item.id { sent.transition(.scale(scale: 0.9).combined(with: .opacity)) } else { dock }
    }

    @State private var checks = 0
    private var sent: some View {
        HStack(spacing: metrics.space(9)) {
            Image(systemName: "checkmark.circle.fill").font(metrics.iconFont(20, weight: .semibold))
                .foregroundStyle(RadarGlass.metric).symbolEffect(.bounce, value: checks)
            Text("Resposta salva no Radar").font(metrics.font(.body).weight(.semibold)).foregroundStyle(palette.primaryText)
        }
        .padding(6).background(RadarGlass.row, in: Capsule())
        .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(44))
        .onAppear { checks += 1 }
    }

    private var shouldShowComposerDrawer: Bool {
        if privateQuestion || !progressiveHoverComposer { return true }
        return drawerRevealed || drawerPinnedOpen || !draft.inputText.isEmpty
            || draft.pendingInputActionID != nil || replyAction != nil
            || voice.state.isListening || focused == .note
            || !controller.conversation(item).isEmpty || controller.engine.thinking.contains(item.id)
    }

    private var dock: some View {
        Group {
            if progressiveHoverComposer {
                calmProgressiveDock
            } else {
                classicDock
            }
        }
        .foregroundStyle(palette.primaryText)
        .background(TickerHostWindowBinder(box: host))
        .modifier(TickerDraftFocus(draft: draft, focused: $focused, owns: { $0 == .note }))
        .onChange(of: draft.inputText) { draft.commitFeedback = nil }
        .onChange(of: item.id) { _, _ in
            // Always default back to private AI on card change so messages never accidentally route to a worker.
            controller.talkTarget = .localAI
            controller.resetExternalModel()
            drawerRevealed = false
            drawerPinnedOpen = true
        }
        .onChange(of: shouldShowComposerDrawer) { _, open in
            if progressiveHoverComposer {
                onDrawerExpandedChange?(open)
            }
        }
    }

    private var classicDock: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            // Context chips appear only while the user writes, so the dock stays two rows at rest.
            if !privateQuestion, !draft.inputText.isEmpty, prepared == nil, !draft.isSendingRemote {
                TickerContextPicker(item: item, store: store, draft: draft, context: controller.context(for: item))
            }
            field
            if draft.isSendingRemote {
                HStack(spacing: metrics.space(8)) {
                    ProgressView().controlSize(.small)
                    Text("Enviando decisão segura para \(item.source)…")
                        .font(metrics.font(.callout))
                        .foregroundStyle(palette.secondaryText)
                }
            } else if let prepared {
                confirmation(prepared)
            } else if let waiting {
                TickerUndoChoiceBar(choice: waiting) { controller.choiceUndo.cancel(item.id) }
                    .transition(.opacity)
            } else {
                decisionRow
            }
        }
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: waiting)
    }

    /// Row 2: decisions lead, a quiet status caption trails. An error takes the caption's place, in amber.
    @ViewBuilder private var decisionRow: some View {
        let error = voice.state.errorMessage ?? draft.commitFeedback
        if isOpen {
            // The buttons view also carries ⌘Return, so it stays mounted even with no visible decision.
            let trailing = !actions.isEmpty
            suggestions
            if trailing {
                // The caption trails the decisions when both fit on one line; otherwise it sits under them, never squeezed.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: metrics.space(12)) {
                        buttons.fixedSize()
                        Spacer(minLength: metrics.space(12))
                        caption(error: error, trailing: true).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: metrics.space(8)) {
                        buttons
                        caption(error: error, trailing: false)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    buttons
                    caption(error: error, trailing: false)
                }
            }
        } else {
            caption(error: error, trailing: false)
        }
    }

    @ViewBuilder private func caption(error: String?, trailing: Bool) -> some View {
        if let error {
            Text(error).font(metrics.font(12, weight: .medium)).foregroundStyle(RadarGlass.amber)
                .multilineTextAlignment(trailing ? .trailing : .leading)
                .lineLimit(trailing ? 1 : nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: trailing ? nil : .infinity, alignment: trailing ? .trailing : .leading)
        } else {
            status.lineLimit(trailing ? 1 : nil)
                .frame(maxWidth: trailing ? nil : .infinity, alignment: trailing ? .trailing : .leading)
        }
    }

    private var calmProgressiveDock: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            if shouldShowComposerDrawer {
                VStack(alignment: .leading, spacing: metrics.space(8)) {
                    HStack(spacing: metrics.space(8)) {
                        status
                        Spacer(minLength: 0)
                        if draft.inputText.isEmpty && replyAction == nil && draft.pendingInputActionID == nil {
                            Button {
                                drawerPinnedOpen = false
                                drawerRevealed = false
                                focused = nil
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(metrics.iconFont(11, weight: .semibold))
                                    .foregroundStyle(palette.tertiaryText)
                                    .frame(width: metrics.controlHeight(22), height: metrics.controlHeight(22))
                                    .contentShape(Rectangle())
                            }
                            // Its own style: without one an icon button draws the AppKit bezel around the chevron.
                            .buttonStyle(.plain)
                            .miniBoxIconLabel(name: "Recolher conversa")
                        }
                    }
                    if !privateQuestion {
                        if draft.inputText.isEmpty { suggestions }
                        else { TickerContextPicker(item: item, store: store, draft: draft, context: controller.context(for: item)) }
                    }
                    field
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let error = voice.state.errorMessage ?? draft.commitFeedback {
                Text(error).font(metrics.font(.callout)).foregroundStyle(RadarGlass.amber).fixedSize(horizontal: false, vertical: true)
            }

            if draft.isSendingRemote {
                HStack(spacing: metrics.space(8)) {
                    ProgressView().controlSize(.small)
                    Text("Enviando decisão segura para \(item.source)…")
                        .font(metrics.font(.callout))
                        .foregroundStyle(palette.secondaryText)
                }
            } else if let prepared {
                confirmation(prepared)
            } else if let waiting {
                TickerUndoChoiceBar(choice: waiting, large: true) { controller.choiceUndo.cancel(item.id) }
                    .transition(.opacity)
            } else {
                calmActionRow
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: shouldShowComposerDrawer)
    }

    private var calmActionRow: some View {
        HStack(spacing: metrics.space(8)) {
            if isOpen {
                // Every decision stays visible: none hides behind a … menu.
                TickerCardActionFlowLayout(spacing: metrics.space(8), lineSpacing: metrics.space(8)) {
                    ForEach(actions) { action in
                        calmDecisionButton(action)
                    }
                }
                .layoutPriority(1)
            } else if !shouldShowComposerDrawer {
                status
            }

            Spacer(minLength: metrics.space(8))

            if !shouldShowComposerDrawer {
                Button {
                    drawerPinnedOpen = true
                    drawerRevealed = true
                    host.window?.makeKeyAndOrderFront(nil)
                    focused = .note
                } label: {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "sparkles")
                            .font(metrics.iconFont(11.5, weight: .semibold))
                            .foregroundStyle(RadarGlass.metric)
                        Text("Conversar")
                            .font(metrics.font(12.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.horizontal, metrics.space(12))
                    .frame(height: metrics.controlHeight(34))
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.13), lineWidth: 0.75))
                    .contentShape(Capsule())
                }
                // The capsule is the button: no AppKit bezel around it.
                .buttonStyle(.plain)
                .help("Clique para trocar ideia com sua IA ou responder ao agente")
            }
        }
    }

    private func calmDecisionButton(_ action: TickerCardAction) -> some View {
        let sheetMeta = decisionSheetLabel(for: action)
        let token = MiniBoxTheme.actionToken(for: action.style == .destructive ? .destructive : (sheetMeta.isIncomplete ? .warning : .primaryMint))
        let isPlain = action.id != primaryActionID && action.style != .destructive
        return Button {
            send(action)
        } label: {
            Text(sheetMeta.label)
                .font(metrics.font(13.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isPlain ? palette.primaryText : token.foregroundColor)
                .padding(.horizontal, metrics.space(16))
                .frame(height: metrics.controlHeight(36))
                .background(isPlain ? .white.opacity(0.10) : token.backgroundColor, in: Capsule())
                .overlay(Capsule().strokeBorder(isPlain ? Color.white.opacity(0.14) : Color.clear, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Status

    private var status: some View {
        TickerDeliveryStatus(store: store, palette: palette, item: item)
    }

    // MARK: - One tap instead of typing

    @ViewBuilder private var suggestions: some View {
        if !privateQuestion && showsSuggestions && item.reportBody.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: metrics.space(8)) { suggestionPills }
                    .fixedSize().padding(.trailing, metrics.space(24))
            }
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: metrics.space(24))
                }
            }
        }
    }

    /// One tap instead of typing, as quiet ghosts beside the decisions.
    @ViewBuilder private var suggestionPills: some View {
        if controller.lacksContext(item), item.canReachSender {
            TickerPill(title: "Pedir o que falta", isGhost: true) { controller.askForContext(item) }
                .help("Manda para \(item.source): “\(controller.contextRequest(item))”")
        }
        ForEach(["O que muda para mim?", "E se eu não fizer nada?"], id: \.self) { question in
            TickerPill(title: question, isGhost: true) { controller.chatWithAI(question, about: item) }
        }
    }

    // MARK: - The field + Target Toggle (Sua IA vs Worker) + Model Switcher

    private var effectiveTarget: TickerTalkTarget {
        item.canReachSender ? controller.talkTarget : .localAI
    }

    private var shortWorkerLabel: String {
        let raw = item.source.split(separator: "·").first.map(String.init) ?? item.source
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 14 ? String(trimmed.prefix(13)) + "…" : trimmed
    }

    private var placeholder: String {
        if voice.state.isListening { return "Ouvindo…" }
        if let id = draft.pendingInputActionID, let action = actions.first(where: { $0.id == id }) { return "Escreva e tecle Enter: “\(action.label)”" }
        if prepared != nil { return "Motivo ou recado junto (opcional)…" }
        if effectiveTarget == .worker, replyAction != nil {
            let own = item.interaction?.input?.placeholder ?? ""
            return own.isEmpty ? "Responda para \(item.source)…" : own
        }
        if effectiveTarget == .worker {
            return "Enviar direto para \(item.source)…"
        }
        return isGlass ? "Pergunte aqui…" : "Pergunte sobre este card…"
    }

    /// Row 1: field, `Sua IA | agente` toggle, the private model lock, mic and send, on one line.
    @ViewBuilder private var field: some View {
        if privateQuestion {
            TickerPrivateQuestion(controller: controller, item: item).id(TickerReader.key(item))
        } else {
            conversationField
        }
    }

    private var conversationField: some View {
        let listening = voice.state.isListening
        let isWorker = effectiveTarget == .worker
        let modelWidth = isGlass ? 640 * metrics.text : CGFloat.infinity
        // On the glass shell the field is one translucent capsule; alone it stays a calm inset box.
        let shape = RoundedRectangle(cornerRadius: isGlass ? metrics.controlHeight(MiniBoxTheme.GlassShell.composerRadius) : metrics.corner(12),
                                     style: .continuous)
        let accent: Color? = listening ? MiniBoxTheme.vermilion
            : draft.pendingInputActionID != nil ? RadarGlass.amber
            : focused == .note ? (isWorker ? RadarGlass.amber.opacity(0.75) : RadarGlass.metric.opacity(0.6))
            : nil
        let border: AnyShapeStyle = accent.map { AnyShapeStyle($0) }
            ?? (isGlass ? AnyShapeStyle(MiniBoxTheme.GlassShell.composerRim) : AnyShapeStyle(palette.line))
        return HStack(alignment: .center, spacing: metrics.space(6)) {
            TextField("", text: listening ? .constant(voice.liveTranscript) : $draft.inputText, axis: .vertical)
                .textFieldStyle(.plain).font(metrics.font(isGlass ? MiniBoxTheme.GlassShell.body : 14)).lineLimit(1...5)
                .overlay(alignment: .leading) {
                    if !listening && draft.inputText.isEmpty {
                        Text(placeholder).font(metrics.font(isGlass ? MiniBoxTheme.GlassShell.body : 14)).foregroundStyle(palette.tertiaryText)
                            .lineLimit(1).minimumScaleFactor(0.75).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(placeholder)
                .focused($focused, equals: .note).onSubmit(submit)
                .frame(minHeight: metrics.controlHeight(24))
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            if item.canReachSender {
                targetSwitcher
            } else if !text.isEmpty {
                round("arrowshape.turn.up.left", "Responder ao remetente", isOn: false, color: RadarGlass.amber) {
                    draft.commitFeedback = "Remetente sem sessão. Só sua IA está disponível."
                }
            }
            if !isWorker {
                modelPicker
            }
            round(listening ? "stop.fill" : "mic.fill", listening ? "Parar e mandar" : "Falar", isOn: listening, color: MiniBoxTheme.vermilion) {
                controller.dictate(about: item)
            }
            round(
                isWorker ? "paperplane.fill" : "arrow.up",
                isWorker ? "Enviar para \(item.source)" : "Conversar com sua IA", shortcut: "Enter",
                isOn: !text.isEmpty,
                color: isWorker ? RadarGlass.amber : RadarGlass.metric,
                action: submit
            ).disabled(text.isEmpty && !listening)
        }
        .padding(.leading, metrics.space(isGlass ? 16 : 12)).padding(.trailing, metrics.space(6)).padding(.vertical, metrics.space(5))
        .background {
            if isGlass { shape.fill(RadarGlass.smoke) }
            else { shape.fill(palette.canvas.opacity(0.55)) }
        }
        .overlay(shape.strokeBorder(border, lineWidth: isGlass && accent == nil ? 0.75 : 1))
        .contentShape(shape).onTapGesture { focused = .note }
        .onGeometryChange(for: Bool.self) { $0.size.width >= modelWidth } action: { showModelName = $0 }
    }

    private var targetSwitcher: some View {
        let isWorker = effectiveTarget == .worker
        return HStack(spacing: 2) {
            targetSegment("Sua IA", symbol: "sparkles", selected: !isWorker, color: RadarGlass.metric) {
                controller.talkTarget = .localAI
                focused = .note
            }
            targetSegment(isWorker ? shortWorkerLabel : "Responder", symbol: "paperplane.fill", selected: isWorker, color: RadarGlass.amber) {
                controller.talkTarget = .worker
                focused = .note
            }
        }
        .padding(2)
        .background(.white.opacity(0.04), in: Capsule())
        .help("Escolha se a mensagem vai para sua IA (trocar ideia) ou direto para o worker (\(item.source))")
    }

    private func targetSegment(_ title: String, symbol: String, selected: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: metrics.space(4)) {
                Image(systemName: symbol)
                    .font(metrics.iconFont(10, weight: .semibold))
                Text(title).lineLimit(1)
            }
            .font(metrics.font(11.5, weight: .semibold))
            .foregroundStyle(selected ? palette.primaryText : palette.tertiaryText)
            .symbolRenderingMode(.monochrome)
            .padding(.horizontal, metrics.space(8))
            .frame(minHeight: metrics.controlHeight(24))
            .background(!selected ? .clear : isGlass ? Color.white.opacity(0.12) : palette.raised, in: Capsule())
            .overlay(alignment: .bottom) {
                if selected { Capsule().fill(color).frame(height: 1.5).padding(.horizontal, metrics.space(8)) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var activeModelDisplay: (symbol: String, label: String, isCloud: Bool) {
        guard let selected = controller.selectedTalkModel else {
            return ("lock.shield", "Privado · Auto", false)
        }
        let isPrivate = MiniBoxPrivateEndpoint.isPrivate(selected)
        let symbol = isPrivate ? (MiniBoxPrivateEndpoint.isRemote(selected) ? "desktopcomputer" : "cpu")
            : selected.backend.usesHTTP ? "cloud" : "terminal"
        let modelName = MiniBoxAIProfile.shortName(selected.model)
        let label = isPrivate
            ? (MiniBoxPrivateEndpoint.isRemote(selected) ? "M5 Max · \(modelName)" : modelName)
            : "\(selected.backend.shortName) · \(modelName)"
        return (symbol, label, !isPrivate && selected.backend.usesHTTP)
    }

    private var modelPicker: some View {
        let info = activeModelDisplay
        let ownServer = MiniBoxPrivateEndpoint.preferredFlashProfile()
        let splashTiers = MiniBoxSplashTier.allCases.filter { MiniBoxSplashTierState.shared.installedTiers.contains($0) }
        let cloudBackends: [MiniBoxAIBackend] = [.grok, .anthropic, .gemini, .openAI, .openRouter]
        let cliBackends = MiniBoxCLI.allCases.map(\.backend)

        return Menu {
            Button {
                controller.selectedTalkModel = nil
            } label: {
                if controller.selectedTalkModel == nil {
                    Label("Automático (Sua rede privada)", systemImage: "checkmark")
                } else {
                    Text("Automático (Sua rede privada)")
                }
            }

            Section("Sua rede (privado)") {
                if let server = ownServer {
                    let isSelected = controller.selectedTalkModel?.backend == server.backend
                        && controller.selectedTalkModel?.model == server.model
                    Button {
                        controller.selectedTalkModel = server
                    } label: {
                        let name = "M5 Max · \(MiniBoxAIProfile.shortName(server.model))"
                        if isSelected { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
                ForEach(splashTiers) { tier in
                    let profile = MiniBoxAIProfile(backend: .splashLocal, model: tier.defaultModelID, effort: .low, endpointURL: tier.endpointURL)
                    let isSelected = controller.selectedTalkModel?.backend == .splashLocal
                        && controller.selectedTalkModel?.model == tier.defaultModelID
                    Button {
                        controller.selectedTalkModel = profile
                    } label: {
                        let name = "Este Mac · \(tier.displayName)"
                        if isSelected { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
            }

            Section("Nuvem · só este pedido e a conversa do cartão") {
                ForEach(cloudBackends, id: \.self) { backend in
                    let hasKey = MiniBoxAIKeyVault.resolveKey(for: backend.vaultProvider) != nil
                    if hasKey {
                        let catalogModels = MiniBoxModelCatalog.shared.state(
                            for: backend,
                            endpointURL: backend.defaultEndpointURL,
                            apiKey: "",
                            apiKeyEnvVar: backend.defaultAPIKeyEnvVar
                        ).models
                        Menu(backend.shortName) {
                            ForEach(catalogModels.prefix(8)) { option in
                                let isSelected = controller.selectedTalkModel?.backend == backend
                                    && controller.selectedTalkModel?.model == option.id
                                Button {
                                    controller.selectedTalkModel = MiniBoxAIProfile(backend: backend, model: option.id, effort: .low)
                                } label: {
                                    if isSelected { Label(option.displayName, systemImage: "checkmark") } else { Text(option.displayName) }
                                }
                            }
                        }
                    } else {
                        Button("\(backend.shortName) — conectar…") {
                            controller.onOpenAISettings?()
                        }
                    }
                }
            }

            Section("Ferramentas externas · só este pedido e a conversa do cartão") {
                ForEach(cliBackends, id: \.self) { backend in
                    let models = MiniBoxModelCatalog.curatedModels(for: backend)
                    Menu(backend.shortName) {
                        ForEach(models.prefix(8)) { option in
                            let isSelected = controller.selectedTalkModel?.backend == backend
                                && controller.selectedTalkModel?.model == option.id
                            Button {
                                controller.selectedTalkModel = MiniBoxAIProfile(backend: backend, model: option.id, effort: .low)
                            } label: {
                                if isSelected { Label(option.displayName, systemImage: "checkmark") } else { Text(option.displayName) }
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: info.symbol).font(metrics.iconFont(isGlass ? 15 : 12, weight: .semibold))
                if showModelName {
                    Text(info.label).font(metrics.font(.caption).weight(.medium)).lineLimit(1)
                        .frame(maxWidth: metrics.space(160))
                }
            }
            .foregroundStyle(info.isCloud ? RadarGlass.amber : palette.secondaryText)
            .padding(.horizontal, showModelName ? 10 : 0)
            .frame(minWidth: metrics.controlHeight(28), minHeight: metrics.controlHeight(28))
            .background(.white.opacity(showModelName ? 0.08 : 0), in: Capsule()).contentShape(Rectangle())
        }
        // Drawn label: the system borderless menu drops the capsule and draws the name at 13 pt.
        .miniBoxDrawnMenu()
        .fixedSize()
        .miniBoxIconLabel(name: info.isCloud ? "Trocar IA na nuvem · \(info.label)" : "Trocar IA · \(info.label)")
    }

    private func round(_ symbol: String, _ help: String, shortcut: String? = nil, isOn: Bool, color: Color, action: @escaping () -> Void) -> some View {
        let send = isGlass && symbol == "arrow.up"
        let size = metrics.controlHeight(isGlass ? 34 : 28)
        return Button(action: action) {
            Image(systemName: symbol).font(metrics.iconFont(13, weight: .semibold))
                .foregroundStyle(isOn || send ? .black : palette.secondaryText)
                .frame(width: size, height: size)
                .background(isOn ? color : send ? MiniBoxTheme.GlassShell.send : .white.opacity(0.08), in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).miniBoxIconLabel(name: help, shortcut: shortcut)
    }

    private func submit() {
        if voice.state.isListening { voice.stopListening(commitFinal: true); return }
        guard !text.isEmpty else { return }
        if prepared != nil {
            draft.commitFeedback = "Clique em Enviar para confirmar."
        } else if item.streamID == nil,
                  draft.pendingInputActionID != nil,
                  let action = draft.keyboardAction(in: actions, command: false) {
            send(action)
        } else if effectiveTarget == .worker, item.canReachSender {
            if controller.askSender(text, about: item) { draft.inputText = "" }
        } else if effectiveTarget != .worker, draft.pendingInputActionID == nil,
                  controller.applyVoiceLens(draft.inputText, to: item) {
            return
        } else {
            controller.chatWithAI(draft.inputText, about: item)
        }
    }

    // MARK: - Decisions

    private func confirmation(_ action: TickerCardAction) -> some View {
        TickerCardActionFlowLayout(spacing: metrics.space(8), lineSpacing: metrics.space(8)) {
            Text("Confirmar “\(action.label)” em \(item.source)?").font(metrics.font(.body).weight(.semibold))
                .frame(minHeight: metrics.controlHeight(28))
            TickerPill(title: "Confirmar e enviar", isPrimary: true) { send(action, confirmed: true) }
            TickerPill(title: "Cancelar") { draft.discard() }
        }
    }

    private func decisionSheetLabel(for action: TickerCardAction) -> (label: String, isIncomplete: Bool) {
        guard let sheet = item.interaction?.decisionSheet, action.style == .primary else {
            return (action.label, false)
        }
        let missing = sheet.items.filter { draft.decisionAnswers[$0.id] == nil }.count
        let invalidChanges = sheet.items.filter { item in
            guard let ans = draft.decisionAnswers[item.id] else { return false }
            return !ans.isValid
        }.count
        let pending = missing + invalidChanges
        if pending > 0 {
            return (pending == 1 ? "1 decisão pendente" : "\(pending) decisões pendentes", true)
        }
        let n = sheet.items.count
        return (n == 1 ? "Enviar 1 resposta" : "Enviar \(n) respostas", false)
    }

    /// Only the first eligible action gets the high-contrast primary treatment. In a card with options, the action of the
    /// option on screen gets it, so tab B lights "B · …" and never another option's button.
    private var primaryActionID: String? {
        if !variantMap.isEmpty { return highlightedActionID }
        return actions.first { $0.style == .primary }?.id ?? actions.first { $0.style != .destructive }?.id
    }

    private var showsSuggestions: Bool {
        let hasRichPage = (item.fullContent?.count ?? 0) > 400
        return isOpen && replyAction == nil && !hasRichPage && draft.inputText.isEmpty
            && controller.conversation(item).isEmpty && !controller.engine.thinking.contains(item.id)
    }

    private var buttons: some View {
        TickerCardActionFlowLayout(spacing: metrics.space(8), lineSpacing: metrics.space(8)) {
            ForEach(actions) { action in
                let sheetMeta = decisionSheetLabel(for: action)
                let token = MiniBoxTheme.actionToken(for: action.style == .destructive ? .destructive : (sheetMeta.isIncomplete ? .warning : .primaryMint))
                let isPlain = action.id != primaryActionID && action.style != .destructive
                Button { send(action) } label: {
                    HStack(spacing: metrics.space(6)) {
                        if let symbol = action.symbol ?? (action.requiresInput && !hasInput ? "pencil" : nil) { Image(systemName: symbol) }
                        Text(sheetMeta.label).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(metrics.font(13, weight: .semibold))
                    .foregroundStyle(isPlain ? palette.primaryText : token.foregroundColor)
                    .padding(.horizontal, metrics.space(14))
                    .frame(minWidth: isGlass ? metrics.space(124) : nil, minHeight: metrics.controlHeight(isGlass ? 38 : 32))
                    .background {
                        if isGlass, isPlain || (!sheetMeta.isIncomplete && action.style != .destructive) {
                            Capsule().fill(isPlain ? RadarGlass.smoke : RadarGlass.pearl)
                                .overlay(Capsule().strokeBorder(RadarGlass.hairline, lineWidth: 0.5))
                        } else {
                            Capsule().fill(isPlain ? palette.line : token.backgroundColor)
                        }
                    }.contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(text.isEmpty ? sheetMeta.label : "“\(sheetMeta.label)”, junto com o que você escreveu")
            }
        }
        .background {
            Button("") {
                if item.streamID == nil, text.isEmpty, waiting == nil,
                   let action = keyboardHighlighted ?? draft.keyboardAction(in: actions, command: true) {
                    send(action)
                } else {
                    submit()
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command).opacity(0).accessibilityHidden(true)
        }
    }

    /// ⌘Return in a card with options sends the action of the option on screen (through the undo window).
    private var keyboardHighlighted: TickerCardAction? {
        guard draft.pendingInputActionID == nil, !draft.hasUnconfirmedObserverDraft, let id = highlightedActionID else { return nil }
        return actions.first { $0.id == id }
    }

    private var hasInput: Bool {
        !text.isEmpty
            || !draft.visualPins.isEmpty
            || !draft.decisionAnswers.isEmpty
            || draft.formValues.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func send(_ action: TickerCardAction, confirmed: Bool = false) {
        guard !draft.isSuperseded, !draft.isSendingRemote, !voice.state.isListening, voice.state != .requestingPermission else { return }
        if privateQuestion && (action.requiresInput || !text.isEmpty) {
            controller.reader.select(.decision, for: item)
            if !text.isEmpty && !confirmed {
                draft.prepare(.init(actionID: action.id, note: draft.inputText, confidenceLabel: ""), for: item)
                return
            }
        }
        if action.requiresInput, !hasInput {
            draft.pendingInputActionID = action.id
            host.window?.makeKeyAndOrderFront(nil)
            focused = .note
            return
        }
        if (action.requiresConfirmation || item.streamID != nil), !confirmed, draft.preparedActionID != action.id {
            draft.prepare(.init(actionID: action.id, note: draft.inputText, confidenceLabel: ""), for: item)
            return
        }
        if item.streamID != nil {
            sendRemote(action)
            return
        }
        if controller.scheduleChoice(action, for: item, draft: draft, confirmed: confirmed,
                                     animation: reduceMotion ? nil : MiniBoxTheme.Motion.settle) { return }
        controller.commitChoice(action, for: item, draft: draft)
    }

    private func sendRemote(_ action: TickerCardAction) {
        guard !draft.isSendingRemote else { return }
        var decisionAnswers: [String: TickerDecisionItemAnswer] = [:]
        var summaryFallback: String?
        if let sheet = item.interaction?.decisionSheet {
            let missing = sheet.items.filter { draft.decisionAnswers[$0.id] == nil }
            let invalid = sheet.items.filter { draft.decisionAnswers[$0.id]?.isValid == false }
            if !missing.isEmpty {
                draft.commitFeedback = "Falta responder o item \(missing[0].id) antes de enviar."
                return
            }
            if !invalid.isEmpty {
                draft.commitFeedback = "Escreva como prefere alterar o item \(invalid[0].id) antes de enviar."
                return
            }
            decisionAnswers = draft.decisionAnswers
            summaryFallback = TickerDecisionSheetIngestion.formatSummary(answers: decisionAnswers, sheet: sheet)
        }
        let noteText = text.isEmpty ? summaryFallback : text
        let selectedVariant = draft.selectedVisualVariantID
        let pins = draft.visualPins
        draft.isSendingRemote = true
        draft.commitFeedback = nil
        Task {
            let result = await TickerRemoteStreamManager.shared.respond(
                to: item,
                actionID: action.id,
                actionLabel: action.label,
                inputText: noteText,
                selectedVariantID: selectedVariant,
                visualPins: pins,
                decisionAnswers: decisionAnswers
            )
            draft.isSendingRemote = false
            switch result {
            case .success:
                draft.preparedActionID = nil
                draft.hasUnconfirmedObserverDraft = false
                draft.inputText = ""
                draft.selectedVisualVariantID = nil
                draft.visualPins = []
                draft.decisionAnswers = [:]
                controller.didRespond(to: item.id)
            case .failure(let error):
                draft.preparedActionID = nil
                draft.hasUnconfirmedObserverDraft = false
                draft.commitFeedback = error.localizedDescription
            }
        }
    }
}

/// Keeps the cursor and the selection of a draft when its window, its place or its size changes.
struct TickerDraftFocus: ViewModifier {
    let draft: TickerDecisionSession.Draft
    var focused: FocusState<TickerDecisionSession.Draft.Field?>.Binding
    let owns: (TickerDecisionSession.Draft.Field) -> Bool
    @State private var host = TickerHostWindowBox()

    func body(content: Content) -> some View {
        content
            .background(TickerHostWindowBinder(box: host))
            .onChange(of: draft.isSuperseded) { _, stale in if stale { focused.wrappedValue = nil } }
            .onChange(of: focused.wrappedValue) { _, field in if let field { draft.focusedField = field } }
            .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { note in
                guard let field = focused.wrappedValue, let editor = note.object as? NSTextView,
                      let window = host.window, editor.window === window, window.firstResponder === editor else { return }
                draft.focusedField = field
                draft.selection = editor.selectedRange()
            }
            .task { await restore() }
    }

    private func restore() async {
        guard let field = draft.focusedField, owns(field) else { return }
        let range = draft.selection
        // Wait for the destination hosting view to be attached before claiming its field editor.
        for _ in 0..<12 {
            guard !Task.isCancelled else { return }
            if let window = host.window, window.isVisible {
                // A remounted draft never takes the keyboard from another window or editor.
                guard window.isKeyWindow, !(window.firstResponder is NSTextView),
                      !draft.isSuperseded, draft.focusedField == field else { return }
                focused.wrappedValue = field
                break
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
        guard let range else { return }
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, host.window?.isKeyWindow == true, focused.wrappedValue == field,
                  draft.selection == range else { return }
            if let editor = host.window?.firstResponder as? NSTextView, NSMaxRange(range) <= editor.string.utf16.count {
                editor.setSelectedRange(range)
                editor.scrollRangeToVisible(range)
                return
            }
        }
    }
}

// MARK: - What the sender is doing, in one honest line

/// Compatibility wrapper around `TickerDeliveryPhase` for callers expecting a single tone + line.
struct TickerReceiptLine: Equatable {
    enum Tone {
        case live, waiting, attention, done, failed, quiet
        var color: Color {
            switch self {
            case .live: MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .live).inkColor
            case .done: MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .done).inkColor
            case .waiting: MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .queued).inkColor
            case .attention: MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .attention).inkColor
            case .failed: MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .failed).inkColor
            case .quiet: MiniBoxTheme.VetoGlass.deliveryToneStyle(for: .info).inkColor
            }
        }
    }
    let tone: Tone
    let text: String

    /// Returns true only when the displayed receipt copy contains a live countdown or relative timestamp.
    static func needsPeriodicRefresh(for state: TickerInteractionState?) -> Bool {
        TickerDeliveryPhase.needsPeriodicRefresh(for: state)
    }

    /// Evaluates the truthful generation-5.1 delivery state via `TickerDeliveryPhase`.
    static func evaluate(for state: TickerInteractionState?, sender: String, isListening: Bool, now: Date = Date()) -> Self? {
        guard let state else { return nil }
        let eval = TickerDeliveryPhase.evaluate(
            TickerDeliveryFacts(state: state, hasLiveListener: isListening, sender: sender),
            now: now
        )
        let mappedTone: Tone = switch eval.tone {
        case .live: .live
        case .done: .done
        case .failed: .failed
        case .queued: .waiting
        case .attention: .attention
        case .info: .quiet
        }
        return .init(tone: mappedTone, text: eval.text)
    }
}

/// Shared by the reading window and the inline composer.
struct TickerDeliveryStatus: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.tickerDeliveryReroute) private var rerouteHandler
    @State private var copied = false
    @State private var rerouteFeedback: [UUID: TickerRerouteFeedback] = [:]
    let store: TickerStore
    let palette: TickerHUDPalette
    let item: TickerItem
    /// The open question stays frozen, but receipts advance in place.
    private var live: TickerItem {
        guard !item.hasPendingInteraction, let current = store.items.first(where: { $0.id == item.id }),
              current.interaction?.response?.id == item.interaction?.response?.id else { return item }
        return current
    }

    @ViewBuilder
    var body: some View {
        Group {
            if let state = live.interaction {
                let initial = TickerDeliveryPhase.evaluate(facts(for: state), now: Date())
                if initial.needsPeriodicRefresh {
                    TimelineView(.periodic(from: .now, by: max(1, initial.refreshInterval))) { time in
                        statusContent(state: live.interaction, now: time.date)
                    }
                } else {
                    statusContent(state: state, now: Date())
                }
            } else {
                statusContent(state: nil, now: Date())
            }
        }
        .onChange(of: live.interaction?.response?.id) { _, _ in
            copied = false
        }
    }

    @ViewBuilder
    private func statusContent(state: TickerInteractionState?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            if item.canReachSender, (state?.ownerPrincipalID ?? item.authenticatedPrincipalID) == "local", state?.response == nil {
                Text("Sem sessão individual. A resposta vai para a caixa local compartilhada.")
                    .font(metrics.font(12)).foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let state {
                let evaluation = TickerDeliveryPhase.evaluate(facts(for: state), now: now)
                let response = state.response
                let hasAgentReceipt = evaluation.phase == .received
                    || evaluation.phase == .completed
                    || evaluation.phase == .failed
                let canWake = item.streamID == nil && live.wakeKey != nil && !hasAgentReceipt && response != nil
                let onWake: (() -> Void)? = canWake ? {
                    guard let response else { return }
                    let target = live
                    Task { await store.wake.forward(target, responseID: response.id, store: store) }
                } : nil
                let rerouteSessions = item.streamID == nil
                    ? TickerDeliveryPhase.rerouteTargets(
                        from: TickerResponseBroker.shared.liveSessions(),
                        excludingOwner: state.ownerPrincipalID
                    )
                    : []
                let onRerouteToSession: ((String) -> Void)? = (item.streamID == nil && !rerouteSessions.isEmpty && response != nil) ? { targetPrincipalID in
                    guard let response else { return }
                    let ok = TickerResponseBroker.shared.reroute(
                        responseID: response.id,
                        toPrincipalID: targetPrincipalID,
                        store: store
                    )
                    rerouteFeedback[response.id] = TickerRerouteFeedback.evaluate(
                        succeeded: ok,
                        targetPrincipalID: targetPrincipalID
                    )
                } : nil
                let onReroute: (() -> Void)? = (item.streamID == nil && rerouteSessions.isEmpty && rerouteHandler != nil && response != nil) ? {
                    guard let handler = rerouteHandler, let response else { return }
                    handler(live, response)
                } : nil
                let onCopy: (() -> Void)? = (item.streamID == nil && response != nil) ? {
                    guard let response else { return }
                    copy(response, of: state)
                } : nil

                TickerDeliveryTrack(
                    evaluation: evaluation,
                    isWaking: response.map { store.wake.sending.contains($0.id) } ?? false,
                    isCopied: copied,
                    rerouteSessions: rerouteSessions,
                    rerouteFeedback: response.flatMap { rerouteFeedback[$0.id] },
                    onWake: onWake,
                    onReroute: onReroute,
                    onRerouteToSession: onRerouteToSession,
                    onCopy: onCopy
                )
            }
        }
    }

    private func facts(for state: TickerInteractionState) -> TickerDeliveryFacts {
        TickerDeliveryFacts(
            state: state,
            hasLiveListener: isListening(state),
            sender: item.source
        )
    }

    private func isListening(_ state: TickerInteractionState?) -> Bool {
        guard let state else { return false }
        if let streamID = item.streamID {
            if case .connected = TickerRemoteStreamManager.shared.connectionState(for: streamID) {
                return true
            }
            return false
        }
        let broker = TickerResponseBroker.shared
        return broker.hasActiveListeners(for: state.interactionID, ownerPrincipalID: state.ownerPrincipalID)
    }

    private func copy(_ response: TickerUserResponse, of state: TickerInteractionState) {
        let words = TickerDeliveryContextClipboard.text(for: live, state: state, response: response)
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(words, forType: .string)
    }
}
