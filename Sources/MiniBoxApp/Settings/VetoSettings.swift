import AppKit
import MiniBoxCore
import PrismTool
import SwiftUI
import TickerTool

/// The entries of IA, Agentes, Radar, Chat and Voz.
extension SettingsContext {
    // MARK: IA

    var aiEntries: [SettingEntry] {
        let who = "Quem responde em cada trabalho"
        let reader = SettingEntry(
            id: "ai-reader", pane: .ai, group: who, title: "Ler o que as IAs mandam",
            words: "modelo ia splash l1 l2 triagem leitor resumo radar ticker local particular", state: readerState,
            controls: [.timing(seconds: jobs.remote.flatMap { seconds($0) }), .caption("Automático")])
        var providers = (jobs.connected + MiniBoxCLI.allCases.filter { !jobs.connected.contains($0) }).map { cli in
            SettingEntry(id: "ai-cli-" + cli.id, pane: .ai, group: jobs.connected.contains(cli) ? "Conectados" : "Disponíveis",
                         title: cli.backend.shortName, words: "cli login entrar provedor modelo conta " + (cli.cloud?.shortName ?? ""),
                         state: .plain(jobs.connected.contains(cli) ? "Conectado via CLI" : "Conectar neste Mac"))
        }
        let tools = SettingEntry(id: "ai-mcp", pane: .ai, group: "Ferramentas externas", title: "Conectar ferramentas",
                                 words: "higgsfield mcp oauth adicionar servidor stdio http", state: .plain("Teste e escolha as ferramentas da IA."))
        providers.insert(tools, at: jobs.connected.isEmpty ? providers.count : jobs.connected.count)
        return providers + [.imageStudio, reader] + AIJob.allCases.map { entry($0, who) } + [backupEntry(who)]
            + computerEntries + MiniBoxAIKeyProvider.allCases.map(accountEntry)
    }

    private var readerState: SettingState {
        if let remote = jobs.remote, jobs.obstacle(remote) == nil {
            return .good("\(AIJobs.name(remote)) · outro Mac seu. Nunca vai para a nuvem.")
        }
        if let tier = jobs.local.activeTier { return .good("\(tier.plainName) · neste Mac. Nunca vai para a nuvem.") }
        return .off("Nenhuma IA sua está ligada. O Radar mostra as mensagens sem resumo.")
    }

    private func seconds(_ profile: MiniBoxAIProfile) -> Double? {
        if case .answered(let time) = jobs.answers[AIJobs.key(profile)] { time } else { nil }
    }

    private func entry(_ job: AIJob, _ group: String) -> SettingEntry {
        let profile = jobs.profile(job), talk = jobs.profile(.talk)
        let obstacle = jobs.obstacle(profile)
        let same = job != .talk && AIJobs.key(profile) == AIJobs.key(talk)
        let key = AIJobs.key(profile)
        let state: SettingState
        if jobs.answers[key] == .testing {
            state = .busy("Perguntando para \(AIJobs.name(profile))…")
        } else if let obstacle {
            let now = jobs.backup.isEnabled ? "Por enquanto responde \(AIJobs.name(jobs.backup.fallbackProfile))." : "Este trabalho está parado."
            state = .problem("\(AIJobs.name(profile)) não responde: \(obstacle). \(now)")
        } else {
            let sentence = "\(AIJobs.name(profile)) · \(AIJobs.place(profile))" + (same ? " · igual à conversa" : "")
            state = jobs.answers[key] == nil ? .plain(sentence) : .good(sentence)
        }
        var controls: [SettingControl] = []
        if obstacle == nil { controls.append(.timing(seconds: seconds(profile))) }
        if obstacle != nil {
            if job != .talk, jobs.obstacle(talk) == nil {
                controls.append(.button("Usar a da conversa", style: .fix) { [self] in pick(talk, job) })
            } else if jobs.needsKey(profile), let cli = jobs.connected.first {
                controls.append(.button("Usar " + cli.backend.shortName, style: .fix) { [self] in pick(.init(backend: cli.backend, model: "auto"), job) })
            } else {
                controls.append(.button("Testar de novo", style: .fix) { [self] in Task { await jobs.test(profile) }; return nil })
            }
        }
        controls.append(.disclose(open: "Trocar", close: "Fechar"))
        return .init(id: "ai-\(job.rawValue)", pane: .ai, group: group, title: job.title,
                     words: words(job), state: state, controls: controls) { [self] in AnyView(AIJobPicker(context: self, job: job)) }
    }

    private func words(_ job: AIJob) -> String {
        let own = switch job {
        case .talk: "l1 resumo rápido prism pergunta busca web"
        case .diagrams: "desenho visual mermaid l2 gráfico"
        case .speech: "áudio brief roteiro voz ouvir"
        case .long: "agente pasta ferramenta l3 effort pensar raciocínio codex claude profundo"
        }
        return "ia modelo provedor rota harness splash qwen trocar llm \(own)"
    }

    func pick(_ profile: MiniBoxAIProfile, _ job: AIJob) -> SettingButton.Revert {
        let config = jobs.config, old = config.routing
        jobs.pick(profile, for: job)
        return { config.routing = old }
    }

