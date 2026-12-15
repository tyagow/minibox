import AppKit
import MiniBoxCatalog
import MiniBoxCore
import Observation
import PrismTool
import ServiceManagement
import SnapShotTool
import TickerTool

/// Everything the settings read and change. Tests and previews give their own stores.
@MainActor @Observable
final class SettingsContext {
    let registry: MiniAppRegistry
    let center: MiniBoxCenterController
    let defaults: UserDefaults
    let jobs: AIJobs
    var mcpServers: [MiniBoxMCPClient.Server]
    var mcpTools: [MiniBoxMCPClient.Server: [MiniBoxMCPClient.Tool]] = [:]
    var mcpBusy: MiniBoxMCPClient.Server?
    let agents: AgentConnections
    let permissions: SystemPermissions
    let radar: TickerMiniApp?
    let chat: PrismMiniApp?
    let computers: TickerPrincipalStore
    let teamServers: TickerRemoteStreamManager
    let urgency: TickerUrgencyStore
    let reader: TickerReader
    let captures: SnapShotStorage
    let scale: MiniBoxDisplayScale
    let updater: MiniBoxUpdater
    /// The app-wide transparency (Ajustes › Estilo e tema). Tests give their own.
    let appearance: MiniBoxAppearance
    let loginItem: LoginItem
    /// False when another program took the keys.
    let shortcutWorks: @MainActor (String) -> Bool
    let undo = SettingsUndo()
    /// Shows the Chat. The window that hosts the settings sets it.
    @ObservationIgnored var openChat: @MainActor () -> Void = {}
    /// True when the natural voice (Edge) can run on this Mac. Tests and previews give their own answer.
    @ObservationIgnored var edgeVoiceProbe: @MainActor () -> Bool = { NeuralVoiceSynthesizer.discoverEdgeTTS() != nil }
    /// Values in `UserDefaults` are not observable. Each change counts one more, and the screen reads this number.
    private(set) var revision = 0
    /// Key checks and other short work, by entry.
    private(set) var notes: [String: SettingState] = [:]
    /// The session whose reset waits for its second click, in Agentes → Sessões das IAs.
    var confirmingReset: String?
    /// Tests replace the reset so no test reaches the shared principal store.
    @ObservationIgnored var resetSessionOverride: (@MainActor (String) -> Bool)?
    /// Tests answer the folder panel instead of a person.
    @ObservationIgnored var pickFolderOverride: (@MainActor (String) -> URL?)?

    /// Resets a local session through the Radar's own handler, the only caller the server trusts.
    func resetSession(_ session: String) -> Bool {
        if let resetSessionOverride { return resetSessionOverride(session) }
        return radar?.mcpHandler.handle(.radarResetKey(sessionID: session)).statusCode == 200
    }
    @ObservationIgnored private var noteExpiry: [String: Task<Void, Never>] = [:]

    var ticker: TickerConfigStore { agents.config }
    var voice: AudioBriefConfigStore { chat?.audioConfig ?? .shared }
    var store: TickerStore? { radar?.store }

    init(registry: MiniAppRegistry, center: MiniBoxCenterController, defaults: UserDefaults = .standard,
         jobs: AIJobs? = nil, agents: AgentConnections? = nil, permissions: SystemPermissions? = nil,
         computers: TickerPrincipalStore? = nil, teamServers: TickerRemoteStreamManager? = nil,
         urgency: TickerUrgencyStore? = nil, reader: TickerReader? = nil, captures: SnapShotStorage? = nil,
         scale: MiniBoxDisplayScale? = nil, updater: MiniBoxUpdater? = nil, appearance: MiniBoxAppearance? = nil,
         loginItem: LoginItem = .system, shortcutWorks: (@MainActor (String) -> Bool)? = nil) {
        self.registry = registry
        self.center = center
        self.defaults = defaults
        mcpServers = MiniBoxMCPClient.Server.saved(defaults)
        radar = registry.app(withID: "ticker") as? TickerMiniApp
        chat = registry.app(withID: "prism") as? PrismMiniApp
        self.jobs = jobs ?? AIJobs()
        self.agents = agents ?? AgentConnections(config: radar?.config ?? .shared)
        self.permissions = permissions ?? SystemPermissions()
        self.computers = computers ?? .shared
        self.teamServers = teamServers ?? .shared
        self.urgency = urgency ?? .shared
        self.reader = reader ?? radar?.hudController.reader ?? .shared
        self.captures = captures ?? .shared
        self.scale = scale ?? .shared
        self.updater = updater ?? .shared
        self.appearance = appearance ?? .shared
        self.loginItem = loginItem
        self.shortcutWorks = shortcutWorks ?? { registry.isHotkeyRegistered(for: $0) }
        loadCustomAI()
        undo.onChange = { [weak self] in self?.revision += 1 }
    }

