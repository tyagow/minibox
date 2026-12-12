import AppKit
import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Declarative Dynamic Widget Card View

/// One card from an agent: its evidence blocks, its form and its receipt. The surrounding screen owns the title and the reading.
@MainActor
struct TickerDynamicCardView: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let style: TickerVisualStyle
    let store: TickerStore
    var onActionCommitted: (() -> Void)?

    enum Section { case all, evidence, response }
    var section: Section = .all
    /// Blocks found in the original text. They are read-only.
    var inferredBlocks: [TickerAILayerEngine.Block]?
    private let accent = Color.mint
    @Bindable private var draft: TickerDecisionSession.Draft
    @State private var highlightInputRequired = false
    @State private var copiedBlockIDs: Set<String> = []
    @State private var windowBox = TickerHostWindowBox()
    @State private var voiceController = TickerVoiceInputController(onDeviceOnly: true)
    @State private var copiedReplyConfirmation = false
    @FocusState private var focused: TickerDecisionSession.Draft.Field?
    private var isQuickNoteFocused: Bool { focused == .note }

    init(item: TickerItem, style: TickerVisualStyle, store: TickerStore, section: Section = .all,
         inferredBlocks: [TickerAILayerEngine.Block]? = nil, onActionCommitted: (() -> Void)? = nil) {
        draft = store.decisions.draft(for: item)
        self.item = item
        self.style = style
        self.store = store
        self.section = section
        self.inferredBlocks = inferredBlocks
        self.onActionCommitted = onActionCommitted
    }

    private var liveItem: TickerItem {
        // Keep an open form frozen, but let delivery and acknowledgments advance in place.
        guard let current = store.items.first(where: { $0.id == item.id }) else { return item }
        if item.hasPendingInteraction || current.interaction?.response?.id != item.interaction?.response?.id {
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
        if section == .response || draft.stagedObserverNote != nil || interaction.actions.contains(where: \.requiresInput) {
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
        draft.commitFeedback = "Digite sua nota e escolha a ação para enviar."
        if let win = windowBox.window {
            win.makeKeyAndOrderFront(nil)
        }
        focused = .note
        DispatchQueue.main.async {
            if let win = windowBox.window {
                win.makeKeyAndOrderFront(nil)
            }
            focused = .note
        }
    }

    var body: some View {
        if let inferredBlocks {
            ForEach(inferredBlocks.indices, id: \.self) { index in
                switch inferredBlocks[index] {
                case .code(let language, let text):
                    codeDiffBlock(id: "code-\(index)", title: language == "diff" ? "Alterações" : "Código", language: language, snippet: text)
                case .flowchart(let source):
                    TickerVisualEvidence(visual: .init(diagramMermaid: source), style: style, accent: accent)
                case .table(let rows):
                    markdownTable(rows)
                }
            }
        } else if let interaction = liveItem.interaction {
            let status = interaction.effectiveStatus

            VStack(alignment: .leading, spacing: metrics.space(section == .response ? 10 : 12)) {
                if section != .response { evidence(interaction, status: status) }
                if section != .evidence { response(interaction, status: status) }
            }
            .disabled(draft.isSuperseded && status.isOpen)
            .onChange(of: draft.isSuperseded) { _, stale in
                if stale {
                    focused = nil
                    voiceController.stopListening(commitFinal: false)
                }
            }
            .background(TickerHostWindowBinder(box: windowBox))
            .animation(.easeOut(duration: 0.2), value: status)
            .onChange(of: draft.stagedObserverNote) { _, note in
                guard section != .evidence, note != nil else { return }
                highlightInputRequired = false
                focused = .note
            }
            .onChange(of: focused) { _, field in
                guard let field else { return }
                draft.focusedField = field
            }
            .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { note in
                guard let focused, let editor = note.object as? NSTextView,
                      let host = windowBox.window, editor.window === host, host.firstResponder === editor else { return }
                draft.focusedField = focused
                draft.selection = editor.selectedRange()
            }
            .task {
                guard let field = draft.focusedField else { return }
                if (section == .evidence && field == .note) || (section == .response && field != .note) { return }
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
            .onChange(of: draft.inputText) { _, newValue in
                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if draft.stagedObserverNote?.text != newValue && (highlightInputRequired || draft.commitFeedback != nil) {
                        highlightInputRequired = false
                        draft.commitFeedback = nil
                    }
                }
            }
            .onDisappear {
                if voiceController.state.isListening || voiceController.state == .requestingPermission {
                    voiceController.stopListening(commitFinal: false)
                }
            }
        }
    }

    @ViewBuilder private func evidence(_ interaction: TickerInteractionState, status: TickerInteractionStatus) -> some View {
        if status.isOpen { presence(interaction) }
        if interaction.multiTurn && !interaction.threadMessages.isEmpty {
            threadHistoryView(messages: interaction.threadMessages)
        }
        if let visual = liveItem.visual { TickerVisualEvidence(visual: visual, style: style, accent: accent) }
        // Facts first, then the fields the user fills in.
        ForEach(interaction.blocks.filter { !Self.isInteractiveInputBlock($0) } + interaction.blocks.filter(Self.isInteractiveInputBlock)) { block in
            widgetBlockView(block, isInteractive: status.isOpen && liveItem.streamID == nil, accent: accent)
        }
    }

    @ViewBuilder private func response(_ interaction: TickerInteractionState, status: TickerInteractionStatus) -> some View {
        if status.isOpen, liveItem.streamID == nil {
            sendShortcut(interaction)
            let preparing = draft.preparedActionID != nil
            let spec = preparing ? nil : effectiveInputSpec(for: interaction)
            if let spec { quickNoteField(spec, interaction: interaction) }
            if preparing {
                preparedReply(interaction)
            } else if !interaction.actions.isEmpty {
                actionButtonsBar(interaction: interaction)
            }
            if !interaction.actions.isEmpty && preparing {
                TickerCardActionFlowLayout(spacing: metrics.space(12), lineSpacing: metrics.space(6)) {
                    secondaryActions(interaction)
                }.font(metrics.font(.caption).weight(.semibold)).foregroundStyle(style.secondaryText)
            }
            if spec == nil, let error = voiceController.state.errorMessage {
                Text(error).foregroundStyle(.orange)
            }
            if voiceController.state.isListening {
                Text(voiceController.liveTranscript).font(metrics.font(.callout)).foregroundStyle(.orange)
                    .lineLimit(2)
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
            }
        } else if status == .responded, let response = interaction.response {
            committedReceiptCard(interaction: interaction, response: response)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
        } else {
            closedStatusBanner(status: status)
        }
    }

    /// Says if the agent is listening now, and how long the question stays open.
    private func presence(_ interaction: TickerInteractionState) -> some View {
        let broker = TickerResponseBroker.shared
        let live = broker.hasSpecificWaiter(for: interaction.interactionID)
            || broker.hasActiveListeners(for: interaction.interactionID, ownerPrincipalID: interaction.ownerPrincipalID)
            || TickerInteractionState.validatedSafeCallbackURL(interaction.callbackURL) != nil
        return TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: metrics.space(6)) {
                Circle().fill(live ? MiniBoxTheme.signalGreen : style.tertiaryText).frame(width: 6, height: 6)
                Text(live ? "A IA espera sua resposta agora" : "A resposta fica salva até a IA buscar")
                if let expiresAt = interaction.expiresAt {
                    Text("· " + expiryCountdownLabel(until: expiresAt, now: context.date))
                        .foregroundStyle(expiresAt.timeIntervalSince(context.date) < 120 ? TickerTheme.urgent : style.tertiaryText)
                }
            }
            .font(metrics.font(.caption)).foregroundStyle(style.secondaryText)
        }
    }

    private nonisolated static func isInteractiveInputBlock(_ block: TickerWidgetBlock) -> Bool {
        switch block {
        case .checklist, .choiceGroup, .textInput:
            return true
        case .callout, .keyValue, .codeDiff, .progress:
            return false
        }
    }

    private func threadHistoryView(messages: [TickerThreadMessage]) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            ForEach(messages.suffix(6)) { message in
                let human = message.role == .human
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    Text([human ? "Você" : message.author == item.interaction?.provenance ? item.source : message.author, message.actionLabel ?? "", relativeResponseTime(message.timestamp)]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(metrics.font(.caption)).foregroundStyle(style.secondaryText)
                    Text(message.text).font(metrics.font(.callout)).foregroundStyle(style.primaryText)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .padding(.leading, metrics.space(10))
                .overlay(alignment: .leading) { Capsule().fill(human ? accent : style.tertiaryText).frame(width: 2) }
            }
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
    private func widgetBlockView(_ block: TickerWidgetBlock, isInteractive: Bool, accent: Color) -> some View {
        switch block {
        case .callout(_, let tone, let title, let body):
            calloutBlock(tone: tone, title: title, body: body)

        case .keyValue(_, let title, let rows):
            keyValueBlock(title: title, rows: rows, accent: accent)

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
                isInteractive: isInteractive,
                accent: accent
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
        return HStack(alignment: .top, spacing: metrics.space(10)) {
            RoundedRectangle(cornerRadius: metrics.corner(2), style: .continuous)
                .fill(tone.color)
                .frame(width: 3.5)

            Image(systemName: tone.symbolName)
                .font(.system(size: metrics.icon(12.5), weight: .semibold))
                .foregroundStyle(tone.color)
                .padding(.top, metrics.space(1.5))

            VStack(alignment: .leading, spacing: metrics.space(3.5)) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(metrics.font(12.5, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TickerEditorialText.markdown(body)
                    .font(metrics.font(12.5))
                    .foregroundStyle(style.primaryText.opacity(0.88))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, metrics.space(12))
        .padding(.vertical, metrics.space(10))
        .background(shape.fill(tone.color.opacity(0.085)))
    }

    private func markdownTable(_ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack {
                Label("Tabela", systemImage: "tablecells").fontWeight(.semibold)
                Spacer()
                Button {
                    let tsv = rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tsv, forType: .string)
                } label: { Label("Copiar", systemImage: "doc.on.doc") }
            }
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: metrics.space(20), verticalSpacing: metrics.space(7)) {
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(rows[row].indices, id: \.self) { column in
                                Text(verbatim: rows[row][column]).fontWeight(row == 0 ? .bold : .regular)
                                    .foregroundStyle(row == 0 ? style.secondaryText : style.primaryText)
                            }
                        }
                    }
                }.textSelection(.enabled)
            }
        }
        .font(metrics.font(.caption)).padding(metrics.space(10))
        .background(style.surface, in: RoundedRectangle(cornerRadius: metrics.corner(9)))
    }

    private func keyValueBlock(title: String?, rows: [TickerKeyValueRow], accent: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(7)) {
            HStack {
                Text(title ?? "Evidências")
                    .font(metrics.font(.caption).weight(.semibold))
                    .foregroundStyle(style.secondaryText)
                Spacer()
                Button {
                    let tsv = rows.map { row in
                        [row.label, row.value, row.badge ?? ""].map {
                            $0.replacingOccurrences(of: #"[\t\r\n]+"#, with: " ", options: .regularExpression)
                        }.joined(separator: "\t")
                    }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tsv, forType: .string)
                } label: {
                    Label("Copiar", systemImage: "doc.on.doc").font(metrics.font(.caption))
                }.help("Copiar tabela para uma planilha")
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                    HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                        keyValueLabel(row.label)
                            .frame(width: min(125, metrics.space(92)), alignment: .leading)
                        keyValueValue(row, accent: accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, metrics.space(5))

                    if idx < rows.count - 1 {
                        Rectangle()
                            .fill(Color.white.opacity(0.065))
                            .frame(height: 0.65)
                    }
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(style.surface))
    }

    private func keyValueLabel(_ label: String) -> some View {
        Text(label)
            .font(metrics.font(10.5, weight: .medium))
            .foregroundStyle(style.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func keyValueValue(_ row: TickerKeyValueRow, accent: Color) -> some View {
        HStack(spacing: metrics.space(6)) {
            Text(row.value)
                .font(metrics.font(11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(style.primaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if let badge = row.badge, !badge.isEmpty {
                Text(badge)
                    .font(metrics.font(9, weight: .bold, design: .monospaced))
                    .foregroundStyle(accent)
                    .padding(.horizontal, metrics.space(6))
                    .padding(.vertical, metrics.space(1.5))
                    .background(Capsule().fill(accent.opacity(0.14)))
            }
        }
    }

    private func codeDiffBlock(id: String, title: String?, language: String?, snippet: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let lines = snippet.components(separatedBy: "\n")
        let diffCounts = TickerAILayerEngine.diffLineCounts(in: snippet)
        let isCopied = copiedBlockIDs.contains(id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: metrics.icon(9.5), weight: .semibold))
                    .foregroundStyle(Color(white: 0.62))

                Text(title ?? "Diff / Code")
                    .font(metrics.font(10.5, weight: .semibold))
                    .foregroundStyle(Color(white: 0.90))
                    .fixedSize(horizontal: false, vertical: true)

                if let language, !language.isEmpty {
                    Text(language)
                        .font(metrics.font(9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(white: 0.66))
                        .padding(.horizontal, metrics.space(5.5))
                        .padding(.vertical, metrics.space(1.5))
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }

                if diffCounts.added > 0 || diffCounts.removed > 0 {
                    HStack(spacing: metrics.space(4)) {
                        if diffCounts.added > 0 {
                            Text("+\(diffCounts.added)")
                                .foregroundStyle(Color(red: 0.45, green: 0.92, blue: 0.65))
                        }
                        if diffCounts.removed > 0 {
                            Text("-\(diffCounts.removed)")
                                .foregroundStyle(Color(red: 0.98, green: 0.56, blue: 0.52))
                        }
                    }
                    .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .padding(.horizontal, metrics.space(6))
                    .padding(.vertical, metrics.space(1.5))
                    .background(Capsule().fill(Color.white.opacity(0.06)))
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
                    .foregroundStyle(isCopied ? MiniBoxTheme.signalGreen : Color(white: 0.78))
                    .padding(.horizontal, metrics.space(7.5))
                    .padding(.vertical, metrics.space(2.5))
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(7))
            .background(Color.white.opacity(0.045))

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.75)

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        diffLineView(line, lineNumber: index + 1)
                    }
                }
                .padding(.vertical, metrics.space(6))
                .frame(minWidth: 260, alignment: .leading)
            }
            .defaultScrollAnchor(.topLeading)
        }
        .background(shape.fill(Color(red: 0.065, green: 0.072, blue: 0.092)))
        .clipShape(shape)
    }

    private func diffLineView(_ line: String, lineNumber: Int) -> some View {
        let isAdded = line.hasPrefix("+") && !line.hasPrefix("+++")
        let isRemoved = line.hasPrefix("-") && !line.hasPrefix("---")
        let isHunk = line.hasPrefix("@@")

        let fgColor: Color = {
            if isAdded { return Color(red: 0.48, green: 0.94, blue: 0.68) }
            if isRemoved { return Color(red: 0.99, green: 0.58, blue: 0.54) }
            if isHunk { return Color(red: 0.58, green: 0.80, blue: 0.99) }
            return Color(white: 0.85)
        }()

        let bgColor: Color = {
            if isAdded { return Color(red: 0.16, green: 0.78, blue: 0.48).opacity(0.15) }
            if isRemoved { return Color(red: 0.94, green: 0.30, blue: 0.25).opacity(0.16) }
            if isHunk { return Color(red: 0.24, green: 0.62, blue: 0.88).opacity(0.13) }
            return Color.clear
        }()

        let gutterColor: Color = {
            if isAdded { return Color(red: 0.45, green: 0.92, blue: 0.65).opacity(0.65) }
            if isRemoved { return Color(red: 0.98, green: 0.56, blue: 0.52).opacity(0.65) }
            return Color.white.opacity(0.28)
        }()

        return HStack(spacing: metrics.space(8)) {
            Text("\(lineNumber)")
                .font(metrics.font(9.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(gutterColor)
                .frame(minWidth: metrics.space(22), alignment: .trailing)

            Text(verbatim: line.isEmpty ? " " : line)
                .font(metrics.font(10.8, weight: (isAdded || isRemoved) ? .medium : .regular, design: .monospaced))
                .foregroundStyle(fgColor)
                .fixedSize(horizontal: true, vertical: false)
                .textSelection(.enabled)
        }
        .padding(.horizontal, metrics.space(9))
        .padding(.vertical, metrics.space(1.5))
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
    }

    private func checklistBlock(
        id: String,
        title: String?,
        items: [TickerChecklistItem],
        isInteractive: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let selectedSet = draft.checkedIDs[id] ?? Set(items.filter(\.checked).map(\.id))
        let allChecked = !items.isEmpty && selectedSet.count == items.count
        let headerTitle = (title?.isEmpty == false ? title! : "Checklist").uppercased()
        let completionLabel = "\(selectedSet.count)/\(items.count) marcados"
        let pillForeground: Color = allChecked ? MiniBoxTheme.signalGreen : style.secondaryText
        let pillFill: Color = allChecked ? MiniBoxTheme.signalGreen.opacity(0.14) : Color.white.opacity(0.06)

        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(6)) {
                Text(headerTitle)
                    .font(metrics.font(9, weight: .bold, design: .monospaced))
                    .tracking(0.55)
                    .foregroundStyle(style.tertiaryText)
                Spacer()
                Text(completionLabel)
                    .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(pillForeground)
                    .padding(.horizontal, metrics.space(7))
                    .padding(.vertical, metrics.space(2))
                    .background(Capsule().fill(pillFill))
            }

            VStack(alignment: .leading, spacing: metrics.space(5)) {
                ForEach(items) { chk in
                    let isChecked = selectedSet.contains(chk.id)
                    let rowShape = RoundedRectangle(cornerRadius: metrics.corner(7.5), style: .continuous)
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
                        HStack(alignment: .top, spacing: metrics.space(8.5)) {
                            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                .font(.system(size: metrics.icon(13.5), weight: .semibold))
                                .foregroundStyle(isChecked ? MiniBoxTheme.signalGreen : style.secondaryText)
                                .padding(.top, metrics.space(0.5))

                            Text(chk.label)
                                .font(metrics.font(12, weight: isChecked ? .medium : .regular))
                                .foregroundStyle(isChecked ? style.secondaryText : style.primaryText)
                                .strikethrough(isChecked, color: style.tertiaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, metrics.space(8.5))
                        .padding(.vertical, metrics.space(6))
                        .background(rowShape.fill(isChecked ? MiniBoxTheme.signalGreen.opacity(0.065) : .clear))
                        .contentShape(rowShape)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isInteractive)
                }
            }
        }
        .padding(.horizontal, metrics.space(11))
        .padding(.vertical, metrics.space(9))
        .background(shape.fill(style.surface))
    }

    private func choiceGroupBlock(
        id: String,
        title: String?,
        options: [TickerChoiceOption],
        multiSelect: Bool,
        isInteractive: Bool,
        accent: Color
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let current = draft.selectedChoices[id] ?? []

        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(6)) {
                if let title, !title.isEmpty {
                    Text(title.uppercased())
                        .font(metrics.font(9, weight: .bold, design: .monospaced))
                        .tracking(0.55)
                        .foregroundStyle(style.tertiaryText)
                }
                Spacer()
                if !current.isEmpty {
                    Text(current.count == 1 ? "1 selecionada" : "\(current.count) selecionadas")
                        .font(metrics.font(9, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                        .padding(.horizontal, metrics.space(6.5))
                        .padding(.vertical, metrics.space(1.5))
                        .background(Capsule().fill(accent.opacity(0.14)))
                }
                Text(multiSelect ? "Múltipla escolha" : "Escolha única")
                    .font(metrics.font(9.5, weight: .medium))
                    .foregroundStyle(style.tertiaryText)
            }

            VStack(alignment: .leading, spacing: metrics.space(6.5)) {
                ForEach(options) { option in
                    let isSelected = current.contains(option.id)
                    let pillShape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)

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
                        HStack(alignment: .top, spacing: metrics.space(9)) {
                            Image(systemName: choiceIconName(multiSelect: multiSelect, isSelected: isSelected))
                                .font(.system(size: metrics.icon(13.5), weight: .semibold))
                                .foregroundStyle(isSelected ? accent : style.tertiaryText)
                                .padding(.top, metrics.space(1))

                            VStack(alignment: .leading, spacing: metrics.space(2.5)) {
                                Text(option.label)
                                    .font(metrics.font(12.2, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(style.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let detail = option.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(metrics.font(10.8))
                                        .foregroundStyle(style.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, metrics.space(11))
                        .padding(.vertical, metrics.space(8.5))
                        .background(
                            pillShape.fill(
                                isSelected
                                    ? accent.opacity(0.14)
                                    : Color.white.opacity(0.035)
                            )
                        )
                        .overlay(
                            pillShape.strokeBorder(
                                isSelected ? accent.opacity(0.62) : .clear,
                                lineWidth: isSelected ? 1.15 : 0.75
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
    }

    private func choiceIconName(multiSelect: Bool, isSelected: Bool) -> String {
        isSelected ? "checkmark.circle.fill" : "circle"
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

    private func verifiedRecipientLabel(_ interaction: TickerInteractionState) -> String {
        if let auth = liveItem.authenticatedSource?.trimmingCharacters(in: .whitespacesAndNewlines), !auth.isEmpty {
            return auth
        }
        if let principalName = TickerPrincipalStore.shared.principals
            .first(where: { $0.id == interaction.ownerPrincipalID })?
            .name.trimmingCharacters(in: .whitespacesAndNewlines),
           !principalName.isEmpty {
            return principalName
        }
        let fallback = interaction.provenance.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "o agente" : fallback
    }

    @ViewBuilder private func preparedReply(_ interaction: TickerInteractionState) -> some View {
        if let action = interaction.actions.first(where: { $0.id == draft.preparedActionID }) {
            let recipient = verifiedRecipientLabel(interaction)
            VStack(alignment: .leading, spacing: metrics.space(9)) {
                Menu {
                    ForEach(interaction.actions) { option in
                        Button(option.label) { draft.preparedActionID = option.id }
                    }
                } label: {
                    Label("Para \(recipient) · \(action.label)", systemImage: "paperplane")
                        .font(metrics.font(.headline)).foregroundStyle(.mint)
                }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                TextField("Mensagem…", text: $draft.inputText, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(2...3).focused($focused, equals: .note)
                    .padding(metrics.space(9)).background(style.surface, in: RoundedRectangle(cornerRadius: metrics.corner(8)))
                TickerCardActionFlowLayout {
                    Button {
                        commitAction(action, interaction: interaction, explicitClick: true)
                    } label: {
                        Text("Enviar para \(recipient)").fontWeight(.semibold)
                            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(6))
                            .foregroundStyle(.black).background(.mint, in: Capsule())
                    }.buttonStyle(.plain).disabled(voiceController.state.isListening)
                    Button("Editar") { focused = .note }.padding(.vertical, metrics.space(6))
                    Button("Descartar") { draft.discard() }.padding(.vertical, metrics.space(6))
                }.font(metrics.font(.callout))
            }
            .padding(metrics.space(10))
            .background(.mint.opacity(0.09), in: RoundedRectangle(cornerRadius: metrics.corner(10)))
        }
    }

    // MARK: - Optional Quick Note Input (With Inline Voice Dictation)

    private func quickNoteField(_ spec: TickerCardInputSpec, interaction: TickerInteractionState) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        let isListening = voiceController.state.isListening
        let borderStroke: Color = isListening
            ? MiniBoxTheme.vermilion
            : (highlightInputRequired
                ? TickerTheme.urgent
                : (isQuickNoteFocused ? TickerTheme.accent.opacity(0.75) : style.hairline))
        let borderWidth: CGFloat = (isListening || highlightInputRequired) ? 1.5 : (isQuickNoteFocused ? 1.2 : 0.75)
        let bgFill: Color = isListening
            ? MiniBoxTheme.vermilion.opacity(0.07)
            : (highlightInputRequired ? TickerTheme.urgent.opacity(0.08) : style.surface)

        return VStack(alignment: .leading, spacing: metrics.space(5)) {
            HStack(alignment: .center, spacing: metrics.space(6)) {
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
                    .lineLimit(1...3)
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
                        } else if let action = draft.keyboardAction(in: interaction.actions, command: false) {
                            commitAction(action, interaction: interaction)
                        } else {
                            draft.commitFeedback = "Nota pronta. Escolha um botão para enviar."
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

    /// ⌘↩ sends only what `keyboardAction` allows. A written note still needs a button.
    private func sendShortcut(_ interaction: TickerInteractionState) -> some View {
        Button("") {
            guard let action = draft.keyboardAction(in: interaction.actions, command: true) else {
                draft.commitFeedback = "Nota pronta. Escolha um botão para enviar."
                return
            }
            commitAction(action, interaction: interaction)
        }
        .keyboardShortcut(.return, modifiers: .command).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }

    // MARK: - Native Action Bar (Spacious Wrapping Layout)

    @ViewBuilder private func secondaryActions(_ interaction: TickerInteractionState) -> some View {
        if effectiveInputSpec(for: interaction) == nil || draft.preparedActionID != nil {
            let listening = voiceController.state.isListening
            Button { draft.toggleVoice(for: liveItem, using: voiceController) } label: {
                Label(listening ? "Parar" : "Ditar resposta", systemImage: listening ? "waveform" : "mic")
            }.help(listening ? "Parar" : "Ditar resposta")
        }
    }

    private func actionButtonsBar(interaction: TickerInteractionState) -> some View {
        let primaryID = draft.pendingInputActionID
            ?? interaction.actions.first(where: { $0.style == .primary })?.id
            ?? interaction.actions.first?.id

        return TickerCardActionFlowLayout(spacing: metrics.space(8), lineSpacing: metrics.space(8)) {
            ForEach(interaction.actions) { action in
                let needsNoteFirst = action.requiresInput && !hasAnyProvidedTextInput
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
                    }
                    .foregroundStyle(actionForeground(for: action.style, disabled: false))
                    .padding(.horizontal, metrics.space(13))
                    .frame(minHeight: metrics.controlHeight(34))
                    .background(
                        RoundedRectangle(cornerRadius: metrics.corner(8.5), style: .continuous)
                            .fill(actionBackground(for: action.style, disabled: needsNoteFirst))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: metrics.corner(8.5), style: .continuous)
                            .strokeBorder(
                                isPendingTarget ? TickerTheme.urgent : .clear, lineWidth: 1.4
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
            if section == .response {
                secondaryActions(interaction)
                    .labelStyle(.iconOnly).font(metrics.font(.body))
                    .foregroundStyle(style.secondaryText)
                    .frame(minWidth: 28, minHeight: metrics.controlHeight(34))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionForeground(for actionStyle: TickerActionStyle, disabled: Bool) -> Color {
        switch actionStyle {
        case .primary:
            let token = MiniBoxTheme.actionToken(for: .primaryMint)
            return disabled ? token.foregroundColor.opacity(0.72) : token.foregroundColor
        case .secondary:
            return style.primaryText
        case .destructive:
            let token = MiniBoxTheme.actionToken(for: .destructive)
            return disabled ? token.foregroundColor.opacity(0.65) : token.foregroundColor
        }
    }

    private func actionBackground(for actionStyle: TickerActionStyle, disabled: Bool) -> Color {
        switch actionStyle {
        case .primary:
            let token = MiniBoxTheme.actionToken(for: .primaryMint)
            return disabled ? token.backgroundColor.opacity(0.55) : token.backgroundColor
        case .secondary:
            return Color.primary.opacity(0.09)
        case .destructive:
            let token = MiniBoxTheme.actionToken(for: .destructive)
            return disabled ? token.backgroundColor.opacity(0.65) : token.backgroundColor
        }
    }

    // MARK: - Committed Receipt & Closed Banners

    private func committedReceiptCard(interaction: TickerInteractionState, response: TickerUserResponse) -> some View {
        let line = TickerReceiptLine.evaluate(for: interaction)
        let color: Color = switch line.tone {
        case .waiting: MiniBoxTheme.signalAmber
        case .received: style.secondaryText
        case .done: MiniBoxTheme.signalGreen
        case .failed: TickerTheme.breaking
        }
        // The thread above already shows the note. Show here only what it does not have.
        let inThread = interaction.multiTurn && interaction.threadMessages.contains { $0.role == .human && $0.text == response.inputText }
        let action = interaction.action(id: response.actionID)?.label ?? response.actionID
        let values = response.selectedChoices.sorted { $0.key < $1.key }.map { $0.value.joined(separator: ", ") }
            + response.formValues.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            if !inThread {
                Text("Você respondeu: " + ([action, response.inputText ?? ""] + values)
                    .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: " · "))
                    .foregroundStyle(style.primaryText).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(6)) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(line.text + " · " + relativeResponseTime(line.date ?? response.respondedAt))
                    .foregroundStyle(line.tone == .failed ? color : style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if line.tone == .waiting {
                Button(copiedReplyConfirmation ? "Copiado" : "Copiar para a IA") { copyReply(interaction, response) }
                    .buttonStyle(.plain).foregroundStyle(accent)
                    .help("Se a IA não buscar, cole a resposta na conversa dela")
            }
        }
        .font(metrics.font(.callout))
    }

    private func copyReply(_ interaction: TickerInteractionState, _ response: TickerUserResponse) {
        var summary = "[MiniBox 2-Way Reply] interaction_id=\(interaction.interactionID) response_id=\(response.id.uuidString) action=\(response.actionID) note=\(response.inputText ?? "")"
        let fields = response.toDictionary().filter { ["form_values", "selected_choices", "checked_ids"].contains($0.key) }
        if !response.formValues.isEmpty || !response.selectedChoices.isEmpty || !response.checkedIDs.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) {
            summary += "\n" + String(decoding: data, as: UTF8.self)
        }
        NSPasteboard.general.clearContents()
        copiedReplyConfirmation = NSPasteboard.general.setString(summary, forType: .string)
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
            ToastHUD.shared.show(
                title: "\(response.actionLabel) · resposta salva",
                subtitle: isLive ? "A IA está recebendo agora." : "A IA recebe quando voltar.",
                symbolName: "checkmark.circle.fill",
                accent: MiniBoxTheme.signalGreen
            )
            onActionCommitted?()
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

}

// MARK: - Receipt, in one honest line

struct TickerReceiptLine: Equatable {
    enum Tone { case waiting, received, done, failed }
    let tone: Tone
    let text: String
    let date: Date?

    /// Transport alone is not proof: only a receipt declared by the agent says that it received the answer.
    static func evaluate(for interaction: TickerInteractionState) -> TickerReceiptLine {
        let receipt = interaction.agentReceipt
        let detail = (receipt?.detail).flatMap { $0.isEmpty ? nil : ": " + $0 } ?? ""
        switch receipt?.phase {
        case .completed: return .init(tone: .done, text: "Concluído" + detail, date: receipt?.updatedAt)
        case .failed: return .init(tone: .failed, text: "Falhou" + detail, date: receipt?.updatedAt)
        case .received where receipt?.declaredByAgent == true:
            return .init(tone: .received, text: "A IA recebeu e está trabalhando" + detail, date: receipt?.updatedAt)
        default:
            if receipt != nil || interaction.deliveredToAgentAt != nil {
                return .init(tone: .waiting, text: "Entregue. A IA ainda não confirmou", date: receipt?.updatedAt ?? interaction.deliveredToAgentAt)
            }
            let error = interaction.deliveryError.map { " (\($0))" } ?? ""
            return .init(tone: .waiting, text: "Resposta salva. A IA ainda não buscou" + error, date: nil)
        }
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