    private func backupEntry(_ group: String) -> SettingEntry {
        let backup = jobs.backup, name = AIJobs.name(backup.fallbackProfile)
        let known: [(String, String, MiniBoxAIProfile)] = jobs.connected.map { ($0.backend.rawValue, "Usar " + $0.backend.shortName + " via CLI", MiniBoxAIProfile(backend: $0.backend, model: "auto")) } + [
            ("gemini", "Usar o Gemini", .init(backend: .gemini)), ("anthropic", "Usar o Claude", .init(backend: .anthropic))
        ]
        let current = backup.fallbackProfile.backend.rawValue
        var options = known.map { SettingOption(id: $0.0, title: $0.1) }
        if !known.contains(where: { $0.0 == current }) { options.insert(.init(id: current, title: "Usar \(name)"), at: 0) }
        options.append(.init(id: "none", title: "Parar e avisar"))
        let leaves = !MiniBoxPrivateEndpoint.isPrivate(backup.fallbackProfile) ? "O texto sai do seu Mac. As mensagens do Radar, nunca." : ""
        let state = !backup.isEnabled ? "Nada vai para outra IA. O trabalho para e o Chat avisa." : "\(name) responde no lugar. \(leaves)"
        return .init(id: "ai-backup", pane: .ai, group: group, title: "Quando a escolhida não responder",
                     words: "fallback reserva nuvem offline plano b", state: .plain(state.trimmingCharacters(in: .whitespaces)),
                     controls: [.menu(.init(options: options, selected: backup.isEnabled ? current : "none") { id in
            backup.isEnabled = id != "none"
            if id != current, let profile = known.first(where: { $0.0 == id })?.2 { backup.fallbackProfile = profile }
        })])
    }

    private var computerEntries: [SettingEntry] {
        let group = "Seus computadores", local = jobs.local
        let state: SettingState
        var controls: [SettingControl] = []
        if let next = local.switchingTo {
            state = .busy("Ligando \(next.plainName)…")
        } else if local.installedTiers.isEmpty {
            state = .off("Nenhuma IA instalada neste Mac.")
        } else {
            state = local.activeTier.map { .good("Ligada: \($0.plainName). Só uma cabe na memória por vez.") } ?? .off("Desligada. Escolha uma para ligar.")
            let options = [MiniBoxSplashTier.fast, .deep].filter(local.installedTiers.contains)
                .map { SettingOption(id: $0.rawValue, title: $0 == .fast ? "Rápida" : "Profunda") }
            controls = [.segments(.init(options: options, selected: local.activeTier?.rawValue ?? "") { id in
                guard let tier = MiniBoxSplashTier(rawValue: id) else { return }
                Task { await AppRegistration.switchSplashTier(tier) }
            })]
        }
        let remote = jobs.remote
        let address = remote.flatMap { URL(string: $0.resolvedEndpointURL) }.map { "\($0.host ?? "")\($0.port.map { ":\($0)" } ?? "")" }
        var remoteState = SettingState.off("Nenhum. Uma IA em outro Mac seu responde sem mandar nada para a nuvem.")
        if let remote, let address {
            switch jobs.answers[AIJobs.key(remote)] {
            case .answered(let time): remoteState = .good("\(AIJobs.name(remote)) · \(address) · responde em \(time.shortSeconds)")
            case .present: remoteState = .good("\(AIJobs.name(remote)) · \(address) · ligada")
            case .silent: remoteState = .init(kind: .off, text: "\(address) não responde agora.")
            case .testing: remoteState = .busy("Procurando \(address)…")
            case nil: remoteState = .plain("\(AIJobs.name(remote)) · \(address)")
            }
        }
        return [
            .init(id: "ai-local", pane: .ai, group: group, title: "IA deste Mac",
                  words: "splash qwen local memória tier fast deep rápida profunda offline", state: state, controls: controls),
            .init(id: "ai-remote", pane: .ai, group: group, title: "Outro Mac com IA",
                  words: "endereço endpoint url servidor m5 tailscale remoto flash", state: notes["ai-remote"] ?? remoteState,
                  controls: [.disclose(open: remote == nil ? "Conectar" : "Trocar", close: "Fechar")]) { [self] in
                AnyView(RemoteMacForm(context: self, address: address ?? ""))
            }
        ]
    }

    private func accountEntry(_ account: MiniBoxAIKeyProvider) -> SettingEntry {
        let id = "key-\(account.rawValue)", vault = jobs.vault
        let state: SettingState, controls: [SettingControl]
        switch vault.keySource(for: account) {
        case .saved:
            state = .good("Chave guardada neste Mac")
            controls = [.button("Remover", style: .quiet) {
                let old = vault.savedKey(for: account)
                vault.setSavedKey("", for: account)
                return { vault.setSavedKey(old, for: account) }
            }]
        case .environment:
            state = .good("Chave lida do sistema")
            controls = []
        case .none:
            state = .off("Sem chave. Copie a chave na sua conta e clique em Colar.")
            controls = [pasteButton(account)]
        }
        return .init(id: id, pane: .ai, group: "Avançado", title: account.plainName,
                     words: "chave api key conta nuvem senha provedor token vault claude gpt", state: notes[id] ?? state, controls: controls)
    }

    private func pasteButton(_ account: MiniBoxAIKeyProvider, style: SettingButton.Style = .normal) -> SettingControl {
        .button("Colar chave", symbol: "doc.on.clipboard", style: style,
                help: "Lê a área de transferência só neste clique") { [self] in
            Task { await pasteKey(account) }
            return nil
        }
    }

    // MARK: Agentes

