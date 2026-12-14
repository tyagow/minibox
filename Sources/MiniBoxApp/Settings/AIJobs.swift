import Foundation
import MiniBoxCore
import Observation
import PrismTool

/// The work an AI does in MiniBox, and who does it.
enum AIJob: String, CaseIterable {
    case talk, diagrams, speech, long

    var title: String {
        switch self {
        case .talk: "Conversa e busca na web"
        case .diagrams: "Escrever diagramas"
        case .speech: "Preparar o texto para ouvir"
        case .long: "Trabalho longo, com pastas e ferramentas"
        }
    }

    var route: WritableKeyPath<PrismRoutingTable, MiniBoxAIProfile> {
        switch self {
        case .talk: \.summary
        case .diagrams: \.visual
        case .speech: \.audioBrief
        case .long: \.agent
        }
    }
}

/// One AI the user can pick for a job.
struct AIChoice: Identifiable, Equatable {
    enum Place: String, CaseIterable {
        case own = "Nos seus computadores"
        case cloud = "Na nuvem: o texto sai do seu Mac"
        case program = "Programas deste Mac"
    }
    let name: String
    let detail: String
    let place: Place
    let profile: MiniBoxAIProfile

    var id: String { AIJobs.key(profile) }
}

@MainActor @Observable
final class AIJobs {
    /// `present`: the server is there, but nobody asked it a question yet, so no time is known.
    enum Answer: Equatable { case testing, present, answered(Double), silent }
    /// Sends one short question and returns when the answer is complete.
    typealias Ask = @Sendable (MiniBoxAIProfile) async throws -> Void
    /// The name of the model at an address, or nil when nobody answers.
    typealias Probe = @Sendable (String) async -> String?

    let config: PrismConfigStore
    let backup: MiniBoxAIFallbackStore
    let vault: MiniBoxAIKeyVault
    let local: MiniBoxSplashTierState
    private(set) var answers: [String: Answer] = [:]
    /// Programs found on this Mac.
    var connections: [MiniBoxCLI: MiniBoxCLI.Status] = [:]
    var connected: [MiniBoxCLI] { MiniBoxCLI.allCases.filter { connections[$0]?.state == .connected } }
    private let ask: Ask
    private let probe: Probe
    private let environment: [String: String]
    private let isInstalled: (@Sendable (String) -> Bool)?

    init(config: PrismConfigStore = .shared, backup: MiniBoxAIFallbackStore = .shared, vault: MiniBoxAIKeyVault = .shared,
         local: MiniBoxSplashTierState = .shared, environment: [String: String] = ProcessInfo.processInfo.environment,
         isInstalled: (@Sendable (String) -> Bool)? = nil, ask: @escaping Ask = AIJobs.ask,
         probe: @escaping Probe = { await MiniBoxAIRunner.shared.probeModel(endpointURL: $0, bypassCache: true) }) {
        self.config = config
        self.backup = backup
        self.vault = vault
        self.local = local
        self.environment = environment
        self.isInstalled = isInstalled
        self.ask = ask
        self.probe = probe
    }

    nonisolated static func key(_ profile: MiniBoxAIProfile) -> String {
        "\(profile.backend.rawValue)|\(profile.resolvedEndpointURL)|\(profile.model)|\(profile.customCommand)"
    }

    // MARK: Names

    nonisolated static func name(_ profile: MiniBoxAIProfile) -> String {
        switch profile.backend {
        case .codexCLI: "Codex"
        case .claudeCLI: "Claude Code"
        case .antigravityCLI: "Antigravity"
        case .piCLI: "Pi"
        case .customCLI: "Comando próprio"
        case .openRouter: "OpenRouter"
        case .splashLocal: MiniBoxSplashTier.from(profile: profile)?.plainName ?? "IA deste Mac"
        default: profile.model == "auto" ? (MiniBoxPrivateEndpoint.isRemote(profile) ? "Outro Mac com IA" : profile.backend.shortName)
            : modelName(profile.model)
        }
    }

