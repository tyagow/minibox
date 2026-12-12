import CryptoKit
import Darwin
import Foundation

public enum MiniBoxAgentTarget: Hashable, Sendable {
    case claude, codex, cursor, antigravity, pi
    case workspace(URL)

    public static let agents: [Self] = [.claude, .codex, .cursor, .antigravity, .pi]

    public var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex CLI"
        case .cursor: "Cursor"
        case .antigravity: "Antigravity / AGY"
        case .pi: "Pi Coding Agent"
        case .workspace(let url): url.lastPathComponent
        }
    }

    fileprivate var agentDirectory: String {
        switch self {
        case .claude, .workspace: ".claude"
        case .codex: ".codex"
        case .cursor: ".cursor"
        case .antigravity: ".gemini/antigravity"
        case .pi: ".pi"
        }
    }

    public var relativeDirectory: String {
        agentDirectory + (self == .pi ? "/agent" : "") + "/skills/minibox-2way"
    }
}

public struct MiniBoxAgentSkillInstaller: Sendable {
    public enum Status: Sendable, Equatable {
        case installedCurrent, needsUpdate, unmanagedConflict, notInstalled, symlinkRefused, inaccessible
    }

    public enum InstallationError: LocalizedError {
        case symlinkRefused, invalidFile, unmanagedFile, failures(String)

        public var errorDescription: String? {
            switch self {
            case .symlinkRefused: "Link simbólico recusado no caminho da skill."
            case .invalidFile: "O destino SKILL.md não é um arquivo comum."
            case .unmanagedFile: "Existe uma SKILL.md externa neste caminho; o MiniBox não altera nem remove arquivos que não criou."
            case .failures(let message): message
            }
        }
    }

