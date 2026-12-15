import AppKit
import SwiftUI

public struct MiniBoxContextBar: View {
    @Environment(\.miniboxScale) private var metrics
    private let vault = MiniBoxContextVault.shared
    @State private var picking = false
    @Binding private var draft: String
    private let showsPicker: Bool
    /// Without the picker, the bar shows only the blocks in use. Typing "@skill" still opens the library.
    public init(draft: Binding<String>, showsPicker: Bool = true) {
        _draft = draft
        self.showsPicker = showsPicker
    }

    /// True when the bar has something to show: the picker, a block in use or the size of the blocks in use. Otherwise it
    /// takes no height, so the field under it sits where it would without the bar.
    public static func showsRow(showsPicker: Bool, hasEntries: Bool, hasText: Bool) -> Bool {
        showsPicker || hasEntries || hasText
    }

    public var body: some View {
        let active = vault.injection
        let visible = Self.showsRow(showsPicker: showsPicker, hasEntries: !active.entries.isEmpty, hasText: !active.text.isEmpty)
        HStack(spacing: metrics.space(7)) {
            Button { picking.toggle() } label: {
                Text(showsPicker ? "@skill  + Contexto" : active.entries.isEmpty ? "" : "Contexto").fontWeight(.semibold)
            }
            .popover(isPresented: $picking) {
                MiniBoxContextPanel(compact: true, inPopover: true)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: metrics.space(5)) {
                    ForEach(active.entries) { entry in
                        Button { vault.toggle(entry) } label: {
                            HStack(spacing: metrics.space(5)) {
                                Text(entry.title)
                                Image(systemName: "xmark").imageScale(.small)
                            }
                            .padding(.horizontal, metrics.space(8)).padding(.vertical, metrics.space(4))
                            .background(.tint.opacity(0.15), in: Capsule())
                        }
                        .help("Remover \(entry.title)")
                    }
                }
            }
            .frame(height: showsPicker || !active.entries.isEmpty ? metrics.controlHeight(29) : 0)
            if !active.text.isEmpty {
                Text("\(active.truncated ? "⚠︎ " : "")\(active.utf8ByteCount)/12k B · ~\((active.utf8ByteCount + 3) / 4) tok")
                    .monospacedDigit().foregroundStyle(active.truncated ? Color.orange : Color.secondary)
                    .help(active.truncated ? "Limite de 12.000 bytes atingido. Só os trechos exibidos serão incluídos." : "Bytes UTF-8 e estimativa de tokens")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(metrics.font(.caption))
        .buttonStyle(.plain)
        // Empty, the row keeps the popover's anchor and the "@skill" watcher but takes no height and no clicks. It is not
        // disabled: the library popover it anchors must stay usable.
        .frame(height: visible ? nil : 0)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .onChange(of: draft) { _, text in
            guard text == "@skill" || text.hasSuffix(" @skill") else { return }
            draft = String(text.dropLast(6))
            picking = true
        }
    }
}

public struct MiniBoxContextButton: View {
    @Environment(\.miniboxScale) private var metrics
    @State private var presenting = false
    public init() {}
    public var body: some View {
        Button { presenting.toggle() } label: {
            Image(systemName: "square.stack.3d.up").frame(width: metrics.controlHeight(24), height: metrics.controlHeight(26))
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: "Abrir contexto")
        .popover(isPresented: $presenting) {
            MiniBoxContextPanel(inPopover: true)
        }
    }
}

public struct MiniBoxContextPanel: View {
    @Environment(\.miniboxScale) private var metrics
    private let vault = MiniBoxContextVault.shared
    private let compact: Bool
    @State private var search = ""
    @State private var editing: MiniBoxContextVault.Entry?
    @State private var deleting: MiniBoxContextVault.Entry?
    private let inPopover: Bool

    public init(compact: Bool = false, inPopover: Bool = false) {
        self.compact = compact
        self.inPopover = inPopover
    }

