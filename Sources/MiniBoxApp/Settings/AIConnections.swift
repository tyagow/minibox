import AppKit
import MiniBoxCore
import SwiftUI

struct AIProviderCard: View {
    let context: SettingsContext
    let cli: MiniBoxCLI
    @Environment(\.miniboxScale) private var scale
    @State private var waiting = false
    @State private var note = ""
    private var jobs: AIJobs { context.jobs }
    private var status: MiniBoxCLI.Status? { jobs.connections[cli] }
    private var active: Bool { jobs.profile(.talk).backend == cli.backend }
    private var optionalGemini: Bool {
        cli == .gemini && status?.state == .missing && jobs.connected.contains(.antigravity)
    }
    private var label: String {
        if optionalGemini { return "Opcional · o Antigravity já cobre os modelos Gemini" }
        if waiting { return "Aguardando login no navegador" }
        switch status?.state {
        case .connected: return "Conectado via CLI"
        case .signedOut: return "Entre na sua conta"
        case .missing: return "Instalação necessária"
        case .unknown: return "Login a confirmar"
        case nil: return "Verificando instalação"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(10)) {
            HStack(spacing: scale.space(10)) {
                Image(systemName: "terminal").font(scale.font(17)).foregroundStyle(SettingsLook.good)
                VStack(alignment: .leading, spacing: 4) {
                    Text(cli.backend.shortName).font(scale.font(15, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle().fill(status?.state == .connected ? SettingsLook.good : SettingsLook.muted).frame(width: 7, height: 7)
                        Text(label + (status?.version.isEmpty == false ? " · " + (status?.version ?? "") : ""))
                            .font(scale.font(.caption)).foregroundStyle(SettingsLook.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                if !optionalGemini { action }
            }
            if status?.state == .missing && !optionalGemini {
                HStack {
                    Text(cli.install.command).font(scale.font(11.5).monospaced()).textSelection(.enabled)
                        .foregroundStyle(SettingsLook.muted).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if let url = URL(string: cli.install.website) {
                        Link("Guia ↗", destination: url).foregroundStyle(SettingsLook.good)
                    }
                }
            } else if status?.state == .connected {
                ViewThatFits(in: .horizontal) {
                    chips(3)
                    chips(2)
                    chips(1)
                }
            }
            if !note.isEmpty { Text(note).font(scale.font(.caption)).foregroundStyle(SettingsLook.muted) }
        }
        .font(scale.font(.body))
        .padding(scale.space(16))
    }

    private func chips(_ count: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(MiniBoxModelCatalog.curatedModels(for: cli.backend).prefix(count), id: \.id) { model in
                Button(model.displayName) { select(model.id) }
                    .buttonStyle(SettingsButtonStyle(kind: active && jobs.profile(.talk).model == model.id ? .go : .normal))
                    .help("Usar no Chat")
            }
        }.fixedSize()
    }

    @ViewBuilder private var action: some View {
        if waiting {
            ProgressView().controlSize(.small)
        } else {
            switch status?.state {
            case .connected:
                if active {
                    Label("No Chat", systemImage: "checkmark").foregroundStyle(SettingsLook.good)
                } else {
                    Button("Usar no Chat") { select("auto") }.buttonStyle(SettingsButtonStyle(kind: .go))
                }
            case .missing:
                Button("Copiar comando") {
                    context.copy(cli.install.command, "ai-cli-" + cli.id, "Copiado")
                    note = "Cole no Terminal. Depois, clique em Atualizar."
                }.buttonStyle(SettingsButtonStyle(kind: .normal))
            case .signedOut, .unknown:
                HStack(spacing: 4) {
                    if status?.state == .unknown {
                        Button("Verificar") { Task { jobs.connections[cli] = await cli.probe(interactive: true) } }
                            .buttonStyle(SettingsButtonStyle(kind: .quiet))
                            .help("Consultar o estado da conta com o provedor")
                    }
                    Button("Entrar") { Task { await login() } }.buttonStyle(SettingsButtonStyle(kind: .go))
                }
            case nil: ProgressView().controlSize(.small)
            }
        }
    }

    private func select(_ model: String) {
        let old = jobs.config.routing
        context.undo.perform("Modelo do Chat") { jobs.pick(.init(backend: cli.backend, model: model), for: .talk) }
            revert: { jobs.config.routing = old }
    }

    private func login() async {
        guard let bin = cli.executable() else { jobs.connections[cli] = .init(.missing); return }
        waiting = true
        note = cli == .pi ? "Use /login no Pi para escolher a conta." : "Conclua o acesso no navegador ou no Terminal."
        defer { waiting = false }
        // Terminal gives interactive CLIs their own TTY. No shell interpolation of user-provided paths.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("MiniBox-\(UUID()).command")
        defer { try? FileManager.default.removeItem(at: file) }
        let escaped = bin.replacingOccurrences(of: "'", with: "'\\''")
        let script = "#!/bin/zsh\nrm -f -- \"$0\"\nexec '\(escaped)' \(cli.login.joined(separator: " "))\n"
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            guard NSWorkspace.shared.open(file) else { throw CocoaError(.fileReadUnknown) }
            jobs.connections[cli] = try await cli.waitForLogin()
            note = ""
        } catch { note = "Não consegui confirmar o acesso. Confira o Terminal e tente de novo." }
    }
}

extension SettingsContext {
    private static let toolCountsKey = "minibox.ai.mcpToolCounts"
    fileprivate var toolCounts: [String: Int] { defaults.dictionary(forKey: Self.toolCountsKey) as? [String: Int] ?? [:] }

    /// Both entry points use the same browser login. Never contact a server just to display settings.
    func connect(_ server: MiniBoxMCPClient.Server) async throws {
        guard mcpBusy == nil else { return }
        mcpBusy = server
        defer { mcpBusy = nil }
        let list = try await MiniBoxMCPClient(server).tools()
        mcpTools[server] = list
        if !mcpServers.contains(server) { mcpServers.append(server) }
        saveServers()
    }

    func saveServers() {
        var counts = toolCounts.filter { mcpServers.contains(.init($0.key)) }
        for (server, list) in mcpTools { counts[server.address] = list.count }
        defaults.set(counts, forKey: Self.toolCountsKey)
        defaults.set(mcpServers.map(\.address), forKey: MiniBoxMCPClient.Server.defaultsKey)
        touch()
    }
}

struct MCPSettings: View {
    typealias Server = MiniBoxMCPClient.Server
    let context: SettingsContext
    @Environment(\.miniboxScale) private var scale
    @State private var address = ""
    @State private var adding = false
    @State private var addError = ""
    private var servers: [Server] { context.mcpServers }
    @State private var expanded: Set<Server> = []
    @State private var notices: [Server: String] = [:]
    private var busy: Server? { context.mcpBusy }
    @State private var selected = ""
    @State private var instruction = ""
    @State private var arguments = ""
    @State private var output = ""

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(16)) {
            ForEach([Server.higgsfield] + servers.filter { $0 != .higgsfield }) { server in
                connection(server)
                Divider()
            }
            Button(adding ? "Cancelar" : "Adicionar servidor") { adding.toggle() }
            if adding {
                Text("Use um endereço HTTP ou um comando de confiança com argumentos separados por espaços. Não inclua senhas.")
                    .foregroundStyle(SettingsLook.muted)
                TextField("https://… ou comando local", text: $address)
                if !addError.isEmpty { Text(addError).foregroundStyle(SettingsLook.warning) }
                Button("Testar e salvar") { test(Server(address)) }.disabled(address.isEmpty || busy != nil)
            }
        }
        .padding(scale.space(16)).font(scale.font(.body)).buttonStyle(SettingsButtonStyle(kind: .normal))
    }

