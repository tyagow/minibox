import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - Workspace / Project Context & Navigation Popover (⌘O)

struct PrismWorkspacePopover: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var session: PrismCardSession
    @Bindable private var store = PrismWorkspaceStore.shared

    let onInsertFileMention: (String) -> Void
    let onNewQuickChatInWorkspace: (String) -> Void

    @State private var entries: [PrismWorkspaceEntry] = []
    @State private var filterText: String = ""
    @State private var isPiInstalled: Bool = PrismWorkspaceStore.isPiCLIInstalled()

    private var activePath: String? {
        session.workspacePath
    }

    private var filteredEntries: [PrismWorkspaceEntry] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        MiniBoxPopoverShell(size: .standard) {
            activeFolderHeader

            if activePath != nil {
                modeBanner
            }

            if let path = activePath {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                explorerSection(for: path)
            }

            if !store.savedProjects.isEmpty {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                pinnedProjectsSection
            }

            if !store.recentFolders.isEmpty {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                recentFoldersSection
            }

            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)

            Toggle(isOn: $store.autoActivatePiOnFolderAttach) {
                Text("Auto-ativar Pi Full Power ao anexar pasta")
                    .font(metrics.font(12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .onAppear {
            isPiInstalled = PrismWorkspaceStore.isPiCLIInstalled()
            reloadEntries()
        }
        .onChange(of: session.workspacePath) { _, _ in
            filterText = ""
            reloadEntries()
        }
    }

    private var activeFolderHeader: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            MiniBoxPopoverHeader(icon: activePath == nil ? "folder.badge.plus" : "folder.fill", accent: prismAccent,
                                 title: session.workspaceDisplayName ?? "Pasta / Projeto",
                                 subtitle: activePath.map { PrismWorkspaceStore.shortDisplayPath($0) }
                                     ?? "Anexe uma pasta para navegar e ativar o Pi Full Power.")
            HStack(spacing: metrics.space(6)) {
                Button {
                    chooseFolderViaPanel()
                } label: {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: metrics.icon(10), weight: .semibold))
                        Text("Escolher…")
                            .font(metrics.font(12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, metrics.space(10))
                    .padding(.vertical, metrics.space(5))
                    .background(Capsule().fill(prismAccent.opacity(0.28)))
                    .overlay(Capsule().strokeBorder(prismAccent.opacity(0.60), lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                if let path = activePath {
                    let pinned = store.isPinned(path: path)
                    Button {
                        if pinned {
                            store.unpinProject(path: path)
                        } else {
                            store.pinProject(path: path)
                        }
                    } label: {
                        HStack(spacing: metrics.space(4)) {
                            Image(systemName: pinned ? "star.fill" : "star")
                                .font(.system(size: metrics.icon(12), weight: .semibold))
                                .foregroundStyle(pinned ? MiniBoxTheme.signalAmber : .white.opacity(0.72))
                            Text(pinned ? "Fixado" : "Fixar")
                                .font(metrics.font(12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.86))
                        }
                        .padding(.horizontal, metrics.space(9))
                        .padding(.vertical, metrics.space(5))
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.65))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)
                if let path = activePath {
                    let parent = PrismWorkspaceStore.parentDirectory(of: path)
                    Button {
                        if let parent {
                            session.setWorkspacePath(parent, autoEnableFullPower: false)
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: metrics.icon(10), weight: .bold))
                            .foregroundStyle(parent != nil ? .white.opacity(0.86) : .white.opacity(0.24))
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .disabled(parent == nil)
                    .miniBoxIconLabel(name: "Subir uma pasta", side: .bottom)

                    Button {
                        session.setWorkspacePath(nil)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: metrics.icon(12), weight: .bold))
                            .foregroundStyle(.white.opacity(0.66))
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: "Desanexar pasta", side: .bottom)
                }
            }

        }
    }

    private var modeBanner: some View {
        let isFullPower = session.isFullPowerWorkspaceActive
        let backend = session.effectiveProfile.backend
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            if isFullPower {
                HStack(alignment: .top, spacing: metrics.space(7)) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: metrics.icon(10.5), weight: .bold))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                        .padding(.top, metrics.space(1))
                    Text("Full Power Ativo (\(backend.shortName)) — acesso real a read/bash/edit/write nesta pasta")
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.signalGreen.opacity(0.95))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, metrics.space(9))
                .padding(.vertical, metrics.space(7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .fill(MiniBoxTheme.signalGreen.opacity(0.13))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .strokeBorder(MiniBoxTheme.signalGreen.opacity(0.36), lineWidth: 0.7)
                )
            } else {
                HStack(spacing: metrics.space(8)) {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "eye.fill")
                            .font(.system(size: metrics.icon(12), weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.signalAmber)
                        Text("Leitura · HTTP")
                            .font(metrics.font(12, weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.signalAmber)
                    }

                    Spacer(minLength: 4)

                    Button {
                        session.activatePiFullPower()
                    } label: {
                        HStack(spacing: metrics.space(4)) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: metrics.icon(9), weight: .bold))
                            Text("Ativar Pi Full Power")
                                .font(metrics.font(12, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, metrics.space(8.5))
                        .padding(.vertical, metrics.space(4.5))
                        .background(Capsule().fill(MiniBoxTheme.signalGreen.opacity(isPiInstalled ? 0.34 : 0.14)))
                        .overlay(Capsule().strokeBorder(MiniBoxTheme.signalGreen.opacity(isPiInstalled ? 0.72 : 0.25), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                    .disabled(!isPiInstalled)
                    .help(isPiInstalled
                        ? "Trocar sessão para Pi CLI (Qwen 4) com acesso real a ferramentas nesta pasta"
                        : "Instale o CLI `pi` em ~/.local/bin/pi para ativar Full Power")
                }
                .padding(.horizontal, metrics.space(9))
                .padding(.vertical, metrics.space(7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .fill(MiniBoxTheme.signalAmber.opacity(0.11))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .strokeBorder(MiniBoxTheme.signalAmber.opacity(0.32), lineWidth: 0.7)
                )
            }
        }
    }

    private func explorerSection(for path: String) -> some View {
        MiniBoxPopoverSection(title: "Explorar pasta", trailing: {
            Text("\(entries.count) itens").font(metrics.font(.caption)).foregroundStyle(.secondary)
        }) {
            if entries.count > 10 {
                HStack(spacing: metrics.space(5)) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: metrics.icon(12)))
                        .foregroundStyle(.white.opacity(0.45))
                    TextField("Filtrar arquivos e subpastas…", text: $filterText)
                        .textFieldStyle(.plain)
                        .font(metrics.font(12))
                        .foregroundStyle(.white)
                    if !filterText.isEmpty {
                        Button {
                            filterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: metrics.icon(10)))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                        .miniBoxIconLabel(name: "Limpar filtro", side: .bottom)
                    }
                }
                .padding(.horizontal, metrics.space(7))
                .padding(.vertical, metrics.space(4.5))
                .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
            }

            if filteredEntries.isEmpty {
                Text(entries.isEmpty ? "Pasta vazia" : "Nenhum item corresponde ao filtro")
                    .font(metrics.font(12))
                    .foregroundStyle(.white.opacity(0.42))
                    .padding(.vertical, metrics.space(6))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: metrics.space(2)) {
                        ForEach(filteredEntries) { entry in
                            Button {
                                if entry.isDirectory {
                                    session.setWorkspacePath(entry.fullPath, autoEnableFullPower: false)
                                } else {
                                    onInsertFileMention(entry.relativePath)
                                }
                            } label: {
                                HStack(spacing: metrics.space(7)) {
                                    Image(systemName: entry.isDirectory ? "folder.fill" : "doc.text")
                                        .font(.system(size: metrics.icon(10.5), weight: .medium))
                                        .foregroundStyle(entry.isDirectory ? MiniBoxTheme.signalAmber.opacity(0.88) : .white.opacity(0.58))
                                        .frame(width: metrics.icon(14))

                                    Text(entry.isDirectory ? "\(entry.name)/" : entry.name)
                                        .font(metrics.font(12, weight: entry.isDirectory ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(.white.opacity(entry.isDirectory ? 0.92 : 0.80))
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    Spacer(minLength: 4)

                                    if entry.isDirectory {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: metrics.icon(11), weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.36))
                                    } else {
                                        Text("@")
                                            .font(metrics.font(11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(prismAccent.opacity(0.82))
                                    }
                                }
                                .padding(.horizontal, metrics.space(7))
                                .padding(.vertical, metrics.space(4.5))
                                .contentShape(Rectangle())
                                .background(
                                    RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous)
                                        .fill(Color.white.opacity(0.035))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: min(210, CGFloat(filteredEntries.count) * metrics.controlHeight(30)))
            }
        }
    }

    private var pinnedProjectsSection: some View {
        MiniBoxPopoverSection(title: "Projetos fixados") {
            ForEach(store.savedProjects.prefix(6)) { project in
                let isCurrent = activePath == project.path
                HStack(spacing: metrics.space(6)) {
                    Button {
                        session.setWorkspacePath(project.path)
                    } label: {
                        HStack(spacing: metrics.space(6)) {
                            Image(systemName: isCurrent ? "checkmark.circle.fill" : "star.fill")
                                .font(.system(size: metrics.icon(12), weight: .semibold))
                                .foregroundStyle(isCurrent ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                                .frame(width: metrics.icon(13))
                            VStack(alignment: .leading, spacing: 0.5) {
                                Text(project.name)
                                    .font(metrics.font(12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .lineLimit(1)
                                Text(PrismWorkspaceStore.shortDisplayPath(project.path))
                                    .font(metrics.font(11, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.42))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        onNewQuickChatInWorkspace(project.path)
                    } label: {
                        Image(systemName: "plus.bubble")
                            .font(.system(size: metrics.icon(10), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.70))
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous).fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: "Abrir uma nova conversa em \(project.name)")

                    Button {
                        store.unpinProject(path: project.path)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: metrics.icon(11), weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(width: metrics.controlHeight(18), height: metrics.controlHeight(18))
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: "Remover dos projetos fixados")
                }
                .padding(.horizontal, metrics.space(6))
                .padding(.vertical, metrics.space(4))
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous)
                        .fill(isCurrent ? MiniBoxTheme.signalGreen.opacity(0.11) : Color.white.opacity(0.04))
                )
            }
        }
    }

    private var recentFoldersSection: some View {
        MiniBoxPopoverSection(title: "Pastas recentes") {
            ForEach(store.recentFolders.prefix(5), id: \.self) { path in
                let isCurrent = activePath == path
                let name = URL(fileURLWithPath: path).lastPathComponent
                Button {
                    session.setWorkspacePath(path)
                } label: {
                    HStack(spacing: metrics.space(6)) {
                        Image(systemName: isCurrent ? "checkmark.circle.fill" : "clock")
                            .font(.system(size: metrics.icon(12), weight: .medium))
                            .foregroundStyle(isCurrent ? MiniBoxTheme.signalGreen : .white.opacity(0.46))
                            .frame(width: metrics.icon(13))
                        Text(name.isEmpty ? "/" : name)
                            .font(metrics.font(12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                        Text(PrismWorkspaceStore.shortDisplayPath(path))
                            .font(metrics.font(11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.40))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, metrics.space(6))
                    .padding(.vertical, metrics.space(3.5))
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous)
                            .fill(isCurrent ? MiniBoxTheme.signalGreen.opacity(0.09) : Color.white.opacity(0.03))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func reloadEntries() {
        guard let path = session.workspacePath else {
            entries = []
            return
        }
        entries = PrismWorkspaceStore.listDirectoryEntries(at: path, maxEntries: 80)
    }

    private func chooseFolderViaPanel() {
        let panel = NSOpenPanel()
        panel.title = "Escolher a pasta do projeto"
        panel.prompt = "Anexar Pasta"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let current = session.workspacePath,
           let url = PrismWorkspaceStore.validateDirectory(current) {
            panel.directoryURL = url
        }
        panel.showHere()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        session.setWorkspacePath(url.path)
    }
}
