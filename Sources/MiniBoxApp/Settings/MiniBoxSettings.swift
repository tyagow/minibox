import AppKit
import MiniBoxCatalog
import MiniBoxCore
import PrismTool
import ServiceManagement
import SnapShotTool
import SwiftUI
import TickerTool

/// The entries of SnapShot, Atalhos, Permissões, Tela/início/versão and Avançado.
extension SettingsContext {
    var entries: [SettingEntry] {
        _ = revision
        return aiEntries + agentEntries + radarEntries + chatEntries + voiceEntries + styleEntries + captureEntries + shortcutEntries
            + permissionEntries + displayEntries + advancedEntries
    }

    private func flagEntry(_ id: String, _ pane: SettingsPane, _ group: String, _ title: String, words: String, key: String,
                           default value: Bool, on: String? = nil, off: String = "Desligado",
                           then after: @escaping @MainActor () -> Void = {}) -> SettingEntry {
        let isOn = flag(key, default: value)
        return .init(id: id, pane: pane, group: group, title: title, words: words, state: isOn ? on.map { .plain($0) } ?? .good("Ligado") : .off(off),
                     controls: [.toggle(isOn) { [self] in setFlag(key, $0); after() }])
    }

    // MARK: Estilo e tema

    /// One entry; `StyleSettingsView` draws it with a picture of each step (SettingsHome).
    var styleEntries: [SettingEntry] {
        let step = appearance.preset
        let state: SettingState = appearance.systemReducesTransparency
            ? .plain("O Mac está com Reduzir transparência ligado, então todas as janelas ficam Sólido.")
            : .plain("\(appearance.isFineTuned ? "Ajuste fino perto de \(step.title)" : step.title) em todas as janelas. \(step.detail)")
        return [
            .init(id: SettingEntry.styleID, pane: .style, group: "Transparência", title: "Estilo das janelas",
                  words: "estilo tema aparência transparência transparente opaco fosco vidro sólido janela fundo contraste", isWide: true,
                  state: state,
                  controls: [.segments(.init(options: MiniBoxTransparency.allCases.map { .init(id: $0.rawValue, title: $0.title) },
                                             selected: step.rawValue) { [self] in
                      if let chosen = MiniBoxTransparency(rawValue: $0) { setStyle(chosen.level) }
                  })])
        ]
    }

    /// Every change of style can be undone with ⌘Z, like any other setting.
    func setStyle(_ level: Double) {
        let before = appearance.level
        guard abs(before - level) > 0.0001 else { return }
        undo.perform("Trocar o estilo") { [self] in appearance.level = level; touch() } revert: { [self] in appearance.level = before; touch() }
    }

    // MARK: SnapShot

    var captureEntries: [SettingEntry] {
        let group = "Capturas", captures = captures, count = captures.items.count
        let folder = SettingEntry(
            id: "capture-folder", pane: .snapshot, group: group, title: "Onde salvar", words: "pasta arquivo captura screenshot folder snapshot print",
            state: .plain("\(Self.short(captures.folderURL)) · \(count == 0 ? "nenhuma captura" : count == 1 ? "1 captura" : "\(count) capturas")"),
            controls: [.button("Abrir", style: .quiet) { captures.openFolderInFinder(); return nil },
                       .button("Trocar…") { [self] in
                           let old = captures.folderURL
                           guard let folder = pickFolder("Salvar capturas aqui") else { return nil }
                           captures.setFolder(folder)
                           return { captures.setFolder(old) }
                       }])
        return [
            folder,
            flagEntry("capture-pointer", .snapshot, group, "Mostrar o ponteiro do mouse na captura", words: "cursor mouse snapshot",
                      key: SnapShotPreferences.showsCursorKey, default: false),
            flagEntry("capture-sound", .snapshot, group, "Som ao copiar", words: "som captura barulho snapshot",
                      key: SnapShotPreferences.playSoundKey, default: true)
        ]
    }

    /// A long path shows its end, the part that says where the folder is.
    static func short(_ folder: URL) -> String {
        let path = (folder.path as NSString).abbreviatingWithTildeInPath
        return path.count <= 48 ? path : "…/" + folder.pathComponents.suffix(2).joined(separator: "/")
    }

