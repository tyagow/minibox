import MiniBoxCore
import SwiftUI
import TickerTool

private struct DetailTitle: View {
    let text: String
    @Environment(\.miniboxScale) private var scale
    var body: some View { Text(text).font(scale.font(12, weight: .medium)).foregroundStyle(SettingsLook.muted) }
}

/// The AIs that can do one job, by where the text goes.
struct AIJobPicker: View {
    let context: SettingsContext
    let job: AIJob
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        let choices = context.jobs.choices
        VStack(alignment: .leading, spacing: scale.space(10)) {
            ForEach(AIChoice.Place.allCases, id: \.self) { place in
                let options = choices.filter { $0.place == place }
                if !options.isEmpty {
                    DetailTitle(text: place.rawValue)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 165 * scale.text), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(options) { card($0) }
                    }
                }
            }
            if job == .long { effort }
        }
        .padding(.top, 2)
    }

    private func card(_ choice: AIChoice) -> some View {
        let jobs = context.jobs
        let isSelected = AIJobs.key(jobs.profile(job)) == choice.id
        let obstacle = jobs.obstacle(choice.profile)
        return Button { pick(choice) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.name).font(scale.font(12.5, weight: .semibold)).foregroundStyle(SettingsLook.ink)
                    StateLine(state: obstacle.map { .off($0.prefix(1).uppercased() + $0.dropFirst()) } ?? .init(kind: .good, text: choice.detail))
                }
                Spacer(minLength: 0)
                if isSelected { Image(systemName: "checkmark").font(scale.font(12, weight: .bold)).foregroundStyle(SettingsLook.ink) }
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(isSelected ? SettingsLook.selected : SettingsLook.canvas, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? SettingsLook.ink.opacity(0.4) : SettingsLook.line))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func pick(_ choice: AIChoice) {
        let revert = context.pick(choice.profile, job)
        context.undo.register(job.title) { _ = context.pick(choice.profile, job) } revert: { revert() }
    }

    private var effort: some View {
        let levels: [(MiniBoxAIEffort, String)] = [(.medium, "Normal"), (.high, "Bastante"), (.xhigh, "Máximo")]
        let now = context.jobs.profile(.long).effort
        return VStack(alignment: .leading, spacing: 6) {
            DetailTitle(text: "Quanto pensar antes de responder")
            HStack(spacing: 8) {
                ForEach(levels, id: \.0) { level, title in
                    Button { set(level, from: now) } label: {
                        HStack(spacing: 6) {
                            if level == now { Image(systemName: "checkmark") }
                            Text(title)
                        }
                    }
                    .buttonStyle(SettingsButtonStyle(kind: level == now ? .normal : .quiet))
                }
            }
        }
    }

    private func set(_ level: MiniBoxAIEffort, from old: MiniBoxAIEffort) {
        let jobs = context.jobs
        context.undo.perform("Quanto pensar") { jobs.setEffort(level) } revert: { jobs.setEffort(old) }
    }
}

struct RemoteMacForm: View {
    let context: SettingsContext
    @State var address: String
    @State private var problem: String?
    @State private var isTesting = false
    @FocusState private var isFocused: Bool
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                TextField("Endereço", text: $address, prompt: Text("100.64.0.12:8000").foregroundStyle(SettingsLook.muted.opacity(0.75)))
                    .modifier(FieldLook(isFocused: isFocused)).focused($isFocused).frame(maxWidth: 300 * scale.text).onSubmit(use)
                Button(isTesting ? "Testando…" : "Testar e usar", action: use)
                    .buttonStyle(SettingsButtonStyle(kind: .go)).disabled(isTesting || address.isEmpty)
            }
            Text(problem ?? "Só endereços da sua rede particular. Ele passa a responder conversa, diagramas, áudio e trabalho longo.")
                .font(scale.font(12)).foregroundStyle(problem == nil ? SettingsLook.muted : SettingsLook.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func use() {
        isTesting = true
        problem = nil
        let config = context.jobs.config, old = config.routing
        Task {
            problem = await context.jobs.useRemote(address)
            isTesting = false
            guard problem == nil else { return }
            let new = config.routing
            context.undo.register("Outro Mac com IA") { config.routing = new } revert: { config.routing = old }
            await context.jobs.refresh()
        }
    }
}

struct PairingForm: View {
    let context: SettingsContext
    @State private var name = ""
    @State private var seesEverything = false
    @State private var host = ""
    @State private var asksHost = false
    @State private var isWorking = false
    @FocusState private var isFocused: Bool
    @Environment(\.miniboxScale) private var scale

