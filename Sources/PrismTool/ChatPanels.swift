import AppKit
import MiniBoxCore
import SwiftUI

struct PrismSystemContextPopover: View {
    @Environment(\.miniboxScale) private var metrics
    let activeContext: PrismSystemContext?
    let recentContexts: [PrismSystemContext]
    let onSelect: (PrismSystemContext?) -> Void
    let onRemoveRecent: (String) -> Void
    let onOpenFilePicker: () -> Void

    @State private var customName: String = ""
    @State private var customInstructions: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack {
                Label("Instruções desta conversa", systemImage: "cpu")
                    .font(metrics.font(12, weight: .bold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                Spacer()
                if let activeContext {
                    Text(activeContext.shortLabel)
                        .font(metrics.font(10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(prismAccent)
                        .lineLimit(1)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(10)) {
                    // Default Prism (None)
                    presetRow(
                        title: "Padrão do Chat",
                        subtitle: "Sem instruções extras",
                        symbol: "sparkles",
                        isSelected: activeContext == nil
                    ) {
                        onSelect(nil)
                    }

                    // Built-in Presets
                    sectionHeader("Prontas")
                    VStack(spacing: metrics.space(4)) {
                        ForEach(PrismSystemContext.builtInPresets) { preset in
                            presetRow(
                                title: preset.name,
                                subtitle: String(preset.instructions.prefix(74)),
                                symbol: "slider.horizontal.3",
                                isSelected: activeContext?.id == preset.id
                            ) {
                                onSelect(preset)
                            }
                        }
                    }

                    // Recent Files & Custom Contexts
                    if !recentContexts.isEmpty {
                        sectionHeader("Usadas há pouco")
                        VStack(spacing: metrics.space(4)) {
                            ForEach(recentContexts) { recent in
                                HStack(spacing: metrics.space(6)) {
                                    presetRow(
                                        title: recent.shortLabel,
                                        subtitle: recent.sourceFilePath ?? String(recent.instructions.prefix(64)),
                                        symbol: recent.isFileBacked ? "doc.text" : "text.badge.star",
                                        isSelected: activeContext?.id == recent.id
                                    ) {
                                        onSelect(recent)
                                    }

                                    Button {
                                        onRemoveRecent(recent.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: metrics.icon(9), weight: .bold))
                                            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                                            .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24)).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .miniBoxIconLabel(name: "Tirar das recentes")
                                }
                            }
                        }
                    }

                    // Load File (.md / .txt)
                    Button(action: onOpenFilePicker) {
                        HStack(spacing: metrics.space(8)) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: metrics.icon(11.5), weight: .semibold))
                                .foregroundStyle(prismAccent)
                            Text("Abrir arquivo (.md, .txt)…")
                                .font(metrics.font(11.5, weight: .semibold))
                                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                            Spacer()
                            Text("≤ 16KB")
                                .font(metrics.font(10, design: .monospaced))
                                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                        }
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(8))
                        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous).fill(prismAccent.opacity(0.14)))
                        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous).strokeBorder(prismAccent.opacity(0.38), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)

                    // Inline Custom System Editor
                    sectionHeader("Suas instruções")
                    VStack(alignment: .leading, spacing: metrics.space(6)) {
                        TextField("Nome (por exemplo: Revisor de segurança)", text: $customName)
                            .textFieldStyle(.plain)
                            .font(metrics.font(11.5))
                            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                            .padding(.horizontal, metrics.space(8))
                            .padding(.vertical, metrics.space(6))
                            .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous).fill(MiniBoxTheme.Obsidian.hover))

                        ZStack(alignment: .topLeading) {
                            if customInstructions.isEmpty {
                                Text("Escreva as regras desta conversa…")
                                    .font(metrics.font(11.5))
                                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                                    .padding(.horizontal, metrics.space(10))
                                    .padding(.vertical, metrics.space(8))
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $customInstructions)
                                .font(metrics.font(11.5))
                                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                                .scrollContentBackground(.hidden)
                                .padding(metrics.space(5))
                                .frame(height: 76)
                        }
                        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous).fill(MiniBoxTheme.Obsidian.hover))
                        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous).strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.6))

                        HStack {
                            Spacer()
                            Button("Usar estas") {
                                let trimmedInstructions = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmedInstructions.isEmpty else { return }
                                let trimmedName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
                                let ctx = PrismSystemContext(
                                    name: trimmedName.isEmpty ? "Custom System" : trimmedName,
                                    instructions: trimmedInstructions
                                )
                                onSelect(ctx)
                            }
                            .buttonStyle(ChatPrimaryButton())
                            .disabled(customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .frame(maxHeight: 390)
        }
        .padding(metrics.space(14))
        .frame(width: 330)
        .onAppear {
            if let activeContext, !activeContext.isFileBacked,
               !PrismSystemContext.builtInPresets.contains(where: { $0.id == activeContext.id }) {
                customName = activeContext.name
                customInstructions = activeContext.instructions
            }
        }
        .miniBoxPopoverGlass()
        .preferredColorScheme(.dark)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(metrics.font(.caption).weight(.semibold))
            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
            .padding(.top, metrics.space(4))
            .accessibilityAddTraits(.isHeader)
    }

    private func presetRow(
        title: String,
        subtitle: String,
        symbol: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: metrics.space(8)) {
                Image(systemName: symbol)
                    .font(.system(size: metrics.icon(11), weight: .semibold))
                    .foregroundStyle(isSelected ? prismAccent : MiniBoxTheme.Obsidian.muted)
                    .frame(width: metrics.icon(16))
                VStack(alignment: .leading, spacing: metrics.space(1.5)) {
                    Text(title)
                        .font(metrics.font(11.5, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(metrics.font(10))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: metrics.icon(12)))
                        .foregroundStyle(prismAccent)
                }
            }
            .padding(.horizontal, metrics.space(8))
            .padding(.vertical, metrics.space(6))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                    .fill(isSelected ? prismAccent.opacity(0.18) : MiniBoxTheme.Obsidian.hover)
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                    .strokeBorder(isSelected ? prismAccent.opacity(0.45) : MiniBoxTheme.Obsidian.hover, lineWidth: 0.7)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Per-Item Persistent Memory Popover