    var agentEntries: [SettingEntry] {
        let here = "Neste Mac"
        let receive = SettingEntry(
            id: "agents-receive", pane: .agents, group: here, title: "Receber mensagens das IAs",
            words: "mcp servidor hub ligar health handshake 2-way porta", state: receiveState,
            controls: [.toggle(ticker.mcpEnabled) { [self] on in changeServer { $0.mcpEnabled = on } }])
        let wake = SettingEntry(
            id: "agents-wake", pane: .agents, group: here, title: "Acordar a IA com a sua resposta",
            words: "hooks ganchos acordar ouvinte listener claude codex resposta radar settings.json hooks.json parada ocupada",
            state: notes["agents-wake"] ?? wakeState,
            controls: [.toggle(agents.wakeHooksOn) { [self] on in
                agents.setWakeHooks(on)
                if let failure = agents.failure { note("agents-wake", .init(kind: .off, text: "Não deu certo. \(failure)")) }
                touch()
            }])
        let fixedNote = SettingEntry(
            id: "agents-note", pane: .agents, group: "O que todas as IAs devem saber", title: "Recado fixo",
            words: "instruções preset regras idioma estilo studio prompt", isWide: true,
            state: .plain("Vai junto com as instruções de cada IA conectada."),
            controls: [.note(ticker.agentInstructions.customNotes) { [ticker] in ticker.agentInstructions.customNotes = $0 }])
        // Appended step by step: one long `+` chain of arrays and closures is too slow for Swift 6.1 to type-check.
        var entries: [SettingEntry] = [receive, wake]
        entries.append(contentsOf: wakeFolderEntries(here))
        entries.append(contentsOf: MiniBoxAgentTarget.agents.map { (agent: MiniBoxAgentTarget) -> SettingEntry in agentEntry(agent, here) })
        entries.append(contentsOf: sessionEntries)
        entries.append(contentsOf: computerAccessEntries)
        entries.append(fixedNote)
        return entries
    }

    /// Names every file the switch writes, on and off, so nothing changes on this Mac unseen.
    private var wakeState: SettingState {
        let files = agents.wakeFiles.joined(separator: ", ")
        let codex = " No Codex, aprove uma vez em /hooks."
        return agents.wakeHooksOn
            ? .good("Ligado. Sua resposta chega na hora, mesmo com a IA parada. Grava em \(files); o resto desses arquivos fica igual.\(codex)")
            : .off("Desligado. Ao ligar, grava em \(files); o resto desses arquivos fica igual.\(codex)")
    }

    /// "Only in some folders": a picker, then one row per chosen folder with its own remove button.
    private func wakeFolderEntries(_ group: String) -> [SettingEntry] {
        let words = "pasta pastas folder projeto hooks ganchos acordar settings.local.json só algumas"
        let file = MiniBoxAgentSkillInstaller.folderSettingsPath
        let count = agents.wakeFolders.count
        let state: SettingState = count == 0
            ? .off("Nenhuma pasta. Cada pasta escolhida acorda só as conversas do Claude Code abertas nela. Grava em <pasta>/\(file) e em ~/.minibox/bin; o resto fica igual. O Codex só tem a opção para todas as pastas.")
            : .plain("\(count == 1 ? "1 pasta" : "\(count) pastas"). Fora delas, nada muda.")
        let picker = SettingEntry(
            id: "agents-wake-folders", pane: .agents, group: group, title: "Acordar só em algumas pastas",
            words: words, state: notes["agents-wake-folders"] ?? state,
            controls: [.button("Escolher pasta…", help: "Liga o gancho só nesta pasta") { [self] in
                guard let folder = pickFolder("Acordar nesta pasta") else { return nil }
                agents.addWakeFolder(folder)
                note("agents-wake-folders", agents.failure.map { .init(kind: .off, text: "Não deu certo. \($0)") }
                     ?? .good("Ligado em \(Self.short(folder))."))
                touch()
                return nil
            }])
        return [picker] + agents.wakeFolders.map { folder in
            let id = "wake-folder-" + folder.path
            let on = agents.wakeFoldersOn.contains(folder.path)
            var controls: [SettingControl] = []
            if !on {
                controls.append(.button("Religar", style: .fix, help: "Grava o gancho de novo nesta pasta") { [self] in
                    agents.addWakeFolder(folder)
                    if let failure = agents.failure { note(id, .init(kind: .off, text: "Não deu certo. \(failure)")) }
                    touch()
                    return nil
                })
            }
            controls.append(.button("Remover", style: .quiet, help: "Tira o gancho desta pasta; o resto do arquivo fica igual") { [self] in
                agents.removeWakeFolder(folder)
                note("agents-wake-folders", agents.failure.map { .init(kind: .off, text: "Não deu certo. \($0)") }
                     ?? .plain("Removido de \(Self.short(folder))."))
                touch()
                return nil
            })
            return SettingEntry(
                id: id, pane: .agents, group: group, title: Self.short(folder), words: words,
                state: notes[id] ?? (on ? .good("Ligado. Grava em \(file) desta pasta.")
                                        : .problem("O gancho saiu de \(file). Religue ou remova.")),
                controls: controls)
        }
    }