    public let homeDirectory: URL
    public let serverPort: Int

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser, serverPort: Int = 4789) {
        self.homeDirectory = homeDirectory
        self.serverPort = serverPort
    }

    public static func canonicalSkillMarkdown(serverPort: Int = 4789) -> String {
        """
        ---
        name: minibox-2way
        description: Communicate 2-way with Tiago via MiniBox Ticker HUD — post concise updates, ask structured decisions with complete full_content evidence, check ticker_inbox for human replies, acknowledge response_id, and report completion.
        ---

        # Talk to Tiago through MiniBox

        Use the minibox-ticker MCP at http://127.0.0.1:\(serverPort)/mcp on Tiago's Mac.
        Read `minibox_agent_instructions` for local rules. Use the same configured identity throughout. Keep secrets out of messages, evidence and files.

        1. Use `ticker_post` for short updates and the final outcome. For decisions use `ticker_ask` to post and wait, or `ticker_post_interactive` to continue independent work while waiting.
        2. Layer 1 is a short human headline without raw IDs. Before asking for approval put the complete plan, full diff, evidence, risks and rollback in Layer 2 (`full_content`). Give clear choices including decline.
        3. Set `multi_turn: true` for discussion. Follow the server's `next` instructions automatically within the authorized scope. Save `item_id` and `interaction_id`. Check `ticker_inbox` at the start and end of each turn and use `ticker_get_response` with the existing `interaction_id` and `wait_ms: 15000` while pending. Never duplicate a pending request or interpret timeout, silence or expiry as approval.
        4. For each answer acknowledge the exact `response_id` with `ticker_update(id: item_id, response_id: response_id, agent_receipt_phase: "received")`. Read the choice and any text. Use `ticker_reply` with the same `interaction_id`, current `response_id` and `message` for clarification. Never act beyond explicit approval.
        5. Verify the result and call `ticker_update` with the same item and response IDs, `agent_receipt_phase` set to `completed` or `failed`, and evidence in `agent_receipt_detail`. Never claim execution or delivery without confirmation.

        REST fallback at http://127.0.0.1:\(serverPort)/api/ using the client's configured authorization:
        POST items for updates, POST interactions to ask, GET inbox or GET interactions/<interaction_id>?wait_ms=15000 for replies,
        POST interactions/<interaction_id>/reply to continue and PATCH items/<item_id> for receipts.
        If unreachable, report the connection failure in chat and keep approval-dependent work paused.

        """
    }

    public var canonicalHash: String {
        Self.digest(Data(Self.canonicalSkillMarkdown(serverPort: serverPort).utf8))
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static let shortPrompt = "Me responde pelo MiniBox (skill minibox-2way)."

    public static func quickTalkToMePrompt(serverPort: Int = 4789, english: Bool = false) -> String {
        let endpoint = "http://127.0.0.1:\(serverPort)/mcp"
        if english {
            return "Use the minibox-2way skill (or minibox-ticker MCP at \(endpoint)) to talk to me through MiniBox. Send short updates with ticker_post, ask for decisions with ticker_ask (complete evidence in full_content and multi_turn:true), acknowledge the exact response_id and report the final result."
        }
        return "Use a skill minibox-2way (ou o MCP minibox-ticker em \(endpoint)) para falar comigo pelo MiniBox: mande atualizações curtas com ticker_post, peça decisões com ticker_ask (com evidência completa em full_content e multi_turn:true), confirme o response_id recebido e reporte o resultado final."
    }

    public func registration(for target: MiniBoxAgentTarget, requiresToken: Bool) -> String? {
        let url = "http://127.0.0.1:\(serverPort)/mcp"
        switch target {
        case .claude:
            let header = requiresToken ? " --header \"Authorization: Bearer ${MINIBOX_TOKEN:?}\"" : ""
            return "claude mcp add --transport http --scope user minibox-ticker \(url)\(header)"
        case .codex:
            let token = requiresToken ? "\nbearer_token_env_var = \"MINIBOX_TOKEN\"" : ""
            return "[mcp_servers.minibox-ticker]\nurl = \"\(url)\"\(token)"
        case .cursor:
            let headers = requiresToken ? #", "headers": {"Authorization": "Bearer ${env:MINIBOX_TOKEN}"}"# : ""
            return """
            {"mcpServers": {"minibox-ticker": {"url": "\(url)"\(headers)}}}
            """
        default: return nil
        }
    }

    public func detectedTargets() -> [MiniBoxAgentTarget] {
        let fm = FileManager.default
        let systemHome = homeDirectory.path == fm.homeDirectoryForCurrentUser.path
        var bins = [homeDirectory.appendingPathComponent(".local/bin").path]
        if systemHome {
            bins += ["/opt/homebrew/bin", "/usr/local/bin"]
            bins += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        }
        func executable(_ name: String) -> Bool {
            bins.contains { fm.isExecutableFile(atPath: "\($0)/\(name)") }
        }
        return MiniBoxAgentTarget.agents.filter { target in
            let path = homeDirectory.appendingPathComponent(target.agentDirectory).path
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            if fd >= 0 { close(fd); return true }
            switch target {
            case .claude: return executable("claude")
            case .codex: return executable("codex")
            case .cursor: return systemHome && fm.fileExists(atPath: "/Applications/Cursor.app")
            case .pi: return executable("pi")
            default: return false
            }
        }
    }

    public static func isMiniBoxManagedSkill(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return false }
        return text.hasPrefix("---\nname: minibox-2way\n")
            && text.contains("# Talk to Tiago through MiniBox")
    }

    private func readExistingSkill(_ directory: Int32) throws -> Data? {
        guard try hasSkill(directory) else { return nil }
        let fd = openat(directory, "SKILL.md", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw fileError() }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        let maxBytes = max(65_536, Self.canonicalSkillMarkdown(serverPort: serverPort).utf8.count + 1024)
        return try file.read(upToCount: maxBytes) ?? Data()
    }

    public func inspectStatus(for target: MiniBoxAgentTarget, baseHome: URL? = nil) -> Status {
        do {
            return try withDirectory(target, baseHome: baseHome, create: false) { _, directory in
                guard let data = try readExistingSkill(directory) else { return .notInstalled }
                if Self.digest(data) == canonicalHash { return .installedCurrent }
                return Self.isMiniBoxManagedSkill(data) ? .needsUpdate : .unmanagedConflict
            }
        } catch InstallationError.symlinkRefused { return .symlinkRefused }
        catch POSIXError.ENOENT { return .notInstalled }
        catch { return .inaccessible }
    }

    @discardableResult
    public func installAllDetected(excluding excluded: Set<MiniBoxAgentTarget> = []) throws -> Int {
        var installed = 0
        var failures = [String]()
        for target in detectedTargets() where !excluded.contains(target) {
            do {
                let status = inspectStatus(for: target)
                if status == .installedCurrent { continue }
                try install(target: target)
                installed += 1
            } catch {
                failures.append("\(target.name) — \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { throw InstallationError.failures(failures.joined(separator: "\n")) }
        return installed
    }

    public func install(target: MiniBoxAgentTarget) throws {
        try withDirectory(target, create: true) { _, directory in
            if let existing = try readExistingSkill(directory), !Self.isMiniBoxManagedSkill(existing) {
                throw InstallationError.unmanagedFile
            }
            // Atomic replacement relative to the pinned directory, even if an ancestor is renamed.
            let temporary = ".\(UUID().uuidString).tmp"
            let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw fileError() }
            defer { unlinkat(directory, temporary, 0) }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try file.write(contentsOf: Data(Self.canonicalSkillMarkdown(serverPort: serverPort).utf8))
            try file.close()
            guard renameat(directory, temporary, directory, "SKILL.md") == 0 else { throw fileError() }
        }
    }

    public func uninstall(target: MiniBoxAgentTarget) throws {
        do {
            try withDirectory(target, create: false) { parent, directory in
                guard let existing = try readExistingSkill(directory) else { return }
                guard Self.isMiniBoxManagedSkill(existing) else { throw InstallationError.unmanagedFile }
                guard unlinkat(directory, "SKILL.md", 0) == 0 else { throw fileError() }
                if unlinkat(parent, "minibox-2way", AT_REMOVEDIR) != 0 && errno != ENOTEMPTY {
                    throw fileError()
                }
            }
        } catch POSIXError.ENOENT { return }
    }

    private func hasSkill(_ directory: Int32) throws -> Bool {
        var info = stat()
        guard fstatat(directory, "SKILL.md", &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return false }
            throw fileError()
        }
        if info.st_mode & S_IFMT == S_IFLNK { throw InstallationError.symlinkRefused }
        guard info.st_mode & S_IFMT == S_IFREG else { throw InstallationError.invalidFile }
        return true
    }

    // Hold the parent and leaf descriptors for reads, replacements and non-recursive cleanup.
    private func withDirectory<T>(
        _ target: MiniBoxAgentTarget, baseHome: URL? = nil, create: Bool,
        body: (Int32, Int32) throws -> T
    ) throws -> T {
        let root: URL
        if case .workspace(let folder) = target { root = folder }
        else { root = baseHome ?? homeDirectory }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC
        var current = open(root.path, flags)
        guard current >= 0 else { throw fileError() }
        var parent: Int32 = -1
        defer { close(current); if parent >= 0 { close(parent) } }
        for part in target.relativeDirectory.split(separator: "/") {
            let name = String(part)
            if create && mkdirat(current, name, 0o700) != 0 && errno != EEXIST { throw fileError() }
            let child = openat(current, name, flags)
            guard child >= 0 else { throw fileError() }
            if parent >= 0 { close(parent) }
            parent = current
            current = child
        }
        return try body(parent, current)
    }

    private func fileError() -> any Error {
        if errno == ELOOP { return InstallationError.symlinkRefused }
        return POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