    public var body: some View {
        Group {
            if inPopover {
                MiniBoxPopoverShell(size: compact ? .standard : .studio) {
                    panel
                }
            } else {
                panel.padding(metrics.space(18))
            }
        }
        .alert("Excluir bloco?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Excluir", role: .destructive) { if let deleting { vault.remove(deleting.id) } }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: metrics.space(14)) {
            MiniBoxPopoverHeader(icon: "square.stack.3d.up", accent: .indigo, title: "Skills & Contexto",
                                 subtitle: editing == nil
                                    ? "A seleção vale para o observador local e acompanha o próximo envio do Chat, inclusive para modelos externos."
                                    : "Conteúdo do bloco")
            if let entry = editing {
                editor(entry)
            } else {
                MiniBoxPopoverSection(title: "Biblioteca", trailing: {
                    if vault.scanning { ProgressView().controlSize(.small) }
                    Button { vault.refresh() } label: { Image(systemName: "arrow.clockwise") }.miniBoxIconLabel(name: "Atualizar arquivos", side: .bottom)
                    Button("Novo bloco") { editing = .init(title: "", body: "") }
                }) {
                    TextField("Buscar @skill, contexto ou persona", text: $search)
                        .textFieldStyle(.miniBoxField)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: metrics.space(8)) {
                        ForEach(vault.entries.filter(matches)) { entry in
                            row(entry)
                            Divider()
                        }
                        if !compact {
                            Text("Pastas de busca").font(metrics.font(.headline))
                            ForEach(vault.directories, id: \.self) { path in
                                HStack {
                                    Text(path).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button { vault.setDirectories(vault.directories.filter { $0 != path }) } label: {
                                        Image(systemName: "minus.circle")
                                    }.buttonStyle(.plain).miniBoxIconLabel(name: "Remover pasta da busca")
                                }
                            }
                            Button("Adicionar pasta…") {
                                let panel = NSOpenPanel()
                                panel.canChooseFiles = false
                                panel.canChooseDirectories = true
                                panel.begin { response in
                                    Task { @MainActor in
                                        if response == .OK, let url = panel.url, !vault.directories.contains(url.path) {
                                            vault.setDirectories(vault.directories + [url.path])
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(height: inPopover ? metrics.controlHeight(compact ? 188 : 308) : nil)
                let injection = vault.injection
                Text("\(injection.entries.count) em uso · \(injection.utf8ByteCount) de 12.000 bytes" +
                     (injection.truncated ? " · Seleção parcial" : ""))
                    .font(metrics.font(.caption)).foregroundStyle(injection.truncated ? Color.orange : Color.secondary)
            }
        }
    }

    private func matches(_ entry: MiniBoxContextVault.Entry) -> Bool {
        let needle = search.hasPrefix("@") ? String(search.dropFirst()) : search
        return (!search.hasPrefix("@") || entry.kind == .skill) &&
            (needle.isEmpty || entry.title.localizedCaseInsensitiveContains(needle) ||
             entry.kind.rawValue.localizedCaseInsensitiveContains(needle))
    }

    private func row(_ entry: MiniBoxContextVault.Entry) -> some View {
        HStack {
            Button { vault.toggle(entry) } label: {
                HStack {
                    Image(systemName: entry.enabled ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(entry.enabled ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading) {
                        Text(entry.title).fontWeight(.medium).lineLimit(1)
                        Text(entry.path ?? entry.kind.rawValue).font(metrics.font(.caption)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }
            Button { vault.toggle(entry, pin: true) } label: {
                Image(systemName: entry.pinned ? "pin.fill" : "pin")
            }.miniBoxIconLabel(name: entry.pinned ? "Desafixar" : "Fixar")
            Button { editing = entry } label: {
                Image(systemName: entry.path == nil ? "pencil" : "eye")
            }.miniBoxIconLabel(name: entry.path == nil ? "Editar" : "Ver conteúdo")
            if entry.path == nil {
                Button { deleting = entry } label: { Image(systemName: "trash") }.miniBoxIconLabel(name: "Excluir")
            }
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func editor(_ entry: MiniBoxContextVault.Entry) -> some View {
        if entry.path != nil {
            ScrollView { Text(entry.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(height: inPopover ? metrics.controlHeight(compact ? 225 : 345) : nil)
            Button("Voltar") { editing = nil }
        } else if let value = Binding($editing) {
            TextField("Nome do bloco", text: value.title)
                .textFieldStyle(.miniBoxField)
            MiniBoxSegmentedPicker("Tipo", selection: value.kind,
                                   options: MiniBoxContextVault.Entry.Kind.allCases.filter { $0 != .skill }) { $0.rawValue }
            TextEditor(text: value.body).font(metrics.font(.body))
                .frame(height: inPopover ? metrics.controlHeight(compact ? 188 : 308) : nil)
            HStack {
                Button("Cancelar") { editing = nil }
                Spacer()
                Text("\(entry.body.utf8.count) / 65536 bytes").font(metrics.font(.caption))
                Button("Salvar") { vault.upsert(entry); editing = nil }
                    .buttonStyle(.miniBoxPrimary)
                    .disabled(entry.title.isEmpty || entry.title.count > 80 || entry.body.isEmpty || entry.body.utf8.count > MiniBoxContextVault.byteLimit)
            }
        }
    }
}
