import AppKit
import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Declarative Dynamic Widget Card View

@MainActor
public struct TickerDynamicCardView: View {
    @Environment(\.miniboxScale) private var metrics
    public let item: TickerItem
    public let style: TickerVisualStyle
    public var compact: Bool
    public var store: TickerStore
    public var initialPendingActionID: String?
    public var onResponded: ((TickerUserResponse) -> Void)?
    public var onActionCommitted: ((TickerCardAction, TickerUserResponse) -> Void)?
    public var onHeightChanged: (() -> Void)?

    var embedded = false
    @Bindable private var draft: TickerDecisionSession.Draft
    @State private var showSaveTemplatePopover = false
    @State private var templateNameDraft = ""
    @State private var highlightInputRequired = false
    @State private var copiedBlockIDs: Set<String> = []
    @State private var keyMonitor: Any?
    @State private var windowBox = TickerHostWindowBox()
    @State private var livePulseOn = false
    @State private var voiceController = TickerVoiceInputController(onDeviceOnly: true)
    var onDeferred: (() -> Void)?
    @State private var showWait = false
    @State private var isCompactBlocks = false
    @State private var showFullContentInline = false
    @State private var copiedReplyConfirmation = false
    @FocusState private var focused: TickerDecisionSession.Draft.Field?
    private var isQuickNoteFocused: Bool { focused == .note }

    public init(
        item: TickerItem,
        style: TickerVisualStyle = .system,
        compact: Bool = false,
        store: TickerStore = .shared,
        initialPendingActionID: String? = nil,
        onResponded: ((TickerUserResponse) -> Void)? = nil,
        onActionCommitted: ((TickerCardAction, TickerUserResponse) -> Void)? = nil,
        onHeightChanged: (() -> Void)? = nil
    ) {
        self.draft = store.decisions.draft(for: item)
        self.item = item
        self.style = style
        self.compact = compact
        self.store = store
        self.initialPendingActionID = initialPendingActionID
        self.onResponded = onResponded
        self.onActionCommitted = onActionCommitted
        self.onHeightChanged = onHeightChanged
    }

    private var liveItem: TickerItem {
        // Keep an open form frozen, but let delivery and acknowledgments advance in place.
        guard let current = store.items.first(where: { $0.id == item.id }) else { return item }
        if embedded && (item.hasPendingInteraction || current.interaction?.response?.id != item.interaction?.response?.id) {
            return item
        }
        return current
    }

