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
                    .foregroundStyle(.white)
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
                        sectionHeader("RECENT LOADED")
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
                                            .foregroundStyle(.white.opacity(0.45))
                                            .frame(width: metrics.controlHeight(20), height: metrics.controlHeight(20))
                                    }
                                    .buttonStyle(.plain)
                                    .miniBoxIconLabel(name: "Tirar das recentes")
                                }
                            }
                        }
                    }

                    // Load File (.md / .txt)
                    Button(action: onOpenFilePicker) {
                        HStack(spacing: metrics.space(7)) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: metrics.icon(11.5), weight: .semibold))
                                .foregroundStyle(prismAccent)
                            Text("Abrir arquivo (.md, .txt)…")
                                .font(metrics.font(11.5, weight: .semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("≤ 16KB")
                                .font(metrics.font(9.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(8))
                        .background(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).fill(prismAccent.opacity(0.14)))
                        .overlay(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).strokeBorder(prismAccent.opacity(0.38), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)

                    // Inline Custom System Editor
                    sectionHeader("CUSTOM SYSTEM INSTRUCTIONS")
                    VStack(alignment: .leading, spacing: metrics.space(6)) {
                        TextField("Name (e.g. Security Reviewer)", text: $customName)
                            .textFieldStyle(.plain)
                            .font(metrics.font(11.5))
                            .foregroundStyle(.white)
                            .padding(.horizontal, metrics.space(8))
                            .padding(.vertical, metrics.space(6))
                            .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.06)))

                        ZStack(alignment: .topLeading) {
                            if customInstructions.isEmpty {
                                Text("Escreva as regras desta conversa…")
                                    .font(metrics.font(11.5))
                                    .foregroundStyle(.white.opacity(0.32))
                                    .padding(.horizontal, metrics.space(10))
                                    .padding(.vertical, metrics.space(8))
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $customInstructions)
                                .font(metrics.font(11.5))
                                .foregroundStyle(.white)
                                .scrollContentBackground(.hidden)
                                .padding(metrics.space(5))
                                .frame(height: 76)
                        }
                        .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))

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
            .font(metrics.font(9.5, weight: .bold, design: .monospaced))
            .tracking(0.8)
            .foregroundStyle(.white.opacity(0.45))
            .padding(.top, metrics.space(2))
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
                    .foregroundStyle(isSelected ? prismAccent : .white.opacity(0.60))
                    .frame(width: metrics.icon(16))
                VStack(alignment: .leading, spacing: metrics.space(1.5)) {
                    Text(title)
                        .font(metrics.font(11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(metrics.font(10))
                        .foregroundStyle(.white.opacity(0.50))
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
                RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous)
                    .fill(isSelected ? prismAccent.opacity(0.18) : Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous)
                    .strokeBorder(isSelected ? prismAccent.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 0.7)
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
                    .foregroundStyle(.white)

                if !session.memory.isEmpty {
                    Text("\(session.memory.noteCount)")
                        .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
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
                    .foregroundStyle(.white)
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
                    .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.45))

                TextField("Short persistent summary for future follow-ups…", text: $summaryDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(metrics.font(11.5))
                    .foregroundStyle(.white)
                    .lineLimit(2...4)
                    .padding(metrics.space(8))
                    .background(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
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
                    .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.45))

                if session.memory.notes.isEmpty {
                    Text("Nada salvo ainda. Escreva abaixo ou use “Resumir agora”.")
                        .font(metrics.font(11))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.vertical, metrics.space(4))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: metrics.space(5)) {
                            ForEach(Array(session.memory.notes.enumerated()), id: \.offset) { idx, note in
                                HStack(alignment: .top, spacing: metrics.space(7)) {
                                    Circle()
                                        .fill(prismAccent)
                                        .frame(width: 5, height: 5)
                                        .padding(.top, metrics.space(5))
                                    Text(note)
                                        .font(metrics.font(11.5))
                                        .foregroundStyle(.white.opacity(0.88))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    Button {
                                        session.removeMemoryNote(at: idx)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: metrics.icon(8.5), weight: .bold))
                                            .foregroundStyle(.white.opacity(0.48))
                                            .frame(width: metrics.controlHeight(18), height: metrics.controlHeight(18))
                                            .background(Circle().fill(Color.white.opacity(0.07)))
                                    }
                                    .buttonStyle(.plain)
                                    .miniBoxIconLabel(name: "Apagar")
                                }
                                .padding(.horizontal, metrics.space(8))
                                .padding(.vertical, metrics.space(6))
                                .background(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).fill(Color.white.opacity(0.045)))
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
                    .foregroundStyle(.white)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(6))
                    .background(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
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
                    Text("Tamanho do texto").font(metrics.font(12, weight: .medium)).foregroundStyle(.white.opacity(0.88))
                    Spacer(minLength: 6)
                    ChatIconButton("textformat.size.smaller", "Texto menor", shortcut: "⌘−") { resize(-0.1) }
                    ChatIconButton("textformat.size.larger", "Texto maior", shortcut: "⌘+") { resize(0.1) }
                }
                HStack(spacing: metrics.space(8)) {
                    // The app-wide transparency: the same choice as Ajustes › Estilo e tema, for every window.
                    Text("Transparência").font(metrics.font(12, weight: .medium)).foregroundStyle(.white.opacity(0.88))
                    Spacer(minLength: 6)
                    MiniBoxTransparencyPicker()
                }
            }
            Divider()
            section(title: "Global", rows: Self.globalShortcuts)
            Divider()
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
                        .foregroundStyle(.white.opacity(0.88))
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
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, metrics.space(6))
            .frame(minHeight: metrics.controlHeight(19))
            .background(
                RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous)
                    .fill(Color.white.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.65)
            )
    }
}
