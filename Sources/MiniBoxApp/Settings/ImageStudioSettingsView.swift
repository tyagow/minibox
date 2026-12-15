import MiniBoxCore
import SwiftUI

struct ImageStudioSettingsView: View {
    let context: SettingsContext
    @Environment(\.miniboxScale) private var scale
    @State private var store: MiniBoxImageProviderStore
    @State private var sources: [MiniBoxImageProvider: MiniBoxImageCredentialSource] = [:]
    @State private var model: MiniBoxImageModel
    @State private var ratio: MiniBoxImageAspectRatio
    @AppStorage private var resolution: MiniBoxImageResolution

    init(context: SettingsContext) {
        self.context = context
        let store = context.defaults === UserDefaults.standard ? MiniBoxImageProviderStore.shared :
            MiniBoxImageProviderStore(defaults: context.defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                      environmentProvider: { [:] })
        _store = State(initialValue: store)
        _model = State(initialValue: store.selectedModel)
        _ratio = State(initialValue: store.selectedAspectRatio)
        _resolution = AppStorage(wrappedValue: .standard1K, "minibox.studio.resolution", store: context.defaults)
    }

    private var ready: [MiniBoxImageProvider] {
        MiniBoxImageProvider.allCases.filter { provider in
            if provider == .antigravity {
                switch context.jobs.connections[.antigravity]?.state {
                case .connected, .unknown: return true
                default: return false
                }
            }
            return (provider == .higgsfield && context.mcpServers.contains(.higgsfield)) || sources[provider]?.isConfigured == true
        }
    }

    var body: some View {
        let connected = ready
        VStack(alignment: .leading, spacing: scale.space(10)) {
            ForEach(MiniBoxImageProvider.allCases) { provider in
                ImageProviderRow(context: context, provider: provider, store: store, source: sources[provider] ?? .none)
            }
            Text("Com o Antigravity conectado, você não precisa do Gemini CLI para criar imagens.")
                .font(scale.font(.callout)).foregroundStyle(SettingsLook.muted)
            Divider().padding(.vertical, scale.space(4))
            Picker("Modelo padrão", selection: $model) {
                ForEach(connected + MiniBoxImageProvider.allCases.filter { !connected.contains($0) }) { provider in
                    Section(provider.displayName) {
                        ForEach(MiniBoxImageModel.models(for: provider)) { item in
                            Text(item.displayName + (connected.contains(provider) ? "" : " · não conectado")).tag(item)
                        }
                    }
                }
            }
            .onChange(of: model) { if store.selectedModel != model { store.selectedModel = model } }
            Text(description).foregroundStyle(SettingsLook.muted)
            HStack(spacing: scale.space(16)) {
                Picker("Proporção", selection: $ratio) {
                    ForEach(MiniBoxImageAspectRatio.allCases) { Text($0.label).tag($0) }
                }
                .onChange(of: ratio) { store.selectedAspectRatio = ratio }
                if model.supportsImageSizeConfig {
                    Picker("Resolução", selection: $resolution) {
                        ForEach(MiniBoxImageResolution.allCases) { Text($0.label).tag($0) }
                    }
                }
            }
            if !model.supportsImageSizeConfig {
                Text("Este modelo define a resolução automaticamente.")
                    .font(scale.font(.caption)).foregroundStyle(SettingsLook.muted)
            }
        }
        .font(scale.font(.body))
        .padding(scale.space(16))
        .onChange(of: context.revision, initial: true) {
            model = store.selectedModel
            for provider in MiniBoxImageProvider.allCases where provider != .antigravity {
                sources[provider] = store.credentialSource(for: provider)
            }
        }
    }

    private var description: String {
        switch model.id {
        case "gemini-2.5-flash-image": "Rápido · Edição e máscara"
        case "gemini-3-pro-image-preview": "4K · Máxima qualidade"
        case "higgsfield/soul/v1.0/text-to-image": "Cinema · Fotorrealismo"
        default: model.summary
        }
    }
}

@MainActor @Observable
final class ImageConnectionCheck {
    enum State: Equatable {
        case idle, testing, success, failure(String)
    }

    var state: State = .idle

    func test(_ provider: MiniBoxImageProvider, engine: MiniBoxImageGenerationEngine) async {
        guard state != .testing else { return }
        state = .testing
        let result = await engine.testConnection(for: provider)
        if result.isConnected {
            state = .success
        } else if result.httpStatus == 401 || result.httpStatus == 403 {
            state = .failure("Credenciais inválidas ou sem permissão.")
        } else {
            state = .failure(result.httpStatus.map { "Falha na conexão (HTTP \($0))." } ?? "Verifique a conexão e tente de novo.")
        }
    }
}

private struct ImageProviderRow: View {
    let context: SettingsContext
    let provider: MiniBoxImageProvider
    let store: MiniBoxImageProviderStore
    let source: MiniBoxImageCredentialSource
    @Environment(\.miniboxScale) private var scale
    @State private var expanded = false
    @State private var key = ""
    @State private var secret = ""
    @State private var check = ImageConnectionCheck()