    /// One row per local session that can lock itself out (a key or a bound T3 thread). Reset asks twice.
    private var sessionEntries: [SettingEntry] {
        let group = "Sessões das IAs"
        return computers.resettableSessionIDs().map { session in
            let id = "session-" + session
            let symbol = "arrow.counterclockwise"
            if confirmingReset == session {
                return SettingEntry(
                    id: id, pane: .agents, group: group, title: session,
                    words: "sessão chave reset resetar travada 403 bloqueada key",
                    state: .problem("Resetar? Apaga a chave e o vínculo com a conversa do T3. As respostas guardadas ficam."),
                    controls: [
                        .button("Confirmar", symbol: symbol, style: .fix, help: "Resetar a sessão \(session) agora") { [self] in
                            confirmingReset = nil
                            let ok = resetSession(session)
                            note(id, ok ? .good("Resetada. A IA volta a falar com o mesmo nome.") : .init(kind: .off, text: "Não deu certo. O Radar está desligado?"))
                            return nil
                        },
                        .button("Cancelar", style: .quiet, help: "Manter a sessão \(session) como está") { [self] in
                            confirmingReset = nil
                            return nil
                        },
                    ])
            }
            return SettingEntry(
                id: id, pane: .agents, group: group, title: session,
                words: "sessão chave reset resetar travada 403 bloqueada key",
                state: notes[id] ?? .plain("Se esta IA receber erro 403, resete aqui."),
                controls: [.button("", symbol: symbol, style: .quiet, help: "Resetar a sessão \(session)") { [self] in
                    confirmingReset = session
                    return nil
                }])
        }
    }

    private var receiveState: SettingState {
        guard ticker.mcpEnabled else { return .problem("Desligado: nenhuma IA consegue chamar você") }
        if let problem = radar?.mcpServer.status.problem { return .problem(problem) }
        switch agents.roundTrip {
        case .running: return .busy("Mandando uma pergunta e esperando a resposta…")
        case .passed(let date): return .good("Ligado. Pergunta e resposta testadas \(date.formatted(.relative(presentation: .named).locale(.ptBR))).")
        case .failed(let reason): return .problem(reason)
        case .never: break
        }
        return .good("Ligado")
    }

    private func agentEntry(_ target: MiniBoxAgentTarget, _ group: String) -> SettingEntry {
        let state: SettingState
        var controls: [SettingControl] = []
        func connect(_ title: String, _ style: SettingButton.Style) -> SettingControl {
            .button(title, style: style, help: target == .claude ? "Roda: claude " + agents.claudeArguments.joined(separator: " ") : nil) { [self] in
                Task { await agents.connect(target); report(target, "Conectado. Reinicie o \(target.plainName) para ele ver o Veto.") }
                return nil
            }
        }
        switch agents.links[target] ?? .missing {
        case .connected:
            state = .good("Conectado")
            controls = [.button("Desligar", style: .quiet) { [self] in
                Task { await agents.disconnect(target); report(target, nil) }
                return { [self] in Task { await agents.connect(target); report(target, nil) } }
            }]
        case .outdated:
            state = .problem("Conectado com uma versão antiga")
            controls = [connect("Atualizar", .fix)]
        case .available:
            state = .off("Está neste Mac, mas ainda não fala com você")
            controls = [connect("Conectar", .go)]
        case .missing: state = .off("Não encontrado neste Mac")
        case .blocked(let reason): state = .off(reason)
        }
        return .init(id: "agent-\(target.entryID)", pane: .agents, group: group, title: target.plainName,
                     words: "agente conectar skill mcp instalar \(target.name)", state: notes["agent-\(target.entryID)"] ?? state, controls: controls)
    }

    private func report(_ target: MiniBoxAgentTarget, _ success: String?) {
        let id = "agent-\(target.entryID)"
        if let failure = agents.failure { note(id, .init(kind: .off, text: "Não deu certo. \(failure)")) }
        else if let success { note(id, .good(success)) }
        touch()
    }

    private var computerAccessEntries: [SettingEntry] {
        let group = "Outros computadores"
        let list = computers.principals
        let state = list.isEmpty ? "Nenhum. As IAs deste Mac continuam funcionando." : "Cada Mac tem acesso próprio. Revogar corta o acesso na hora."
        let pair = SettingEntry(
            id: "agents-pair", pane: .agents, group: group, title: "Computadores com permissão",
            words: "token senha tailscale remoto principal notebook vps parear conectar outro", state: notes["agents-pair"] ?? .plain(state),
            controls: [.disclose(open: "Conectar outro Mac", close: "Fechar")]) { [self] in AnyView(PairingForm(context: self)) }
        return [pair] + list.map { computer in
            let used = computer.lastUsedAt.map { "Falou \($0.formatted(.relative(presentation: .named).locale(.ptBR)))" } ?? "Ainda não falou"
            let reach = computer.scope == .fullSuite ? "Radar, Chat e capturas" : "só Radar"
            return .init(id: "computer-\(computer.id)", pane: .agents, group: group, title: computer.name,
                         words: "computador token senha remoto desligar", state: .init(kind: computer.lastUsedAt == nil ? .off : .good, text: "\(used) · \(reach)"),
                         controls: [.button("Revogar", style: .quiet, help: "O acesso dele termina agora") { [self] in
                computers.revokePrincipal(id: computer.id)
                note("agents-pair", .plain("\(computer.name) não entra mais."))
                return nil
            }])
        }
    }

    // MARK: Radar