    func touch() { revision += 1 }

    /// A short sentence in the row of an entry, such as the result of a key check.
    func note(_ id: String, _ state: SettingState?, for time: Duration? = .seconds(8)) {
        noteExpiry[id]?.cancel()
        notes[id] = state
        guard state != nil, let time else { return }
        noteExpiry[id] = Task { [weak self] in
            try? await Task.sleep(for: time)
            if !Task.isCancelled { self?.notes[id] = nil }
        }
    }

    func copy(_ text: String, _ id: String, _ message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        note(id, .good(message))
    }

    func flag(_ key: String, default value: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? value }
    func setFlag(_ key: String, _ value: Bool) { defaults.set(value, forKey: key) }

    func refresh() async {
        agents.refresh()
        permissions.refresh()
        await jobs.refresh()
        touch()
    }

    /// Asking macOS for its voices is slow, so each language is asked once.
    @ObservationIgnored private var installedVoices: [String: [(id: String, name: String)]] = [:]
    func macVoices(_ code: String) -> [(id: String, name: String)] {
        if let known = installedVoices[code] { return known }
        let voices = SpeechEngine.availableVoices(matchingLanguagePrefix: code).map { (id: $0.id, name: $0.name) }
        installedVoices[code] = voices
        return voices
    }

    // MARK: Actions with more than one step

    /// Checks the key with the account before it is kept. The key is never shown and never written to a log.
    func pasteKey(_ account: MiniBoxAIKeyProvider) async {
        let id = "key-\(account.rawValue)"
        let key = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard key.count >= 16, !key.contains(where: \.isWhitespace) else {
            return note(id, .init(kind: .off, text: "Isso não parece uma chave. Copie a chave na sua conta e clique de novo."))
        }
        note(id, .busy("Conferindo a chave com \(account.plainName)…"), for: nil)
        let accepted = await KeyCheck.run(account, key: key)
        switch accepted {
        case .refused: note(id, .init(kind: .off, text: "\(account.plainName) não aceitou essa chave."))
        case .accepted, .unknown:
            let vault = jobs.vault, old = vault.savedKey(for: account)
            undo.perform("Chave de \(account.plainName)") { vault.setSavedKey(key, for: account) } revert: { vault.setSavedKey(old, for: account) }
            note(id, accepted == .accepted ? .good("Chave aceita e guardada neste Mac")
                : .plain("Chave guardada. Sem internet para conferir agora."))
        }
    }

    func setPort(_ text: String) -> String? {
        guard let port = Int(text.trimmingCharacters(in: .whitespaces)), (1024...65535).contains(port) else {
            return "Use um número de 1024 a 65535."
        }
        let old = ticker.mcpPort
        guard port != old else { return nil }
        let set: @MainActor (Int) -> Void = { [weak self] value in
            self?.ticker.mcpPort = value
            self?.radar?.restartServer()
            self?.agents.refresh()
        }
        undo.perform("Porta") { set(port) } revert: { set(old) }
        return nil
    }

    /// Changes who can enter, then starts the server again so the change is real now.
    func changeServer(_ change: (TickerConfigStore) -> Void) {
        change(ticker)
        radar?.restartServer()
    }