    private var isPair: Bool { provider == .higgsfield }
    private var testing: Bool { check.state == .testing }
    private var ready: Bool {
        !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (!isPair || !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var browser: Bool { isPair && context.mcpServers.contains(.higgsfield) }
    private var cli: MiniBoxCLI.State? { context.jobs.connections[.antigravity]?.state }
    private var connected: Bool { provider == .antigravity ? cli == .connected : browser || source.isConfigured }

    private var detail: String {
        if provider == .antigravity {
            return switch cli {
            case .missing: "Não instalado · abra Outros CLIs para ver como instalar."
            case .signedOut: "Entre no Antigravity em IA e verifique de novo."
            case .connected: "Usa sua conta do Antigravity · sem chave"
            case .unknown: "Usa sua conta do Antigravity · sem chave. Confirme o acesso."
            case nil: "Verificando se o Antigravity está instalado…"
            }
        }
        if browser { return "Conectado pelo navegador · usa créditos do Higgsfield." }
        if source.isConfigured { return badge }
        return isPair ? "O conector abre o navegador. As imagens usam créditos." : "Não conectado · use uma chave de API."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(6)) {
            HStack(spacing: scale.space(10)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(connected ? SettingsLook.good : SettingsLook.muted).frame(width: 8, height: 8)
                        Text(provider.shortName).font(scale.font(14, weight: .semibold))
                    }
                    Text(detail).font(scale.font(.callout)).foregroundStyle(SettingsLook.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                action
            }
            if isPair {
                DisclosureGroup("Usar chave de API", isExpanded: $expanded) { fields }
                    .font(scale.font(.callout))
            } else if expanded && provider != .antigravity {
                fields
            }
            switch check.state {
            case .idle, .testing: EmptyView()
            case .success: Text("Conexão confirmada.").foregroundStyle(SettingsLook.good)
            case .failure(let reason): Text(reason).foregroundStyle(SettingsLook.warning)
            }
        }
        .padding(scale.space(12))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(SettingsLook.edge))
        .buttonStyle(SettingsButtonStyle(kind: .normal))
        .onChange(of: source) { if check.state == .success { check.state = .idle } }
    }

    @ViewBuilder private var action: some View {
        if isPair {
            let busy = context.mcpBusy == .higgsfield
            Button(busy ? "Conectando…" : browser ? "Verificar" : "Entrar no Higgsfield") {
                Task {
                    check.state = .idle
                    do { try await context.connect(.higgsfield) }
                    catch { check.state = .failure(error.localizedDescription) }
                }
            }
            .buttonStyle(SettingsButtonStyle(kind: browser ? .normal : .go))
            .disabled(context.mcpBusy != nil)
        } else if provider == .antigravity {
            Button(testing ? "Verificando…" : "Verificar") {
                Task {
                    check.state = .testing
                    let status = await MiniBoxCLI.antigravity.probe(interactive: true)
                    context.jobs.connections[.antigravity] = status
                    check.state = status.state == .unknown ? .failure("Não foi possível confirmar o acesso.") : .idle
                }
            }.disabled(testing)
        } else {
            Button(expanded ? "Fechar" : source.isConfigured ? "Gerenciar chave" : "Adicionar chave") {
                expanded.toggle()
                if !expanded { key = ""; secret = "" }
            }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: scale.space(6)) {
            if browser {
                Text("Para usar a chave, remova a conexão do Higgsfield em Ferramentas externas.")
                    .foregroundStyle(SettingsLook.muted)
            }
            field(isPair ? "Key ID" : "Chave de API", $key)
            if isPair { field("Key Secret", $secret) }
            HStack {
                Button("Salvar") { save() }.disabled(!ready)
                if source == .keychain {
                    Button("Limpar") {
                        store.clearCredentials(for: provider)
                        refresh()
                        if store.credentialSource(for: provider) == .keychain { check.state = .failure("Não foi possível remover a chave.") }
                    }
                }
                if source.isConfigured {
                    Button(testing ? "Testando…" : "Testar chave") {
                        Task { await check.test(provider, engine: MiniBoxImageGenerationEngine(store: store)) }
                    }
                    .disabled(!key.isEmpty || !secret.isEmpty)
                }
            }
            if let url = URL(string: provider.docsURL) {
                Link(destination: url) { Label(linkTitle, systemImage: "arrow.up.right") }.foregroundStyle(SettingsLook.good)
            }
        }
        .disabled(testing)
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        SecureField(title, text: text, prompt: Text(title).foregroundStyle(SettingsLook.muted))
            .textFieldStyle(.plain).padding(.horizontal, scale.space(10))
            .frame(minHeight: 30 * scale.text)
            .background(SettingsLook.raised, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            .onSubmit { if ready { save() } }
    }

    private var badge: String {
        switch source {
        case .none: "Sem chave"
        case .keychain: isPair ? "Conectado" : "Conectado via chave \(provider.shortName)"
        case .miniBoxAI: "Conectado via perfil IA"
        case .environment(let name): isPair ? "Conectado via ambiente" : "Conectado via \(name)"
        }
    }

    private var linkTitle: String {
        switch provider {
        case .antigravity: "Abrir Antigravity"
        case .gemini: "Obter chave no Google AI Studio"
        case .higgsfield: "Abrir Higgsfield Console"
        case .openAI: "Obter chave na OpenAI"
        }
    }

    private func save() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        switch provider {
        case .antigravity: return
        case .gemini: store.setGeminiAPIKey(value)
        case .openAI: store.setOpenAIAPIKey(value)
        case .higgsfield: store.setHiggsfieldCredentials(keyID: value, keySecret: password)
        }
        let expected: MiniBoxImageCredentials = isPair ? .higgsfield(keyID: value, keySecret: password) : .apiKey(value)
        refresh()
        if store.credentialSource(for: provider) != .keychain || store.resolveCredentials(for: provider) != expected {
            check.state = .failure("Não foi possível salvar. Informe as credenciais de novo.")
        }
    }

    private func refresh() {
        key = ""
        secret = ""
        context.touch()
        check.state = .idle
    }
}
