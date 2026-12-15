import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - The folder of a conversation (⌘O)

/// The folder popover. One header that says the state in words, the current folder with its two tools (default
/// folder and remove), a short list of recent folders, and one primary "Escolher pasta…". No boxes inside boxes.
struct PrismWorkspacePopover: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var session: PrismCardSession
    @Bindable private var store = PrismWorkspaceStore.shared

    /// The most folders the popover lists under "Recentes".
    nonisolated static let recentLimit = 5

    /// Pinned projects first, then the newest recent folders, without the current one and without repeats.
    /// A folder that was deleted or moved is left out: choosing it would attach a folder that is not there.
    nonisolated static func recentRows(current: String?, pinned: [String], recent: [String], limit: Int = recentLimit,
                                       exists: (String) -> Bool = { PrismWorkspaceStore.validateDirectory($0) != nil }) -> [String] {
        var seen = Set(current.map { [PrismWorkspaceStore.normalizedDirectoryPath($0)] } ?? [])
        return (pinned + recent).filter { exists($0) && seen.insert(PrismWorkspaceStore.normalizedDirectoryPath($0)).inserted }
            .prefix(limit).map { $0 }
    }

    /// The state of the folder, in words.
    nonisolated static func summary(folder: String?, canEdit: Bool, isDefault: Bool) -> String {
        guard folder != nil else { return "Nenhuma pasta. O Chat responde sem ler seus arquivos." }
        let access = canEdit ? "Pode ler e editar os arquivos desta pasta." : "Só lê os arquivos desta pasta."
        return isDefault ? access + " É a pasta padrão." : access
    }

    private var current: String? { session.workspacePath }
    private var rows: [String] {
        Self.recentRows(current: current, pinned: store.savedProjects.map(\.path), recent: store.recentFolders)
    }

    var body: some View {
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: current == nil ? "folder.badge.plus" : "folder.fill", accent: prismAccent,
                                 title: session.workspaceDisplayName ?? "Pasta",
                                 subtitle: Self.summary(folder: current, canEdit: session.isFullPowerWorkspaceActive,
                                                        isDefault: store.isDefaultFolder(current)))
            if let current { currentFolder(current) }
            if !rows.isEmpty {
                MiniBoxPopoverSection(title: "Recentes") {
                    VStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                        ForEach(rows, id: \.self) { path in
                            FolderRow(path: path, isPinned: store.isPinned(path: path)) { session.setWorkspacePath(path) }
                        }
                    }
                }
            }
            Button(action: chooseFolder) {
                Label("Escolher pasta…", systemImage: "folder.badge.plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(ChatPrimaryButton())
            .keyboardShortcut(.defaultAction)
        }
    }

    /// The folder in use: its name and place, the default-folder star and the remove button.
    private func currentFolder(_ path: String) -> some View {
        let isDefault = store.isDefaultFolder(path)
        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                Image(systemName: "folder.fill").foregroundStyle(prismAccent).accessibilityHidden(true)
                Text(PrismWorkspaceStore.shortDisplayPath(path))
                    .font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: metrics.space(MiniBoxTheme.Space.s1))
                ChatIconButton(isDefault ? "star.fill" : "star", isDefault ? "Deixar de ser a pasta padrão" : "Usar como pasta padrão",
                               color: MiniBoxTheme.signalAmber, isOn: isDefault) {
                    store.setDefaultFolder(isDefault ? nil : path)
                }
                ChatIconButton("xmark", "Tirar a pasta desta conversa") { session.setWorkspacePath(nil) }
            }
            if !session.isFullPowerWorkspaceActive, PrismWorkspaceStore.isPiCLIInstalled() {
                Button { session.activatePiFullPower() } label: { Label("Permitir editar os arquivos", systemImage: "pencil") }
                    .buttonStyle(ChatActionButton())
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Escolher a pasta da conversa"
        panel.prompt = "Usar esta pasta"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let url = (current ?? store.recentFolders.first).flatMap(PrismWorkspaceStore.validateDirectory) {
            panel.directoryURL = url
        }
        let target = session
        MiniBoxFilePicker.open(panel) { urls in
            guard let url = urls.first else { return }
            target.setWorkspacePath(url.path)
        }
    }
}

/// One recent folder: its name over its place. A click attaches it.
private struct FolderRow: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let path: String
    let isPinned: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        let name = URL(fileURLWithPath: path).lastPathComponent
        Button(action: action) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                Image(systemName: isPinned ? "star.fill" : "folder")
                    .foregroundStyle(isPinned ? MiniBoxTheme.signalAmber : MiniBoxTheme.Obsidian.muted)
                    .frame(width: metrics.icon(16)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name.isEmpty ? "/" : name).font(metrics.font(.body).weight(.semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink).lineLimit(1)
                    Text(PrismWorkspaceStore.shortDisplayPath(path)).font(metrics.font(.caption))
                        .foregroundStyle(MiniBoxTheme.Obsidian.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s2))
            .frame(minHeight: metrics.controlHeight(ChatStyle.Sidebar.rowHeight))
            .background(isHovering ? MiniBoxTheme.Obsidian.hover : .clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.hover) { isHovering = hovering } }
        .accessibilityLabel("Usar a pasta \(name)")
        .help(path)
    }
}
