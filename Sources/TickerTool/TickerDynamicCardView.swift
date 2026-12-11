import AppKit
import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Window Anchor for Scoped Card Hotkeys

@MainActor
private final class TickerCardWeakWindowBox {
    weak var window: NSWindow?
}

private struct TickerCardWindowAnchor: NSViewRepresentable {
    let box: TickerCardWeakWindowBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            box.window = view?.window
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            box.window = nsView?.window
        }
    }
}

// MARK: - Declarative Dynamic Widget Card View

@MainActor
public struct TickerDynamicCardView: View {
    public let item: TickerItem
    public let style: TickerVisualStyle
    public var compact: Bool
    public var store: TickerStore
    public var onResponded: ((TickerUserResponse) -> Void)?
    public var onActionCommitted: ((TickerCardAction, TickerUserResponse) -> Void)?
    public var onHeightChanged: (() -> Void)?

    @State private var inputText = ""
    @State private var formValues: [String: String] = [:]
    @State private var checkedIDs: [String: Set<String>] = [:]
    @State private var selectedChoices: [String: [String]] = [:]
    @State private var showSaveTemplatePopover = false
    @State private var templateNameDraft = ""
    @State private var commitFeedback: String?
    @State private var copiedBlockIDs: Set<String> = []
    @State private var keyMonitor: Any?
    @State private var initializedInteractionID: String?
    @State private var windowBox = TickerCardWeakWindowBox()

    public init(
        item: TickerItem,
        style: TickerVisualStyle = .system,
        compact: Bool = false,
        store: TickerStore = .shared,
        onResponded: ((TickerUserResponse) -> Void)? = nil,
        onActionCommitted: ((TickerCardAction, TickerUserResponse) -> Void)? = nil,
        onHeightChanged: (() -> Void)? = nil
    ) {
        self.item = item
        self.style = style
        self.compact = compact
        self.store = store
        self.onResponded = onResponded
        self.onActionCommitted = onActionCommitted
        self.onHeightChanged = onHeightChanged
    }

    private var liveItem: TickerItem {
        store.items.first(where: { $0.id == item.id }) ?? item
    }