    var radarEntries: [SettingEntry] {
        let calls = "Quando o Radar pode chamar", urgency = urgency, config = ticker
        let sounds = TickerSoundChoice.allCases.filter { $0 != .none } + [.none]
        var entries: [SettingEntry] = [
            .init(id: "radar-quiet", pane: .radar, group: calls, title: "Silêncio", words: "não perturbe dnd mudo silenciar",
                  state: urgency.dndEnabled ? .plain("Nada aparece nem toca. As perguntas esperam no Radar.") : .off("Desligado"),
                  controls: [.toggle(urgency.dndEnabled) { urgency.dndEnabled = $0 }]),
            .init(id: "radar-appear", pane: .radar, group: calls, title: "Aparecer na tela quando uma IA precisar de você",
                  words: "hud automático mostrar acordar wake ticker barra",
                  state: config.autoShowOnIncoming ? .plain("Só para o que precisa de você. O resto espera.")
                      : .off("Desligado. Só o número no ícone muda."),
                  controls: [.toggle(config.autoShowOnIncoming) { config.autoShowOnIncoming = $0 }]),
            .init(id: "radar-sound", pane: .radar, group: calls, title: "Som quando precisar de você", words: "som alerta toque urgência regra barulho",
                  state: .plain("O que só vale saber não toca."),
                  controls: (urgency.needsYouSound == .none ? [] : [.button("", symbol: "play.fill", help: "Ouvir o som") {
                urgency.playSound(urgency.needsYouSound)
                return nil
            }]) + [.menu(.init(options: sounds.map { .init(id: $0.rawValue, title: $0 == .none ? "Nenhum" : $0.displayName) },
                               selected: urgency.needsYouSound.rawValue) { id in
                guard let sound = TickerSoundChoice(rawValue: id) else { return }
                urgency.needsYouSound = sound
                if sound != .none { urgency.playSound(sound) }
            })])
        ]
        if let store {
            entries.append(.init(id: "radar-history", pane: .radar, group: "Conversas", title: "Histórico local",
                                 words: "histórico busca memória prazo armazenamento tamanho",
                                 state: .plain("Escolha quanto tempo e espaço reservar para as conversas antigas."),
                                 controls: [.disclose(open: "Limites", close: "Fechar")]) { AnyView(TickerHistoryLimits(store: store)) })
        }
        entries += filterEntries
        entries += channels.map(channelEntry)
        entries += feedEntries
        return entries
    }

    private var filterEntries: [SettingEntry] {
        let group = "Filtro do Radar"
        let stats = reader.filterStats
        let statsState: SettingState = stats.usedOutOfTen.map { $0 >= 7 ? .good(stats.summarySentence) : .plain(stats.summarySentence) }
            ?? .plain(stats.summarySentence)
        let activeRules = reader.rules
        let learnedCount = activeRules.filter { $0.origin == .learned }.count
        let rulesText: String
        let count = activeRules.count + reader.sourceRuleCount
        if count == 0 {
            rulesText = "Nenhuma regra pessoal ainda. Diga no Radar ou escreva uma regra aqui."
        } else {
            let total = count == 1 ? "1 regra ativa" : "\(count) regras ativas"
            let learned = learnedCount == 0 ? "" : learnedCount == 1 ? " (1 aprendida)" : " (\(learnedCount) aprendidas)"
            rulesText = total + learned + ". Nunca esconde perguntas abertas."
        }
        let quality = SettingEntry(
            id: "radar-filter-stats", pane: .radar, group: group, title: "Qualidade do filtro",
            words: "filtro utilidade metrica qualidade ruido aprendeu meta",
            state: statsState, controls: []
        )
        let rules = SettingEntry(
            id: "radar-filter-rules", pane: .radar, group: group, title: "Regras do filtro",
            words: "regra fonte filtro aprender esconder mostrar ruido voz silencio",
            state: count == 0 ? .off(rulesText) : .good(rulesText),
            controls: [.disclose(open: "Ver regras", close: "Fechar")]
        ) { [self] in AnyView(FilterRulesEditor(context: self)) }
        return [quality, rules]
    }

    private func rule(_ channel: String) -> TickerUrgencyRule? {
        urgency.rules.first { $0.matchKind == .channel && TickerItem.normalizeChannel($0.matchValue.replacingOccurrences(of: "#", with: "")) == channel }
    }

    /// Subjects that are on the Radar now, and the ones that already have an exception.
    private var channels: [String] {
        let exceptions = ticker.mutedChannels.union(urgency.rules.filter { $0.matchKind == .channel }
            .map { TickerItem.normalizeChannel($0.matchValue.replacingOccurrences(of: "#", with: "")) })
        let known = exceptions.sorted() + (store?.distinctChannels ?? []).filter { !exceptions.contains($0) }
        return Array(known.prefix(12))
    }

    private func channelEntry(_ channel: String) -> SettingEntry {
        let always = rule(channel)?.wakeHUD == true, never = ticker.isChannelMuted(channel)
        let selected = never ? "never" : always ? "always" : "normal"
        let sentence = ["never": "Nunca aparece nem toca.", "normal": "A IA leitora decide.",
                        "always": "Sempre aparece na tela, mesmo que a IA leitora ache que não precisa."][selected] ?? ""
        return .init(id: "channel-\(channel)", pane: .radar, group: "Exceções por assunto",
                     title: channel.prefix(1).uppercased() + channel.dropFirst().replacingOccurrences(of: "-", with: " "),
                     words: "canal mudo silenciar regra urgência channel assunto exceção", state: .plain(sentence),
                     controls: [.segments(.init(options: [.init(id: "always", title: "Sempre"), .init(id: "normal", title: "Normal"), .init(id: "never", title: "Nunca")],
                                                selected: selected) { [self] in setChannel(channel, $0) })])
    }

    func setChannel(_ channel: String, _ choice: String) {
        ticker.setChannelMuted(channel, muted: choice == "never")
        while let old = rule(channel) { urgency.deleteRule(id: old.id) }
        if choice == "always" { urgency.addRule(.init(name: channel, matchKind: .channel, matchValue: channel, sound: .glass)) }
    }

