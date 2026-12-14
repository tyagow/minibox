import Foundation
import os

/// Child processes own their logins. Never persist their output, environment or account identity.
public enum MiniBoxCLI: String, CaseIterable, Sendable, Identifiable {
    case claude, codex, gemini, cursor = "cursor-agent", antigravity = "agy", pi
    public var id: String { rawValue }
    public var backend: MiniBoxAIBackend {
        switch self {
        case .claude: .claudeCLI
        case .codex: .codexCLI
        case .gemini: .geminiCLI
        case .cursor: .cursorCLI
        case .antigravity: .antigravityCLI
        case .pi: .piCLI
        }
    }

    public var cloud: MiniBoxAIBackend? {
        switch self {
        case .claude: .anthropic
        case .codex: .openAI
        case .gemini: .gemini
        default: nil
        }
    }

    public var install: (command: String, website: String) {
        switch self {
        case .claude: ("curl -fsSL https://claude.ai/install.sh | bash", "https://code.claude.com/docs/en/setup")
        case .codex: ("npm install -g @openai/codex", "https://developers.openai.com/codex/cli/")
        case .gemini: ("npm install -g @google/gemini-cli", "https://geminicli.com/docs/get-started/installation/")
        case .cursor: ("curl https://cursor.com/install -fsS | bash", "https://cursor.com/docs/cli/installation")
        case .antigravity: ("curl -fsSL https://antigravity.google/cli/install.sh | bash", "https://antigravity.google/docs/getting-started")
        case .pi: ("npm install -g @earendil-works/pi-coding-agent", "https://pi.dev/")
        }
    }

    public var login: [String] {
        switch self {
        case .claude: ["auth", "login"]
        case .codex, .cursor, .antigravity: ["login"]
        case .gemini, .pi: [] // Interactive Google sign-in or /login in Pi.
        }
    }

    public enum State: Sendable { case missing, unknown, signedOut, connected }
    public struct Status: Sendable {
        public let state: State
        public let version: String
        public init(_ state: State, version: String = "") { self.state = state; self.version = version }
    }

    static let path: String = {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var dirs = [env["PATH"] ?? "", home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
                    home + "/.bun/bin", home + "/.npm-global/bin", home + "/.volta/bin", home + "/.cursor/bin", "/usr/bin", "/bin"]
        if let prefix = env["NPM_CONFIG_PREFIX"] ?? env["npm_config_prefix"] { dirs.append(prefix + "/bin") }
        let nvm = home + "/.nvm/versions/node"
        for version in (try? FileManager.default.contentsOfDirectory(atPath: nvm))?.sorted().reversed() ?? [] {
            dirs.append(nvm + "/" + version + "/bin")
        }
        return dirs.joined(separator: ":")
    }()