    func follow(_ text: String) -> String? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty, !address.contains("://") { address = "https://" + address }
        guard let store, let url = URL(string: address), ["http", "https"].contains(url.scheme ?? ""),
              let host = url.host, host.contains(".") else { return "Cole o endereço do site, como exemplo.com/feed." }
        let feed = TickerFeedSubscription(name: host.replacingOccurrences(of: "www.", with: ""), urlString: address, channel: "notícias")
        undo.perform("Seguir \(feed.name)") { store.addFeed(feed) } revert: { store.removeFeed(id: feed.id) }
        if let poller = radar?.feedPoller { Task { await poller.refreshFeed(feed) } }
        return nil
    }

    func acceptInvite(_ invite: TickerRemoteStreamInvite?) async {
        let id = "radar-team"
        guard let invite, let address = invite.baseURL else {
            return note(id, .init(kind: .off, text: "Isso não é um convite completo. Copie o convite inteiro que a equipe mandou."))
        }
        note(id, .busy("Entrando em \(invite.name ?? URL(string: address)?.host ?? "servidor da equipe")…"), for: nil)
        do {
            var password = invite.token ?? ""
            if password.isEmpty, let secret = invite.awsSecretID {
                password = try await TickerRemoteStreamInvite.fetchTokenFromAWSSecretsManager(
                    secretID: secret, region: invite.awsRegion ?? "us-east-1", subscriberName: invite.subscriberName ?? NSUserName())
            }
            guard !password.isEmpty else {
                return note(id, .init(kind: .off, text: "O convite veio sem a senha. Peça outro para a equipe."))
            }
            let stream = try teamServers.addStream(
                name: invite.name ?? "", baseURL: address, subscriberToken: password,
                subscribeAllChannels: invite.channels?.isEmpty ?? true, subscribedChannels: invite.channels ?? [],
                minPriority: invite.minPriority ?? .normal, allowInsecureLocalhost: invite.allowInsecureLocalhost)
            teamServers.pendingInvite = nil
            note(id, .good("\(stream.name) entrou no Radar"))
        } catch {
            note(id, .init(kind: .off, text: "Não entrou: \(error.localizedDescription)"))
        }
    }

    // MARK: Reset

    /// Keys, captures, conversations, agents and texts the user wrote stay as they are.
    func resetAll() {
        let before = snapshot()
        undo.perform("Voltar tudo ao padrão") { [self] in
            jobs.config.resetDefaults()
            jobs.backup.isEnabled = true
            jobs.backup.fallbackProfile = .init(backend: .gemini)
            urgency.dndEnabled = false
            urgency.needsYouSound = .glass
            urgency.resetDefaults()
            ticker.autoShowOnIncoming = true
            ticker.mutedChannels = []
            voice.resetDefaults()
            for key in Self.plainKeys { defaults.removeObject(forKey: key) }
            scale.replace(with: .init())
            appearance.preset = .glass
            updater.autoCheckEnabled = true
            updater.autoInstallEnabled = false
            for app in registry.apps { registry.setEnabled(true, for: app.id) }
            for id in shortcutIDs { registry.resetHotkey(for: id) }
            for choice in center.choices(from: MiniBoxCatalog.centerActions(in: registry)) { center.show(true, actionID: choice.id) }
            center.isDotVisible = true
            applyDock()
        } revert: { before() }
    }

    static let plainKeys = [AppPreferences.showInDockKey, SnapShotPreferences.showsCursorKey, SnapShotPreferences.playSoundKey,
                            MiniBoxVoiceDictationController.languageDefaultsKey]

    var shortcutIDs: [String] {
        registry.systemShortcuts.map(\.id) + registry.apps.flatMap { app in [app.id] + app.additionalShortcuts.map(\.id) }
    }

    private func snapshot() -> @MainActor () -> Void {
        let routing = jobs.config.routing, backupOn = jobs.backup.isEnabled, backup = jobs.backup.fallbackProfile
        let quiet = urgency.dndEnabled, sound = urgency.needsYouSound, rules = urgency.rules
        let shows = ticker.autoShowOnIncoming, muted = ticker.mutedChannels
        let voice = VoiceSettings(voice)
        let plain = Self.plainKeys.map { ($0, defaults.object(forKey: $0)) }
        let display = scale.preference, checks = updater.autoCheckEnabled, installs = updater.autoInstallEnabled
        let style = appearance.level
        let off = registry.disabledIDs, custom = registry.customHotkeys, cleared = registry.clearedHotkeyIDs
        let dot = center.isDotVisible
        let hidden = center.choices(from: MiniBoxCatalog.centerActions(in: registry)).filter { !$0.isShown }
        return { [self] in
            jobs.config.routing = routing
            jobs.backup.isEnabled = backupOn
            jobs.backup.fallbackProfile = backup
            urgency.dndEnabled = quiet
            urgency.needsYouSound = sound
            urgency.rules = rules
            ticker.autoShowOnIncoming = shows
            ticker.mutedChannels = muted
            voice.apply(to: self.voice)
            for (key, value) in plain { defaults.set(value, forKey: key) }
            scale.replace(with: display)
            appearance.level = style
            updater.autoCheckEnabled = checks
            updater.autoInstallEnabled = installs
            for id in off { registry.setEnabled(false, for: id) }
            for (id, hotkey) in custom { registry.setHotkey(hotkey, for: id) }
            for id in cleared { registry.setHotkey(nil, for: id) }
            for choice in hidden { center.show(false, actionID: choice.id) }
            center.isDotVisible = dot
            applyDock()
        }
    }

    func applyDock() {
        NSApp?.setActivationPolicy(flag(AppPreferences.showInDockKey, default: false) ? .regular : .accessory)
    }

    private struct VoiceSettings {
        let provider: AudioBriefVoiceProvider, language: AudioBriefLanguageMode
        let names: [(ReferenceWritableKeyPath<AudioBriefConfigStore, String>, String)]
        let rate: Float, seconds: Int

        @MainActor init(_ store: AudioBriefConfigStore) {
            provider = store.voiceProvider
            language = store.languageMode
            let paths: [ReferenceWritableKeyPath<AudioBriefConfigStore, String>] = [
                \.edgeVoicePTBR, \.edgeVoiceENUS, \.openAIVoicePTBR, \.openAIVoiceENUS, \.macVoicePTBR, \.macVoiceENUS
            ]
            names = paths.map { ($0, store[keyPath: $0]) }
            rate = store.rate
            seconds = store.targetSeconds
        }

        @MainActor func apply(to store: AudioBriefConfigStore) {
            store.voiceProvider = provider
            store.languageMode = language
            for (path, value) in names { store[keyPath: path] = value }
            store.rate = rate
            store.targetSeconds = seconds
        }
    }
}