    private var feedEntries: [SettingEntry] {
        let group = "Notícias no Radar"
        guard let store else { return [] }
        let feeds: [SettingEntry] = store.feeds.map { feed in
            let state: SettingState = !feed.isEnabled ? .off("Pausado")
                : feed.lastError != nil ? .init(kind: .off, text: "Não consegui ler agora. Tento de novo em \(feed.refreshMinutes) minutos.")
                : .good(feed.lastFetchedAt.map { "Lido \($0.formatted(.relative(presentation: .named).locale(.ptBR))) · \(feed.lastItemCount) itens" } ?? "Ainda não lido")
            return .init(id: "feed-\(feed.id)", pane: .radar, group: group, title: feed.name, words: "rss atom feed site notícia \(feed.urlString)",
                         state: state, controls: [
                .button("Remover", style: .quiet) { store.removeFeed(id: feed.id); return { store.addFeed(feed) } },
                .toggle(feed.isEnabled) { on in if store.feeds.first(where: { $0.id == feed.id })?.isEnabled != on { store.toggleFeed(id: feed.id) } }
            ])
        }
        let servers: [SettingEntry] = teamServers.streams.map { stream in
            let count = teamServers.receivedCountByStream[stream.id] ?? 0
            return .init(id: "team-\(stream.id)", pane: .radar, group: group, title: stream.name, words: "stream sse https convite aws servidor equipe",
                         state: Self.state(teamServers.connectionState(for: stream.id), count),
                         controls: [.button("Desligar", style: .quiet) { [self] in
                teamServers.removeStream(id: stream.id)
                note("radar-team", .plain("\(stream.name) saiu. Para voltar, cole o convite de novo."))
                return nil
            }])
        }
        let followEntry = SettingEntry(
            id: "radar-follow", pane: .radar, group: group, title: "Seguir um site", words: "rss atom feed adicionar url notícia",
            state: .plain("Cole o endereço. O Radar lê a cada 15 minutos."),
            controls: [.field(.init(placeholder: "exemplo.com/feed", value: "", button: "Seguir") { [self] in follow($0) })]
        )
        return feeds + [followEntry] + servers + [teamEntry(group)]
    }

    private func teamEntry(_ group: String) -> SettingEntry {
        var state = SettingState.plain("Copie o convite que a equipe mandou e clique em Colar.")
        var controls: [SettingControl] = [.button("Colar convite", symbol: "doc.on.clipboard", help: "Lê a área de transferência só neste clique") { [self] in
            let text = NSPasteboard.general.string(forType: .string) ?? ""
            Task { await acceptInvite(TickerRemoteStreamInvite.parse(text)) }
            return nil
        }]
        if let invite = teamServers.pendingInvite {
            let host = invite.baseURL.flatMap { URL(string: $0)?.host } ?? "endereço desconhecido"
            state = .problem("Você abriu um convite de \(invite.name ?? "uma equipe"), em \(host). Entrar?")
            controls = [.button("Recusar", style: .quiet) { [self] in teamServers.pendingInvite = nil; return nil },
                        .button("Entrar", style: .fix) { [self] in Task { await acceptInvite(invite) }; return nil }]
        }
        return .init(id: "radar-team", pane: .radar, group: group, title: "Servidor particular da equipe",
                     words: "stream sse https convite aws servidor defense secreto", state: notes["radar-team"] ?? state, controls: controls)
    }

    private static func state(_ connection: TickerStreamConnectionState, _ count: Int) -> SettingState {
        switch connection {
        case .connected: .good("Conectado · \(count) avisos desde que o Veto abriu")
        case .connecting: .busy("Conectando…")
        case .reconnecting: .busy("Sem resposta. Tentando de novo…")
        case .authError: .problem("A senha não vale mais. Desligue e cole um convite novo.")
        case .configError: .problem("O servidor recusou a conexão. Desligue e cole um convite novo.")
        case .disconnected: .off("Desconectado")
        }
    }

    // MARK: Chat

    var chatEntries: [SettingEntry] {
        [defaultFolderEntry, folderEditEntry] + [
            elsewhere("chat-reading", "Modo de leitura: alívio, um por vez ou completo", "leitura alívio completo passo", "Fica na barra de ferramentas do Chat."),
            elsewhere("chat-memory", "Memória, contexto e pastas", "memória contexto skills pasta biblioteca blocos projeto", "Fica ao lado do campo de pergunta.")
        ] + [.replay]
    }

    /// The folder every new chat starts with. Off by default. The folder popover sets it too ("Usar como pasta padrão").
    var defaultFolderEntry: SettingEntry {
        let folders = PrismWorkspaceStore.shared
        let current = folders.defaultFolder
        let state: SettingState = current.map { .good("Toda conversa nova começa em \(PrismWorkspaceStore.shortDisplayPath($0)).") }
            ?? .off("Nenhuma. Cada conversa nova começa sem pasta.")
        var controls: [SettingControl] = [.button(current == nil ? "Escolher pasta…" : "Trocar…", symbol: "folder") {
            let panel = NSOpenPanel()
            panel.title = "Pasta padrão do Chat"
            panel.prompt = "Usar como padrão"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = true
            if let current, let url = PrismWorkspaceStore.validateDirectory(current) { panel.directoryURL = url }
            MiniBoxFilePicker.open(panel) { urls in
                if let url = urls.first { folders.setDefaultFolder(url.path) }
            }
            return nil
        }]
        if current != nil {
            controls.append(.button("Sem pasta padrão", style: .quiet) {
                folders.setDefaultFolder(nil)
                return { folders.setDefaultFolder(current) }
            })
        }
        return .init(id: "chat-default-folder", pane: .chat, group: "Pasta", title: "Pasta padrão do Chat",
                     words: "pasta padrão projeto diretório folder default workspace nova conversa", state: state, controls: controls)
    }