    public static func resolve(_ name: String, path: String? = nil) -> String? {
        let candidates = name.hasPrefix("/") ? [name] : (path ?? Self.path).split(separator: ":")
            .filter { $0.hasPrefix("/") }.map { "\($0)/\(name)" }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public func executable(path: String? = nil) -> String? {
        Self.resolve(rawValue, path: path) ?? (self == .cursor ? Self.resolve("agent", path: path) : nil)
    }

    private static let verified = OSAllocatedUnfairLock<[String: Status]>(initialState: [:])

    func lastStatus(path: String?) -> Status? {
        Self.verified.withLock { $0[rawValue + ":" + (path ?? "")] }
    }

    func recordLogin(_ state: State, path: String?) {
        let key = rawValue + ":" + (path ?? "")
        Self.verified.withLock { cache in
            cache[key] = Status(state, version: cache[key]?.version ?? "")
        }
    }

    public func probe(path: String? = nil, interactive: Bool = false) async -> Status {
        let status = await checkStatus(path: path, interactive: interactive)
        if self == .gemini || self == .antigravity {
            let key = rawValue + ":" + (path ?? "")
            return Self.verified.withLock { cache in
                if !interactive, status.state == .unknown, let previous = cache[key],
                   previous.version == status.version { return previous }
                cache[key] = status
                return status
            }
        }
        return status
    }

    private func checkStatus(path: String?, interactive: Bool) async -> Status {
        guard let bin = executable(path: path) else { return Status(.missing) }
        let command = CLIProcess(bin)
        let output = try? await command.run(["--version"], timeout: 6)
        let version = output?.text.firstMatch(of: /\d+\.\d+\.\d+/).map { String($0.output) } ?? ""
        var args: [String]
        switch self {
        case .claude: args = ["auth", "status", "--json"]
        case .codex: args = ["login", "status"]
        case .cursor: args = ["status"]
        case .antigravity:
            // Quota and ACP probes may contact a provider. Only run on an explicit check.
            guard interactive else { return Status(.unknown, version: version) }
            args = ["usage", "--json"]
        case .gemini:
            guard interactive else { return Status(.unknown, version: version) }
            return Status(await MiniBoxMCPClient.geminiStatus(bin), version: version)
        case .pi: args = ["auth", "check", "--provider", "openai-codex", "--json", "--no-refresh"]
        }
        func check(_ args: [String]) async -> State {
            guard let result = try? await command.run(args, timeout: 10, includeErrors: true) else { return .unknown }
            let json = (try? JSONSerialization.jsonObject(with: Data(result.text.utf8))) as? [String: Any]
            let text = result.text.lowercased()
            if self == .claude, let logged = json?["loggedIn"] as? Bool { return logged && result.code == 0 ? .connected : .signedOut }
            if text.contains("not logged in") || text.contains("not authenticated") || text.contains("please log in") { return .signedOut }
            if self == .pi, json?["status"] as? String == "not_ready" { return .signedOut }
            guard result.code == 0 else { return .unknown }
            switch self {
            case .codex, .cursor: return text.contains("logged in") || text.contains("login successful") ? .connected : .unknown
            case .pi: return json?["status"] as? String == "ready" ? .connected : .unknown
            case .antigravity: return json?["status"] as? String == "SUCCESS" ? .connected : .unknown
            default: return .unknown
            }
        }
        if self == .pi { args[3] = Self.piProviders(settings: Self.piSettings()).first ?? args[3] }
        var state = await check(args)
        if self == .pi && state != .connected {
            var other = args
            for provider in Self.piProviders(settings: Self.piSettings()).dropFirst() {
                other[3] = provider
                state = await check(other)
                if state == .connected || Task.isCancelled { break }
            }
        }
        return Status(state, version: version)
    }

    /// Pi's own default provider comes first: a local provider such as splash needs no cloud login.
    /// Only `settings.json` is read, for its `defaultProvider` key. Never the credentials file.
    static func piProviders(settings: Data?) -> [String] {
        let fixed = ["openai-codex", "anthropic", "google-gemini-cli", "github-copilot"]
        let json = settings.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        guard let preferred = (json?["defaultProvider"] as? String)?.trimmingCharacters(in: .whitespaces),
              !preferred.isEmpty, preferred.allSatisfy({ $0.isLetter || $0.isNumber || "-_.".contains($0) })
        else { return fixed }
        return [preferred] + fixed.filter { $0 != preferred }
    }

    static func piSettings() -> Data? {
        let env = ProcessInfo.processInfo.environment
        let dir = env["PI_CODING_AGENT_DIR"].map { URL(fileURLWithPath: $0) } ??
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".pi/agent")
        return try? Data(contentsOf: dir.appendingPathComponent("settings.json"))
    }

    public func waitForLogin(path: String? = nil, attempts: Int = 60) async throws -> Status {
        for _ in 0..<attempts {
            try Task.checkCancellation()
            let result = await probe(path: path, interactive: true)
            if result.state == .connected || result.state == .missing { return result }
            try await Task.sleep(for: .seconds(2))
        }
        throw URLError(.timedOut)
    }

    public static func connected() async -> [Self] {
        await withTaskGroup(of: MiniBoxCLI?.self) { group in
            for cli in allCases {
                group.addTask { await cli.probe().state == .connected ? cli : nil }
            }
            var found = Set<MiniBoxCLI>()
            for await cli in group { if let cli { found.insert(cli) } }
            return allCases.filter { found.contains($0) }
        }
    }

    public static func preferred(_ profile: MiniBoxAIProfile, path: String? = nil) async -> MiniBoxAIProfile {
        guard let cli = allCases.first(where: { $0.cloud == profile.backend }) else { return profile }
        guard profile.resolvedEndpointURL == profile.backend.defaultEndpointURL,
              await cli.probe(path: path, interactive: true).state == .connected else { return profile }
        let model = profile.model == profile.backend.defaultModel ? "auto" : profile.model
        return .init(backend: cli.backend, model: model, effort: profile.effort, timeoutSeconds: profile.timeoutSeconds)
    }
}

/// Read while the child writes, including when the prompt exceeds the pipe buffer.
struct CLIProcess: Sendable {
    let binary: String
    init(_ binary: String) { self.binary = binary }