    func pickFolder(_ prompt: String) -> URL? {
        if let pickFolderOverride { return pickFolderOverride(prompt) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.showHere()
        return panel.runModal() == .OK ? panel.url : nil
    }

    // MARK: Atalhos

    struct Shortcut: Identifiable {
        let id: String, title: String
        let standard: HotkeyDescriptor?, current: HotkeyDescriptor?
        let isOn: Bool
    }

    /// The real list of the registry. Only the names are written for people here.
    var shortcuts: [Shortcut] {
        let names = [MiniAppRegistry.openHubActionID: "Abrir ou esconder o Veto", MiniBoxCommandSearch.openPaletteActionID: "Buscar em tudo",
                     MiniBoxCenterController.openActionID: "Central: todas as ações", "ticker": "Mostrar o Radar", "prism": "Chat vazio",
                     "snapshot": "Capturar a tela", SnapShotMiniApp.pasteLastActionID: "Colar a última captura",
                     SnapShotMiniApp.galleryActionID: "Ver as capturas"]
        func make(_ id: String, _ title: String, _ standard: HotkeyDescriptor?, _ isOn: Bool) -> Shortcut {
            .init(id: id, title: names[id] ?? title, standard: standard, current: registry.hotkey(forActionID: id, defaultHotkey: standard), isOn: isOn)
        }
        return registry.systemShortcuts.map { make($0.id, $0.title, $0.defaultHotkey, true) } + registry.apps.flatMap { app in
            let isOn = registry.isEnabled(app.id)
            return [make(app.id, app.name, app.defaultHotkey, isOn)] + app.additionalShortcuts.map { make($0.id, $0.title, $0.defaultHotkey, isOn) }
        }
    }

    var shortcutEntries: [SettingEntry] {
        let rare: Set<String> = [PrismMiniApp.audioToggleActionID, PrismMiniApp.sendToTickerActionID, PrismMiniApp.clipboardActionID,
                                 SnapShotMiniApp.galleryActionID]
        let all = shortcuts
        return all.filter { !rare.contains($0.id) }.map { shortcutEntry($0, "Funcionam em qualquer programa") } + centerEntries
            + all.filter { rare.contains($0.id) }.map { shortcutEntry($0, "Menos usados") }
    }

    private func shortcutEntry(_ shortcut: Shortcut, _ group: String) -> SettingEntry {
        var state = SettingState.off("Sem atalho")
        var controls: [SettingControl] = [.shortcut(id: shortcut.id)]
        if let keys = shortcut.current {
            if !shortcut.isOn {
                state = .off("A ferramenta está desligada em Avançado")
            } else if !shortcutWorks(shortcut.id) {
                state = .problem("Outro programa já usa \(keys.displayString)")
                if let free = freeKeys(near: keys, for: shortcut.id) {
                    controls.insert(.button("Usar \(free.displayString)", style: .fix) { [self] in setShortcut(shortcut.id, free) }, at: 0)
                }
            } else {
                state = .good(shortcut.current == shortcut.standard ? "Ligado" : "Ligado · escolhido por você")
            }
        }
        return .init(id: "shortcut-\(shortcut.id)", pane: .shortcuts, group: group, title: shortcut.title,
                     words: "atalho tecla teclado hotkey shortcut \(shortcut.current?.displayString ?? "")", state: state, controls: controls)
    }

    func freeKeys(near keys: HotkeyDescriptor, for id: String) -> HotkeyDescriptor? {
        let modifiers: [NSEvent.ModifierFlags] = [[.control, .option], [.option, .shift], [.control, .option, .shift], [.control, .option, .command]]
        return modifiers.lazy.map { HotkeyDescriptor(keyCode: UInt16(keys.keyCode), modifierFlags: $0) }
            .first { $0 != keys && self.registry.conflictingActionTitle(for: $0, excluding: id) == nil }
    }

    /// Nil takes the shortcut away.
    func setShortcut(_ id: String, _ keys: HotkeyDescriptor?) -> SettingButton.Revert {
        let custom = registry.customHotkeys[id], wasCleared = registry.clearedHotkeyIDs.contains(id)
        registry.setHotkey(keys, for: id)
        return { [registry] in
            if let custom { registry.setHotkey(custom, for: id) }
            else if wasCleared { registry.setHotkey(nil, for: id) }
            else { registry.resetHotkey(for: id) }
        }
    }

    private var centerEntries: [SettingEntry] {
        let group = "Central", center = center
        let choices = center.choices(from: MiniBoxCatalog.centerActions(in: registry))
        let shown = choices.filter(\.isShown).count
        return [
            .init(id: "center-dot", pane: .shortcuts, group: group, title: "Ponto na beira da tela", words: "central bolinha dot flutuante esconder mostrar hud",
                  state: center.isDotVisible ? .good("Ligado. Passe o mouse nele para ver as ações.") : .off("Escondido. O atalho da Central continua funcionando."),
                  controls: [.toggle(center.isDotVisible) { center.isDotVisible = $0 }]),
            .init(id: "center-actions", pane: .shortcuts, group: group, title: "Ações que aparecem na Central", words: "central ponto escolher esconder ação",
                  state: .plain(shown == choices.count ? "Todas as \(shown)" : "\(shown) de \(choices.count)"),
                  controls: [.disclose(open: "Escolher", close: "Fechar")]) { [self] in AnyView(CenterActionsPicker(context: self, choices: choices)) }
        ]
    }

    // MARK: Permissões

    var permissionEntries: [SettingEntry] {
        SystemPermission.allCases.map { permission in
            let state: SettingState, controls: [SettingControl]
            if permissions.granted.contains(permission) {
                state = .good("Permitido \(permission.use)")
                controls = []
            } else if permissions.waiting == permission {
                state = .problem("Ajustes do Mac aberto. Ligue o Veto na lista e volte aqui.")
                controls = [.button("Esperando…", isEnabled: false) { nil }]
            } else if permission == .screen, permissions.needsReopen {
                state = .problem("Se você já ligou, falta só reabrir o Veto.")
                controls = [.button("Reabrir o Veto", style: .fix) { [permissions] in permissions.reopenApp(); return nil }]
            } else {
                state = .problem("Falta permitir, \(permission.use)")
                controls = [.button("Permitir", style: .fix) { [permissions] in Task { await permissions.request(permission) }; return nil }]
            }
            return .init(id: "permission-\(permission.rawValue)", pane: .permissions, group: "O que o macOS deixa o Veto fazer",
                         title: permission.title, words: "permissão privacidade acesso liberar gravação tela microfone tcc", state: state, controls: controls)
        }
    }

    // MARK: Tela, início e versão

    var displayEntries: [SettingEntry] {
        let scale = scale, percent = Int((scale.preference.readingScale * 100).rounded())
        func step(_ symbol: String, _ change: Double, _ help: String) -> SettingControl {
            .button("", symbol: symbol, help: help) {
                let old = scale.preference.readingScale
                scale.set(readingScale: (old + change).rounded(toPlaces: 2))
                return { scale.set(readingScale: old) }
            }
        }
        let sizes = [100, 115, 125, 144]
        let densities: [(MiniBoxVisualDensity, String)] = [(.compact, "Justo"), (.balanced, "Normal"), (.spacious, "Amplo"), (.xl, "Extra")]
        let atLogin = loginItem.isOn()
        return [
            .init(id: "screen-text", pane: .display, group: "Tela", title: "Tamanho do texto", words: "fonte letra zoom escala scale acessibilidade aumentar",
                  state: .plain("\(percent)% em todas as janelas do Veto. ⌘+ e ⌘− também funcionam."),
                  controls: [step("textformat.size.smaller", -0.05, "Texto menor"),
                             .segments(.init(options: sizes.map { .init(id: "\($0)", title: "\($0)%") }, selected: "\(percent)") {
                                 if let size = Double($0) { scale.set(readingScale: size / 100) }
                             }),
                             step("textformat.size.larger", 0.05, "Texto maior")]),
            .init(id: "screen-space", pane: .display, group: "Tela", title: "Espaço entre as coisas", words: "densidade compacto equilibrado amplo espaçamento xl density",
                  state: .plain("Muda a distância, não o tamanho das letras."),
                  controls: [.segments(.init(options: densities.map { .init(id: $0.0.rawValue, title: $0.1) }, selected: scale.preference.density.rawValue) {
                      scale.set(density: MiniBoxVisualDensity(rawValue: $0))
                  })]),
            .init(id: "start-login", pane: .display, group: "Início", title: "Abrir junto com o Mac", words: "login iniciar ligar launch startup",
                  state: notes["start-login"] ?? (atLogin ? .plain("Abre em silêncio, só o ícone na barra de menus.") : .off("Desligado")),
                  controls: [.toggle(atLogin) { [self] on in
                      do { try loginItem.set(on) } catch { note("start-login", .init(kind: .off, text: "O macOS não deixou mudar. Veja Itens de Início nos Ajustes do Mac.")) }
                  }]),
            flagEntry("start-dock", .display, "Início", "Mostrar no Dock", words: "ícone aplicativo dock", key: AppPreferences.showInDockKey, default: false,
                      off: "Desligado. O Veto fica só na barra de menus.") { [self] in applyDock() },
            versionEntry,
            .init(id: "version-auto", pane: .display, group: "Versão", title: "Atualizar sozinho", words: "atualização automática update instalar",
                  state: updater.autoInstallEnabled ? .plain("Baixa, confere e reabre quando você não estiver usando.")
                      : .off("Desligado. Um aviso aparece aqui quando sair versão nova."),
                  controls: [.toggle(updater.autoInstallEnabled && updater.autoCheckEnabled) { [updater] in
                      updater.autoInstallEnabled = $0
                      if !updater.autoCheckEnabled { updater.autoCheckEnabled = true }
                  }])
        ]
    }

    private var versionEntry: SettingEntry {
        let updater = updater
        let check = SettingControl.button("Conferir agora") { Task { await updater.checkForUpdates(userInitiated: true) }; return nil }
        let cancel = SettingControl.button("Cancelar", style: .quiet) { updater.cancelUpdate(); return nil }
        var state = SettingState.plain(updater.lastCheckedAt.map {
            "Conferido \($0.formatted(.relative(presentation: .named).locale(.ptBR)))."
        } ?? "Ainda não conferi se há versão nova.")
        var controls = [check]
        switch updater.state {
        case .idle: break
        case .checking: (state, controls) = (.busy("Conferindo…"), [])
        case .upToDate(_, let date): state = .good("É a mais nova. Conferido \(date.formatted(.relative(presentation: .named).locale(.ptBR))).")
        case .available(let release):
            state = .problem("A versão \(release.version.plainTag) está pronta para instalar")
            controls = [.button("Pular esta", style: .quiet) { updater.skipAvailableVersion(); return nil },
                        .button("Atualizar e reabrir", style: .fix) { updater.downloadAndInstallUpdate(); return nil }]
        case .downloading(let release, let progress, _, _):
            (state, controls) = (.busy("Baixando \(release.version.plainTag): \(Int(progress * 100))%"), [cancel])
        case .verifying: (state, controls) = (.busy("Conferindo se o arquivo é o certo…"), [])
        case .installing: (state, controls) = (.busy("Instalando…"), [])
        case .readyToRelaunch: (state, controls) = (.busy("Pronto. O Veto vai reabrir."), [])
        case .error: state = .init(kind: .off, text: "Não deu para conferir agora. Veja a internet e tente de novo.")
        }
        return .init(id: "version", pane: .display, group: "Versão", title: "Veto \(updater.currentVersion.plainTag)",
                     words: "atualização versão update novidades changelog release", state: state,
                     controls: [.disclose(open: "O que mudou", close: "Fechar")] + controls) { AnyView(ReleaseNotes(updater: updater)) }
    }

    // MARK: Avançado

    var advancedEntries: [SettingEntry] {
        let group = "Conexão das IAs", config = ticker
        let lock: [SettingControl] = !config.requireAuthToken ? [] : [
            .button("Copiar senha") { [self] in copy(config.authToken, "server-password", "Senha copiada"); return nil },
            .button("Trocar senha", style: .quiet, help: "As IAs com a senha antiga param de entrar") { [self] in
                let old = config.authToken
                config.regenerateToken()
                note("server-password", .plain("Senha trocada. Copie e coloque nas IAs."))
                return { config.authToken = old }
            }
        ]
        let contacts = config.recentMCPActivity
        let tools = registry.apps.map { app in
            SettingEntry(id: "tool-\(app.id)", pane: .advanced, group: "Ferramentas", title: app.name, words: "desligar ferramenta app ativar esconder mini \(app.id)",
                         state: registry.isEnabled(app.id) ? .good("Ligado") : .off("Desligado. Some da janela e os atalhos param."),
                         controls: [.toggle(registry.isEnabled(app.id)) { [registry] in registry.setEnabled($0, for: app.id) }])
        }
        let server: [SettingEntry] = [
            .init(id: "server-port", pane: .advanced, group: group, title: "Porta", words: "mcp servidor 4789 endereço port",
                  state: .plain("Se mudar, atualize as IAs em Agentes."),
                  controls: [.field(.init(placeholder: "4789", value: String(config.mcpPort), button: "Usar", width: 70) { [self] in setPort($0) })]),
            .init(id: "server-network", pane: .advanced, group: group, title: "Aceitar outros aparelhos da rede sem Tailscale",
                  words: "lan rede externo 0.0.0.0 bind mcp",
                  state: config.allowExternalBind ? .plain("Ligado, sempre com senha. Qualquer aparelho da rede pode tentar entrar.") : .off("Desligado. Mais seguro."),
                  controls: [.toggle(config.allowExternalBind) { [self] on in changeServer { $0.allowExternalBind = on } }]),
            .init(id: "server-password", pane: .advanced, group: group, title: "Exigir senha também das IAs deste Mac", words: "token bearer autenticação mcp auth",
                  state: notes["server-password"] ?? (config.requireAuthToken ? .plain("Ligado") : .off("Desligado")),
                  controls: lock + [.toggle(config.requireAuthToken) { [self] on in changeServer { $0.requireAuthToken = on } }]),
            .init(id: "server-other", pane: .advanced, group: group, title: "Conectar um programa que não está na lista", words: "json config curl mcp copiar cliente",
                  state: notes["server-other"] ?? .plain("Copia a configuração pronta para colar no outro programa."),
                  controls: [.button("Copiar", symbol: "doc.on.doc") { [self] in copy(config.mcpClientConfigJSON(), "server-other", "Configuração copiada"); return nil }]),
            .init(id: "server-project", pane: .advanced, group: group, title: "Ensinar o Radar a um projeto só", words: "skill pasta projeto workspace ticker",
                  state: notes["server-project"] ?? .plain("Grava as instruções dentro da pasta do projeto."),
                  controls: [.button("Escolher pasta…") { [self] in
                      guard let folder = pickFolder("Ensinar este projeto") else { return nil }
                      let failure = agents.teach(project: folder)
                      note("server-project", failure.map { .init(kind: .off, text: $0) } ?? .good("\(folder.lastPathComponent) já sabe chamar você"))
                      return nil
                  }]),
            .init(id: "server-contacts", pane: .advanced, group: group, title: "Últimos contatos", words: "registro log atividade chamadas mcp histórico",
                  state: contacts.first.map { .plain("O último foi \($0.timestamp.formatted(.relative(presentation: .named).locale(.ptBR)))") }
                      ?? .off("Nenhum desde que o Veto abriu."),
                  controls: contacts.isEmpty ? [] : [.disclose(open: "Ver", close: "Fechar")]) { AnyView(ContactList(contacts: contacts)) }
        ]
        let customAI: [SettingEntry] = [
            .init(id: "ai-server", pane: .advanced, group: "IA fora da lista", title: "Endereço de outro servidor", words: "openai compatible http endpoint custom ollama lm studio",
                  state: .plain("Depois de salvar, ele aparece em IA, no botão Trocar."),
                  controls: [.field(.init(placeholder: "https://", value: defaults.string(forKey: Self.customServerKey) ?? "", button: "Salvar", width: 230) { [self] in
                      saveCustom($0, Self.customServerKey) { text in
                          URL(string: text).map { ["http", "https"].contains($0.scheme ?? "") && $0.host != nil } == true ? nil : "Comece com https:// ou http://."
                      }
                  })]),
            .init(id: "ai-command", pane: .advanced, group: "IA fora da lista", title: "Comando próprio", words: "cli harness shell terminal custom",
                  state: .plain("O Veto manda o pedido e lê a resposta do programa."),
                  controls: [.field(.init(placeholder: "meu-programa --responder", value: defaults.string(forKey: Self.customCommandKey) ?? "", button: "Salvar", width: 230) { [self] in
                      saveCustom($0, Self.customCommandKey) { _ in nil }
                  })])
        ]
        let tail: [SettingEntry] = [
            .init(id: "tool-links", pane: .advanced, group: "Ferramentas", title: "Comandos para outros programas",
                  words: "link automação raycast terminal alfred deep link atalhos siri", state: notes["tool-links"] ?? .plain("Abra o Radar, o Chat ou uma captura pelo Terminal ou pelo app Atalhos."),
                  controls: [.button("Copiar", symbol: "doc.on.doc") { [self] in copy(links, "tool-links", "Comandos copiados"); return nil }]),
            .init(id: "reset", pane: .advanced, group: "Ferramentas", title: "Voltar tudo ao padrão", words: "reset restaurar original limpar",
                  state: .plain("Não apaga chaves, capturas, conversas nem conexões. Dá para desfazer."),
                  controls: [.button("Voltar ao padrão") { [self] in resetAll(); return nil }])
        ]
        return server + customAI + tools + tail
    }

    private var links: String {
        registry.apps.flatMap { app in [(app.id, app.name)] + app.additionalShortcuts.map { ($0.id, $0.title) } }
            .map { "open minibox://run/\($0.0)  # \($0.1)" }.joined(separator: "\n")
    }

    static let customServerKey = "minibox.ai.customServer"
    static let customCommandKey = "minibox.ai.customCommand"

    private func saveCustom(_ text: String, _ key: String, check: (String) -> String?) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, let problem = check(text) { return problem }
        let old = defaults.string(forKey: key)
        let set: @MainActor (String?) -> Void = { [self] value in
            defaults.set(value, forKey: key)
            loadCustomAI()
        }
        undo.perform(key == Self.customServerKey ? "Outro servidor" : "Comando próprio") { set(text.isEmpty ? nil : text) } revert: { set(old) }
        return nil
    }