struct PrismItemMemoryPopover: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var session: PrismCardSession
    @State private var summaryDraft: String = ""
    @State private var newNoteText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(11)) {
            HStack(spacing: metrics.space(8)) {
                Label("Memória desta conversa", systemImage: "bookmark.fill")
                    .font(metrics.font(12, weight: .bold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)

                if !session.memory.isEmpty {
                    Text("\(session.memory.noteCount)")
                        .font(metrics.font(10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(prismAccent)
                        .padding(.horizontal, metrics.space(6))
                        .padding(.vertical, metrics.space(1.5))
                        .background(Capsule().fill(prismAccent.opacity(0.18)))
                }

                Spacer()

                Button {
                    session.distillMemory()
                } label: {
                    HStack(spacing: metrics.space(4)) {
                        if session.isDistillingMemory {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: metrics.icon(10), weight: .semibold))
                        }
                        Text(session.isDistillingMemory ? "Resumindo…" : "Resumir agora")
                            .font(metrics.font(10.5, weight: .semibold))
                    }
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .padding(.horizontal, metrics.space(8.5))
                    .padding(.vertical, metrics.space(4))
                    .background(Capsule().fill(prismAccent.opacity(0.35)))
                    .overlay(Capsule().strokeBorder(prismAccent.opacity(0.65), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(session.isDistillingMemory)
                .help("Extrai o resumo e os fatos desta conversa")
            }

            // Editable Summary
            VStack(alignment: .leading, spacing: metrics.space(5)) {
                Text("Resumo")
                    .font(metrics.font(.caption).weight(.semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)

                TextField("Short persistent summary for future follow-ups…", text: $summaryDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(metrics.font(11.5))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .lineLimit(2...4)
                    .padding(metrics.space(8))
                    .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous).fill(MiniBoxTheme.Obsidian.hover))
                    .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous).strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.6))
                    .onSubmit {
                        session.updateMemorySummary(summaryDraft)
                    }
                    .onChange(of: summaryDraft) { _, updated in
                        session.updateMemorySummary(updated)
                    }
            }

            // Remembered Notes List
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                Text("Fatos e decisões")
                    .font(metrics.font(.caption).weight(.semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)

                if session.memory.notes.isEmpty {
                    Text("Nada salvo ainda. Escreva abaixo ou use “Resumir agora”.")
                        .font(metrics.font(11))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                        .padding(.vertical, metrics.space(4))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: metrics.space(5)) {
                            ForEach(Array(session.memory.notes.enumerated()), id: \.offset) { idx, note in
                                HStack(alignment: .top, spacing: metrics.space(8)) {
                                    Circle()
                                        .fill(prismAccent)
                                        .frame(width: 5, height: 5)
                                        .padding(.top, metrics.space(5))
                                    Text(note)
                                        .font(metrics.font(11.5))
                                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    Button {
                                        session.removeMemoryNote(at: idx)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: metrics.icon(8.5), weight: .bold))
                                            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                                            .frame(width: metrics.controlHeight(18), height: metrics.controlHeight(18))
                                            .background(Circle().fill(MiniBoxTheme.Obsidian.pressed))
                                    }
                                    .buttonStyle(.plain)
                                    .miniBoxIconLabel(name: "Apagar")
                                }
                                .padding(.horizontal, metrics.space(8))
                                .padding(.vertical, metrics.space(6))
                                .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous).fill(MiniBoxTheme.Obsidian.hover))
                            }
                        }
                    }
                    .frame(maxHeight: 165)
                }
            }

            // Quick Add Note Input
            HStack(spacing: metrics.space(6)) {
                TextField("+ Add fact or decision…", text: $newNoteText)
                    .textFieldStyle(.plain)
                    .font(metrics.font(11.5))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(6))
                    .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous).fill(MiniBoxTheme.Obsidian.hover))
                    .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous).strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.6))
                    .onSubmit {
                        addNewNote()
                    }

                Button("Salvar") {
                    addNewNote()
                }
                .buttonStyle(ChatPrimaryButton())
                .disabled(newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(metrics.space(14))
        .frame(width: 345)
        .onAppear {
            summaryDraft = session.memory.summary
        }
        .onChange(of: session.memory.summary) { _, newValue in
            if summaryDraft.trimmingCharacters(in: .whitespacesAndNewlines) != newValue {
                summaryDraft = newValue
            }
        }
        .miniBoxPopoverGlass()
        .preferredColorScheme(.dark)
    }

    private func addNewNote() {
        let trimmed = newNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        session.addMemoryNote(trimmed)
        newNoteText = ""
    }
}