    func run(_ args: [String], input: String = "", timeout: Int, includeErrors: Bool = false,
             directory: URL? = nil, environment: [String: String]? = nil,
             exchange: ((String, FileHandle) throws -> Bool)? = nil,
             onLine: (String) -> Void = { _ in }) async throws -> (code: Int32, text: String) {
        let process = Process()
        let stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        process.currentDirectoryURL = directory
        var env = environment ?? ProcessInfo.processInfo.environment
        env["PATH"] = MiniBoxCLI.path
        process.environment = env
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = includeErrors ? stdout : FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let writer = stdin.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        let interactive = exchange != nil
        DispatchQueue.global().async {
            try? writer.write(contentsOf: Data(input.utf8))
            if !interactive { try? writer.close() }
        }
        defer { if interactive { try? writer.close() } }
        defer {
            if process.isRunning {
                let pid = process.processIdentifier
                // npx and npm launch a child. Only signal a process group created for this invocation.
                kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
            }
        }
        let reader = stdout.fileHandleForReading
        let deadline = ContinuousClock.now + .seconds(max(1, timeout))
        var bytes = Data(), start = 0, search = 0
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let count = poll(&fd, 1, 0) > 0 ? Darwin.read(reader.fileDescriptor, &buffer, buffer.count) : 0
            if count < 0 {
                if errno == EINTR { continue }
                throw CocoaError(.fileReadUnknown)
            }
            if count > 0 {
                bytes.append(contentsOf: buffer.prefix(count))
                while let end = bytes[search...].firstIndex(of: 10) {
                    let line = String(decoding: bytes[start..<end], as: UTF8.self)
                    if try exchange?(line, writer) == true { return (0, line) }
                    onLine(line)
                    start = end + 1
                    search = start
                }
                search = bytes.count
            } else if !process.isRunning {
                // The child may have flushed its final line between poll and the exit check.
                if fd.revents == 0, poll(&fd, 1, 0) > 0 { continue }
                if start < bytes.count { onLine(String(decoding: bytes[start...], as: UTF8.self)) }
                return (process.terminationStatus, String(decoding: bytes, as: UTF8.self))
            } else {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }
}

extension MiniBoxCLI {
    static func complete(_ profile: MiniBoxAIProfile, system: String, prompt: String, path: String? = nil,
                         onPartial: (@Sendable (String) -> Void)?) async throws -> (String, Int) {
        guard let cli = allCases.first(where: { $0.backend == profile.backend }), let bin = cli.executable(path: path) else {
            throw MiniBoxAIRunnerError.executableNotFound(profile.backend.shortName)
        }
        let workspace = try MiniBoxCodexWorkspace()
        defer { workspace.remove() }
        var input = "\(system)\n\n---\n\n\(prompt)"
        var args: [String]
        switch cli {
        case .codex:
            let effort = profile.effort == .off ? "low" : profile.effort.rawValue
            args = ["exec", "--json", "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only",
                    "-c", "model_reasoning_effort=\"\(effort)\""]
        case .claude:
            args = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--tools", "", "--no-session-persistence", "--append-system-prompt", system]
            input = prompt
        case .gemini:
            args = ["--output-format", "stream-json", "--approval-mode", "plan", "-p", "Responda ao pedido em stdin."]
        case .cursor:
            args = ["-p", "--output-format", "stream-json", "--stream-partial-output", "--mode", "ask"]
        case .antigravity:
            args = ["--output-format", "stream-json", "--disable-slash-commands", "--sandbox", "-p=\(input)"]
            input = ""
        case .pi:
            args = ["-p", "--mode", "json", "--no-session", "--no-tools", "--system-prompt", system]
            input = prompt
        }
        if !["", "auto", "default"].contains(profile.model) { args += ["--model", profile.model] }
        if cli == .codex { args.append("-") }
        let start = ContinuousClock.now
        var text = "", ttft: Int?
        let result = try await CLIProcess(bin).run(args, input: input, timeout: profile.timeoutSeconds, directory: workspace.directory, onLine: { line in
            typealias JSON = [String: Any]
            guard let event = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? JSON else { return }
            let message = event["message"] as? JSON
            let previous = text
            switch event["type"] as? String {
            case "item.completed", "item.updated":
                if let item = event["item"] as? JSON, item["type"] as? String == "agent_message",
                   let value = item["text"] as? String { text = value }
            case "stream_event":
                if let inner = event["event"] as? JSON, let delta = inner["delta"] as? JSON,
                   delta["type"] as? String == "text_delta" { text += delta["text"] as? String ?? "" }
            case "message_update":
                if let update = event["assistantMessageEvent"] as? JSON, update["type"] as? String == "text_delta" {
                    text += update["delta"] as? String ?? ""
                }
            case "message":
                if event["role"] as? String == "assistant" { text += event["content"] as? String ?? "" }
            case "assistant":
                let value = (message?["content"] as? [JSON] ?? []).compactMap { $0["text"] as? String }.joined()
                if !value.isEmpty { text = cli == .cursor ? text + value : value }
            case "result":
                if let value = event["result"] as? String, !value.isEmpty { text = value }
            default: break
            }
            if text != previous {
                if ttft == nil { ttft = MiniBoxAIRunner.elapsedMs(since: start) }
                onPartial?(MiniBoxAIRunner.stripThinkBlocks(text))
            }
        })
        guard result.code == 0 else { throw MiniBoxAIRunnerError.processFailed(result.code, "Verifique a conexão de \(cli.backend.shortName) em Ajustes → IA.") }
        return (text, ttft ?? 0)
    }
}