    @ViewBuilder private func connection(_ server: Server) -> some View {
        let saved = servers.contains(server)
        HStack {
            Label(server == .higgsfield ? "Higgsfield" : server.address, systemImage: "puzzlepiece.extension")
                .font(scale.font(14, weight: .semibold)).lineLimit(2)
            Spacer()
            if saved {
                Button("Remover") {
                    context.mcpServers.removeAll { $0 == server }
                    context.mcpTools[server] = nil
                    expanded.remove(server)
                    notices[server] = nil
                    context.saveServers()
                }.buttonStyle(SettingsButtonStyle(kind: .quiet))
            }
            Button(saved ? "Testar" : "Conectar") { test(server) }
                .buttonStyle(SettingsButtonStyle(kind: saved ? .normal : .go))
        }.disabled(busy != nil)
        if server == .higgsfield && !saved {
            Text("O npx baixa o conector e abre o navegador para você entrar. As imagens usam créditos do Higgsfield.")
                .foregroundStyle(SettingsLook.muted)
        }
        if let note = notices[server] { Text(note).textSelection(.enabled).foregroundStyle(SettingsLook.muted) }
        if saved {
            let list = context.mcpTools[server]
            let count = list?.count ?? context.toolCounts[server.address]
            Text(count.map { "Conectado · \($0) ferramentas" } ?? "Conexão salva")
                .foregroundStyle(SettingsLook.good)
            DisclosureGroup(count.map { "Ver ferramentas (\($0))" } ?? "Ver ferramentas", isExpanded: Binding(
                get: { expanded.contains(server) },
                set: { open in
                    if open {
                        expanded.insert(server)
                        if list == nil { test(server) }
                    } else {
                        expanded.remove(server)
                    }
                }
            )) {
                if let list { runner(server, list).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    private func runner(_ server: Server, _ list: [MiniBoxMCPClient.Tool]) -> some View {
        VStack(alignment: .leading, spacing: scale.space(6)) {
            ForEach(list) { tool in
                let key = server.id + "/" + tool.id
                Button(tool.id) {
                    selected = selected == key ? "" : key
                    arguments = ""
                    instruction = ""
                    output = ""
                }.disabled(busy != nil)
                if selected == key {
                    Text(tool.description).foregroundStyle(SettingsLook.muted)
                    TextField("O que você quer fazer?", text: $instruction)
                    if !arguments.isEmpty { Text(arguments).textSelection(.enabled) }
                    Button(arguments.isEmpty ? "Preparar com " + AIJobs.name(context.jobs.profile(.talk)) : "Executar ferramenta") {
                        Task {
                            context.mcpBusy = server
                            defer { context.mcpBusy = nil }
                            do {
                                if arguments.isEmpty {
                                    arguments = try await MiniBoxMCPClient.arguments(for: tool, instruction: instruction, profile: context.jobs.profile(.talk))
                                } else {
                                    let result = try await MiniBoxMCPClient(server).call(tool, arguments: arguments)
                                    output = String(decoding: result.prefix(2000), as: UTF8.self)
                                    arguments = ""
                                }
                            } catch { output = error.localizedDescription }
                        }
                    }.disabled(busy != nil || instruction.isEmpty)
                    .onChange(of: instruction) { arguments = ""; output = "" }
                    if !output.isEmpty { Text(output).textSelection(.enabled).foregroundStyle(SettingsLook.muted) }
                }
            }
        }
    }

    private func test(_ server: Server) {
        addError = ""
        notices[server] = "Conectando…"
        Task {
            do {
                try await context.connect(server)
                notices[server] = nil
                if server != .higgsfield { adding = false; address = "" }
            } catch {
                if server != .higgsfield && !servers.contains(server) {
                    addError = "Não foi possível adicionar o servidor. " + error.localizedDescription
                } else {
                    notices[server] = error.localizedDescription
                }
            }
        }
    }
}