struct PrismShortcutsHelperPopover: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var window: ChatWindowState
    private struct ShortcutRow: Identifiable {
        let id: String
        let keys: [String]
        let label: String
    }

    private static func resolvedShortcutLabel(for actionID: String, fallback: String) -> String {
        MiniAppRegistry.persistedHotkeyDisplayString(
            forActionID: actionID,
            defaultHotkey: nil
        ) ?? fallback
    }

    private static var globalShortcuts: [ShortcutRow] {
        [
            ShortcutRow(id: "g.center", keys: [resolvedShortcutLabel(for: MiniBoxCenterController.openActionID, fallback: "⌥⇧Space")], label: "Central: todas as ações"),
            ShortcutRow(id: "g.chat", keys: [resolvedShortcutLabel(for: "prism", fallback: "⌘⇧E")], label: "Chat vazio"),
            ShortcutRow(id: "g.anonymous", keys: [resolvedShortcutLabel(for: PrismMiniApp.anonymousActionID, fallback: "⌥⇧A")], label: "Chat anônimo"),
            ShortcutRow(id: "g.diagram", keys: [resolvedShortcutLabel(for: PrismMiniApp.diagramActionID, fallback: "⌥⇧D")], label: "Diagrama do texto copiado"),
            ShortcutRow(id: "g.voice", keys: [resolvedShortcutLabel(for: PrismMiniApp.voiceChatActionID, fallback: "⌥⇧V")], label: "Falar sobre o texto copiado"),
            ShortcutRow(id: "g.selection", keys: [resolvedShortcutLabel(for: PrismMiniApp.selectionActionID, fallback: "⌥⇧E")], label: "Explicar a seleção"),
            ShortcutRow(id: "g.hide", keys: [resolvedShortcutLabel(for: PrismMiniApp.toggleVisibilityActionID, fallback: "⌥⌘E")], label: "Esconder / Mostrar"),
            ShortcutRow(id: "g.audio", keys: [resolvedShortcutLabel(for: PrismMiniApp.audioBriefActionID, fallback: "⌘⇧L")], label: "Ouvir a seleção"),
            ShortcutRow(id: "g.ticker", keys: [resolvedShortcutLabel(for: PrismMiniApp.sendToTickerActionID, fallback: "⌃⇧T")], label: "Mandar ao Radar"),
            ShortcutRow(id: "g.palette", keys: [resolvedShortcutLabel(for: MiniBoxCommandSearch.openPaletteActionID, fallback: "⌘⇧K")], label: "Paleta de comandos")
        ]
    }

    private static let localShortcuts: [ShortcutRow] = [
        ShortcutRow(id: "l.modes", keys: ["⌘1–4"], label: "Rápido / Web / Diagrama / Profundo"),
        ShortcutRow(id: "l.folder", keys: ["⌘O"], label: "Pasta de trabalho"),
        ShortcutRow(id: "l.model", keys: ["⌘M"], label: "Trocar modelo"),
        ShortcutRow(id: "l.new", keys: ["⌘N"], label: "Nova conversa"),
        ShortcutRow(id: "l.anonymous", keys: ["⌘⇧N"], label: "Conversa anônima"),
        ShortcutRow(id: "l.search", keys: ["⌘F"], label: "Buscar em todas as conversas"),
        ShortcutRow(id: "l.list", keys: ["⌃⌘S"], label: "Mostrar ou esconder a lista"),
        ShortcutRow(id: "l.step", keys: ["⌥⌘↑", "⌥⌘↓"], label: "Conversa anterior / próxima"),
        ShortcutRow(id: "l.esc", keys: ["Esc"], label: "Limpar / Fechar"),
        ShortcutRow(id: "l.focus", keys: ["Tab", "⌘C"], label: "Focar / Copiar")
    ]

    var body: some View {
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: "keyboard", accent: prismAccent, title: "Atalhos",
                                 subtitle: "Em qualquer programa e no Chat", badge: "?")
            MiniBoxPopoverSection(title: "Aparência") {
                HStack(spacing: metrics.space(8)) {
                    Text("Tamanho do texto").font(metrics.font(12, weight: .medium)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    Spacer(minLength: 6)
                    ChatIconButton("textformat.size.smaller", "Texto menor", shortcut: "⌘−") { resize(-0.1) }
                    ChatIconButton("textformat.size.larger", "Texto maior", shortcut: "⌘+") { resize(0.1) }
                }
                HStack(spacing: metrics.space(8)) {
                    // The app-wide transparency: the same choice as Ajustes › Estilo e tema, for every window.
                    Text("Transparência").font(metrics.font(12, weight: .medium)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    Spacer(minLength: 6)
                    MiniBoxTransparencyPicker()
                }
            }
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            section(title: "Global", rows: Self.globalShortcuts)
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            section(title: "No Chat", rows: Self.localShortcuts)
        }
    }

    private func resize(_ step: Double) {
        let scale = MiniBoxDisplayScale.shared
        scale.set(readingScale: scale.metrics.text + step)
    }

    private func section(title: String, rows: [ShortcutRow]) -> some View {
        MiniBoxPopoverSection(title: title) {
            ForEach(rows) { row in
                HStack(spacing: metrics.space(8)) {
                    Text(row.label)
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    HStack(spacing: metrics.space(3)) {
                        ForEach(row.keys, id: \.self) { keycap($0).fixedSize() }
                    }
                }
            }
        }
    }

    private func keycap(_ text: String) -> some View {
        Text(text)
            .font(metrics.font(11, weight: .semibold, design: .monospaced))
            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .padding(.horizontal, metrics.space(6))
            .frame(minHeight: metrics.controlHeight(19))
            .background(
                RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous)
                    .fill(MiniBoxTheme.Obsidian.pressed)
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous)
                    .strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.65)
            )
    }
}
