import Foundation
import MiniBoxCore
import Observation
import TickerTool

/// The agents on this Mac: who talks to the user, who can, and the round trip that proves it.
@MainActor @Observable
final class AgentConnections {
    enum Link: Equatable {
        case connected, outdated, available, missing
        /// MiniBox will not touch this one. The text says why.
        case blocked(String)
    }
    enum RoundTrip: Equatable { case never, running, passed(Date), failed(String) }
    typealias Run = @Sendable (_ program: String, _ arguments: [String]) async throws -> String

    let config: TickerConfigStore
    private(set) var links: [MiniBoxAgentTarget: Link] = [:]
    private(set) var roundTrip = RoundTrip.never
    /// The hosts whose wake hooks are in place now, read from their settings files.
    private(set) var harnessHosts: Set<MiniBoxAgentSkillInstaller.HookHost> = []
    private(set) var failure: String?
    private let home: URL
    /// Where the listener and hook scripts are copied from: MiniBox.app's Resources, or scripts/ in tests.
    private let resources: URL?
    private let run: Run
    private let session: URLSession

    init(config: TickerConfigStore, home: URL = FileManager.default.homeDirectoryForCurrentUser,
         resources: URL? = Bundle.main.resourceURL,
         session: URLSession = MiniBoxAIRunner.localNoRedirectSession, run: @escaping Run = AgentConnections.runProgram) {
        self.config = config
        self.home = home
        self.resources = resources
        self.session = session
        self.run = run
    }

    var installer: MiniBoxAgentSkillInstaller { .init(homeDirectory: home, serverPort: config.mcpPort, resourceDirectory: resources) }
    private var needsToken: Bool { config.requireAuthToken || config.allowExternalBind }

    static func link(isHere: Bool, skill: MiniBoxAgentSkillInstaller.Status,
                     server: MiniBoxAgentSkillInstaller.MCPRegistrationStatus) -> Link {
        switch (skill, server) {
        case (.unmanagedConflict, _): .blocked("Já existe uma instrução sua com o mesmo nome. O Veto não mexe nela.")
        case (.symlinkRefused, _), (_, .symlinkRefused): .blocked("A pasta dele é um atalho para outro lugar. O Veto não grava ali.")
        case (.inaccessible, _): .blocked("O Veto não consegue abrir a pasta dele.")
        case (.installedCurrent, .configured), (.installedCurrent, .unsupported): .connected
        case (.installedCurrent, _), (.needsUpdate, _): .outdated
        case (.notInstalled, _): isHere ? .available : .missing
        }
    }

    // MARK: Wake hooks

    /// The hosts MiniBox may write hooks for: Claude Code always, Codex once its folder exists.
    var wakeHosts: [MiniBoxAgentSkillInstaller.HookHost] {
        MiniBoxAgentSkillInstaller.HookHost.allCases.filter { host in
            host == .claude || FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex").path)
        }
    }

    /// Every file the switch writes, in the words the row shows.
    var wakeFiles: [String] {
        wakeHosts.map { "~/" + $0.settingsPath } + ["~/.minibox/bin/minibox-listen", "~/.minibox/bin/minibox-hook"]
    }

    var wakeHooksOn: Bool { !harnessHosts.isEmpty }

    /// On: the listener, the hook script and each host's hooks, merged into its settings. Off: only
    /// MiniBox's own handlers leave, then the scripts. Both are safe to run twice.
    func setWakeHooks(_ on: Bool) {
        failure = nil
        let installer = installer
        for host in wakeHosts {
            do {
                if on { try installer.installHarness(for: host) } else { try installer.uninstallHarness(for: host) }
            } catch {
                failure = "\(host == .claude ? "Claude Code" : "Codex"): \(error.localizedDescription)"
            }
        }
        refresh()
    }

    func refresh() {
        let installer = installer, here = Set(installer.detectedTargets())
        harnessHosts = Set(MiniBoxAgentSkillInstaller.HookHost.allCases.filter { installer.hasHooks(for: $0) })
        links = Dictionary(uniqueKeysWithValues: MiniBoxAgentTarget.agents.map {
            ($0, Self.link(isHere: here.contains($0), skill: installer.inspectStatus(for: $0), server: installer.inspectMCPRegistration(for: $0)))
        })
    }