    private var trimmedInput: String {
        draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasAnyProvidedTextInput: Bool {
        if !trimmedInput.isEmpty { return true }
        return draft.formValues.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func effectiveInputSpec(for interaction: TickerInteractionState) -> TickerCardInputSpec? {
        if let spec = interaction.input {
            return spec
        }
        if draft.stagedObserverNote != nil || interaction.actions.contains(where: \.requiresInput) {
            return TickerCardInputSpec(
                placeholder: "Digite sua nota ou ajuste aqui…",
                multiline: true,
                submitLabel: nil
            )
        }
        return nil
    }

    private func focusInputAndRequestNote(for action: TickerCardAction) {
        draft.pendingInputActionID = action.id
        highlightInputRequired = true
        draft.commitFeedback = embedded ? "Digite sua nota e escolha a ação para enviar." : "Digite sua nota abaixo e pressione ⌘↩ ou clique em '\(action.label)' novamente."
        if let win = windowBox.window {
            win.makeKeyAndOrderFront(nil)
        }
        focused = .note
        DispatchQueue.main.async {
            if let win = windowBox.window {
                win.makeKeyAndOrderFront(nil)
            }
            focused = .note
            onHeightChanged?()
        }
    }

    public var body: some View {
        if let interaction = liveItem.interaction {
            let status = interaction.effectiveStatus
            let shape = RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)

            VStack(alignment: .leading, spacing: compact ? 10 : 12) {
                provenanceHeader(interaction: interaction, status: status)

                if interaction.multiTurn && !interaction.threadMessages.isEmpty {
                    threadHistoryView(messages: interaction.threadMessages)
                }

                if !embedded, let fullContent = liveItem.fullContent, !fullContent.isEmpty {
                    inlineFullContentBanner(fullContent)
                }

                if !interaction.blocks.isEmpty {
                    let infoBlocks = interaction.blocks.filter { !Self.isInteractiveInputBlock($0) }
                    let formBlocks = interaction.blocks.filter { Self.isInteractiveInputBlock($0) }
                    if isCompactBlocks && !infoBlocks.isEmpty {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isCompactBlocks = false
                                onHeightChanged?()
                            }
                        } label: {
                            HStack(spacing: metrics.space(6)) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: metrics.icon(9.5), weight: .semibold))
                                    .foregroundStyle(TickerTheme.accent)
                                Text("Modo enxuto · \(infoBlocks.count) \(infoBlocks.count == 1 ? "bloco oculto" : "blocos ocultos")")
                                    .font(metrics.font(11, weight: .medium))
                                    .foregroundStyle(style.secondaryText)
                                Spacer()
                                Text("Ver completo ▾")
                                    .font(metrics.font(10.5, weight: .semibold))
                                    .foregroundStyle(TickerTheme.accent)
                            }
                            .padding(.horizontal, metrics.space(10))
                            .padding(.vertical, metrics.space(6))
                            .background(
                                RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                                    .fill(style.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                                    .strokeBorder(style.hairline, lineWidth: 0.65)
                            )
                        }
                        .buttonStyle(.plain)

                        if !formBlocks.isEmpty {
                            VStack(alignment: .leading, spacing: compact ? 8 : 10) {
                                ForEach(formBlocks) { block in
                                    widgetBlockView(block, isInteractive: status.isOpen)
                                }
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
                            ForEach(interaction.blocks) { block in
                                widgetBlockView(block, isInteractive: status.isOpen)
                            }
                        }
                    }
                }

                if status.isOpen, liveItem.streamID == nil {
                    if store.returns.isWaiting(liveItem) {
                        Button("Cancelar espera") { store.returns.cancel(item.id) }
                    } else {
                        if draft.preparedActionID != nil {
                            preparedReply(interaction)
                        } else {
                            if let inputSpec = effectiveInputSpec(for: interaction) {
                                quickNoteField(inputSpec, interaction: interaction)
                            }
                            if !interaction.actions.isEmpty {
                                actionButtonsBar(interaction: interaction)
                            }
                        }
                        if !interaction.actions.isEmpty {
                            TickerCardActionFlowLayout(spacing: metrics.space(12), lineSpacing: metrics.space(6)) {
                                Button { showWait.toggle() } label: {
                                    Label("Aguardar…", systemImage: "clock")
                                }
                                .popover(isPresented: $showWait) {
                                    TickerWaitEditor(store: store, item: liveItem) {
                                        showWait = false
                                        onDeferred?()
                                    }
                                }
                                if effectiveInputSpec(for: interaction) == nil || draft.preparedActionID != nil {
                                    Button { draft.toggleVoice(for: liveItem, using: voiceController) } label: {
                                        Label(voiceController.state.isListening ? "Parar" : "Ditar resposta", systemImage: "mic")
                                    }
                                    if let error = voiceController.state.errorMessage { Text(error).foregroundStyle(.orange) }
                                }
                            }.font(metrics.font(.caption).weight(.semibold)).foregroundStyle(style.secondaryText)
                        }
                        if voiceController.state.isListening {
                            Text(voiceController.liveTranscript).font(metrics.font(.callout)).foregroundStyle(.orange)
                        }
                    }

                    if let feedback = draft.commitFeedback {
                        HStack(spacing: metrics.space(6)) {
                            Image(systemName: "pencil.and.outline")
                                .font(.system(size: metrics.icon(11), weight: .semibold))
                            Text(feedback)
                                .font(metrics.font(11.5, weight: .medium))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(TickerTheme.urgent)
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(6.5))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                                .fill(TickerTheme.urgent.opacity(0.11))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                                .strokeBorder(TickerTheme.urgent.opacity(0.32), lineWidth: 0.75)
                        )
                    }
                } else if status == .responded, let response = interaction.response {
                    committedReceiptCard(interaction: interaction, response: response)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    closedStatusBanner(status: status)
                }
            }
            .disabled(draft.isSuperseded && status.isOpen)
            .onChange(of: draft.isSuperseded) { _, stale in
                if stale {
                    focused = nil
                    voiceController.stopListening(commitFinal: false)
                }
            }
            .padding(compact ? 12 : 15)
            .background(shape.fill(style.surface))
            .background(TickerHostWindowBinder(box: windowBox))
            .overlay(shape.strokeBorder(borderColor(for: status), lineWidth: status.isOpen ? 0.9 : 0.75))
            .animation(.easeOut(duration: 0.2), value: status)
            .onAppear {
                if !embedded { installHotkeyMonitor() }
                applyInitialPendingActionIfNeeded(interaction: interaction)
                withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: true)) {
                    livePulseOn = true
                }
            }
            .onChange(of: draft.stagedObserverNote) { _, note in
                guard note != nil else { return }
                highlightInputRequired = false
                focused = .note
                onHeightChanged?()
            }
            .onChange(of: focused) { _, field in
                guard embedded, let field else { return }
                draft.focusedField = field
            }
            .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { note in
                guard embedded, let focused, let editor = note.object as? NSTextView,
                      let host = windowBox.window, editor.window === host, host.firstResponder === editor else { return }
                draft.focusedField = focused
                draft.selection = editor.selectedRange()
            }
            .task {
                guard embedded, let field = draft.focusedField else { return }
                let range = draft.selection
                // Wait for the destination hosting view to be attached before claiming its field editor.
                for _ in 0..<12 {
                    guard !Task.isCancelled else { return }
                    if let host = windowBox.window, host.isVisible {
                        host.makeKeyAndOrderFront(nil)
                        focused = field
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                }
                guard let range else { return }
                for _ in 0..<12 {
                    try? await Task.sleep(for: .milliseconds(16))
                    guard !Task.isCancelled, focused == field else { return }
                    if let editor = windowBox.window?.firstResponder as? NSTextView,
                       NSMaxRange(range) <= editor.string.utf16.count {
                        editor.setSelectedRange(range)
                        editor.scrollRangeToVisible(range)
                        return
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
                if note.object == nil || (note.object as? NSWindow) === windowBox.window {
                    voiceController.stopListening(commitFinal: false)
                }
            }
            .onChange(of: initialPendingActionID) { _, _ in
                applyInitialPendingActionIfNeeded(interaction: interaction)
            }
            .onChange(of: status) { _, _ in
                onHeightChanged?()
            }
            .onChange(of: draft.inputText) { _, newValue in
                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if draft.stagedObserverNote?.text != newValue && (highlightInputRequired || draft.commitFeedback != nil) {
                        highlightInputRequired = false
                        draft.commitFeedback = nil
                    }
                }
            }
            .onChange(of: voiceController.state) { _, newState in
                TickerHUDRuntimeState.shared.isVoiceListening = newState.isListening || newState == .requestingPermission
            }
            .onDisappear {
                removeHotkeyMonitor()
                if voiceController.state.isListening || voiceController.state == .requestingPermission {
                    voiceController.stopListening(commitFinal: false)
                }
                TickerHUDRuntimeState.shared.isVoiceListening = false
            }
        }
    }

    // MARK: - Provenance Header

    private func provenanceHeader(
        interaction: TickerInteractionState,
        status: TickerInteractionStatus
    ) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            TickerCardActionFlowLayout(spacing: metrics.space(7), lineSpacing: metrics.space(6)) {
                if status.isOpen {
                    liveAgentPresencePill(interaction: interaction, now: now)
                } else if status == .responded, let response = interaction.response {
                    respondedStatusPill(
                        interaction: interaction,
                        actionLabel: response.actionLabel
                    )
                } else {
                    HStack(spacing: metrics.space(4.5)) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: metrics.icon(10), weight: .semibold))
                            .foregroundStyle(style.tertiaryText)
                        Text(interaction.provenance)
                            .font(metrics.font(10.5, weight: .semibold))
                            .foregroundStyle(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    statusPill(status)
                }

                if let tpl = interaction.templateID, !tpl.isEmpty {
                    Text(tpl)
                        .font(metrics.font(9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(style.secondaryText)
                        .padding(.horizontal, metrics.space(6.5))
                        .padding(.vertical, metrics.space(2))
                        .background(Capsule().fill(style.surface))
                        .overlay(Capsule().strokeBorder(style.hairline, lineWidth: 0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let expiresAt = interaction.expiresAt, status.isOpen {
                    Text(expiryCountdownLabel(until: expiresAt, now: now))
                        .font(metrics.font(9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(expiresAt.timeIntervalSince(now) < 120 ? TickerTheme.urgent : style.tertiaryText)
                        .fixedSize()
                }

                if !interaction.blocks.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            isCompactBlocks.toggle()
                            onHeightChanged?()
                        }
                    } label: {
                        HStack(spacing: metrics.space(3.5)) {
                            Image(systemName: isCompactBlocks ? "doc.text" : "bolt.fill")
                                .font(.system(size: metrics.icon(9), weight: .semibold))
                            Text(isCompactBlocks ? "Completo" : "Enxuto")
                                .font(metrics.font(10, weight: .semibold))
                        }
                        .foregroundStyle(isCompactBlocks ? TickerTheme.accent : style.secondaryText)
                        .padding(.horizontal, metrics.space(7.5))
                        .padding(.vertical, metrics.space(3))
                        .background(Capsule().fill(isCompactBlocks ? TickerTheme.accent.opacity(0.14) : style.surface))
                        .overlay(Capsule().strokeBorder(isCompactBlocks ? TickerTheme.accent.opacity(0.35) : style.hairline, lineWidth: 0.65))
                    }
                    .buttonStyle(.plain)
                    .help(isCompactBlocks ? "Expandir todos os blocos do card" : "Recolher blocos extras e mostrar só o essencial")
                }

                if !compact {
                    Button {
                        templateNameDraft = interaction.templateID?
                            .replacingOccurrences(of: "_", with: " ")
                            .capitalized ?? "Meu Template"
                        showSaveTemplatePopover = true
                    } label: {
                        HStack(spacing: metrics.space(3.5)) {
                            Image(systemName: "square.grid.2x2.fill")
                                .font(.system(size: metrics.icon(9), weight: .semibold))
                            Text("Salvar Template")
                                .font(metrics.font(10, weight: .medium))
                        }
                        .foregroundStyle(style.secondaryText)
                        .padding(.horizontal, metrics.space(7))
                        .padding(.vertical, metrics.space(3))
                        .background(Capsule().fill(style.surface))
                        .overlay(Capsule().strokeBorder(style.hairline, lineWidth: 0.65))
                    }
                    .buttonStyle(.plain)
                    .help("Salvar estrutura deste card como template reutilizável")
                    .popover(isPresented: $showSaveTemplatePopover, arrowEdge: .bottom) {
                        saveTemplatePopoverContent(interaction: interaction)
                    }
                }
            }
        }
    }

    private func liveAgentPresencePill(interaction: TickerInteractionState, now: Date) -> some View {
        let broker = TickerResponseBroker.shared
        let hasWaiter = broker.hasSpecificWaiter(for: interaction.interactionID)
        let hasWebhook = TickerInteractionState.validatedSafeCallbackURL(interaction.callbackURL) != nil
        let lastHeartbeat = broker.lastHeartbeatDate(forPrincipalID: interaction.ownerPrincipalID)
        let heartbeatAge: TimeInterval? = lastHeartbeat.flatMap { date in
            let delta = max(0, now.timeIntervalSince(date))
            return delta <= 600 ? delta : nil
        }
        let hasSSE = broker.hasActiveListeners(
            for: interaction.interactionID,
            ownerPrincipalID: interaction.ownerPrincipalID
        )

        let dotColor: Color
        let isGlowing: Bool
        let labelText: String
        let tooltip: String

        if hasWaiter {
            dotColor = MiniBoxTheme.signalGreen
            isGlowing = true
            labelText = "Ouvindo ao vivo · \(interaction.provenance)"
            tooltip = "\(interaction.provenance) está aguardando sua resposta em tempo real (entrega instantânea)."
        } else if hasSSE {
            dotColor = MiniBoxTheme.signalGreen
            isGlowing = true
            labelText = "Conectado (SSE) · \(interaction.provenance)"
            tooltip = "\(interaction.provenance) está inscrito no stream ao vivo de respostas."
        } else if hasWebhook {
            dotColor = MiniBoxTheme.signalGreen
            isGlowing = true
            labelText = "Push ativo · \(interaction.provenance)"
            tooltip = "Canal 2-Way com push automático via webhook seguro para \(interaction.provenance)."
        } else {
            // Honest presence: heartbeat alone does NOT mean the agent is actively awaiting this card!
            dotColor = Color(red: 0.96, green: 0.72, blue: 0.26)
            isGlowing = false
            if let age = heartbeatAge {
                let ageText = heartbeatAgeLabel(seconds: age)
                labelText = "Assíncrono (\(ageText)) · \(interaction.provenance)"
            } else {
                labelText = "Assíncrono · \(interaction.provenance)"
            }
            tooltip = "Sem escuta ao vivo agora: sua resposta fica salva no MiniBox até \(interaction.provenance) buscar (ou você pode copiar)."
        }

        let isHighlighted = hasWaiter || hasWebhook || hasSSE

        return HStack(spacing: metrics.space(5.5)) {
            ZStack {
                if isGlowing {
                    Circle()
                        .fill(dotColor.opacity(livePulseOn ? 0.35 : 0.10))
                        .frame(width: 11, height: 11)
                }
                Circle()
                    .fill(dotColor)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(labelText)
                .font(metrics.font(10, weight: .semibold))
                .foregroundStyle(isHighlighted ? dotColor : style.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, metrics.space(8.5))
        .padding(.vertical, metrics.space(3.5))
        .background(
            Capsule().fill(
                isHighlighted ? dotColor.opacity(0.13) : style.surface
            )
        )
        .overlay(
            Capsule().strokeBorder(
                isHighlighted ? dotColor.opacity(0.35) : style.hairline,
                lineWidth: 0.7
            )
        )
        .help(tooltip)
    }

    private func heartbeatAgeLabel(seconds: TimeInterval) -> String {
        let secs = Int(seconds)
        if secs < 45 { return "agora" }
        let mins = max(1, secs / 60)
        return "\(mins)m"
    }

    private static func isInteractiveInputBlock(_ block: TickerWidgetBlock) -> Bool {
        switch block {
        case .checklist, .choiceGroup, .textInput:
            return true
        case .callout, .keyValue, .codeDiff, .progress:
            return false
        }
    }

    private func inlineFullContentBanner(_ fullContent: String) -> some View {
        let previewLines = fullContent.split(separator: "\n").count
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showFullContentInline.toggle()
                    onHeightChanged?()
                }
            } label: {
                HStack(spacing: metrics.space(6)) {
                    Image(systemName: showFullContentInline ? "doc.text.fill" : "doc.plaintext")
                        .font(.system(size: metrics.icon(10.5), weight: .semibold))
                        .foregroundStyle(TickerTheme.accent)
                    Text(showFullContentInline ? "Ocultar documento / contexto completo" : "Ver documento / plano completo (\(previewLines) linhas)")
                        .font(metrics.font(11.5, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                    Spacer()
                    Image(systemName: showFullContentInline ? "chevron.up" : "chevron.down")
                        .font(.system(size: metrics.icon(9.5), weight: .semibold))
                        .foregroundStyle(style.tertiaryText)
                }
                .padding(.horizontal, metrics.space(10))
                .padding(.vertical, metrics.space(7))
                .background(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).fill(TickerTheme.accent.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).strokeBorder(TickerTheme.accent.opacity(0.28), lineWidth: 0.7))
            }
            .buttonStyle(.plain)

            if showFullContentInline {
                ScrollView(.vertical, showsIndicators: true) {
                    Text(fullContent)
                        .font(metrics.font(11.5))
                        .foregroundStyle(style.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(metrics.space(10))
                }
                .frame(maxHeight: 240)
                .background(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).fill(style.surface))
                .overlay(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).strokeBorder(style.hairline, lineWidth: 0.7))
            }
        }
    }

    private func threadHistoryView(messages: [TickerThreadMessage]) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack(spacing: metrics.space(5)) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: metrics.icon(9.5), weight: .semibold))
                    .foregroundStyle(TickerTheme.accent)
                Text("Conversa 2-Way (\(messages.count) \(messages.count == 1 ? "turno" : "turnos"))")
                    .font(metrics.font(10, weight: .semibold))
                    .foregroundStyle(style.secondaryText)
            }

            VStack(alignment: .leading, spacing: metrics.space(5)) {
                ForEach(messages.suffix(6)) { msg in
                    HStack(alignment: .top, spacing: metrics.space(6)) {
                        if msg.role == .human {
                            Spacer(minLength: 24)
                        }
                        VStack(alignment: msg.role == .human ? .trailing : .leading, spacing: metrics.space(2)) {
                            Text("\(msg.author)\(msg.actionLabel.map { " · \($0)" } ?? "")")
                                .font(metrics.font(9.5, weight: .semibold))
                                .foregroundStyle(msg.role == .human ? TickerTheme.accent : style.tertiaryText)
                            Text(msg.text)
                                .font(metrics.font(11.5))
                                .foregroundStyle(style.primaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, metrics.space(9))
                        .padding(.vertical, metrics.space(6))
                        .background(
                            RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                                .fill(msg.role == .human ? TickerTheme.accent.opacity(0.14) : style.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                                .strokeBorder(msg.role == .human ? TickerTheme.accent.opacity(0.28) : style.hairline, lineWidth: 0.65)
                        )
                        if msg.role == .agent {
                            Spacer(minLength: 24)
                        }
                    }
                }
            }
        }
    }

    private func receiptStatus(_ interaction: TickerInteractionState) -> (Color, String, String) {
        switch interaction.agentReceipt?.phase {
        case .received:
            return interaction.agentReceipt?.declaredByAgent == true
                ? (.teal, "checkmark.circle.fill", "Agente confirmou")
                : (.blue, "paperplane.fill", "Transporte confirmado")
        case .completed: return (MiniBoxTheme.signalGreen, "checkmark.seal.fill", "Concluído")
        case .failed: return (TickerTheme.breaking, "exclamationmark.triangle.fill", "Falhou")
        case nil:
            if interaction.deliveredToAgentAt != nil {
                return (.blue, "paperplane.fill", "Transporte confirmado")
            }
            return (MiniBoxTheme.signalAmber, "clock.arrow.circlepath", "Salvo")
        }
    }

    private func respondedStatusPill(
        interaction: TickerInteractionState,
        actionLabel: String
    ) -> some View {
        let (accent, icon, status) = receiptStatus(interaction)
        let title = "\(status) · \(actionLabel)"

        return HStack(spacing: metrics.space(5)) {
            Image(systemName: icon)
                .font(.system(size: metrics.icon(10), weight: .semibold))
                .foregroundStyle(accent)
            Text(title)
                .font(metrics.font(10, weight: .semibold))
                .foregroundStyle(accent)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, metrics.space(8.5))
        .padding(.vertical, metrics.space(3.5))
        .background(Capsule().fill(accent.opacity(0.13)))
        .overlay(Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 0.7))
    }

    private func saveTemplatePopoverContent(interaction: TickerInteractionState) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: metrics.icon(11), weight: .semibold))
                    .foregroundStyle(TickerTheme.accent)
                Text("Salvar como Template")
                    .font(metrics.font(12.5, weight: .semibold))
            }

            TextField("Nome do template…", text: $templateNameDraft)
                .textFieldStyle(.roundedBorder)
                .font(metrics.font(12))
                .frame(width: 220)
                .onSubmit {
                    saveTemplate(interaction: interaction)
                }

            Text("\(interaction.blocks.count) bloco(s) · \(interaction.actions.count) ação(ões)")
                .font(metrics.font(10.5, design: .monospaced))
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancelar") {
                    showSaveTemplatePopover = false
                }
                .controlSize(.small)

                Button("Salvar") {
                    saveTemplate(interaction: interaction)
                }
                .buttonStyle(.borderedProminent)
                .tint(TickerTheme.accent)
                .controlSize(.small)
                .disabled(templateNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(metrics.space(14))
    }

    private func saveTemplate(interaction: TickerInteractionState) {
        let cleaned = templateNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let saved = TickerTemplateStore.shared.saveFromInteraction(
            name: cleaned,
            description: "Salvo de \(liveItem.source) (#\(liveItem.channel))",
            interaction: interaction,
            priority: liveItem.priority
        )
        showSaveTemplatePopover = false
        ToastHUD.shared.show(
            title: "Template Salvo · \(saved.name)",
            subtitle: "ID: \(saved.id) — disponível para agentes MCP",
            symbolName: "checkmark.circle.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }

    private func statusPill(_ status: TickerInteractionStatus) -> some View {
        let (label, color) = statusDisplay(status)
        return HStack(spacing: metrics.space(4)) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(label)
                .font(metrics.font(9.5, weight: .bold))
                .tracking(0.35)
        }
        .foregroundStyle(color)
        .padding(.horizontal, metrics.space(7))
        .padding(.vertical, metrics.space(2.5))
        .background(Capsule().fill(color.opacity(0.14)))
        .fixedSize()
    }

    private func statusDisplay(_ status: TickerInteractionStatus) -> (String, Color) {
        switch status {
        case .pending: return ("Pendente", TickerTheme.breaking)
        case .viewed: return ("Visualizado", TickerTheme.urgent)
        case .responded: return ("Respondido", MiniBoxTheme.signalGreen)
        case .expired: return ("Expirado", .secondary)
        case .cancelled: return ("Cancelado", .secondary)
        }
    }

    private func borderColor(for status: TickerInteractionStatus) -> Color {
        switch status {
        case .pending: return TickerTheme.breaking.opacity(0.35)
        case .viewed: return TickerTheme.urgent.opacity(0.32)
        case .responded: return MiniBoxTheme.signalGreen.opacity(0.32)
        case .expired, .cancelled: return style.hairline
        }
    }

    private func expiryCountdownLabel(until date: Date, now: Date = Date()) -> String {
        let seconds = Int(date.timeIntervalSince(now))
        if seconds <= 0 { return "Expirado" }
        if seconds < 60 { return "Expira em \(seconds)s" }
        let mins = seconds / 60
        if mins < 60 { return "Expira em \(mins)m" }
        let hours = mins / 60
        return "Expira em \(hours)h"
    }

    // MARK: - 7 Declarative Widget Blocks

    @ViewBuilder
    private func widgetBlockView(_ block: TickerWidgetBlock, isInteractive: Bool) -> some View {
        switch block {
        case .callout(_, let tone, let title, let body):
            calloutBlock(tone: tone, title: title, body: body)

        case .keyValue(_, let title, let rows):
            keyValueBlock(title: title, rows: rows)

        case .codeDiff(let id, let title, let language, let snippet):
            codeDiffBlock(id: id, title: title, language: language, snippet: snippet)

        case .progress(_, let label, let value, let detail):
            progressBlock(label: label, value: value, detail: detail)

        case .checklist(let id, let title, let items):
            checklistBlock(id: id, title: title, items: items, isInteractive: isInteractive)

        case .choiceGroup(let id, let title, let options, let multiSelect):
            choiceGroupBlock(
                id: id,
                title: title,
                options: options,
                multiSelect: multiSelect,
                isInteractive: isInteractive
            )

        case .textInput(let id, let label, let placeholder, let multiline, _):
            textInputBlock(
                id: id,
                label: label,
                placeholder: placeholder,
                multiline: multiline,
                isInteractive: isInteractive
            )
        }
    }

    private func calloutBlock(tone: TickerCalloutTone, title: String?, body: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
        return HStack(alignment: .top, spacing: metrics.space(11)) {
            RoundedRectangle(cornerRadius: metrics.corner(2), style: .continuous)
                .fill(tone.color)
                .frame(width: 3.5)

            Image(systemName: tone.symbolName)
                .font(.system(size: metrics.icon(13), weight: .semibold))
                .foregroundStyle(tone.color)
                .padding(.top, metrics.space(1.5))

            VStack(alignment: .leading, spacing: metrics.space(4)) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(metrics.font(13, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                }
                TickerEditorialText.markdown(body)
                    .font(metrics.font(13))
                    .foregroundStyle(style.primaryText.opacity(0.86))
                    .lineSpacing(4.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, metrics.space(13))
        .padding(.vertical, metrics.space(11))
        .background(shape.fill(tone.color.opacity(0.10)))
        .overlay(shape.strokeBorder(tone.color.opacity(0.28), lineWidth: 0.85))
    }

    private func keyValueBlock(title: String?, rows: [TickerKeyValueRow]) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(7)) {
            if let title, !title.isEmpty {
                Text(title.uppercased())
                    .font(metrics.font(9.5, weight: .semibold))
                    .tracking(0.55)
                    .foregroundStyle(style.tertiaryText)
            }

            let layout = metrics.text > 1.35 ? AnyLayout(VStackLayout(alignment: .leading, spacing: metrics.space(3)))
                                              : AnyLayout(HStackLayout(alignment: .top, spacing: metrics.space(12)))
            ForEach(rows) { row in
                layout {
                    Text(row.label)
                        .font(metrics.font(11, weight: .medium))
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: metrics.space(6)) {
                        Text(row.value)
                            .font(metrics.font(11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(style.primaryText)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)

                        if let badge = row.badge, !badge.isEmpty {
                            Text(badge)
                                .font(metrics.font(9, weight: .bold, design: .monospaced))
                                .foregroundStyle(TickerTheme.accent)
                                .padding(.horizontal, metrics.space(6))
                                .padding(.vertical, metrics.space(1.5))
                                .background(Capsule().fill(TickerTheme.accent.opacity(0.14)))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    private func codeDiffBlock(id: String, title: String?, language: String?, snippet: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let lines = snippet.components(separatedBy: "\n")
        let isCopied = copiedBlockIDs.contains(id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: metrics.icon(9.5), weight: .semibold))
                    .foregroundStyle(Color(white: 0.62))

                Text(title ?? "Diff / Code")
                    .font(metrics.font(10.5, weight: .semibold))
                    .foregroundStyle(Color(white: 0.88))
                    .fixedSize(horizontal: false, vertical: true)

                if let language, !language.isEmpty {
                    Text(language)
                        .font(metrics.font(9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(white: 0.62))
                        .padding(.horizontal, metrics.space(5))
                        .padding(.vertical, metrics.space(1))
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }

                Spacer(minLength: 6)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(snippet, forType: .string)
                    copiedBlockIDs.insert(id)
                    ToastHUD.shared.show(
                        title: "Snippet Copiado",
                        subtitle: title ?? "Code Diff",
                        symbolName: "doc.on.clipboard.fill",
                        accent: MiniBoxTheme.signalGreen
                    )
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedBlockIDs.remove(id)
                    }
                } label: {
                    HStack(spacing: metrics.space(4)) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: metrics.icon(9), weight: .semibold))
                        Text(isCopied ? "Copiado" : "Copiar")
                            .font(metrics.font(10, weight: .medium))
                    }
                    .foregroundStyle(isCopied ? MiniBoxTheme.signalGreen : Color(white: 0.76))
                    .padding(.horizontal, metrics.space(7))
                    .padding(.vertical, metrics.space(2.5))
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(7))
            .background(Color.white.opacity(0.04))

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.75)

            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: metrics.space(1.5)) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        diffLineView(line)
                    }
                }
                .padding(.vertical, metrics.space(8))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: compact ? 130 : 210)
        }
        .background(shape.fill(Color(red: 0.08, green: 0.09, blue: 0.11)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75))
    }

    private func diffLineView(_ line: String) -> some View {
        let isAdded = line.hasPrefix("+") && !line.hasPrefix("+++")
        let isRemoved = line.hasPrefix("-") && !line.hasPrefix("---")
        let isHunk = line.hasPrefix("@@")

        let fgColor: Color = {
            if isAdded { return Color(red: 0.45, green: 0.92, blue: 0.65) }
            if isRemoved { return Color(red: 0.98, green: 0.56, blue: 0.52) }
            if isHunk { return Color(red: 0.56, green: 0.78, blue: 0.98) }
            return Color(white: 0.85)
        }()

        let bgColor: Color = {
            if isAdded { return Color(red: 0.16, green: 0.78, blue: 0.48).opacity(0.16) }
            if isRemoved { return Color(red: 0.94, green: 0.30, blue: 0.25).opacity(0.16) }
            if isHunk { return Color(red: 0.24, green: 0.62, blue: 0.88).opacity(0.12) }
            return Color.clear
        }()

        return Text(line.isEmpty ? " " : line)
            .font(metrics.font(10.5, weight: (isAdded || isRemoved) ? .medium : .regular, design: .monospaced))
            .foregroundStyle(fgColor)
            .textSelection(.enabled)
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(1))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bgColor)
    }

    private func progressBlock(label: String, value: Double, detail: String?) -> some View {
        let safeValue = value.isFinite ? min(1.0, max(0.0, value)) : 0.0
        let pct = Int((safeValue * 100.0).rounded())
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)

        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                Text(label)
                    .font(metrics.font(11.5, weight: .semibold))
                    .foregroundStyle(style.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text("\(pct)%")
                    .font(metrics.font(11.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(safeValue >= 1.0 ? MiniBoxTheme.signalGreen : TickerTheme.accent)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(style.hairline.opacity(0.9))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: safeValue >= 1.0
                                    ? [MiniBoxTheme.signalGreen, MiniBoxTheme.signalGreen.opacity(0.8)]
                                    : [TickerTheme.accent, TickerTheme.accentDeep],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * safeValue))
                        .animation(.easeInOut(duration: 0.35), value: safeValue)
                }
            }
            .frame(height: 7)

            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(metrics.font(10.5))
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    private func checklistBlock(
        id: String,
        title: String?,
        items: [TickerChecklistItem],
        isInteractive: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let selectedSet = draft.checkedIDs[id] ?? Set(items.filter(\.checked).map(\.id))

        return VStack(alignment: .leading, spacing: metrics.space(7)) {
            if let title, !title.isEmpty {
                HStack {
                    Text(title.uppercased())
                        .font(metrics.font(9.5, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(style.tertiaryText)
                    Spacer()
                    Text("\(selectedSet.count)/\(items.count)")
                        .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(style.secondaryText)
                }
            }

            VStack(alignment: .leading, spacing: metrics.space(5)) {
                ForEach(items) { chk in
                    let isChecked = selectedSet.contains(chk.id)
                    Button {
                        guard isInteractive else { return }
                        var updated = draft.checkedIDs[id] ?? Set(items.filter(\.checked).map(\.id))
                        if updated.contains(chk.id) {
                            updated.remove(chk.id)
                        } else {
                            updated.insert(chk.id)
                        }
                        draft.checkedIDs[id] = updated
                    } label: {
                        HStack(alignment: .top, spacing: metrics.space(8)) {
                            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                .font(.system(size: metrics.icon(13), weight: .medium))
                                .foregroundStyle(isChecked ? MiniBoxTheme.signalGreen : style.secondaryText)
                                .padding(.top, metrics.space(0.5))

                            Text(chk.label)
                                .font(metrics.font(12, weight: isChecked ? .medium : .regular))
                                .foregroundStyle(isChecked ? style.secondaryText : style.primaryText)
                                .strikethrough(isChecked, color: style.tertiaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!isInteractive)
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    private func choiceGroupBlock(
        id: String,
        title: String?,
        options: [TickerChoiceOption],
        multiSelect: Bool,
        isInteractive: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let current = draft.selectedChoices[id] ?? []

        return VStack(alignment: .leading, spacing: metrics.space(7)) {
            HStack {
                if let title, !title.isEmpty {
                    Text(title.uppercased())
                        .font(metrics.font(9.5, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(style.tertiaryText)
                }
                Spacer()
                Text(multiSelect ? "Múltipla escolha" : "Escolha única")
                    .font(metrics.font(9.5, weight: .medium))
                    .foregroundStyle(style.tertiaryText)
            }

            VStack(alignment: .leading, spacing: metrics.space(6)) {
                ForEach(options) { option in
                    let isSelected = current.contains(option.id)
                    let pillShape = RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)

                    Button {
                        guard isInteractive else { return }
                        var updated = draft.selectedChoices[id] ?? []
                        if multiSelect {
                            if let idx = updated.firstIndex(of: option.id) {
                                updated.remove(at: idx)
                            } else {
                                updated.append(option.id)
                            }
                        } else {
                            updated = [option.id]
                        }
                        draft.selectedChoices[id] = updated
                    } label: {
                        HStack(alignment: .top, spacing: metrics.space(8)) {
                            Image(systemName: choiceIconName(multiSelect: multiSelect, isSelected: isSelected))
                                .font(.system(size: metrics.icon(12.5), weight: .semibold))
                                .foregroundStyle(isSelected ? TickerTheme.accent : style.tertiaryText)
                                .padding(.top, metrics.space(1))

                            VStack(alignment: .leading, spacing: metrics.space(2)) {
                                Text(option.label)
                                    .font(metrics.font(12, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(style.primaryText)
                                if let detail = option.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(metrics.font(10.5))
                                        .foregroundStyle(style.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(7))
                        .background(
                            pillShape.fill(
                                isSelected
                                    ? TickerTheme.accent.opacity(0.14)
                                    : style.surface
                            )
                        )
                        .overlay(
                            pillShape.strokeBorder(
                                isSelected ? TickerTheme.accent.opacity(0.55) : style.hairline,
                                lineWidth: isSelected ? 1.0 : 0.75
                            )
                        )
                        .contentShape(pillShape)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isInteractive)
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    private func choiceIconName(multiSelect: Bool, isSelected: Bool) -> String {
        if multiSelect {
            return isSelected ? "checkmark.circle.fill" : "circle"
        }
        return isSelected ? "largecircle.fill.circle" : "circle"
    }

    private func textInputBlock(
        id: String,
        label: String?,
        placeholder: String,
        multiline: Bool,
        isInteractive: Bool
    ) -> some View {
        let binding = Binding<String>(
            get: { draft.formValues[id] ?? "" },
            set: { draft.formValues[id] = $0 }
        )
        let shape = RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)

        return VStack(alignment: .leading, spacing: metrics.space(5)) {
            if let label, !label.isEmpty {
                Text(label)
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(style.primaryText)
            }

            if multiline {
                TextField(placeholder, text: binding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(metrics.font(13))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(3...6)
                    .disabled(!isInteractive)
                    .focused($focused, equals: .form(id))
                    .padding(.horizontal, metrics.space(11))
                    .padding(.vertical, metrics.space(8.5))
                    .background(shape.fill(style.surface))
                    .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.85))
            } else {
                TextField(placeholder, text: binding)
                    .textFieldStyle(.plain)
                    .font(metrics.font(13))
                    .foregroundStyle(style.primaryText)
                    .disabled(!isInteractive)
                    .focused($focused, equals: .form(id))
                    .padding(.horizontal, metrics.space(11))
                    .padding(.vertical, metrics.space(8))
                    .background(shape.fill(style.surface))
                    .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.85))
            }
        }
    }

    @ViewBuilder private func preparedReply(_ interaction: TickerInteractionState) -> some View {
        if let action = interaction.actions.first(where: { $0.id == draft.preparedActionID }) {
            VStack(alignment: .leading, spacing: metrics.space(9)) {
                Menu {
                    ForEach(interaction.actions) { option in
                        Button(option.label) { draft.preparedActionID = option.id }
                    }
                } label: {
                    Label("Para \(interaction.provenance) · \(action.label)", systemImage: "paperplane")
                        .font(metrics.font(.headline)).foregroundStyle(.mint)
                }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                TextField("Mensagem…", text: $draft.inputText, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(2...8).focused($focused, equals: .note)
                    .padding(metrics.space(9)).background(style.surface, in: RoundedRectangle(cornerRadius: metrics.corner(8)))
                TickerCardActionFlowLayout {
                    Button {
                        commitAction(action, interaction: interaction, explicitClick: true)
                    } label: {
                        Text("Enviar para \(interaction.provenance)").fontWeight(.semibold)
                            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(6))
                            .foregroundStyle(.black).background(.mint, in: Capsule())
                    }.buttonStyle(.plain).disabled(voiceController.state.isListening)
                    Button("Editar") { focused = .note }.padding(.vertical, metrics.space(6))
                    Button("Descartar") { draft.discard() }.padding(.vertical, metrics.space(6))
                }.font(metrics.font(.callout))
            }.padding(metrics.space(10)).background(.mint.opacity(0.09), in: RoundedRectangle(cornerRadius: metrics.corner(10)))
        }
    }

    // MARK: - Optional Quick Note Input (With Inline Voice Dictation)

    private func quickNoteField(_ spec: TickerCardInputSpec, interaction: TickerInteractionState) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let pendingAction = draft.pendingInputActionID.flatMap { id in
            interaction.actions.first(where: { $0.id == id })
        }
        let isListening = voiceController.state.isListening
        let borderStroke: Color = isListening
            ? MiniBoxTheme.vermilion
            : (highlightInputRequired
                ? TickerTheme.urgent
                : (isQuickNoteFocused ? TickerTheme.accent.opacity(0.75) : style.hairline))
        let borderWidth: CGFloat = (isListening || highlightInputRequired) ? 1.5 : (isQuickNoteFocused ? 1.2 : 0.85)
        let bgFill: Color = isListening
            ? MiniBoxTheme.vermilion.opacity(0.07)
            : (highlightInputRequired ? TickerTheme.urgent.opacity(0.08) : style.surface)

        return VStack(alignment: .leading, spacing: metrics.space(5)) {
            if let pendingAction, highlightInputRequired {
                HStack(spacing: metrics.space(5)) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: metrics.icon(10.5), weight: .semibold))
                    Text(embedded ? "Digite ou dite a nota e escolha uma ação." : "Digite ou dite a nota e clique em '\(pendingAction.label)'")
                        .font(metrics.font(11, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(TickerTheme.urgent)
            }

            HStack(alignment: spec.multiline ? .bottom : .center, spacing: metrics.space(6)) {
                if spec.multiline {
                    TextField(
                        isListening ? "Ouvindo (\(voiceController.language.shortLabel))…" : spec.placeholder,
                        text: $draft.inputText,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(metrics.font(13))
                    .foregroundStyle(style.primaryText)
                    .focused($focused, equals: .note)
                    .lineLimit(2...6)
                } else {
                    TextField(
                        isListening ? "Ouvindo (\(voiceController.language.shortLabel))…" : spec.placeholder,
                        text: $draft.inputText
                    )
                    .textFieldStyle(.plain)
                    .font(metrics.font(13))
                    .foregroundStyle(style.primaryText)
                    .focused($focused, equals: .note)
                    .onSubmit {
                        if isListening {
                            voiceController.stopListening(commitFinal: true)
                        } else if let pendingAction {
                            commitAction(pendingAction, interaction: interaction)
                        } else if draft.hasUnconfirmedObserverDraft {
                            // Never commit an Observer-staged draft via Return without an explicit action choice!
                            draft.commitFeedback = "Escolha um botão de ação abaixo para confirmar o envio."
                        } else if let primary = interaction.actions.first(where: { $0.style == .primary }) ?? interaction.actions.first {
                            commitAction(primary, interaction: interaction)
                        }
                    }
                }

                Button {
                    guard !TickerInteractionRuntime.isRunningTests else { return }
                    draft.toggleVoice(for: liveItem, using: voiceController)
                } label: {
                    Image(systemName: isListening ? "waveform.circle.fill" : "mic.fill")
                        .font(.system(size: metrics.icon(12), weight: .semibold))
                        .foregroundStyle(isListening ? .white : style.secondaryText)
                        .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                        .background(
                            RoundedRectangle(cornerRadius: metrics.corner(6.5), style: .continuous)
                                .fill(isListening ? MiniBoxTheme.vermilion : style.hairline.opacity(0.55))
                        )
                }
                .buttonStyle(.plain)
                .help(isListening ? "Parar ditado por voz" : "Ditar resposta por voz (\(voiceController.language.displayName))")
            }
            .padding(.leading, metrics.space(11))
            .padding(.trailing, metrics.space(7))
            .padding(.vertical, spec.multiline ? 8 : 6.5)
            .background(shape.fill(bgFill))
            .overlay(shape.strokeBorder(borderStroke, lineWidth: borderWidth))

            if isListening {
                HStack(spacing: metrics.space(5)) {
                    Circle()
                        .fill(MiniBoxTheme.vermilion)
                        .frame(width: 6, height: 6)
                    Text("Ouvindo em \(voiceController.language.displayName)… clique no mic para preparar a resposta")
                        .font(metrics.font(10.5, weight: .medium))
                        .foregroundStyle(MiniBoxTheme.vermilion)
                }
            } else if let voiceError = voiceController.state.errorMessage {
                HStack(spacing: metrics.space(5)) {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: metrics.icon(10)))
                    Text(voiceError)
                        .font(metrics.font(10.5, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(TickerTheme.urgent)
            }
        }
    }

    // MARK: - Native Action Bar (Spacious Wrapping Layout)

    private func actionButtonsBar(interaction: TickerInteractionState) -> some View {
        let primaryID = draft.pendingInputActionID
            ?? interaction.actions.first(where: { $0.style == .primary })?.id
            ?? interaction.actions.first?.id

        return TickerCardActionFlowLayout(spacing: metrics.space(8), lineSpacing: metrics.space(8)) {
            ForEach(Array(interaction.actions.enumerated()), id: \.element.id) { index, action in
                let needsNoteFirst = action.requiresInput && !hasAnyProvidedTextInput
                let keycapLabel = action.hotkey ?? (index < 9 ? "\(index + 1)" : nil)
                let isPrimary = action.id == primaryID
                let isPendingTarget = draft.pendingInputActionID == action.id

                Button {
                    commitAction(action, interaction: interaction, explicitClick: true)
                } label: {
                    HStack(spacing: metrics.space(6)) {
                        if let symbol = action.symbol {
                            Image(systemName: symbol)
                                .font(.system(size: metrics.icon(11.5), weight: .semibold))
                        } else if needsNoteFirst {
                            Image(systemName: "pencil")
                                .font(.system(size: metrics.icon(10.5), weight: .semibold))
                        }
                        Text(action.label)
                            .font(metrics.font(12.5, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let keycapLabel, !embedded {
                            Text(keycapLabel)
                                .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, metrics.space(5))
                                .padding(.vertical, metrics.space(1.5))
                                .background(
                                    RoundedRectangle(cornerRadius: metrics.corner(4), style: .continuous)
                                        .fill(actionKeycapFill(for: action.style))
                                )
                        }
                    }
                    .foregroundStyle(actionForeground(for: action.style, disabled: false))
                    .padding(.horizontal, metrics.space(14))
                    .frame(minHeight: metrics.controlHeight(34))
                    .background(
                        RoundedRectangle(cornerRadius: metrics.corner(8.5), style: .continuous)
                            .fill(actionBackground(for: action.style, disabled: needsNoteFirst))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: metrics.corner(8.5), style: .continuous)
                            .strokeBorder(
                                isPendingTarget
                                    ? TickerTheme.urgent
                                    : actionBorder(for: action.style, disabled: needsNoteFirst),
                                lineWidth: isPendingTarget ? 1.4 : 0.85
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: metrics.corner(8.5), style: .continuous))
                }
                .buttonStyle(.plain)
                .help(
                    needsNoteFirst
                        ? "Clique para escrever sua nota e enviar '\(action.label)' (⌘↩)"
                        : "\(action.label)\(isPrimary ? " (⌘↩)" : "")"
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionForeground(for actionStyle: TickerActionStyle, disabled: Bool) -> Color {
        switch actionStyle {
        case .primary:
            return .white
        case .secondary:
            return style.primaryText
        case .destructive:
            return disabled ? TickerTheme.breaking.opacity(0.65) : TickerTheme.breaking
        }
    }

    private func actionBackground(for actionStyle: TickerActionStyle, disabled: Bool) -> Color {
        switch actionStyle {
        case .primary:
            return disabled ? MiniBoxTheme.vermilion.opacity(0.45) : MiniBoxTheme.vermilion
        case .secondary:
            return style.surface
        case .destructive:
            return TickerTheme.breaking.opacity(0.12)
        }
    }

    private func actionBorder(for actionStyle: TickerActionStyle, disabled: Bool) -> Color {
        switch actionStyle {
        case .primary:
            return Color.white.opacity(0.18)
        case .secondary:
            return style.hairline
        case .destructive:
            return TickerTheme.breaking.opacity(disabled ? 0.20 : 0.38)
        }
    }

    private func actionKeycapFill(for actionStyle: TickerActionStyle) -> Color {
        switch actionStyle {
        case .primary:
            return Color.white.opacity(0.22)
        case .secondary:
            return style.hairline.opacity(0.85)
        case .destructive:
            return TickerTheme.breaking.opacity(0.18)
        }
    }

    // MARK: - Committed Receipt & Closed Banners

    private func savedReplyTitle(_ interaction: TickerInteractionState) -> String {
        let recipient = liveItem.authenticatedSource
            ?? TickerPrincipalStore.shared.principals.first { $0.id == interaction.ownerPrincipalID }?.name
            ?? "o agente"
        return "Resposta salva · aguardando \(recipient) retomar"
    }

    private func committedReceiptCard(
        interaction: TickerInteractionState,
        response: TickerUserResponse
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let receipt = interaction.agentReceipt

        let (accent, iconName, status) = receiptStatus(interaction)
        let isAwaitingPickup = receipt == nil && interaction.deliveredToAgentAt == nil
        let headlineText = isAwaitingPickup ? savedReplyTitle(interaction) : status
        let detail = receipt?.detail ?? (isAwaitingPickup ? interaction.deliveryError : nil)
        let timeReference = receipt?.updatedAt ?? interaction.deliveredToAgentAt ?? response.respondedAt

        return VStack(alignment: .leading, spacing: metrics.space(7)) {
            HStack(spacing: metrics.space(7)) {
                Image(systemName: iconName)
                    .font(.system(size: metrics.icon(13), weight: .semibold))
                    .foregroundStyle(accent)

                Text(headlineText)
                    .font(metrics.font(12.2, weight: .semibold))
                    .foregroundStyle(receipt?.phase == .failed ? TickerTheme.breaking : style.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text("· \(relativeResponseTime(timeReference))")
                    .font(metrics.font(11, design: .monospaced))
                    .foregroundStyle(style.secondaryText)

                Spacer()

                if !isAwaitingPickup {
                    Text(response.responder)
                        .font(metrics.font(10.5, weight: .medium))
                        .foregroundStyle(style.tertiaryText)
                }
            }

            if isAwaitingPickup {
                Button {
                    var summary = "[MiniBox 2-Way Reply] interaction_id=\(interaction.interactionID) response_id=\(response.id.uuidString) action=\(response.actionID) note=\(response.inputText ?? "")"
                    if !response.formValues.isEmpty || !response.selectedChoices.isEmpty || !response.checkedIDs.isEmpty {
                        let fields = response.toDictionary().filter { ["form_values", "selected_choices", "checked_ids"].contains($0.key) }
                        if let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) {
                            summary += "\n" + String(decoding: data, as: UTF8.self)
                        }
                    }
                    NSPasteboard.general.clearContents()
                    copiedReplyConfirmation = NSPasteboard.general.setString(summary, forType: .string)
                } label: {
                    Label(copiedReplyConfirmation ? "Copiado ✓" : "Copiar resposta", systemImage: "doc.on.doc")
                        .font(metrics.font(11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Copiar a resposta com os identificadores da interação e da resposta")
                .task(id: copiedReplyConfirmation) {
                    guard copiedReplyConfirmation else { return }
                    try? await Task.sleep(for: .milliseconds(1600))
                    if !Task.isCancelled { copiedReplyConfirmation = false }
                }
            }

            if let detail, !detail.isEmpty {
                HStack(alignment: .top, spacing: metrics.space(6)) {
                    Image(systemName: receipt?.phase == .failed ? "xmark.octagon.fill" : "sparkles")
                        .font(.system(size: metrics.icon(10), weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.top, metrics.space(1.5))
                    Text(detail)
                        .font(metrics.font(11.5, weight: .medium))
                        .foregroundStyle(receipt?.phase == .failed ? TickerTheme.breaking : style.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, metrics.space(8.5))
                .padding(.vertical, metrics.space(5.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous)
                        .fill(accent.opacity(0.11))
                )
            }

            if let note = response.inputText, !note.isEmpty {
                Text("“\(note)”")
                    .font(metrics.font(11.5))
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if !response.selectedChoices.isEmpty {
                let summary = response.selectedChoices
                    .sorted(by: { $0.key < $1.key })
                    .compactMap { _, values -> String? in
                        values.isEmpty ? nil : values.joined(separator: ", ")
                    }
                    .joined(separator: " · ")
                if !summary.isEmpty {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "list.bullet.circle.fill")
                            .font(.system(size: metrics.icon(10)))
                            .foregroundStyle(TickerTheme.accent)
                        Text("Escolhas: \(summary)")
                            .font(metrics.font(11, design: .monospaced))
                            .foregroundStyle(style.secondaryText)
                    }
                }
            }

            if !response.formValues.isEmpty {
                let nonEmpty = response.formValues
                    .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .sorted(by: { $0.key < $1.key })
                if !nonEmpty.isEmpty {
                    VStack(alignment: .leading, spacing: metrics.space(2)) {
                        ForEach(nonEmpty, id: \.key) { key, value in
                            Text("\(key): \(value)")
                                .font(metrics.font(10.5, design: .monospaced))
                                .foregroundStyle(style.secondaryText)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(accent.opacity(0.09)))
        .overlay(shape.strokeBorder(accent.opacity(0.32), lineWidth: 0.85))
    }

    private func closedStatusBanner(status: TickerInteractionStatus) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
        return HStack(spacing: metrics.space(7)) {
            Image(systemName: status == .expired ? "clock.badge.xmark" : "nosign")
                .font(.system(size: metrics.icon(11.5), weight: .semibold))
                .foregroundStyle(style.tertiaryText)
            Text(status == .expired ? "Esta solicitação expirou." : "Esta solicitação foi cancelada.")
                .font(metrics.font(11.5, weight: .medium))
                .foregroundStyle(style.secondaryText)
            Spacer()
        }
        .padding(.horizontal, metrics.space(10))
        .padding(.vertical, metrics.space(8))
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.7))
    }

    private func relativeResponseTime(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 45 { return "agora" }
        let mins = seconds / 60
        if mins < 60 { return "há \(mins)m" }
        let hours = mins / 60
        return "há \(hours)h"
    }

    // MARK: - State Seeding & Commit Logic

    private func applyInitialPendingActionIfNeeded(interaction: TickerInteractionState) {
        guard let targetID = initialPendingActionID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !targetID.isEmpty,
              interaction.effectiveStatus.isOpen,
              let action = interaction.actions.first(where: { $0.id == targetID }) else {
            return
        }
        focusInputAndRequestNote(for: action)
    }

    private func commitAction(_ action: TickerCardAction, interaction: TickerInteractionState, explicitClick: Bool = false) {
        guard !draft.isSuperseded, interaction.effectiveStatus.isOpen,
              !voiceController.state.isListening, voiceController.state != .requestingPermission else { return }
        if action.requiresInput && !hasAnyProvidedTextInput {
            focusInputAndRequestNote(for: action)
            return
        }
        draft.commitFeedback = nil
        highlightInputRequired = false
        draft.pendingInputActionID = nil

        let isLive = TickerResponseBroker.shared.hasLiveListener(for: interaction)
        guard let result = store.decisions.commit(draft, actionID: action.id, explicitClick: explicitClick, store: store) else { return }

        switch result {
        case .committed(let response), .alreadyResponded(let response):
            draft.hasUnconfirmedObserverDraft = false
            let toastTitle = isLive
                ? "✓ Resposta salva · enviando ao agente · \(response.actionLabel)"
                : "✓ \(savedReplyTitle(interaction)) · \(response.actionLabel)"
            ToastHUD.shared.show(
                title: toastTitle,
                subtitle: response.inputText ?? liveItem.text,
                symbolName: isLive ? "paperplane.circle.fill" : "checkmark.circle.fill",
                accent: isLive ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
            )
            onHeightChanged?()
            onActionCommitted?(action, response)
            onResponded?(response)
        case .conflict(let existing):
            draft.commitFeedback = "Já respondido com '\(existing.actionLabel)'."
        case .closed(let status):
            draft.commitFeedback = "Card fechado (\(status.displayName))."
        case .invalidAction:
            draft.commitFeedback = "Ação inválida para este card."
        case .notFound:
            draft.commitFeedback = "Card não encontrado na fila ativa."
        case .persistenceFailed(let reason):
            draft.commitFeedback = "Falha ao salvar resposta: \(reason)"
        }
    }

    // MARK: - Keyboard Hotkeys (1-9 when not typing)

    private func installHotkeyMonitor() {
        removeHotkeyMonitor()
        guard NSApp != nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleHotkeyEvent(event)
        }
    }

    private func removeHotkeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleHotkeyEvent(_ event: NSEvent) -> NSEvent? {
        // Strictly scope card hotkeys to this card's own active key window (NSPanel or regular War Room window),
        // without stealing keystrokes while typing in an unrelated NSTextView.
        guard !draft.isSuperseded, let hostWindow = windowBox.window,
              event.window === hostWindow,
              hostWindow.isKeyWindow,
              isQuickNoteFocused || !(hostWindow.firstResponder is NSTextView) else {
            return event
        }
        guard let interaction = liveItem.interaction,
              interaction.effectiveStatus.isOpen,
              !interaction.actions.isEmpty else {
            return event
        }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // ⌘↩ triggers the pending-input action (if any) or the primary action inside the focused card's own window.
        if mods == .command,
           Int(event.keyCode) == kVK_Return || Int(event.keyCode) == kVK_ANSI_KeypadEnter {
            let preferredAction = draft.pendingInputActionID.flatMap { targetID in
                interaction.actions.first(where: { $0.id == targetID })
            }
            if preferredAction == nil && draft.hasUnconfirmedObserverDraft {
                // Never commit an Observer-staged draft via ⌘↩ without an explicit action choice!
                draft.commitFeedback = "Escolha um botão de ação abaixo para confirmar o envio."
                return nil
            }
            let primaryAction = preferredAction
                ?? interaction.actions.first(where: { $0.style == .primary })
                ?? interaction.actions.first
            guard let action = primaryAction else { return event }
            if action.requiresInput && !hasAnyProvidedTextInput {
                focusInputAndRequestNote(for: action)
                return nil
            }
            commitAction(action, interaction: interaction)
            return nil
        }

        guard mods.isEmpty else { return event }

        // Never steal numeric keystrokes while typing in a text field or text view.
        if hostWindow.firstResponder is NSTextView {
            return event
        }

        guard let chars = event.charactersIgnoringModifiers,
              chars.count == 1,
              let digit = Int(chars),
              digit >= 1 && digit <= 9 else {
            return event
        }

        // Match explicit hotkey first, then positional index 1..9
        let targetAction = interaction.actions.first(where: { $0.hotkey == chars })
            ?? (digit - 1 < interaction.actions.count ? interaction.actions[digit - 1] : nil)

        guard let action = targetAction else { return event }
        if action.requiresInput && !hasAnyProvidedTextInput {
            focusInputAndRequestNote(for: action)
            return nil
        }

        commitAction(action, interaction: interaction)
        return nil
    }
}

// MARK: - Wrapping Flow Layout for Spacious Card Action Buttons

struct TickerCardActionFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(width: proposal.width, subviews: subviews, origin: nil)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = layout(width: proposal.width, subviews: subviews, origin: bounds.origin)
    }

    // Use exactly the same line breaks for measurement and placement. Pixel-rounded bounds
    // can otherwise push the last button onto an unmeasured row at fractional zoom.
    private func layout(width: CGFloat?, subviews: Subviews, origin: CGPoint?) -> CGSize {
        let limit = width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > limit {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            if let origin {
                subview.place(at: CGPoint(x: origin.x + x, y: origin.y + y), proposal: ProposedViewSize(size))
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, limit), height: y + lineHeight)
    }
}

// MARK: - Inline Quick Prism AI Panel (Pure MiniBoxCore — Zero PrismTool Import)

@MainActor
public struct TickerInlinePrismPanel: View {
    @Environment(\.miniboxScale) private var metrics
    public let item: TickerItem
    public var style: TickerVisualStyle
    public var onHeightChanged: (() -> Void)?

    @State private var isExpanded = true
    @State private var customQuestion = ""
    @State private var answerText = ""
    @State private var statusText = ""
    @State private var modelBadge = ""
    @State private var errorMessage: String?
    @State private var isRunning = false
    @State private var lastRemeasuredLength = 0
    @State private var activeTask: Task<Void, Never>?

    private static let quickChips: [String] = [
        "Qual o risco?",
        "Resumir em 2 linhas",
        "O que devo responder?"
    ]

    public init(
        item: TickerItem,
        style: TickerVisualStyle = .system,
        onHeightChanged: (() -> Void)? = nil
    ) {
        self.item = item
        self.style = style
        self.onHeightChanged = onHeightChanged
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous)

        VStack(alignment: .leading, spacing: metrics.space(10)) {
            headerRow

            if isExpanded {
                quickChipsRow
                questionInputRow

                if !statusText.isEmpty && isRunning {
                    HStack(spacing: metrics.space(6)) {
                        ProgressView()
                            .controlSize(.small)
                        Text(statusText)
                            .font(metrics.font(11, weight: .medium))
                            .foregroundStyle(style.secondaryText)
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    HStack(alignment: .top, spacing: metrics.space(6)) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: metrics.icon(10.5)))
                        Text(errorMessage)
                            .font(metrics.font(11))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(TickerTheme.breaking)
                    .padding(metrics.space(9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                            .fill(TickerTheme.breaking.opacity(0.09))
                    )
                }

                if !answerText.isEmpty {
                    answerSurface
                }
            }
        }
        .padding(metrics.space(12))
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
        .onChange(of: item.id) { _, _ in
            cancelAndReset()
        }
        .onDisappear {
            activeTask?.cancel()
            activeTask = nil
        }
    }

    private var headerRow: some View {
        HStack(spacing: metrics.space(8)) {
            Button {
                withAnimation(MiniBoxTheme.hoverAnimation) {
                    isExpanded.toggle()
                }
                onHeightChanged?()
            } label: {
                HStack(spacing: metrics.space(6)) {
                    Image(systemName: "diamond.fill")
                        .font(.system(size: metrics.icon(10.5), weight: .semibold))
                        .foregroundStyle(Color(red: 0.46, green: 0.53, blue: 0.92))
                    Text("Prism Rápido")
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: metrics.icon(9), weight: .semibold))
                        .foregroundStyle(style.tertiaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !modelBadge.isEmpty {
                Text(modelBadge)
                    .font(metrics.font(9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(style.secondaryText)
                    .padding(.horizontal, metrics.space(6))
                    .padding(.vertical, metrics.space(2))
                    .background(Capsule().fill(style.surface))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            Button {
                openInFullPrism()
            } label: {
                HStack(spacing: metrics.space(4)) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: metrics.icon(10), weight: .semibold))
                    Text("Abrir no Prism Completo")
                        .font(metrics.font(10.5, weight: .medium))
                }
                .foregroundStyle(TickerTheme.accent)
                .padding(.horizontal, metrics.space(8))
                .padding(.vertical, metrics.space(3.5))
                .background(Capsule().fill(TickerTheme.accent.opacity(0.11)))
            }
            .buttonStyle(.plain)
            .help("Enviar este card completo para o Prism")
        }
    }

    private var quickChipsRow: some View {
        HStack(spacing: metrics.space(6)) {
            ForEach(Self.quickChips, id: \.self) { chip in
                Button {
                    askAI(question: chip)
                } label: {
                    HStack(spacing: metrics.space(4)) {
                        Image(systemName: "sparkles")
                            .font(.system(size: metrics.icon(9), weight: .semibold))
                        Text(chip)
                            .font(metrics.font(11, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(style.primaryText)
                    .padding(.horizontal, metrics.space(9))
                    .padding(.vertical, metrics.space(5))
                    .background(Capsule().fill(style.surface))
                    .overlay(Capsule().strokeBorder(style.hairline, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .disabled(isRunning)
            }
            Spacer(minLength: 0)
        }
    }

    private var questionInputRow: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
        return HStack(spacing: metrics.space(7)) {
            TextField("Pergunte ao Prism sobre este alerta…", text: $customQuestion)
                .textFieldStyle(.plain)
                .font(metrics.font(11.5))
                .foregroundStyle(style.primaryText)
                .padding(.horizontal, metrics.space(9))
                .padding(.vertical, metrics.space(6))
                .background(shape.fill(style.surface))
                .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
                .onSubmit {
                    let q = customQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !q.isEmpty else { return }
                    askAI(question: q)
                }

            if isRunning {
                Button {
                    activeTask?.cancel()
                    activeTask = nil
                    isRunning = false
                    statusText = ""
                } label: {
                    HStack(spacing: metrics.space(4)) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: metrics.icon(9)))
                        Text("Parar")
                            .font(metrics.font(11, weight: .semibold))
                    }
                    .foregroundStyle(TickerTheme.breaking)
                    .padding(.horizontal, metrics.space(10))
                    .frame(minHeight: metrics.controlHeight(28))
                    .background(shape.fill(TickerTheme.breaking.opacity(0.12)))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    let q = customQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !q.isEmpty else { return }
                    askAI(question: q)
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: metrics.icon(10.5), weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                        .background(shape.fill(TickerTheme.accent))
                }
                .buttonStyle(.plain)
                .disabled(customQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(customQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)
            }
        }
    }

    private var answerSurface: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack {
                Text("RESPOSTA")
                    .font(metrics.font(9, weight: .bold))
                    .tracking(0.55)
                    .foregroundStyle(style.tertiaryText)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answerText, forType: .string)
                    ToastHUD.shared.show(
                        title: "Resposta Copiada",
                        subtitle: "Prism Rápido",
                        symbolName: "doc.on.clipboard.fill",
                        accent: MiniBoxTheme.signalGreen
                    )
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: metrics.icon(10)))
                        .foregroundStyle(style.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Copiar resposta")

                Button {
                    answerText = ""
                    modelBadge = ""
                    errorMessage = nil
                    onHeightChanged?()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: metrics.icon(9.5), weight: .semibold))
                        .foregroundStyle(style.tertiaryText)
                }
                .buttonStyle(.plain)
                .help("Limpar resposta")
            }

            markdownRenderedText(answerText)
                .font(metrics.font(12))
                .foregroundStyle(style.primaryText)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(metrics.space(10))
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    private func markdownRenderedText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }

    private func askAI(question: String) {
        activeTask?.cancel()
        isExpanded = true
        isRunning = true
        errorMessage = nil
        answerText = ""
        statusText = "Consultando Splash Local…"
        modelBadge = ""
        lastRemeasuredLength = 0
        onHeightChanged?()

        let contextPrompt = buildItemContextPrompt(item: item, question: question)
        let systemPrompt = """
        Você é o Prism Rápido integrado ao Mission Control do MiniBox Ticker.
        Responda de forma direta, objetiva e acionável em português (ou no idioma da pergunta), usando Markdown limpo e curto (máx. 6 linhas ou bullets claros) para ajudar o usuário a tomar uma decisão rápida.
        """
        let profile = MiniBoxAIProfile(backend: .splashLocal, model: "auto", effort: .low)

        activeTask = Task { @MainActor in
            do {
                let result = try await MiniBoxAIRunner.shared.complete(
                    profile: profile,
                    systemPrompt: systemPrompt,
                    userPrompt: contextPrompt,
                    temperature: 0.25,
                    disableThinking: true,
                    allowFallback: false,
                    onStatus: { status in
                        Task { @MainActor in
                            if !status.isEmpty {
                                statusText = status
                            }
                        }
                    },
                    onPartial: { partial in
                        Task { @MainActor in
                            answerText = partial
                            if lastRemeasuredLength == 0 || partial.count - lastRemeasuredLength >= 80 {
                                lastRemeasuredLength = partial.count
                                onHeightChanged?()
                            }
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                answerText = result.text
                modelBadge = result.usedFallback
                    ? "\(result.modelUsed) (fallback)"
                    : result.modelUsed
                statusText = ""
                isRunning = false
                onHeightChanged?()
            } catch {
                guard !Task.isCancelled else { return }
                if let runnerErr = error as? MiniBoxAIRunnerError, case .cancelled = runnerErr {
                    isRunning = false
                    statusText = ""
                    onHeightChanged?()
                    return
                }
                errorMessage = error.localizedDescription
                statusText = ""
                isRunning = false
                onHeightChanged?()
            }
        }
    }

    private func cancelAndReset() {
        activeTask?.cancel()
        activeTask = nil
        isRunning = false
        answerText = ""
        statusText = ""
        modelBadge = ""
        errorMessage = nil
        onHeightChanged?()
    }

    private func openInFullPrism() {
        openTickerItemInPiQuickChat(item)
    }

    private func buildItemContextPrompt(item: TickerItem, question: String?) -> String {
        var lines: [String] = [
            "Headline: \(item.text)",
            "Source: \(item.source) | Channel: #\(item.channel) | Priority: \(item.priority.rawValue)"
        ]
        if let details = item.details, !details.isEmpty {
            lines.append("Details:\n\(details)")
        }
        if let interaction = item.interaction {
            lines.append("Provenance: \(interaction.provenance) | Status: \(interaction.effectiveStatus.rawValue)")
            if !interaction.blocks.isEmpty {
                lines.append("Blocks:")
                for block in interaction.blocks {
                    switch block {
                    case .callout(_, _, let title, let body):
                        lines.append("- Callout \(title ?? ""): \(body)")
                    case .keyValue(_, let title, let rows):
                        let pairs = rows.map { "\($0.label)=\($0.value)" }.joined(separator: ", ")
                        lines.append("- KeyValue \(title ?? ""): \(pairs)")
                    case .codeDiff(_, let title, _, let snippet):
                        lines.append("- CodeDiff \(title ?? ""):\n\(snippet.prefix(1200))")
                    case .progress(_, let label, let value, let detail):
                        let safeValue = value.isFinite ? min(1.0, max(0.0, value)) : 0.0
                        let pct = Int((safeValue * 100.0).rounded())
                        lines.append("- Progress \(label): \(pct)% \(detail ?? "")")
                    case .checklist(_, let title, let items):
                        let labels = items.map { "[\($0.checked ? "x" : " ")] \($0.label)" }.joined(separator: "; ")
                        lines.append("- Checklist \(title ?? ""): \(labels)")
                    case .choiceGroup(_, let title, let options, _):
                        let labels = options.map(\.label).joined(separator: " | ")
                        lines.append("- Choices \(title ?? ""): \(labels)")
                    case .textInput(_, let label, let placeholder, _, _):
                        lines.append("- Input \(label ?? placeholder)")
                    }
                }
            }
            if !interaction.actions.isEmpty {
                let actionsList = interaction.actions.map { "\($0.label) (\($0.id))" }.joined(separator: ", ")
                lines.append("Available Actions: \(actionsList)")
            }
        }
        if let question, !question.isEmpty {
            lines.append("\nPergunta do usuário: \(question)")
        }
        return lines.joined(separator: "\n")
    }
}