    /// Attaching a folder can also let the AI edit its files (Pi). The choice used to sit in the folder popover.
    var folderEditEntry: SettingEntry {
        let folders = PrismWorkspaceStore.shared
        let on = folders.autoActivatePiOnFolderAttach
        return .init(id: "chat-folder-edit", pane: .chat, group: "Pasta", title: "Ao anexar uma pasta, permitir editar os arquivos",
                     words: "pi full power editar bash arquivos ferramentas pasta anexar",
                     state: .plain(on ? "A IA pode ler e editar os arquivos da pasta (Pi)." : "A IA só lê a pasta. Você libera a edição na própria pasta."),
                     controls: [.toggle(on) { folders.autoActivatePiOnFolderAttach = $0 }])
    }

    // MARK: Voz

    /// One voice reads for the whole suite: the Radar cards, the Chat answers and the Resumo em áudio.
    var voiceEntries: [SettingEntry] {
        let group = "Voz que lê para você", voice = voice
        func choice<T: RawRepresentable>(_ path: ReferenceWritableKeyPath<AudioBriefConfigStore, T>, _ names: [(T, String)]) -> SettingControl
        where T.RawValue: LosslessStringConvertible {
            .segments(.init(options: names.map { .init(id: String($0.0.rawValue), title: $0.1) }, selected: String(voice[keyPath: path].rawValue)) { id in
                if let value = names.first(where: { String($0.0.rawValue) == id })?.0 { voice[keyPath: path] = value }
            })
        }
        let source: String = switch voice.voiceProvider {
        case .edgeNeural: "Natural e grátis, da Microsoft. Precisa de internet. Sem ela, avisa e não lê com outra voz."
        case .openAI: "Natural e paga, pela sua conta OpenAI."
        case .macOSNative: "Robótica. Funciona sem internet e nada sai do seu Mac."
        }
        let language = defaults.string(forKey: MiniBoxVoiceDictationController.languageDefaultsKey) ?? MiniBoxVoiceLanguage.ptBR.rawValue
        return [
            voiceStatusEntry(group),
            .init(id: "voice-source", pane: .voice, group: group, title: "Tipo de voz",
                  words: "áudio audio brief voz neural edge microsoft openai tts prism macos mac robótica robotica sistema say",
                  state: .plain(source),
                  controls: [choice(\.voiceProvider, [(.edgeNeural, "Natural (Edge)"), (.openAI, "OpenAI"), (.macOSNative, "Voz do Mac (robótica)")])]),
            voiceEntry("voice-pt", "Em português", group, Self.portuguese),
            voiceEntry("voice-en", "Em inglês", group, Self.english),
            .init(id: "voice-speed", pane: .voice, group: group, title: "Velocidade", words: "rapidez rate ritmo",
                  state: .plain("Também muda no tocador, durante a leitura."),
                  controls: [choice(\.speedPreset, [(.normal, "Normal"), (.brisk, "Rápida"), (.fast, "Muito rápida")])]),
            .init(id: "voice-length", pane: .voice, group: "Resumo em áudio", title: "Tamanho do resumo falado", words: "duração segundos target seconds",
                  state: .plain("Textos curtos são lidos inteiros."),
                  controls: [choice(\.lengthPreset, [(.quick, "20 s"), (.standard, "30 s"), (.detailed, "45 s")])]),
            .init(id: "voice-language", pane: .voice, group: "Resumo em áudio", title: "Idioma do resumo", words: "língua tradução inglês português",
                  state: .plain(voice.languageMode == .auto ? "O mesmo do texto original." : "Traduz antes de ler."),
                  controls: [choice(\.languageMode, [(.auto, "Igual ao texto"), (.portugueseBR, "Português"), (.englishUS, "Inglês")])]),
            .init(id: "voice-dictation", pane: .voice, group: "Sua voz", title: "Você dita em", words: "ditado microfone idioma falar dictation",
                  state: .plain("Vale para o Chat e para as respostas do Radar."),
                  controls: [.segments(.init(options: [.init(id: "pt-BR", title: "Português"), .init(id: "en-US", title: "Inglês")], selected: language) { [defaults] in
                defaults.set($0, forKey: MiniBoxVoiceDictationController.languageDefaultsKey)
            })])
        ]
    }

    /// Which voice will really read, and why. A problem has its fix beside it.
    var voiceStatus: SettingState {
        let voice = voice
        let names = "\(voice.spokenVoiceName(for: "pt-BR")) em português e \(voice.spokenVoiceName(for: "en-US")) em inglês"
        if let failure = chat?.speechEngine.lastError { return .problem("A última leitura falhou: \(failure)") }
        switch voice.voiceProvider {
        case .edgeNeural:
            if !edgeVoiceInstalled { return .problem("A voz natural precisa do programa edge-tts, que não está neste Mac. Instale com brew install uv. Até lá, nada é lido.") }
            return .good("Lê com \(names), porque é a voz escolhida aqui. Vale para o Radar, o Chat e o resumo em áudio.")
        case .openAI:
            guard jobs.vault.keySource(for: .openAI).isConfigured else {
                return .problem("Falta a chave da OpenAI. Até você colar a chave ou escolher a voz natural, nada é lido.")
            }
            return .good("Lê com \(names), porque é a voz escolhida aqui. Vale para o Radar, o Chat e o resumo em áudio.")
        case .macOSNative:
            return .plain("Lê com a voz do Mac (robótica), porque você a escolheu aqui. Vale para o Radar, o Chat e o resumo em áudio.")
        }
    }

    /// Edge neural runs through `edge-tts` (or `uv`). Tests and previews may say where it is.
    var edgeVoiceInstalled: Bool { edgeVoiceProbe() }