enum KeyCheck {
    enum Result { case accepted, refused, unknown }

    /// Lists the models of the account. It costs nothing and needs a valid key.
    static func run(_ account: MiniBoxAIKeyProvider, key: String) async -> Result {
        guard let request = request(account, key: key) else { return .unknown }
        guard let (_, response) = try? await URLSession(configuration: .ephemeral).data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .unknown }
        return switch status {
        case 200..<300: .accepted
        case 400, 401, 403: .refused
        default: .unknown
        }
    }

    /// The key goes in a header, so it never enters an address that a log could keep.
    static func request(_ account: MiniBoxAIKeyProvider, key: String) -> URLRequest? {
        let (address, header, value) = switch account {
        case .openAI: ("https://api.openai.com/v1/models", "Authorization", "Bearer \(key)")
        case .anthropic: ("https://api.anthropic.com/v1/models", "x-api-key", key)
        case .gemini: ("https://generativelanguage.googleapis.com/v1beta/models", "x-goog-api-key", key)
        case .grok: ("https://api.x.ai/v1/models", "Authorization", "Bearer \(key)")
        case .openRouter: ("https://openrouter.ai/api/v1/key", "Authorization", "Bearer \(key)")
        }
        guard let url = URL(string: address) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue(value, forHTTPHeaderField: header)
        if account == .anthropic { request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        return request
    }
}

extension MiniBoxAIKeyProvider {
    var plainName: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        case .gemini: "Google Gemini"
        case .grok: "xAI Grok"
        case .openRouter: "OpenRouter"
        }
    }
}