    func loadCustomAI() {
        var extras: [MiniBoxAIProfile] = []
        if let server = defaults.string(forKey: Self.customServerKey) { extras.append(.init(backend: .openAICompatible, endpointURL: server)) }
        if let command = defaults.string(forKey: Self.customCommandKey) { extras.append(.init(backend: .customCLI, customCommand: command)) }
        jobs.extras = extras
    }

    // MARK: The sentence of each pane

    func summary(_ pane: SettingsPane, _ entries: [SettingEntry]) -> SettingState {
        let problems = entries.filter { $0.pane == pane && $0.isProblem }.count
        switch pane {
        case .ai: return problems == 0 ? .plain("Tudo pronto") : .problem(problems == 1 ? "1 trabalho com problema" : "\(problems) trabalhos com problema")
        case .agents:
            if !ticker.mcpEnabled { return .problem("Desligado") }
            let old = agents.links.values.filter { $0 == .outdated }.count, on = agents.links.values.filter { $0 == .connected }.count
            if old > 0 { return .problem(old == 1 ? "1 precisa atualizar" : "\(old) precisam atualizar") }
            if problems > 0 { return .problem("Precisa de você") }
            return .plain(on == 0 ? "Nenhum conectado" : on == 1 ? "1 conectado" : "\(on) conectados")
        case .radar:
            if problems > 0 { return .problem("O servidor da equipe espera você") }
            return .plain(urgency.dndEnabled ? "Em silêncio" : ticker.autoShowOnIncoming ? "Chama só quando precisa" : "Só o número no ícone")
        case .chat: return .plain("Leitura e memória")
        case .style: return .plain(appearance.systemReducesTransparency ? "Sólido (pelo Mac)" : appearance.preset.title)
        case .voice:
            if problems > 0 { return .problem(voice.voiceProvider == .openAI ? "Falta a chave da voz" : "A voz não lê agora") }
            let speed = ["normal", "rápida", "muito rápida"][[.normal, .brisk, .fast].firstIndex(of: voice.speedPreset) ?? 0]
            let name = voice.voiceProvider == .macOSNative ? "do Mac (robótica)" : voice.voiceProvider == .openAI ? "OpenAI"
                : AudioBriefVoiceCatalog.edgePTBR.first { $0.id == voice.edgeVoicePTBR }.map { Self.firstName($0.name) } ?? "natural"
            return .plain("Voz \(name), \(speed)")
        case .snapshot: return .plain("Salva em \(captures.folderURL.lastPathComponent)")
        case .shortcuts:
            if problems > 0 { return .problem("\(problems) em conflito") }
            return .plain("\(shortcuts.filter { $0.current != nil && $0.isOn }.count) ligados")
        case .permissions: return problems == 0 ? .plain("Todas permitidas") : .problem("\(problems == 1 ? "Falta" : "Faltam") \(problems) de \(SystemPermission.allCases.count)")
        case .display:
            if problems > 0 { return .problem("Há uma versão nova") }
            return .plain("Texto \(Int((scale.preference.readingScale * 100).rounded()))% · versão \(updater.currentVersion.plainTag)")
        case .advanced: return .plain(ticker.allowExternalBind ? "Aberto para a rede" : "Só este Mac")
        }
    }
}

/// Asks macOS to open MiniBox at login.
struct LoginItem {
    var isOn: @MainActor () -> Bool
    var set: @MainActor (Bool) throws -> Void

    static let system = LoginItem { SMAppService.mainApp.status == .enabled } set: {
        try $0 ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
    }
}

extension SemanticVersion {
    /// "v5.1.1" reads "5.1.1".
    var plainTag: String { displayTag.hasPrefix("v") ? String(displayTag.dropFirst()) : displayTag }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10, Double(places))
        return (self * factor).rounded() / factor
    }
}