    private func voiceStatusEntry(_ group: String) -> SettingEntry {
        let voice = voice, state = notes["key-openai"].flatMap { voiceStatus.kind == .problem ? $0 : nil } ?? voiceStatus
        var controls: [SettingControl] = []
        if state.kind == .problem {
            // One way out per problem, beside it.
            if voice.voiceProvider == .openAI, !jobs.vault.keySource(for: .openAI).isConfigured {
                controls.append(pasteButton(.openAI, style: .fix))
            } else if chat?.speechEngine.lastError != nil, voice.voiceProvider != .edgeNeural {
                controls.append(.button("Usar a voz natural", style: .fix) {
                    let old = voice.voiceProvider
                    voice.voiceProvider = .edgeNeural
                    return { voice.voiceProvider = old }
                })
            } else if chat?.speechEngine.lastError != nil {
                controls.append(.button("Tentar de novo", symbol: "play.fill", style: .fix) { [self] in
                    chat?.speechEngine.speak(text: Self.portuguese.sample, language: Self.portuguese.code, config: voice)
                    return nil
                })
            } else {
                controls.append(.button("Copiar o comando", symbol: "doc.on.doc", style: .fix, help: "Copia brew install uv para colar no Terminal") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("brew install uv", forType: .string)
                    return nil
                })
            }
        }
        return .init(id: "voice-status", pane: .voice, group: group, title: "Voz que vai falar",
                     words: "voz status qual voz ouvir ler em voz alta radar chat resumo robótica natural thalita andrew erro falhou",
                     state: state, controls: controls)
    }

    private func elsewhere(_ id: String, _ title: String, _ words: String, _ place: String) -> SettingEntry {
        .init(id: id, pane: .chat, group: "No Chat", title: title, words: words, livesElsewhere: true, state: .plain(place),
              controls: [.button("Abrir o Chat") { [self] in openChat(); return nil }])
    }

    private struct SpokenLanguage: Sendable {
        let code: String, sample: String
        let natural: [NeuralVoicePreset]
    }
    private static let portuguese = SpokenLanguage(
        code: "pt-BR", sample: "Olá! Esta é a voz do Veto. Eu leio o Radar e o Chat para você descansar os olhos.", natural: AudioBriefVoiceCatalog.edgePTBR)
    private static let english = SpokenLanguage(
        code: "en-US", sample: "Hi, this is the Veto voice. I read the Radar and the Chat so you can rest your eyes.", natural: AudioBriefVoiceCatalog.edgeENUS)

    private func voicePath(_ code: String) -> ReferenceWritableKeyPath<AudioBriefConfigStore, String> {
        let isPortuguese = code == "pt-BR"
        return switch voice.voiceProvider {
        case .edgeNeural: isPortuguese ? \.edgeVoicePTBR : \.edgeVoiceENUS
        case .openAI: isPortuguese ? \.openAIVoicePTBR : \.openAIVoiceENUS
        case .macOSNative: isPortuguese ? \.macVoicePTBR : \.macVoiceENUS
        }
    }

    private func voiceEntry(_ id: String, _ title: String, _ group: String, _ language: SpokenLanguage) -> SettingEntry {
        let voice = voice, path = voicePath(language.code), selected = voice[keyPath: path]
        let presets: [(id: String, name: String)] = switch voice.voiceProvider {
        case .edgeNeural: language.natural.map { ($0.id, Self.firstName($0.name)) }
        case .openAI: AudioBriefVoiceCatalog.openAIVoices.map { ($0.id, $0.name) }
        case .macOSNative: [("", "A melhor do Mac (robótica)")] + macVoices(language.code)
        }
        let engine = chat?.speechEngine
        let isSpeaking = engine.map { $0.state == .speaking || $0.state == .synthesizing } ?? false
        let character = Self.character[selected] ?? "Clique em Ouvir exemplo para conhecer."
        return .init(id: id, pane: .voice, group: group, title: title,
                     words: "voz thalita antonio francisca andrew ava brian emma ouvir exemplo testar marin nova",
                     state: .plain("\(voice.spokenVoiceName(for: language.code)) · \(character)"), controls: [
            .button(isSpeaking ? "Parar" : "Ouvir exemplo", symbol: isSpeaking ? "stop.fill" : "play.fill",
                    help: "Lê uma frase curta com esta voz") {
                isSpeaking ? engine?.stop() : engine?.speak(text: language.sample, language: language.code, config: voice)
                return nil
            },
            .menu(.init(options: presets.map { .init(id: $0.id, title: $0.name) }, selected: selected) { voice[keyPath: path] = $0 })
        ])
    }

    static func firstName(_ name: String) -> String { String(name.prefix { $0 != " " }) }

    private static let character = [
        "pt-BR-ThalitaMultilingualNeural": "Quente e natural", "pt-BR-AntonioNeural": "Clara e direta", "pt-BR-FranciscaNeural": "Clássica",
        "en-US-AndrewMultilingualNeural": "Natural e nítida", "en-US-AvaMultilingualNeural": "Quente e clara",
        "en-US-BrianMultilingualNeural": "De narrador", "en-US-EmmaMultilingualNeural": "Clara e animada",
        "en-US-AriaNeural": "De noticiário", "en-US-GuyNeural": "De noticiário", "": "O Mac escolhe a voz instalada."
    ]
}

extension Double {
    var shortSeconds: String { formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "pt_BR"))) + " s" }
}

extension Locale {
    static let ptBR = Locale(identifier: "pt_BR")
}
