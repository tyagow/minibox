import MiniBoxCore
import SwiftUI

struct ImageStudioSettingsView: View {
    let context: SettingsContext
    @Environment(\.miniboxScale) private var scale
    @State private var store: MiniBoxImageProviderStore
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

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(12)) {
            Picker("Modelo padrão", selection: $model) {
                ForEach(MiniBoxImageProvider.allCases) { provider in
                    Section(provider.displayName) {
                        ForEach(MiniBoxImageModel.models(for: provider)) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                }
            }
            .onChange(of: model) { if store.selectedModel != model { store.selectedModel = model } }
            .onChange(of: context.revision) { model = store.selectedModel }
            Text(description).foregroundStyle(SettingsLook.muted)
            HStack(spacing: scale.space(16)) {
                Picker("Proporção", selection: $ratio) {
                    ForEach(MiniBoxImageAspectRatio.allCases) { Text($0.label).tag($0) }
                }
                .onChange(of: ratio) { store.selectedAspectRatio = ratio }
                Picker("Resolução", selection: $resolution) {
                    ForEach(MiniBoxImageResolution.allCases) { Text($0.label).tag($0) }
                }
            }
            if !model.supportsImageSizeConfig {
                Text("Este modelo define a resolução automaticamente.")
                    .font(scale.font(.caption)).foregroundStyle(SettingsLook.muted)
            }
            DisclosureGroup("Avançado · Chaves para geração de imagens") {
                ForEach(MiniBoxImageProvider.allCases.filter { $0 != .antigravity }) { provider in
                    Rectangle().fill(SettingsLook.line).frame(height: 1)
                    ImageProviderRow(provider: provider, store: store, revision: context.revision)
                }
            }
        }
        .font(scale.font(.body))
        .padding(scale.space(16))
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
    let provider: MiniBoxImageProvider
    let store: MiniBoxImageProviderStore
    let revision: Int
    @Environment(\.miniboxScale) private var scale
    @State private var source = MiniBoxImageCredentialSource.none
    @State private var key = ""
    @State private var secret = ""
    @State private var check = ImageConnectionCheck()

    private var isPair: Bool { provider == .higgsfield }
    private var testing: Bool { check.state == .testing }
    private var ready: Bool {
        !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (!isPair || !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(8)) {
            HStack {
                Text(provider.displayName).font(scale.font(14, weight: .semibold))
                Spacer()
                Text(badge).font(scale.font(.caption))
                    .foregroundStyle(source.isConfigured ? SettingsLook.good : SettingsLook.muted)
            }
            HStack {
                field(isPair ? "Key ID" : "Chave de API", $key)
                if isPair { field("Key Secret", $secret) }
                Button("Salvar") { save() }.disabled(!ready)
                if source == .keychain {
                    Button("Limpar") {
                        store.clearCredentials(for: provider)
                        refresh()
                        if source == .keychain { check.state = .failure("Não foi possível remover a chave.") }
                    }
                    .help("Remover as credenciais do Estúdio neste Mac")
                }
            }
            .disabled(testing)
            HStack {
                if let url = URL(string: provider.docsURL) {
                    Link(destination: url) {
                        Label(linkTitle, systemImage: "arrow.up.right")
                    }
                }
                Spacer()
                Button(testing ? "Testando…" : "Testar \(provider.shortName)") {
                    Task { await check.test(provider, engine: MiniBoxImageGenerationEngine(store: store)) }
                }
                .disabled(testing || !source.isConfigured || !key.isEmpty || !secret.isEmpty)
            }
            switch check.state {
            case .idle, .testing: EmptyView()
            case .success:
                Text("Conexão confirmada.").foregroundStyle(MiniBoxTheme.actionToken(for: .positive).foregroundColor)
            case .failure(let reason):
                Text(reason).foregroundStyle(SettingsLook.warning)
            }
        }
        .buttonStyle(ImageStudioActionStyle())
        .onChange(of: revision, initial: true) {
            let current = store.credentialSource(for: provider)
            if source != current { source = current; check = ImageConnectionCheck() }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        SecureField(title, text: text, prompt: Text(title).foregroundStyle(SettingsLook.muted))
            .textFieldStyle(.plain).padding(.horizontal, scale.space(10))
            .frame(minHeight: 30 * scale.text)
            .background(SettingsLook.raised, in: RoundedRectangle(cornerRadius: 7))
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
        if source != .keychain || store.resolveCredentials(for: provider) != expected {
            check.state = .failure("Não foi possível salvar. Informe as credenciais de novo.")
        }
    }

    private func refresh() {
        key = ""
        secret = ""
        source = store.credentialSource(for: provider)
        check.state = .idle
    }
}

private struct ImageStudioActionStyle: ButtonStyle {
    @Environment(\.miniboxScale) private var scale
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(scale.font(12.5, weight: .semibold))
            .foregroundStyle(enabled ? MiniBoxTheme.actionToken(for: .positive).foregroundColor : SettingsLook.muted)
            .padding(.horizontal, scale.space(6))
            .frame(minHeight: 28 * scale.text)
            .background(configuration.isPressed ? SettingsLook.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
    }
}
