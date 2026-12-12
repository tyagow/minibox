import AppKit
import MiniBoxCore
import SwiftUI
import TickerTool

@MainActor
struct MiniBoxAgentConnectView: View {
    private typealias Installer = MiniBoxAgentSkillInstaller
    private typealias Target = MiniBoxAgentTarget
    private enum Prompt: String, CaseIterable {
        case short = "Ultra-curto", complete = "Completo", english = "English"
    }

    private let config = TickerConfigStore.shared
    @State private var detected = Set<Target>()
    @State private var statuses: [Target: Installer.Status] = [:]
    @State private var prompt = Prompt.complete
    @State private var copied = false
    @State private var feedback: String?
    @State private var checking = false
    @State private var health: String?
    @State private var workspace: Target?

    private var installer: Installer { Installer(serverPort: config.mcpPort) }
    private var requiresToken: Bool { config.requireAuthToken || config.allowExternalBind }
    private var pending: Set<Target> {
        detected.filter { statuses[$0] == .notInstalled || statuses[$0] == .needsUpdate }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MiniBoxTheme.spaceMD) {
                Text("Conectar Agentes & Skills").font(MiniBoxTheme.fontStageTitle)
                hero
                MiniAppSectionHeader("Agentes neste Mac") {
                    Button("Reverificar", systemImage: "arrow.clockwise", action: refresh)
                        .controlSize(.small)
                }
                ForEach(Target.agents, id: \.self) { target in
                    row(target)
                }
                if let workspace { row(workspace) }
                Button("Instalar em pasta de projeto…", systemImage: "folder.badge.plus", action: chooseWorkspace)
                Text("No projeto, a skill fica em .claude/skills/minibox-2way/SKILL.md.")
                    .font(MiniBoxTheme.fontRowSubtitle).foregroundStyle(.secondary)
                DisclosureGroup("Prévia da skill · SKILL.md") {
                    Text(Installer.canonicalSkillMarkdown(serverPort: config.mcpPort))
                        .font(MiniBoxTheme.fontMonoMeta).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
            }
            .padding(20)
        }
        .onAppear(perform: refresh)
        .onChange(of: config.mcpPort) { health = nil; refresh() }
        .onChange(of: prompt) { copied = false }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private var hero: some View {
        MiniAppSurface(padding: 16, elevated: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button(action: installDetected) {
                        Label(installTitle, systemImage: allCurrent ? "checkmark" : "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent).disabled(pending.isEmpty)
                    Spacer()
                    Button(checking ? "Verificando…" : "Verificar conexão local") {
                        Task { await checkHealth() }
                    }.disabled(checking)
                }
                if let health { Text(health).font(MiniBoxTheme.fontRowTitle) }
                Text("A skill orienta o agente. Configure o MCP no cliente para receber as mensagens. Atualizar substitui o SKILL.md local.")
                    .foregroundStyle(.secondary)
                if requiresToken {
                    Text("Defina MINIBOX_TOKEN no ambiente do cliente com o token Bearer do Ticker. As configurações copiadas usam essa variável.")
                        .foregroundStyle(.secondary)
                }
                Divider()
                HStack {
                    Button(copied ? "Copiado" : "Copiar: ‘Me responde pelo MiniBox’",
                           systemImage: copied ? "checkmark" : "doc.on.doc") {
                        let text = prompt == .short ? Installer.shortPrompt
                            : Installer.quickTalkToMePrompt(serverPort: config.mcpPort, english: prompt == .english)
                        copied = copy(text)
                    }
                    Spacer()
                    Picker("Prompt", selection: $prompt) {
                        ForEach(Prompt.allCases, id: \.self) { Text($0.rawValue) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                Text(prompt == .short ? "Use quando a skill já estiver instalada." : "Inclui o endereço do MCP e instruções para um agente novo.")
                    .foregroundStyle(.secondary)
                if let feedback { Text(feedback).textSelection(.enabled) }
            }
            .font(MiniBoxTheme.fontStageSubtitle)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var allCurrent: Bool {
        !detected.isEmpty && detected.allSatisfy { statuses[$0] == .installedCurrent }
    }

    private var installTitle: String {
        if detected.isEmpty { return "Nenhum agente detectado" }
        if allCurrent { return "Todos atualizados" }
        if pending.isEmpty { return "Confira os caminhos bloqueados" }
        return pending.count == 1 ? "Instalar em 1 agente" : "Instalar em \(pending.count) agentes"
    }

    private func row(_ target: Target) -> some View {
        let status = statuses[target] ?? .notInstalled
        let (label, color) = badge(status, detected: detected.contains(target) || target == workspace)
        return MiniAppSurface(padding: 12, elevated: true) {
            HStack(spacing: 10) {
                Image(systemName: icon(target)).foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(target.name).font(MiniBoxTheme.fontRowTitle)
                    Text((target == workspace ? "./" : "~/") + target.relativeDirectory)
                        .font(MiniBoxTheme.fontMonoCaption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(label).font(.caption.weight(.medium)).foregroundStyle(color)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.11), in: Capsule())
                if status == .notInstalled || status == .needsUpdate {
                    Button(status == .needsUpdate ? "Atualizar" : "Instalar") { install(target) }
                } else if status == .installedCurrent {
                    Button("Remover", role: .destructive) { remove(target) }
                }
                Menu {
                    if let snippet = installer.registration(for: target, requiresToken: requiresToken) {
                        Button("Copiar config MCP") {
                            if copy(snippet) {
                                let location = target == .claude ? "Terminal" : target == .codex ? "~/.codex/config.toml" : "~/.cursor/mcp.json"
                                feedback = "Configuração copiada para usar em \(location)."
                            }
                        }
                    }
                    if status == .installedCurrent || status == .needsUpdate || status == .unmanagedConflict {
                        Button("Abrir pasta") {
                            let root: URL
                            if case .workspace(let url) = target { root = url }
                            else { root = installer.homeDirectory }
                            NSWorkspace.shared.open(root.appendingPathComponent(target.relativeDirectory))
                        }
                    }
                    if status == .needsUpdate {
                        Button("Remover", role: .destructive) { remove(target) }
                    }
                    Button("Reverificar", action: refresh)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Opções de \(target.name)")
            }.controlSize(.small)
        }
    }

    private func icon(_ target: Target) -> String {
        switch target {
        case .claude: "terminal"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .cursor: "cursorarrow"
        case .antigravity: "sparkles"
        case .pi: "function"
        case .workspace: "folder"
        }
    }

    private func badge(_ status: Installer.Status, detected: Bool) -> (String, Color) {
        switch status {
        case .installedCurrent: ("Instalado ✓", MiniBoxTheme.signalGreen)
        case .needsUpdate: ("Atualizar ↻", MiniBoxTheme.signalAmber)
        case .unmanagedConflict: ("Arquivo externo", MiniBoxTheme.signalAmber)
        case .notInstalled: detected ? ("Não instalado", .secondary) : ("Não detectado", .secondary.opacity(0.75))
        case .symlinkRefused: ("Link recusado", .red)
        case .inaccessible: ("Sem acesso", .red)
        }
    }

    private func refresh() {
        detected = Set(installer.detectedTargets())
        let targets = Target.agents + (workspace.map { [$0] } ?? [])
        statuses = Dictionary(uniqueKeysWithValues: targets.map { ($0, installer.inspectStatus(for: $0)) })
    }

    private func installDetected() {
        do {
            let count = try installer.installAllDetected(excluding: Set(Target.agents).subtracting(pending))
            feedback = "Instalações concluídas: \(count)."
        } catch { feedback = error.localizedDescription }
        refresh()
    }

    private func install(_ target: Target) {
        do {
            try installer.install(target: target)
            feedback = "Skill instalada em \(target.name)."
        } catch { feedback = error.localizedDescription }
        refresh()
    }

    private func remove(_ target: Target) {
        do {
            try installer.uninstall(target: target)
            feedback = "Skill removida de \(target.name)."
        } catch { feedback = error.localizedDescription }
        refresh()
    }

    private func chooseWorkspace() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.prompt = "Instalar skill"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let target = Target.workspace(folder)
        workspace = target
        install(target)
    }

    private func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        let ok = NSPasteboard.general.setString(text, forType: .string)
        if !ok { feedback = "Não foi possível copiar." }
        return ok
    }

    private func checkHealth() async {
        let port = config.mcpPort
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return }
        checking = true
        health = nil
        defer { checking = false }
        do {
            let (data, response) = try await MiniBoxAIRunner.localNoRedirectSession.data(
                for: URLRequest(url: url, timeoutInterval: 3)
            )
            guard port == config.mcpPort else { return }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["ok"] as? Bool == true, json["service"] as? String == TickerMCPHandler.serverName,
                  json["mcp_endpoint"] as? String == "/mcp", let version = json["version"] as? String else {
                health = "O serviço na porta \(port) não confirmou o MiniBox MCP."
                return
            }
            health = "MiniBox MCP ativo na porta \(port) · v\(version)"
        } catch {
            if port == config.mcpPort { health = "MiniBox MCP indisponível na porta \(port). \(error.localizedDescription)" }
        }
    }
}