    private var isReady: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && !isWorking }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Nome do computador", text: $name, prompt: Text("Nome, por exemplo: Mac da sala").foregroundStyle(SettingsLook.muted.opacity(0.75)))
                    .modifier(FieldLook(isFocused: isFocused)).focused($isFocused).frame(maxWidth: 280 * scale.text).onSubmit(create)
                Button("Criar e copiar o passo a passo", action: create).buttonStyle(SettingsButtonStyle(kind: .go)).disabled(!isReady)
            }
            HStack(spacing: 10) {
                Toggle("Também pode ver o Chat e as capturas", isOn: $seesEverything).toggleStyle(SettingsSwitch()).labelsHidden()
                Text("Também pode ver o Chat e as capturas").font(scale.font(12.5))
            }
            if asksHost {
                TextField("Endereço deste Mac", text: $host, prompt: Text("meu-mac.minha-rede.ts.net").foregroundStyle(SettingsLook.muted.opacity(0.75)))
                    .modifier(FieldLook(isFocused: false)).frame(maxWidth: 280 * scale.text).onSubmit(create)
                Text("Não achei o Tailscale ligado neste Mac. Ligue e tente de novo, ou cole aqui o endereço que termina em .ts.net.")
                    .font(scale.font(12)).foregroundStyle(SettingsLook.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func create() {
        guard isReady else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            var found = MiniBoxAgentSkillInstaller.tailscaleHostname(host)
            if found == nil { found = await context.agents.privateNetworkName() }
            guard let found else { return asksHost = true }
            context.pair(name, seesEverything: seesEverything, host: found)
            (name, host, asksHost) = ("", "", false)
        }
    }
}

struct CenterActionsPicker: View {
    let context: SettingsContext
    let choices: [MiniBoxCenterController.Choice]
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190 * scale.text), spacing: 8)], alignment: .leading, spacing: 6) {
            ForEach(choices) { choice in
                HStack(spacing: 10) {
                    Toggle(choice.title, isOn: shown(choice)).toggleStyle(SettingsSwitch()).labelsHidden()
                    Text(choice.title).font(scale.font(12.5)).lineLimit(1)
                }
            }
        }
    }

    private func shown(_ choice: MiniBoxCenterController.Choice) -> Binding<Bool> {
        let center = context.center, id = choice.id
        return Binding(get: { choice.isShown }, set: { next in
            context.undo.perform(choice.title) { center.show(next, actionID: id) } revert: { center.show(!next, actionID: id) }
        })
    }
}

struct ContactList: View {
    let contacts: [TickerMCPActivityEntry]
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(contacts) { contact in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(contact.timestamp.formatted(date: .omitted, time: .shortened)).foregroundStyle(SettingsLook.muted).monospacedDigit()
                    Text(Self.action(contact.toolName)).fontWeight(.semibold).fixedSize()
                    Text(contact.isError ? "Não deu certo: \(contact.summary)" : contact.summary)
                        .foregroundStyle(contact.isError ? SettingsLook.warning : SettingsLook.muted).lineLimit(1)
                }
            }
        }
        .font(scale.font(12.5))
    }

    private static func action(_ tool: String) -> String {
        switch tool {
        case "ticker_ask", "ticker_post_interactive": "Perguntou"
        case "ticker_post": "Avisou"
        case "ticker_update": "Atualizou"
        case "ticker_get_response", "ticker_inbox": "Buscou a resposta"
        case "ticker_reply": "Continuou a conversa"
        default: "Falou com o MiniBox"
        }
    }
}

struct ReleaseNotes: View {
    let updater: MiniBoxUpdater
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(14)) {
            if updater.releaseHistory.isEmpty {
                StateLine(state: updater.isLoadingChangelog ? .busy("Buscando as novidades…") : .off("Não achei as novidades agora. Veja a internet."))
            }
            ForEach(updater.releaseHistory.prefix(6), id: \.tagName) { release in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(release.version.plainTag).font(scale.font(13, weight: .semibold))
                        if release.version == updater.currentVersion { Text("a sua").font(scale.font(11.5)).foregroundStyle(SettingsLook.good) }
                        if let date = release.publishedAt {
                            Text(date.formatted(.dateTime.day().month(.wide).locale(.ptBR))).font(scale.font(11.5)).foregroundStyle(SettingsLook.muted)
                        }
                    }
                    ForEach(Array(Self.lines(release.releaseNotes).enumerated()), id: \.offset) { _, line in
                        Text("•  \(line)").font(scale.font(12.5)).foregroundStyle(SettingsLook.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .task { await updater.loadChangelog(force: false) }
    }

    /// The list items of the notes, without Markdown marks. Headings and links to commits say nothing to the user.
    static func lines(_ notes: String) -> [String] {
        notes.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("- ") || line.hasPrefix("* ") else { return nil }
            let text = line.dropFirst(2).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            return text.hasPrefix("http") || text.isEmpty ? nil : text
        }.prefix(6).map { $0 }
    }
}