    func connect(_ target: MiniBoxAgentTarget) async {
        failure = nil
        do {
            try installer.install(target: target)
            switch target {
            case .codex, .cursor: try installer.configureMCPClient(for: target, requiresToken: needsToken)
            case .claude where installer.inspectMCPRegistration(for: .claude) != .configured:
                // Claude Code keeps its own list of servers. An old address must leave before the new one enters.
                _ = try? await run("claude", ["mcp", "remove", "minibox", "--scope", "user"])
                _ = try await run("claude", claudeArguments)
            default: break
            }
        } catch {
            failure = "\(target.plainName): \(error.localizedDescription)"
        }
        refresh()
    }

    func disconnect(_ target: MiniBoxAgentTarget) async {
        failure = nil
        do {
            try installer.uninstall(target: target)
            if target == .claude { _ = try? await run("claude", ["mcp", "remove", "minibox", "--scope", "user"]) }
        } catch {
            failure = "\(target.plainName): \(error.localizedDescription)"
        }
        refresh()
    }

    /// Claude Code replaces the variable when it connects, so the password never enters its file.
    var claudeArguments: [String] {
        let address = "http://127.0.0.1:\(config.mcpPort)/mcp"
        let base = ["mcp", "add", "--transport", "http", "minibox", address, "--scope", "user"]
        return needsToken ? base + ["--header", "Authorization: Bearer ${MINIBOX_TOKEN}"] : base
    }

    func teach(project folder: URL) -> String? {
        do {
            try installer.install(target: .workspace(folder))
            return nil
        } catch { return error.localizedDescription }
    }

    // MARK: Round trip

    /// Asks the server on this Mac the same way an agent does, and waits for its own number to come back.
    func testRoundTrip() async {
        guard roundTrip != .running else { return }
        guard config.mcpEnabled else { return roundTrip = .failed("O recebimento está desligado.") }
        roundTrip = .running
        let port = config.mcpPort, nonce = UUID().uuidString
        do {
            let server = try await ask("/health")
            guard server["service"] as? String == TickerMCPHandler.serverName else {
                return roundTrip = .failed("Outro programa está usando a porta \(port).")
            }
        } catch {
            return roundTrip = .failed("O Veto não responde na porta \(port).")
        }
        do {
            let reply = try await ask("/api/v1/verify-2way", nonce: nonce)
            guard reply["nonce"] as? String == nonce, reply["authenticated"] as? Bool == true,
                  reply["inbox_ready"] as? Bool == true else { throw URLError(.badServerResponse) }
            roundTrip = .passed(Date())
        } catch URLError.userAuthenticationRequired {
            roundTrip = .failed("A senha das IAs não foi aceita.")
        } catch {
            roundTrip = .failed("A pergunta chegou, mas a resposta não voltou.")
        }
    }

    private func ask(_ path: String, nonce: String? = nil) async throws -> [String: Any] {
        guard let url = URL(string: "http://127.0.0.1:\(config.mcpPort)\(path)") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        if let nonce {
            if needsToken { request.setValue("Bearer \(config.authToken)", forHTTPHeaderField: "Authorization") }
            request.httpMethod = "POST"
            request.httpBody = try JSONEncoder().encode(["nonce": nonce])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 401 { throw URLError(.userAuthenticationRequired) }
        guard status == 200, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["ok"] as? Bool == true else { throw URLError(.badServerResponse) }
        return json
    }

    // MARK: Another computer

    /// The name of this Mac in the private network, or nil when Tailscale is off or absent.
    func privateNetworkName() async -> String? {
        for program in ["tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"] {
            guard let text = try? await run(program, ["status", "--json", "--peers=false"]),
                  let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let name = (json["Self"] as? [String: Any])?["DNSName"] as? String else { continue }
            let trimmed = name.hasSuffix(".") ? String(name.dropLast()) : name
            if let host = MiniBoxAgentSkillInstaller.tailscaleHostname(trimmed) { return host }
        }
        return nil
    }

    nonisolated static let runProgram: Run = { program, arguments in
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let candidates = program.hasPrefix("/") ? [program] : folders.map { "\($0)/\(program)" }
        guard let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else { throw CocoaError(.fileNoSuchFile) }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": folders.joined(separator: ":")]) { $1 }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        return try await Task.detached {
            let stop = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: stop)
            defer { stop.cancel() }
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
            return String(decoding: data, as: UTF8.self)
        }.value
    }
}

extension MiniBoxAgentTarget {
    var plainName: String {
        switch self {
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .pi: "Pi"
        default: name
        }
    }

    var entryID: String {
        switch self {
        case .claude: "claude"
        case .codex: "codex"
        case .cursor: "cursor"
        case .antigravity: "antigravity"
        case .pi: "pi"
        case .workspace(let url): url.path
        }
    }
}