    /// "gemini-2.5-flash" reads "Gemini 2.5 Flash", and "claude-sonnet-4-6" reads "Claude Sonnet 4.6".
    nonisolated static func modelName(_ model: String) -> String {
        let name = MiniBoxAIProfile.shortName(model).replacing(/(\d)-(\d)(?!\d)/) { "\($0.output.1).\($0.output.2)" }
        return name.split(whereSeparator: { $0 == "-" || $0 == " " })
            .map { $0.lowercased() == "gpt" ? "GPT" : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    nonisolated static func place(_ profile: MiniBoxAIProfile) -> String {
        if MiniBoxPrivateEndpoint.isRemote(profile) { return "outro Mac seu" }
        if profile.backend.isLocal || MiniBoxPrivateEndpoint.isPrivate(profile) { return "neste Mac" }
        return profile.backend.usesHTTP ? "na nuvem" : "neste Mac"
    }

    // MARK: Choices

    /// The private server on another Mac, when there is one.
    var remote: MiniBoxAIProfile? {
        AIJob.allCases.map { config.routing[keyPath: $0.route] }.first(where: MiniBoxPrivateEndpoint.isRemote) ?? rememberedRemote
    }
    private var rememberedRemote: MiniBoxAIProfile?

    var choices: [AIChoice] {
        var list: [AIChoice] = []
        func add(_ profile: MiniBoxAIProfile, _ place: AIChoice.Place) {
            let choice = AIChoice(name: Self.name(profile), detail: Self.place(profile), place: place, profile: profile)
            if !list.contains(where: { $0.id == choice.id }) { list.append(choice) }
        }
        if let remote { add(remote, .own) }
        add(.init(backend: .splashLocal), .own)
        for cli in connected { add(saved(cli.backend), .program) }
        for backend in [MiniBoxAIBackend.anthropic, .openAI, .gemini, .grok, .openRouter]
            where !connected.contains(where: { $0.cloud == backend }) { add(saved(backend), .cloud) }
        // An AI that a job uses now is always in the list, also when it came from an older version.
        for job in AIJob.allCases {
            let profile = config.routing[keyPath: job.route]
            let place: AIChoice.Place = profile.backend.isLocal || MiniBoxPrivateEndpoint.isPrivate(profile) ? .own
                : profile.backend.usesHTTP ? .cloud : .program
            add(profile, place)
        }
        for extra in extras { add(extra, extra.backend.usesHTTP ? .cloud : .program) }
        return list
    }

    /// Servers and commands typed in "Avançado".
    var extras: [MiniBoxAIProfile] = []

    /// Keeps the model the user already chose for this AI.
    private func saved(_ backend: MiniBoxAIBackend) -> MiniBoxAIProfile {
        AIJob.allCases.map { config.routing[keyPath: $0.route] }.first { $0.backend == backend }
            ?? (backup.fallbackProfile.backend == backend ? backup.fallbackProfile : .init(backend: backend))
    }

    /// Why this AI cannot answer now. Nil when nothing is known to be wrong.
    func obstacle(_ profile: MiniBoxAIProfile) -> String? {
        if let cli = MiniBoxCLI.allCases.first(where: { $0.backend == profile.backend }),
           let status = connections[cli], status.state == .missing || status.state == .signedOut { return "conecte a conta em IA" }
        if profile.backend.requiresAPIKey, !connected.contains(where: { $0.cloud == profile.backend }), let account = profile.backend.vaultProvider, profile.apiKey.isEmpty,
           !vault.keySource(for: account, customEnvVar: profile.apiKeyEnvVar, environment: environment).isConfigured {
            return "a conta ainda não está conectada"
        }
        return answers[Self.key(profile)] == .silent ? "não respondeu ao teste" : nil
    }

    func needsKey(_ profile: MiniBoxAIProfile) -> Bool { obstacle(profile) == "a conta ainda não está conectada" }

    // MARK: Changes

    func profile(_ job: AIJob) -> MiniBoxAIProfile { config.routing[keyPath: job.route] }

    /// Jobs that were equal to the conversation follow it. Only long work thinks for a long time.
    func pick(_ profile: MiniBoxAIProfile, for job: AIJob) {
        var table = config.routing
        func adapted(_ target: AIJob) -> MiniBoxAIProfile {
            var next = profile
            let old = table[keyPath: target.route]
            next.effort = target == .long ? ([.medium, .high, .xhigh].contains(old.effort) ? old.effort : .medium) : .low
            next.timeoutSeconds = target == .long ? max(180, old.timeoutSeconds) : 90
            return next
        }
        if let remote { rememberedRemote = remote }
        let talk = Self.key(table.summary)
        let followers: [AIJob] = job == .talk ? [.diagrams, .speech].filter { Self.key(table[keyPath: $0.route]) == talk } : []
        for target in [job] + followers { table[keyPath: target.route] = adapted(target) }
        config.routing = table
    }

    func setEffort(_ effort: MiniBoxAIEffort) { config.routing.agent.effort = effort }

    // MARK: Tests

    /// Looks at what is installed and whether the private servers answer. It asks nothing to a paid AI.
    func refresh() async {
        let finds = isInstalled
        await withTaskGroup(of: (MiniBoxCLI, MiniBoxCLI.Status).self) { group in
            for cli in MiniBoxCLI.allCases {
                group.addTask {
                    if let finds { return (cli, .init(finds(cli.rawValue) ? .connected : .missing)) }
                    return (cli, await cli.probe())
                }
            }
            for await (cli, status) in group {
                connections[cli] = status
            }
        }
        await local.refresh()
        if let remote, answers[Self.key(remote)] != .testing {
            let key = Self.key(remote)
            if await probe(remote.resolvedEndpointURL) == nil {
                answers[key] = .silent
            } else if answers[key] == nil || answers[key] == .silent {
                answers[key] = .present
            }
        }
    }

    var isTesting: Bool { answers.values.contains(.testing) }

    func testAll() async {
        var seen: Set<String> = []
        let profiles = AIJob.allCases.map(profile).filter { (obstacle($0) == nil || answers[Self.key($0)] == .silent) && seen.insert(Self.key($0)).inserted }
        await withTaskGroup(of: Void.self) { group in
            for profile in profiles { group.addTask { await self.test(profile) } }
        }
    }

    @discardableResult
    func test(_ profile: MiniBoxAIProfile) async -> Bool {
        let key = Self.key(profile)
        answers[key] = .testing
        let start = ContinuousClock.now
        do {
            try await ask(profile)
            answers[key] = .answered(Self.seconds(since: start))
            return true
        } catch {
            answers[key] = .silent
            return false
        }
    }

    /// Tests the address before any job uses it.
    func useRemote(_ address: String) async -> String? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        if URL(string: text)?.path.isEmpty ?? true { text += "/v1" }
        guard MiniBoxPrivateEndpoint.isPrivate(text) else { return "Use um endereço da sua rede particular, como 100.64.0.12:8000." }
        guard let model = await probe(text) else {
            return "Ninguém respondeu nesse endereço. O outro Mac está ligado?"
        }
        return config.applyM5FlashAutoRouting(endpointURL: text, modelID: model) ? nil : "Esse endereço não serve."
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let time = (ContinuousClock.now - start).components
        return Double(time.seconds) + Double(time.attoseconds) / 1e18
    }

    nonisolated static let ask: Ask = { profile in
        _ = try await MiniBoxAIRunner.shared.complete(profile: profile, systemPrompt: "Answer with one word.",
                                                     userPrompt: "Answer: ok", allowFallback: false, onPartial: nil)
    }

}

extension MiniBoxSplashTier {
    /// "Qwen4-35B-A3B" reads "Qwen4 35B".
    var plainName: String { displayName.split(separator: "-").prefix(2).joined(separator: " ") }
}
