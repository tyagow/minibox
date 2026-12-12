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

    let openTickerSettings: () -> Void
    @Environment(\.miniboxScale) private var metrics
    private let config = TickerConfigStore.shared
    @State private var detected = Set<Target>()
    @State private var statuses: [Target: Installer.Status] = [:]
    @State private var prompt = Prompt.complete
    @State private var copied = false
    @State private var feedback: String?
    @State private var checking = false
    @State private var health = Health()
    @State private var registrations: [Target: Installer.MCPRegistrationStatus] = [:]
    @State private var configureTarget: Target?
    @State private var confirmingAll = false
    @State private var connectionFiles = [String]()
    @State private var tailscaleHost = ""

    private struct Health {
        var testedAt: Date?
        var version: String?
        var serverError: String?
        var handshake: Bool?
        var handshakeError: String?
        var pending: Int?
        var confirmed: Int?
        var inboxError: String?
    }

    @State private var workspace: Target?

    private var installer: Installer { Installer(serverPort: config.mcpPort) }
    private var requiresToken: Bool { config.requireAuthToken || config.allowExternalBind }
    private var pending: Set<Target> {
        detected.filter { statuses[$0] == .notInstalled || statuses[$0] == .needsUpdate }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MiniBoxTheme.spaceMD) {
                Text("Conectar Agentes & Skills").font(metrics.font(.title))
                hero
                checklist
                remoteSetup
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
        .onChange(of: config.mcpPort) { health = Health(); refresh() }
        .onChange(of: config.mcpEnabled) { health = Health() }
        .onChange(of: config.allowExternalBind) { health = Health() }
        .onChange(of: config.requireAuthToken) { health = Health() }
        .onChange(of: config.authToken) { health = Health() }
        .alert("Configurar MCP", isPresented: Binding(
            get: { configureTarget != nil },
            set: { if !$0 { configureTarget = nil } }
        ), presenting: configureTarget) { target in
            Button("Cancelar", role: .cancel) {}
            Button("Configurar MCP") {
                do {
                    let url = try installer.configureMCPClient(for: target, requiresToken: requiresToken)
                    feedback = "MCP configurado em \(url.path). Reinicie \(target.name)."
                } catch { feedback = error.localizedDescription }
                refresh()
            }
        } message: { target in
            Text(verbatim: "Atualizar a entrada minibox em ~/\(target.mcpConfigPath ?? "") para http://127.0.0.1:\(config.mcpPort)/mcp? Os outros servidores serão preservados.\(requiresToken ? " O cliente precisa de MINIBOX_TOKEN no ambiente." : "")")
        }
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
                Button("Conectar Todos os Agentes (Skills + MCP)", systemImage: "link") {
                    refresh()
                    connectionFiles = detectedFiles()
                    confirmingAll = !connectionFiles.isEmpty
                }
                .controlSize(.large).buttonStyle(.borderedProminent).disabled(detected.isEmpty)
                .alert("Conectar agentes detectados?", isPresented: $confirmingAll) {
                    Button("Cancelar", role: .cancel) {}
                    Button("Conectar todos") { connectAll() }
                } message: {
                    Text("O MiniBox pode criar ou atualizar estes arquivos, preservando outros servidores MCP e skills externas.\n\n"
                         + connectionFiles.joined(separator: "\n")
                         + (requiresToken ? "\n\nDefina MINIBOX_TOKEN no ambiente dos clientes." : ""))
                }
                Text("A skill usa HTTP local mesmo sem MCP. O MiniBox também configura o MCP do Codex e do Cursor. Para o MCP do Claude Code, copie o comando na linha do agente.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button(action: installDetected) {
                        Label(installTitle, systemImage: allCurrent ? "checkmark" : "arrow.down.circle")
                    }
                    .buttonStyle(.bordered).disabled(pending.isEmpty)
                    Spacer()
                    Text(verbatim: "Porta \(config.mcpPort)").font(MiniBoxTheme.fontMonoCaption)
                }
                if requiresToken {
                    Text("Defina MINIBOX_TOKEN no ambiente do cliente com o token Bearer do Ticker. As configurações copiadas usam essa variável.")
                        .foregroundStyle(.secondary)
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Button(copied ? "Copiado" : "Copiar: ‘Me responde pelo MiniBox’",
                           systemImage: copied ? "checkmark" : "doc.on.doc") {
                        let text = prompt == .short ? Installer.shortPrompt
                            : Installer.quickTalkToMePrompt(serverPort: config.mcpPort, english: prompt == .english)
                        copied = copy(text)
                    }
                    Picker("Prompt", selection: $prompt) {
                        ForEach(Prompt.allCases, id: \.self) { Text($0.rawValue) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                Text(prompt == .short ? "Use quando a skill já estiver instalada." : "Inclui o MCP e o comando HTTP para uma sessão sem a skill.")
                    .foregroundStyle(.secondary)
                if let feedback { Text(feedback).textSelection(.enabled) }
            }
            .font(MiniBoxTheme.fontStageSubtitle)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var checklist: some View {
        let installed = (Target.agents + (workspace.map { [$0] } ?? [])).filter {
            statuses[$0] == .installedCurrent || statuses[$0] == .needsUpdate
        }
        let configured = Target.agents.filter { registrations[$0] == .configured }
        let serverFailed = health.serverError != nil
        return MiniAppSurface(padding: 14, elevated: true) {
            VStack(alignment: .leading, spacing: metrics.space(9)) {
                HStack {
                    Text("Conexão local").font(metrics.font(.headline))
                    Spacer()
                    Button(checking ? "Verificando…" : "Testar 2-Way", systemImage: "waveform.path.ecg") {
                        Task { await checkHealth() }
                    }.disabled(checking)
                }
                Text(health.testedAt.map { "Último teste · \($0.formatted(date: .abbreviated, time: .standard))" }
                     ?? (checking ? "Teste em andamento" : "Conexão ainda não testada"))
                    .font(metrics.font(.caption)).foregroundStyle(.secondary)
                Divider()
                check(!installed.isEmpty, installed.isEmpty ? "Skill ausente" : "Skill instalada · \(installed.map(\.name).joined(separator: ", "))")
                if installed.isEmpty {
                    Menu("Instalar skill…") {
                        ForEach(Target.agents, id: \.self) { target in
                            Button(target.name) { install(target) }.disabled(statuses[target] != .notInstalled)
                        }
                        Button("Escolher projeto…", action: chooseWorkspace)
                    }.fixedSize()
                }
                check(!configured.isEmpty, configured.isEmpty ? "MCP sem cliente configurado" : "MCP configurado · \(configured.map(\.name).joined(separator: ", "))")
                if configured.isEmpty {
                    Menu("Configurar MCP…") {
                        ForEach(Target.agents.filter { $0.mcpConfigPath != nil }, id: \.self) { target in
                            if target == .claude {
                                Button("Claude Code · Copiar comando") { copyClaudeCommand() }
                            } else {
                                Button(target.name) { configureTarget = target }
                                    .disabled(registrations[target] == .symlinkRefused)
                            }
                        }
                    }.fixedSize()
                }
                Divider()
                check(health.version != nil ? true : serverFailed ? false : nil,
                      health.serverError ?? health.version.map { "Servidor alcançável · v\($0) · porta \(config.mcpPort)" }
                      ?? "Servidor · porta \(config.mcpPort)")
                check(health.handshake, health.handshake == true
                      ? "Handshake 2-Way verificado · nonce autenticado"
                      : health.handshakeError ?? "Handshake 2-Way pendente")
                if let pending = health.pending, let confirmed = health.confirmed {
                    check(true, "Caixa de respostas · \(pending) pendentes · \(confirmed) confirmadas")
                } else {
                    check(health.inboxError.map { _ in false }, health.inboxError ?? "Caixa de respostas pendente")
                }
                if serverFailed || health.handshake == false || health.inboxError != nil {
                    HStack {
                        Button("Abrir ajustes do Ticker", action: openTickerSettings)
                        Button("Tentar novamente") { Task { await checkHealth() } }.disabled(checking)
                    }
                }
            }
            .controlSize(.small)
        }
    }

    private func check(_ result: Bool?, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: result == true ? "checkmark.circle.fill" : result == false ? "exclamationmark.circle" : "circle")
                .foregroundStyle(result == true ? MiniBoxTheme.signalGreen : result == false ? MiniBoxTheme.signalAmber : Color.secondary)
                .accessibilityLabel(result == true ? "Confirmado" : result == false ? "Verificar" : "Pendente")
            Text(text).font(metrics.font(.callout)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var remoteSetup: some View {
        DisclosureGroup("Parear outro Mac ou VPS via Tailscale") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Informe o endereço completo deste Mac. O guia inclui o Tailscale Serve, o MCP e a skill. Crie um token exclusivo e defina MINIBOX_TOKEN no outro computador.")
                    .font(MiniBoxTheme.fontRowSubtitle).foregroundStyle(.secondary)
                TextField("meu-mac.tailnet.ts.net", text: $tailscaleHost)
                    .textFieldStyle(.roundedBorder)
                Button("Copiar guia de pareamento", systemImage: "doc.on.doc") {
                    if copy(Installer.remoteTailscalePairingGuide(tailscaleHost: tailscaleHost, serverPort: config.mcpPort)) {
                        feedback = "Guia copiado sem credenciais."
                    }
                }.disabled(Installer.tailscaleHostname(tailscaleHost) == nil)
            }.padding(.vertical, 10)
        }
    }

    private var allCurrent: Bool {
        !detected.isEmpty && detected.allSatisfy { statuses[$0] == .installedCurrent }
    }

    private var installTitle: String {
        if detected.isEmpty { return "Nenhum agente detectado" }
        if allCurrent { return "Todos atualizados" }
        if pending.isEmpty { return "Confira os caminhos bloqueados" }
        return pending.count == 1 ? "Só skill em 1 agente" : "Só skill em \(pending.count) agentes"
    }

    private func row(_ target: Target) -> some View {
        let status = statuses[target] ?? .notInstalled
        let (label, color) = badge(status)
        return MiniAppSurface(padding: 12, elevated: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: icon(target)).foregroundStyle(.secondary).frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(target.name).font(MiniBoxTheme.fontRowTitle)
                        Text((target == workspace ? "./" : "~/") + installer.skillDirectory(for: target))
                            .font(MiniBoxTheme.fontMonoCaption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    Menu {
                        if let snippet = installer.registration(for: target, requiresToken: requiresToken) {
                            Button("Copiar config MCP") {
                                if copy(snippet) {
                                    let location = target == .claude ? "Terminal" : "~/" + (target.mcpConfigPath ?? "")
                                    feedback = "Configuração copiada para usar em \(location)."
                                }
                            }
                        }
                        if status == .installedCurrent || status == .needsUpdate || status == .unmanagedConflict {
                            Button("Abrir pasta") {
                                let root: URL
                                if case .workspace(let url) = target { root = url }
                                else { root = installer.homeDirectory }
                                NSWorkspace.shared.open(root.appendingPathComponent(installer.skillDirectory(for: target)))
                            }
                        }
                        if status == .needsUpdate {
                            Button("Remover", role: .destructive) { remove(target) }
                        }
                        Button("Reverificar", action: refresh)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Opções de \(target.name)")
                }
                HStack(spacing: 8) {
                    Text(label).font(.caption.weight(.medium)).foregroundStyle(color)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.11), in: Capsule())
                    if status == .notInstalled || status == .needsUpdate {
                        Button(status == .needsUpdate ? "Atualizar" : "Instalar") { install(target) }
                    } else if status == .installedCurrent {
                        Button("Remover", role: .destructive) { remove(target) }
                    }
                }
                HStack(spacing: 8) { mcpControls(target) }
            }.controlSize(.small)
        }
    }

    @ViewBuilder
    private func mcpControls(_ target: Target) -> some View {
        let state = registrations[target] ?? .unsupported
        if state != .unsupported {
            if state == .symlinkRefused {
                Text("MCP · link recusado").foregroundStyle(.red)
            } else {
                if state == .configured {
                    Text("MCP ✓").foregroundStyle(MiniBoxTheme.signalGreen)
                } else if case .needsPortUpdate = state {
                    Text("Porta antiga").foregroundStyle(MiniBoxTheme.signalAmber)
                }
                if target == .claude {
                    if state == .notConfigured { Text("Configurar MCP").foregroundStyle(.secondary) }
                    Button("Copiar claude mcp add", action: copyClaudeCommand)
                } else {
                    Button("Configurar MCP") { configureTarget = target }
                }
            }
        } else {
            Text("Skill / CLI").foregroundStyle(.secondary)
        }
    }

    private func copyClaudeCommand() {
        if let command = installer.registration(for: .claude, requiresToken: requiresToken), copy(command) {
            feedback = "Comando copiado. Execute no Terminal e reverifique a conexão."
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

    private func badge(_ status: Installer.Status) -> (String, Color) {
        switch status {
        case .installedCurrent: ("Skill ✓", MiniBoxTheme.signalGreen)
        case .needsUpdate: ("Atualizar ↻", MiniBoxTheme.signalAmber)
        case .unmanagedConflict: ("Arquivo externo", MiniBoxTheme.signalAmber)
        case .notInstalled: ("Não instalada", .secondary)
        case .symlinkRefused: ("Link recusado", .red)
        case .inaccessible: ("Sem acesso", .red)
        }
    }

    private func refresh() {
        detected = Set(installer.detectedTargets())
        let targets = Target.agents + (workspace.map { [$0] } ?? [])
        registrations = Dictionary(uniqueKeysWithValues: targets.map { ($0, installer.inspectMCPRegistration(for: $0)) })
        statuses = Dictionary(uniqueKeysWithValues: targets.map { ($0, installer.inspectStatus(for: $0)) })
    }

    private func detectedFiles() -> [String] {
        installer.detectedTargets().flatMap { target in
            var paths = ["~/" + installer.skillDirectory(for: target) + "/SKILL.md"]
            if (target == .codex || target == .cursor), let path = target.mcpConfigPath {
                paths.append("~/" + path)
            }
            return paths
        }
    }

    private func connectAll() {
        defer { refresh() }
        guard connectionFiles == detectedFiles() else {
            feedback = "Os agentes detectados mudaram. Confira a lista e tente novamente."
            return
        }
        let result = installer.installAndConfigureAllDetected(requiresToken: requiresToken)
        let totals = "Skills instaladas ou atualizadas: \(result.skillsInstalled). Clientes MCP configurados: \(result.mcpConfigured)."
        feedback = ([totals] + result.failures + ["Reinicie os clientes para carregar as alterações."]).joined(separator: "\n")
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
        guard !checking else { return }
        checking = true
        defer { checking = false }
        refresh()
        health = Health()
        let port = config.mcpPort
        let token = requiresToken ? config.authToken : ""
        let nonce = UUID().uuidString
        let enabled = config.mcpEnabled
        let external = config.allowExternalBind
        let auth = config.requireAuthToken
        var result = Health()
        defer {
            if port == config.mcpPort, enabled == config.mcpEnabled, external == config.allowExternalBind,
               auth == config.requireAuthToken, token == (requiresToken ? config.authToken : "") {
                result.testedAt = Date()
                health = result
            }
        }

        func request(_ path: String, nonce: String? = nil) async throws -> [String: Any] {
            guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { throw URLError(.badURL) }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
            if path != "/health", !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            if let nonce {
                request.httpMethod = "POST"
                request.httpBody = try JSONEncoder().encode(["nonce": nonce])
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await MiniBoxAIRunner.localNoRedirectSession.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 401 { throw URLError(.userAuthenticationRequired) }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["ok"] as? Bool == true else { throw URLError(.badServerResponse) }
            return json
        }

        do {
            let server = try await request("/health")
            guard server["service"] as? String == TickerMCPHandler.serverName,
                  server["mcp_endpoint"] as? String == "/mcp",
                  let version = server["version"] as? String else { throw URLError(.badServerResponse) }
            result.version = version
        } catch {
            result.serverError = "Servidor MCP indisponível na porta \(port)."
            return
        }

        do {
            let reply = try await request("/api/v1/verify-2way", nonce: nonce)
            guard reply["handshake"] as? String == "authenticated",
                  reply["nonce"] as? String == nonce, reply["authenticated"] as? Bool == true,
                  reply["inbox_ready"] as? Bool == true else { throw URLError(.badServerResponse) }
            result.handshake = true
        } catch {
            result.handshake = false
            result.handshakeError = (error as? URLError)?.code == .userAuthenticationRequired
                ? "O handshake exige um token Bearer válido. Ative a autenticação em Ticker → MCP."
                : "Handshake não confirmado. Confira o nonce e a caixa de respostas."
        }
        do {
            let info = try await request("/api/v1/protocol-health")
            guard info["inbox_ready"] as? Bool == true,
                  let pending = info["pending_unacknowledged"] as? Int,
                  let confirmed = info["confirmed_receipts"] as? Int else { throw URLError(.badServerResponse) }
            result.pending = pending
            result.confirmed = confirmed
        } catch {
            result.inboxError = "Não foi possível confirmar a caixa de respostas persistente."
        }
    }
}