    private var trimmedInput: String {
        inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        if let interaction = liveItem.interaction {
            let status = interaction.effectiveStatus
            let shape = RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)

            VStack(alignment: .leading, spacing: compact ? 10 : 12) {
                provenanceHeader(interaction: interaction, status: status)

                if !interaction.blocks.isEmpty {
                    VStack(alignment: .leading, spacing: compact ? 8 : 10) {
                        ForEach(interaction.blocks) { block in
                            widgetBlockView(block, isInteractive: status.isOpen)
                        }
                    }
                }

                if status.isOpen {
                    if let inputSpec = interaction.input {
                        quickNoteField(inputSpec)
                    }

                    if !interaction.actions.isEmpty {
                        actionButtonsBar(interaction: interaction)
                    }

                    if let commitFeedback {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                            Text(commitFeedback)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(TickerTheme.urgent)
                    }
                } else if status == .responded, let response = interaction.response {
                    committedReceiptCard(response: response)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    closedStatusBanner(status: status)
                }
            }
            .padding(compact ? 11 : 13)
            .background(shape.fill(style.surface))
            .background(TickerCardWindowAnchor(box: windowBox))
            .overlay(shape.strokeBorder(borderColor(for: status), lineWidth: status.isOpen ? 0.9 : 0.75))
            .animation(.easeOut(duration: 0.2), value: status)
            .onAppear {
                seedLocalState(from: interaction)
                installHotkeyMonitor()
            }
            .onChange(of: interaction.interactionID) { _, _ in
                seedLocalState(from: interaction)
            }
            .onChange(of: status) { _, _ in
                onHeightChanged?()
            }
            .onDisappear {
                removeHotkeyMonitor()
            }
        }
    }

    // MARK: - Provenance Header

    private func provenanceHeader(
        interaction: TickerInteractionState,
        status: TickerInteractionStatus
    ) -> some View {
        HStack(alignment: .center, spacing: 7) {
            HStack(spacing: 4.5) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                Text(interaction.provenance)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
            }

            if let tpl = interaction.templateID, !tpl.isEmpty {
                Text(tpl)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(style.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(style.surface))
                    .overlay(Capsule().strokeBorder(style.hairline, lineWidth: 0.6))
                    .lineLimit(1)
            }

            statusPill(status)

            Spacer(minLength: 6)

            if let expiresAt = interaction.expiresAt, status.isOpen {
                Text(expiryCountdownLabel(until: expiresAt))
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(expiresAt.timeIntervalSinceNow < 120 ? TickerTheme.urgent : style.tertiaryText)
                    .lineLimit(1)
                    .fixedSize()
            }

            if !compact {
                Button {
                    templateNameDraft = interaction.templateID?
                        .replacingOccurrences(of: "_", with: " ")
                        .capitalized ?? "Meu Template"
                    showSaveTemplatePopover = true
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Salvar Template")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(style.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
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

    private func saveTemplatePopoverContent(interaction: TickerInteractionState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TickerTheme.accent)
                Text("Salvar como Template")
                    .font(.system(size: 12.5, weight: .semibold))
            }

            TextField("Nome do template…", text: $templateNameDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .frame(width: 220)
                .onSubmit {
                    saveTemplate(interaction: interaction)
                }

            Text("\(interaction.blocks.count) bloco(s) · \(interaction.actions.count) ação(ões)")
                .font(.system(size: 10.5, design: .monospaced))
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
        .padding(14)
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
        return HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(label)
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.35)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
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

    private func expiryCountdownLabel(until date: Date) -> String {
        let seconds = Int(date.timeIntervalSinceNow)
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
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(tone.color)
                .frame(width: 3)

            Image(systemName: tone.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tone.color)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                }
                Text(body)
                    .font(.system(size: 11.5))
                    .foregroundStyle(style.secondaryText)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(shape.fill(tone.color.opacity(0.08)))
        .overlay(shape.strokeBorder(tone.color.opacity(0.22), lineWidth: 0.75))
    }

    private func keyValueBlock(title: String?, rows: [TickerKeyValueRow]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            if let title, !title.isEmpty {
                Text(title.uppercased())
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.55)
                    .foregroundStyle(style.tertiaryText)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(rows) { row in
                    GridRow {
                        Text(row.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(style.secondaryText)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(row.value)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(style.primaryText)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)

                            if let badge = row.badge, !badge.isEmpty {
                                Text(badge)
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(TickerTheme.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(TickerTheme.accent.opacity(0.14)))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    private func codeDiffBlock(id: String, title: String?, language: String?, snippet: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let lines = snippet.components(separatedBy: "\n")
        let isCopied = copiedBlockIDs.contains(id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(white: 0.62))

                Text(title ?? "Diff / Code")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(white: 0.88))
                    .lineLimit(1)

                if let language, !language.isEmpty {
                    Text(language)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(white: 0.62))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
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
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9, weight: .semibold))
                        Text(isCopied ? "Copiado" : "Copiar")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(isCopied ? MiniBoxTheme.signalGreen : Color(white: 0.76))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.04))

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.75)

            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 1.5) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        diffLineView(line)
                    }
                }
                .padding(.vertical, 8)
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
            .font(.system(size: 10.5, weight: (isAdded || isRemoved) ? .medium : .regular, design: .monospaced))
            .foregroundStyle(fgColor)
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bgColor)
    }

    private func progressBlock(label: String, value: Double, detail: String?) -> some View {
        let safeValue = value.isFinite ? min(1.0, max(0.0, value)) : 0.0
        let pct = Int((safeValue * 100.0).rounded())
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text("\(pct)%")
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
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
                    .font(.system(size: 10.5))
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(shape.fill(style.surface))
        .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.75))
    }

    private func checklistBlock(
        id: String,
        title: String?,
        items: [TickerChecklistItem],
        isInteractive: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let selectedSet = checkedIDs[id] ?? Set(items.filter(\.checked).map(\.id))

        return VStack(alignment: .leading, spacing: 7) {
            if let title, !title.isEmpty {
                HStack {
                    Text(title.uppercased())
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(style.tertiaryText)
                    Spacer()
                    Text("\(selectedSet.count)/\(items.count)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(style.secondaryText)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(items) { chk in
                    let isChecked = selectedSet.contains(chk.id)
                    Button {
                        guard isInteractive else { return }
                        var updated = checkedIDs[id] ?? Set(items.filter(\.checked).map(\.id))
                        if updated.contains(chk.id) {
                            updated.remove(chk.id)
                        } else {
                            updated.insert(chk.id)
                        }
                        checkedIDs[id] = updated
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(isChecked ? MiniBoxTheme.signalGreen : style.secondaryText)
                                .padding(.top, 0.5)

                            Text(chk.label)
                                .font(.system(size: 12, weight: isChecked ? .medium : .regular))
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
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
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
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let current = selectedChoices[id] ?? []

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                if let title, !title.isEmpty {
                    Text(title.uppercased())
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(style.tertiaryText)
                }
                Spacer()
                Text(multiSelect ? "Múltipla escolha" : "Escolha única")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(style.tertiaryText)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(options) { option in
                    let isSelected = current.contains(option.id)
                    let pillShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

                    Button {
                        guard isInteractive else { return }
                        var updated = selectedChoices[id] ?? []
                        if multiSelect {
                            if let idx = updated.firstIndex(of: option.id) {
                                updated.remove(at: idx)
                            } else {
                                updated.append(option.id)
                            }
                        } else {
                            updated = [option.id]
                        }
                        selectedChoices[id] = updated
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: choiceIconName(multiSelect: multiSelect, isSelected: isSelected))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(isSelected ? TickerTheme.accent : style.tertiaryText)
                                .padding(.top, 1)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(style.primaryText)
                                if let detail = option.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(style.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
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
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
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
            get: { formValues[id] ?? "" },
            set: { formValues[id] = $0 }
        )
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return VStack(alignment: .leading, spacing: 5) {
            if let label, !label.isEmpty {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(style.primaryText)
            }

            if multiline {
                TextField(placeholder, text: binding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(3...6)
                    .disabled(!isInteractive)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(shape.fill(style.surface))
                    .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.8))
            } else {
                TextField(placeholder, text: binding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(style.primaryText)
                    .disabled(!isInteractive)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(shape.fill(style.surface))
                    .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.8))
            }
        }
    }

    // MARK: - Optional Quick Note Input

    private func quickNoteField(_ spec: TickerCardInputSpec) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            if spec.multiline {
                TextField(spec.placeholder, text: $inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(2...5)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(shape.fill(style.surface))
                    .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.85))
            } else {
                TextField(spec.placeholder, text: $inputText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(style.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(shape.fill(style.surface))
                    .overlay(shape.strokeBorder(style.hairline, lineWidth: 0.85))
            }
        }
    }

    // MARK: - Native Action Bar

    private func actionButtonsBar(interaction: TickerInteractionState) -> some View {
        let primaryID = interaction.actions.first(where: { $0.style == .primary })?.id
            ?? interaction.actions.first?.id

        return HStack(spacing: 8) {
            ForEach(Array(interaction.actions.enumerated()), id: \.element.id) { index, action in
                let isDisabled = action.requiresInput && trimmedInput.isEmpty
                let keycapLabel = action.hotkey ?? (index < 9 ? "\(index + 1)" : nil)
                let isPrimary = action.id == primaryID

                Button {
                    commitAction(action, interaction: interaction)
                } label: {
                    HStack(spacing: 5.5) {
                        if let symbol = action.symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(action.label)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        if let keycapLabel {
                            Text(keycapLabel)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(actionKeycapFill(for: action.style))
                                )
                        }
                    }
                    .foregroundStyle(actionForeground(for: action.style, disabled: isDisabled))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(actionBackground(for: action.style, disabled: isDisabled))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(actionBorder(for: action.style, disabled: isDisabled), lineWidth: 0.8)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.52 : 1.0)
                .help(
                    isDisabled
                        ? "Digite uma nota acima antes de enviar '\(action.label)'"
                        : "\(action.label)\(isPrimary ? " (⌘↩)" : "")"
                )
            }

            Spacer(minLength: 0)
        }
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

    private func committedReceiptCard(response: TickerUserResponse) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.signalGreen)

                Text("\(response.actionLabel)")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(style.primaryText)

                Text("· \(relativeResponseTime(response.respondedAt))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(style.secondaryText)

                Spacer()

                Text(response.responder)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(style.tertiaryText)
            }

            if let note = response.inputText, !note.isEmpty {
                Text("“\(note)”")
                    .font(.system(size: 11.5))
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
                    HStack(spacing: 5) {
                        Image(systemName: "list.bullet.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(TickerTheme.accent)
                        Text("Escolhas: \(summary)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(style.secondaryText)
                    }
                }
            }

            if !response.formValues.isEmpty {
                let nonEmpty = response.formValues
                    .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .sorted(by: { $0.key < $1.key })
                if !nonEmpty.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(nonEmpty, id: \.key) { key, value in
                            Text("\(key): \(value)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(style.secondaryText)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(MiniBoxTheme.signalGreen.opacity(0.09)))
        .overlay(shape.strokeBorder(MiniBoxTheme.signalGreen.opacity(0.30), lineWidth: 0.8))
    }

    private func closedStatusBanner(status: TickerInteractionStatus) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 7) {
            Image(systemName: status == .expired ? "clock.badge.xmark" : "nosign")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(style.tertiaryText)
            Text(status == .expired ? "Esta solicitação expirou." : "Esta solicitação foi cancelada.")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(style.secondaryText)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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

    private func seedLocalState(from interaction: TickerInteractionState) {
        guard initializedInteractionID != interaction.interactionID else { return }
        initializedInteractionID = interaction.interactionID
        commitFeedback = nil
        inputText = interaction.response?.inputText ?? ""

        var seededChecks: [String: Set<String>] = [:]
        var seededChoices: [String: [String]] = [:]
        var seededForms: [String: String] = [:]

        for block in interaction.blocks {
            switch block {
            case .checklist(let id, _, let items):
                if let responded = interaction.response?.checkedIDs[id] {
                    seededChecks[id] = Set(responded)
                } else {
                    seededChecks[id] = Set(items.filter(\.checked).map(\.id))
                }
            case .choiceGroup(let id, _, let options, let multiSelect):
                if let responded = interaction.response?.selectedChoices[id] {
                    seededChoices[id] = responded
                } else if !multiSelect, let first = options.first {
                    seededChoices[id] = [first.id]
                }
            case .textInput(let id, _, _, _, let defaultValue):
                if let responded = interaction.response?.formValues[id] {
                    seededForms[id] = responded
                } else if let defaultValue, !defaultValue.isEmpty {
                    seededForms[id] = defaultValue
                }
            case .callout, .keyValue, .codeDiff, .progress:
                break
            }
        }

        checkedIDs = seededChecks
        selectedChoices = seededChoices
        formValues = seededForms
    }

    private func commitAction(_ action: TickerCardAction, interaction: TickerInteractionState) {
        guard interaction.effectiveStatus.isOpen else { return }
        if action.requiresInput && trimmedInput.isEmpty {
            commitFeedback = "Preencha uma nota antes de clicar em \(action.label)."
            return
        }
        commitFeedback = nil

        let normalizedChecks = checkedIDs.mapValues { Array($0).sorted() }
        let result = TickerResponseBroker.shared.commitResponse(
            interactionID: interaction.interactionID,
            actionID: action.id,
            inputText: trimmedInput.isEmpty ? nil : trimmedInput,
            formValues: formValues,
            checkedIDs: normalizedChecks,
            selectedChoices: selectedChoices,
            store: store
        )

        switch result {
        case .committed(let response), .alreadyResponded(let response):
            onHeightChanged?()
            onActionCommitted?(action, response)
            onResponded?(response)
        case .conflict(let existing):
            commitFeedback = "Já respondido com '\(existing.actionLabel)'."
        case .closed(let status):
            commitFeedback = "Card fechado (\(status.displayName))."
        case .invalidAction:
            commitFeedback = "Ação inválida para este card."
        case .notFound:
            commitFeedback = "Card não encontrado na fila ativa."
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
        // Strictly scope card hotkeys to this card's own active key window.
        guard let hostWindow = windowBox.window,
              event.window === hostWindow,
              hostWindow.isKeyWindow else {
            return event
        }
        guard let interaction = liveItem.interaction,
              interaction.effectiveStatus.isOpen,
              !interaction.actions.isEmpty else {
            return event
        }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // ⌘↩ triggers the primary action inside the focused card's own window (even while typing a note).
        if mods == .command,
           Int(event.keyCode) == kVK_Return || Int(event.keyCode) == kVK_ANSI_KeypadEnter {
            let primaryAction = interaction.actions.first(where: { $0.style == .primary })
                ?? interaction.actions.first
            guard let action = primaryAction else { return event }
            if action.requiresInput && trimmedInput.isEmpty {
                commitFeedback = "Digite uma nota acima para usar '\(action.label)'."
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
        if action.requiresInput && trimmedInput.isEmpty {
            commitFeedback = "Digite uma nota acima para usar '\(action.label)'."
            return nil
        }

        commitAction(action, interaction: interaction)
        return nil
    }
}

// MARK: - Inline Quick Prism AI Panel (Pure MiniBoxCore — Zero PrismTool Import)

@MainActor
public struct TickerInlinePrismPanel: View {
    public let item: TickerItem
    public var style: TickerVisualStyle

    @State private var isExpanded = true
    @State private var customQuestion = ""
    @State private var answerText = ""
    @State private var statusText = ""
    @State private var modelBadge = ""
    @State private var errorMessage: String?
    @State private var isRunning = false
    @State private var activeTask: Task<Void, Never>?

    private static let quickChips: [String] = [
        "Qual o risco?",
        "Resumir em 2 linhas",
        "O que devo responder?"
    ]

    public init(
        item: TickerItem,
        style: TickerVisualStyle = .system
    ) {
        self.item = item
        self.style = style
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if isExpanded {
                quickChipsRow
                questionInputRow

                if !statusText.isEmpty && isRunning {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(statusText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(style.secondaryText)
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                        Text(errorMessage)
                            .font(.system(size: 11))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(TickerTheme.breaking)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(TickerTheme.breaking.opacity(0.09))
                    )
                }

                if !answerText.isEmpty {
                    answerSurface
                }
            }
        }
        .padding(12)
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
        HStack(spacing: 8) {
            Button {
                withAnimation(MiniBoxTheme.hoverAnimation) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.46, green: 0.53, blue: 0.92))
                    Text("Prism Rápido")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(style.tertiaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !modelBadge.isEmpty {
                Text(modelBadge)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(style.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(style.surface))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                openInFullPrism()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Abrir no Prism Completo")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(TickerTheme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(TickerTheme.accent.opacity(0.11)))
            }
            .buttonStyle(.plain)
            .help("Enviar este card completo para o Prism")
        }
    }

    private var quickChipsRow: some View {
        HStack(spacing: 6) {
            ForEach(Self.quickChips, id: \.self) { chip in
                Button {
                    askAI(question: chip)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                        Text(chip)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(style.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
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
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 7) {
            TextField("Pergunte ao Prism sobre este alerta…", text: $customQuestion)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(style.primaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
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
                    HStack(spacing: 4) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 9))
                        Text("Parar")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(TickerTheme.breaking)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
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
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(shape.fill(TickerTheme.accent))
                }
                .buttonStyle(.plain)
                .disabled(customQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(customQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)
            }
        }
    }

    private var answerSurface: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("RESPOSTA")
                    .font(.system(size: 9, weight: .bold))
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
                        .font(.system(size: 10))
                        .foregroundStyle(style.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Copiar resposta")

                Button {
                    answerText = ""
                    modelBadge = ""
                    errorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(style.tertiaryText)
                }
                .buttonStyle(.plain)
                .help("Limpar resposta")
            }

            markdownRenderedText(answerText)
                .font(.system(size: 12))
                .foregroundStyle(style.primaryText)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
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
                    allowFallback: true,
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
            } catch {
                guard !Task.isCancelled else { return }
                if let runnerErr = error as? MiniBoxAIRunnerError, case .cancelled = runnerErr {
                    isRunning = false
                    statusText = ""
                    return
                }
                errorMessage = error.localizedDescription
                statusText = ""
                isRunning = false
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
    }

    private func openInFullPrism() {
        let context = buildItemContextPrompt(item: item, question: nil)
        let entity = MiniBoxEntity.text(
            context,
            title: item.text,
            details: item.details,
            urlString: item.urlString,
            sourceAppID: "ticker",
            sourceName: "Mission Control · \(item.source)"
        )
        let sent = MiniBoxHandoff.shared.sendTextForPrism(entity)
        if !sent {
            ToastHUD.shared.show(
                title: "Prism indisponível",
                subtitle: "Ative o Prism nas Configurações do MiniBox",
                symbolName: "exclamationmark.triangle",
                accent: TickerTheme.urgent
            )
        }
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
