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
        case .antigravity: ".gemini/config"
        case .pi: ".pi"
        }
    }

    public var mcpConfigPath: String? {
        switch self {
        case .codex: ".codex/config.toml"
        case .cursor: ".cursor/mcp.json"
        case .claude: ".claude.json"
        default: nil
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
            case .symlinkRefused: "Link simbólico recusado no caminho de instalação."
            case .invalidFile: "O destino não é um arquivo comum."
            case .unmanagedFile: "Existe uma SKILL.md externa neste caminho; o Veto não altera nem remove arquivos que não criou."
            case .failures(let message): message
            }
        }
    }

    public let homeDirectory: URL
    public let serverPort: Int
    /// Where `minibox-listen.sh` and `minibox-hook.sh` are read from: the app's Resources
    /// folder in MiniBox.app (copied there by scripts/build-app.sh), the repo's scripts/ in tests.
    public let resourceDirectory: URL?

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        serverPort: Int = 4789,
        resourceDirectory: URL? = Bundle.main.resourceURL
    ) {
        self.homeDirectory = homeDirectory
        self.serverPort = serverPort
        self.resourceDirectory = resourceDirectory
    }

    public static func canonicalSkillMarkdown(serverPort: Int = 4789) -> String {
        canonicalSkillMarkdown(baseURL: "http://127.0.0.1:\(serverPort)")
    }

    public static func canonicalSkillMarkdown(baseURL: String) -> String {
        let base = normalizedBaseURL(baseURL)
        return """
        ---
        name: minibox-2way
        description: Use MiniBox Veto Radar for blocking approvals, architecture decisions, risky deploys or destructive commands, and completion summaries while Tiago multitasks. Use para aprovações, escolhas de arquitetura, deploys de risco, comandos destrutivos e resumo final enquanto Tiago faz outras tarefas. Trigger on “fala comigo pelo minibox”, “me responde pelo radar”, “manda no radar”, “me responde pelo veto”, “me responde pelo ticker” or “ask me in MiniBox”. Works via MCP or local HTTP.
        ---

        # Talk to Tiago through MiniBox

        - “Fala comigo pelo MiniBox”, “me responde pelo Radar”, “manda no Radar” (antes: Ticker) or “ask me in MiniBox” means send the message now and keep using MiniBox for the rest of the conversation. Use HTTP if MCP is unavailable.
        - \(MiniBoxCapabilityRegistry.postingRule)
        - \(MiniBoxCapabilityRegistry.replyRule)
        - **Rich-Context Golden Rule (NEVER send empty 1-liners):** Keep `text` as a short human headline, and **dump rich, complete context into `full_content`** on EVERY update, incident, digest, and decision (affected entities/files/services, tables, metrics, logs, diffs, options, risks, checks, and rollback). Do NOT pre-summarize away evidence — MiniBox's local AI automatically cleans the noise and renders Layer-1 summaries and Layer-2 visuals/charts for Tiago. Omit secrets. Keep the same identity throughout.
        - Peça aprovação 2-way (`ticker_ask` / `/api/interactions`) antes de deploy arriscado, comando destrutivo, bloqueio ou escolha de arquitetura.
        - Envie um resumo completo ao concluir se Tiago estiver em outra tarefa (manchete em `text` + resultado verificado e evidências em `full_content`).
        - **Visual Mocks Nativos no Radar (HTML, SVG e PNG):** O MiniBox Radar **renderiza mocks visuais interativos de HTML, SVG e PNG/JPEG/WebP diretamente dentro do card** (sandbox offline, sem internet), com até 4 variantes A/B/C/D e comentários numerados por pin (`#1, #2, #3`) que retornam `selected_variant_id` e `visual_pins` (`x_pct`, `y_pct` normalizados `0..1`, `comment`) na resposta. NUNCA diga que o Radar não abre HTML/SVG/PNG dentro do card — use `template: "visual_review"` + `visual_mock`.
        - **Protocolo auto-evolutivo (Geração \(MiniBoxCapabilityRegistry.currentGeneration)):** \(MiniBoxCapabilityRegistry.discoveryRuleLine)

        ## 1. Prefer connected minibox MCP at \(base)/mcp

        1. Read `minibox_agent_instructions`. Check `ticker_inbox` at turn start and end. Use `ticker_post` for updates.
        2. Use `ticker_ask` to wait or `ticker_post_interactive` to keep working independently. Supply `text`, concrete `full_content` and `template: "decision_sheet"` for structured decisions (or `"visual_review"` for UI/design mocks). Set `multi_turn: true` for discussion.
        3. Save item_id and interaction_id. Use ticker_get_response for one card. \(MiniBoxCapabilityRegistry.listenerRule)
        4. Read the choice, note, and any `selected_variant_id` / `visual_pins`. Call `ticker_update(id: item_id, response_id: response_id, agent_receipt_phase: "received")`. After verification call it again with `completed` or `failed` and truthful `agent_receipt_detail`.

        ### Visual Mock Example (`ticker_post_interactive` with `visual_review`)

        Each variant accepts one of `html` (<=256 KB), `svg` (<=256 KB), `image_base64` (<=10 MB), or local `file_path` (PNG/JPEG/WebP/SVG). Viewport clamps to `240..1920` x `180..1400`.

        ```json
        {
          "text": "Revisar layout do card (A vs B)",
          "template": "visual_review",
          "full_content": "A keeps the button below the title with 24 px of padding. B puts the title inside a dark card and drops the button to test how easily people find the next step. Both previews use the same 960 by 600 viewport. Restoring the button takes one layout change. Pick the clearer hierarchy and mark any missing cues with numbered pins (#1, #2, #3).",
          "visual_mock": {
            "viewport": {"width": 960, "height": 600},
            "variants": [
              {"id": "a", "label": "Variante A", "html": "<!doctype html><main style='font:14px system-ui;padding:24px'><h2>Hero A</h2><button>Continuar</button></main>"},
              {"id": "b", "label": "Variante B", "svg": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 320 180'><rect width='320' height='180' rx='16' fill='#111827'/><text x='24' y='96' fill='#fff'>Hero B</text></svg>"}
            ]
          }
        }
        ```

        ### Decision Sheet Example (`ticker_ask` or `ticker_post_interactive`)

        \(decisionRuleEN)
        High stakes require an explicit choice. A `change` requires a nonblank note. Never infer approval from a missing answer or a preselection.

        ```json
        \(MiniBoxCapabilityRegistry.decisionSheetExample)
        ```

        ## 2. Instant HTTP fallback without MCP (Claude Code, Codex, Cursor, Antigravity, Pi)

        With MiniBox running, use these curl commands directly. If authentication is enabled, use the client's configured Authorization header on every request. Never print or save credentials. Read GET /api/v1/instructions for local rules.
        The curl example shows a single binary approval. For structured decisions, send the decision sheet JSON above to the same endpoint. Replace the example with real evidence before posting. For a summary only, POST a JSON object with text and full_content to /api/items.

        ```sh
        curl -fsS -X POST '\(base)/api/interactions' -H 'Content-Type: application/json' -d '{"text":"Aplicar o limite em staging?","template":"approval","full_content":"Staging only. Change queue limit from 20 to 30. Dry run passed. Risk of higher memory use. Restore 20 to roll back."}'
        ```

        Substitute the returned IDs for the placeholders. For one card, wait with GET. Leave a listener before going idle. Check the inbox at turn start and end. Match your own interaction and item before handling a response.

        ```sh
        curl -fsS '\(base)/api/interactions/<interaction_id>?wait_ms=25000'
        curl -fsS '\(base)/api/inbox'
        ```

        Read `response.decision_answers` for sheets. Read `response.action_id` and `response.input_text` (inbox rows use `action_id` and `note`). Acknowledge the exact `response_id` first. For a multi-turn follow-up, POST mode=ask, response_id and message to /api/interactions/<interaction_id>/reply.

        ```sh
        curl -fsS -X PATCH '\(base)/api/items/<item_id>' -H 'Content-Type: application/json' -d '{"response_id":"<response_id>","agent_receipt_phase":"received"}'
        ```

        Act only within explicit approval. After verification replace the detail with actual evidence, using `failed` if unsuccessful.

        ```sh
        curl -fsS -X PATCH '\(base)/api/items/<item_id>' -H 'Content-Type: application/json' -d '{"response_id":"<response_id>","agent_receipt_phase":"completed","agent_receipt_detail":"<verified result>"}'
        ```

        Never repost a pending question. Timeout, silence and expiry never grant approval. If unreachable, report the failure in chat and keep dependent work paused.

        """
    }

    private static func normalizedBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed.isEmpty ? "http://127.0.0.1:4789" : trimmed
    }

    public var canonicalHash: String {
        Self.digest(Data(Self.canonicalSkillMarkdown(serverPort: serverPort).utf8))
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static let decisionFields = #"`template: "decision_sheet"` + `decision_sheet: { title, preselect_normal_recommendations: true, items: [{ id, title, recommendation, meaning, if_accept, if_opposite, stakes: "normal"|"high", evidence }] }`"#
    private static let answerFields = #"`TickerUserResponse.decision_answers` ({"D1":{"choice":"accept|opposite|change","note":"..."}})"#
    private static let decisionRulePT = "Para 1–12 decisões estruturadas (planos, alternativas, aprovações ou arquitetura), NUNCA ofereça só “Enviar dúvida” nem peça confirmação em página externa. Use SEMPRE \(decisionFields). Leia \(answerFields). Para change, exija uma nota."
    private static let decisionRuleEN = "For 1–12 structured decisions (plans, tradeoffs, approvals or architecture), NEVER offer only “Enviar dúvida” or send Tiago to an external page to confirm. ALWAYS use \(decisionFields). Read \(answerFields)."

    public static let shortPrompt = "Fala comigo pelo MiniBox (skill minibox-2way): manchete em text, contexto completo em full_content (a IA local resume), ticker_ask para decisões 2-way e template visual_review + visual_mock para mocks interativos HTML/SVG/PNG com variantes A/B/C e pins. \(decisionRulePT)"

    public static func quickTalkToMePrompt(serverPort: Int = 4789, english: Bool = false) -> String {
        let base = "http://127.0.0.1:\(serverPort)"
        let endpoint = base + "/mcp"
        let fallback = "curl -fsS \(base)/api/v1/skill.md"
        if english {
            return "Use the minibox-2way skill (or minibox MCP at \(endpoint)) to talk to me through MiniBox. Always put a short headline in `text` and dump RICH, complete context in `full_content` (metrics, affected entities/files, diffs, logs, risks, checks, rollback) — do NOT pre-summarize it away because MiniBox's local AI cleans the noise into Layer-1/Layer-2 visuals. MiniBox Radar natively renders interactive HTML, SVG, and PNG visual mocks directly inside the card (offline sandboxed, A/B/C variants, numbered pin comments #1, #2, #3 returning x_pct/y_pct) via `template: \"visual_review\"` and `visual_mock`. Use `ticker_post` for rich status updates and `ticker_ask` (with `multi_turn: true`) for 2-way decisions, then acknowledge the exact `response_id` and report the verified result. \(decisionRuleEN) If the skill and MCP are unavailable, read the HTTP instructions with `\(fallback)`."
        }
        return "A partir de agora, me responda pelo Veto Radar, no MiniBox. Use a skill minibox-2way (ou o MCP minibox em \(endpoint)) para falar comigo pelo MiniBox, em toda esta conversa, até eu pedir para parar. Coloque apenas a manchete curta em `text` e despeje TODO o contexto rico em `full_content` (métricas, entidades/arquivos afetados, diffs, logs, riscos, verificações e rollback) — NÃO enxugue antes, porque a IA local do MiniBox limpa o ruído e gera os visuais de Camada 1 e Camada 2. O Radar renderiza mocks visuais interativos de HTML, SVG e PNG diretamente dentro do card (sandbox offline, variantes A/B/C e comentários numerados por pin #1, #2, #3 com x_pct/y_pct) usando `template: \"visual_review\"` e `visual_mock`. Use `ticker_post` para atualizações ricas e `ticker_ask` (com `multi_turn: true`) para decisões 2-way, confirme o `response_id` recebido e reporte o resultado verificado. \(decisionRulePT) Se a skill e o MCP não estiverem disponíveis, consulte as instruções HTTP com `\(fallback)`."
    }

    /// Remote-ready prompt for copying into an AI running on another Tailscale host (e.g. M5 Max or a VPS).
    /// Always embeds the real reachable Tailscale `baseURL` instead of `127.0.0.1`.
    public static func remoteTailscalePrompt(baseURL: String, english: Bool = false) -> String {
        let base = normalizedBaseURL(baseURL)
        let endpoint = "\(base)/mcp"
        let instructionsURL = "\(base)/api/v1/instructions"
        let skillURL = "\(base)/api/v1/skill.md"
        let interactionsURL = "\(base)/api/interactions"
        let sseURL = "\(base)/api/responses/stream"
        let authFlag = #"-H "Authorization: Bearer $MINIBOX_TOKEN""#
        if english {
            return "Talk to me through MiniBox Veto Radar running on my Mac over Tailscale at `\(base)` (do NOT curl your own 127.0.0.1 — use `\(base)` with `Authorization: Bearer $MINIBOX_TOKEN` on every request). Prefer MCP at `\(endpoint)` or HTTP directly (`POST \(interactionsURL)` for 2-way decisions, `GET \(sseURL)` for instant push replies, or `curl -fsS \(authFlag) \(skillURL)` / `\(instructionsURL)` for live rules). Always put a short headline in `text` and dump RICH, complete context in `full_content` (metrics, affected entities/files, diffs, logs, risks, checks, rollback). For UI mocks use `template: \"visual_review\"` + `visual_mock` (inline HTML/SVG/PNG rendered natively offline with A/B/C variants and pins). If you share a local preview URL (`http://127.0.0.1:<port>`), bind it to your Tailscale IP or `0.0.0.0` — Veto also auto-rewrites Tailscale peer localhost URLs to your Tailscale IP. \(decisionRuleEN) Confirm receipt with `response_id` and report verified completion."
        }
        return "A partir de agora, fale comigo pelo Veto Radar (MiniBox) rodando no meu Mac via Tailscale em `\(base)` (NÃO use seu próprio 127.0.0.1 — use sempre `\(base)` com `Authorization: Bearer $MINIBOX_TOKEN` em todas as chamadas). Prefira o MCP em `\(endpoint)` ou HTTP direto (`POST \(interactionsURL)` para decisões 2-way, `GET \(sseURL)` para receber respostas em tempo real via SSE, ou `curl -fsS \(authFlag) \(skillURL)` / `\(instructionsURL)` para ler as regras vivas). Coloque apenas uma manchete curta em `text` e despeje TODO o contexto rico em `full_content` (métricas, arquivos/serviços afetados, diffs, logs, riscos, verificações e rollback). Para mocks de UI use `template: \"visual_review\"` + `visual_mock` (HTML/SVG/PNG offline com variantes A/B/C e pins). Se compartilhar um servidor de preview local (`http://127.0.0.1:<port>`), faça bind no IP Tailscale ou `0.0.0.0` — o Veto também reescreve automaticamente links localhost vindos de peers Tailscale para o seu IP Tailscale. \(decisionRulePT) Confirme o `response_id` recebido e reporte o resultado verificado."
    }

    public enum MCPRegistrationStatus: Equatable, Sendable {
        case configured, needsPortUpdate(currentURL: String), notConfigured, symlinkRefused, unsupported
    }

    private var endpoint: String { "http://127.0.0.1:\(serverPort)/mcp" }

    public func registration(for target: MiniBoxAgentTarget, requiresToken: Bool) -> String? {
        switch target {
        case .claude:
            // Let Claude expand the variable at runtime, never the shell at registration.
            let header = requiresToken ? " --header 'Authorization: Bearer ${MINIBOX_TOKEN}'" : ""
            return "claude mcp add --transport http minibox \(endpoint) --scope user\(header)"
        case .codex:
            let token = requiresToken ? "\nbearer_token_env_var = \"MINIBOX_TOKEN\"" : ""
            return "[mcp_servers.minibox]\nurl = \"\(endpoint)\"\(token)"
        case .cursor:
            let headers = requiresToken ? #", "headers": {"Authorization": "Bearer ${env:MINIBOX_TOKEN}"}"# : ""
            return """
            {"mcpServers": {"minibox": {"url": "\(endpoint)"\(headers)}}}
            """
        default: return nil
        }
    }

    public static func tailscaleHostname(_ input: String) -> String? {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("https://") { host.removeFirst(8) }
        if host.hasSuffix("/") { host.removeLast() }
        guard host.count <= 253, host.range(of: #"^([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+ts\.net$"#,
                                           options: .regularExpression) != nil else { return nil }
        return host
    }

    public static func remoteTailscalePairingGuide(tailscaleHost: String, serverPort: Int) -> String {
        guard let host = tailscaleHostname(tailscaleHost) else { return "Informe o hostname completo do Mac em .ts.net." }
        let base = "https://\(host)"
        let remote = Self(serverPort: serverPort)
        let local = "http://127.0.0.1:\(serverPort)"
        return """
        No Mac com MiniBox, use Tailscale Serve na rede privada:
        tailscale serve --bg \(local)

        No outro Mac ou VPS, defina MINIBOX_TOKEN no ambiente do cliente com um token exclusivo do agente, criado no MiniBox, em Ajustes → Agentes. Escolha uma configuração:

        Codex (~/.codex/config.toml)
        \(remote.registration(for: .codex, requiresToken: true)?.replacingOccurrences(of: local, with: base) ?? "")

        Cursor (~/.cursor/mcp.json)
        \(remote.registration(for: .cursor, requiresToken: true)?.replacingOccurrences(of: local, with: base) ?? "")

        Claude Code
        \(remote.registration(for: .claude, requiresToken: true)?.replacingOccurrences(of: local, with: base) ?? "")

        Salve o conteúdo abaixo em skills/minibox-2way/SKILL.md na pasta do cliente escolhido e reinicie o cliente.

        \(canonicalSkillMarkdown(baseURL: base))
        """
    }

    public func inspectMCPRegistration(for target: MiniBoxAgentTarget) -> MCPRegistrationStatus {
        guard let path = target.mcpConfigPath else { return .unsupported }
        do {
            let current: String? = try withDirectory(target, relativePath: (path as NSString).deletingLastPathComponent,
                                                    create: false) { _, directory in
                guard let data = try readFile(directory, name: (path as NSString).lastPathComponent) else { return nil }
                if target == .codex { return try CodexConfig(data).url }
                let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let servers = root?["mcpServers"] as? [String: Any]
                return (servers?["minibox"] as? [String: Any])?["url"] as? String
            }
            guard let current else { return .notConfigured }
            return current == endpoint ? .configured : .needsPortUpdate(currentURL: current)
        } catch InstallationError.symlinkRefused { return .symlinkRefused }
        catch { return .notConfigured }
    }

    @discardableResult
    public func configureMCPClient(for target: MiniBoxAgentTarget, requiresToken: Bool) throws -> URL {
        guard let path = target.mcpConfigPath, target == .codex || target == .cursor,
              let snippet = registration(for: target, requiresToken: requiresToken) else {
            throw InstallationError.failures("Use o comando do cliente para configurar o MCP.")
        }
        let name = (path as NSString).lastPathComponent
        try withDirectory(target, relativePath: (path as NSString).deletingLastPathComponent,
                          create: true) { _, directory in
            let existing = try readFile(directory, name: name)
            let updated: Data
            if target == .codex {
                updated = try CodexConfig(existing ?? Data()).merging(snippet)
            } else {
                guard var root = try JSONSerialization.jsonObject(with: existing ?? Data("{}".utf8)) as? [String: Any],
                      var servers = (root["mcpServers"] ?? [:]) as? [String: Any],
                      let addition = try JSONSerialization.jsonObject(with: Data(snippet.utf8)) as? [String: [String: Any]],
                      let server = addition["mcpServers"]?["minibox"] else {
                    throw InstallationError.failures("Formato de mcp.json inválido. Arquivo preservado.")
                }
                servers["minibox"] = server
                root["mcpServers"] = servers
                updated = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            }
            guard updated != existing else { return }
            guard try readFile(directory, name: name) == existing else {
                throw InstallationError.failures("Arquivo alterado durante a configuração. Tente novamente.")
            }
            try replaceFile(directory, name: name, data: updated)
        }
        return homeDirectory.appendingPathComponent(path)
    }

    /// Own only the two keys in the explicit server table. Leave comments, arrays
    /// and other tables byte-for-byte intact, and refuse ambiguous input.
    private struct CodexConfig {
        var lines: [String] = []
        var header: Int?
        var keys: [String: (index: Int, comment: String)] = [:]
        var url: String?
        let newline: String

        init(_ data: Data) throws {
            let invalid = InstallationError.failures("Não foi possível editar config.toml com segurança. Arquivo preservado.")
            guard let text = String(data: data, encoding: .utf8) else { throw invalid }
            newline = text.contains("\r\n") ? "\r\n" : "\n"
            var inside = false
            var serversTable = false
            var inRootTable = true
            var multiline: String?
            var remaining = text[...]
            while !remaining.isEmpty {
                let end = remaining.firstIndex(where: \.isNewline).map { remaining.index(after: $0) } ?? remaining.endIndex
                let raw = remaining[..<end]
                remaining = remaining[end...]
                let index = lines.count
                lines.append(String(raw))
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if let delimiter = multiline {
                    if line.contains(delimiter) { multiline = nil }
                    continue
                }
                guard !line.isEmpty, !line.hasPrefix("#") else { continue }
                if line.hasPrefix("[") && line.contains("]") {
                    inRootTable = false
                    inside = line.wholeMatch(of: /^\[\s*["']?mcp_servers["']?\s*\.\s*["']?minibox["']?\s*\]\s*(?:#.*)?$/) != nil
                    serversTable = line.wholeMatch(of: /^\[\s*["']?mcp_servers["']?\s*\]\s*(?:#.*)?$/) != nil
                    if line.hasPrefix("[[mcp_servers.minibox]]") { throw invalid }
                    if inside {
                        guard header == nil else { throw invalid }
                        header = index
                    }
                    continue
                }
                guard let equals = line.firstIndex(of: "=") else { continue }
                let key = line[..<equals].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                if (inRootTable && key == "mcp_servers")
                    || (serversTable && key == "minibox")
                    || key.hasPrefix("mcp_servers.minibox.")
                    || key == "mcp_servers.minibox"
                {
                    throw invalid // An inline or dotted mcp_servers definition cannot safely be extended with [mcp_servers.minibox].
                }
                for delimiter in ["\"\"\"", "'''"] where value.hasPrefix(delimiter) {
                    if !value.dropFirst(3).contains(delimiter) { multiline = delimiter }
                }
                guard inside else { continue }
                if key == "url" || key == "bearer_token_env_var" {
                    guard keys[key] == nil,
                          let match = value.wholeMatch(of: /^["']([^"']*)["'](\s*(?:#.*)?)$/) else { throw invalid }
                    if key == "url" { url = String(match.1) }
                    keys[key] = (index, String(match.2))
                } else if key == "command" || key == "args" {
                    throw invalid
                }
            }
            guard multiline == nil else { throw invalid }
        }

        func merging(_ table: String) -> Data {
            var output = lines
            let block = table.components(separatedBy: "\n").map { $0 + newline }
            if let header {
                var additions = [String]()
                for (offset, key) in ["url", "bearer_token_env_var"].enumerated() {
                    let replacement = block.indices.contains(offset + 1) ? block[offset + 1] : ""
                    if let (index, comment) = keys[key] {
                        let line = replacement.trimmingCharacters(in: .newlines) + comment
                        output[index] = line.isEmpty ? "" : line + newline
                    } else if !replacement.isEmpty {
                        additions.append(replacement)
                    }
                }
                if output[header].last?.isNewline != true { output[header] += newline }
                output.insert(contentsOf: additions, at: header + 1)
            } else {
                if let last = output.last { output.append(last.last?.isNewline == true ? newline : newline + newline) }
                output += block
            }
            return Data(output.joined().utf8)
        }
    }

    // The App and CLI share ~/.gemini/config. Older IDE-only installs use ~/.gemini/antigravity.
    private func hasDirectory(_ path: String, baseHome: URL? = nil) -> Bool {
        let fd = open((baseHome ?? homeDirectory).appendingPathComponent(path).path,
                      O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    public func skillDirectory(for target: MiniBoxAgentTarget, baseHome: URL? = nil) -> String {
        if target == .antigravity, !hasDirectory(target.agentDirectory, baseHome: baseHome),
           hasDirectory(".gemini/antigravity", baseHome: baseHome) {
            return ".gemini/antigravity/skills/minibox-2way"
        }
        return target.relativeDirectory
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
            if hasDirectory(target.agentDirectory) { return true }
            switch target {
            case .claude: return executable("claude")
            case .codex: return executable("codex")
            case .cursor: return systemHome && fm.fileExists(atPath: "/Applications/Cursor.app")
            case .antigravity: return hasDirectory(".gemini/antigravity") || executable("agy")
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
        let maxBytes = max(65_536, Self.canonicalSkillMarkdown(serverPort: serverPort).utf8.count + 1024)
        return try readFile(directory, name: "SKILL.md", limit: maxBytes)
    }

    private func readFile(_ directory: Int32, name: String, limit: Int? = nil) throws -> Data? {
        guard try hasFile(directory, name: name) else { return nil }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw fileError() }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        if let limit { return try file.read(upToCount: limit) ?? Data() }
        return try file.readToEnd() ?? Data()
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
        let result = installDetected(excluding: excluded, mcpRequiresToken: nil)
        if !result.failures.isEmpty { throw InstallationError.failures(result.failures.joined(separator: "\n")) }
        return result.skillsInstalled
    }

    /// Silently refreshes ONLY already-installed, MiniBox-managed `SKILL.md` files that are behind the current release.
    /// Never installs on untouched agents, never touches unmanaged user files, and never follows symlinks.
    @discardableResult
    public func syncOutdatedManagedSkills(targets: [MiniBoxAgentTarget] = MiniBoxAgentTarget.agents) -> [MiniBoxAgentTarget] {
        var updated: [MiniBoxAgentTarget] = []
        for target in targets where inspectStatus(for: target) == .needsUpdate {
            if (try? install(target: target)) != nil {
                updated.append(target)
            }
        }
        return updated
    }

    /// Each write is atomic. A blocked skill or config never rolls back another successful write.
    public func installAndConfigureAllDetected(requiresToken: Bool) -> (skillsInstalled: Int, mcpConfigured: Int, failures: [String]) {
        installDetected(excluding: [], mcpRequiresToken: requiresToken)
    }

    private func installDetected(
        excluding excluded: Set<MiniBoxAgentTarget>, mcpRequiresToken: Bool?
    ) -> (skillsInstalled: Int, mcpConfigured: Int, failures: [String]) {
        var skills = 0, clients = 0
        var failures = [String]()
        for target in detectedTargets() where !excluded.contains(target) {
            if inspectStatus(for: target) != .installedCurrent {
                do {
                    try install(target: target)
                    skills += 1
                } catch { failures.append("\(target.name) · Skill — \(error.localizedDescription)") }
            }
            guard let requiresToken = mcpRequiresToken, target == .codex || target == .cursor else { continue }
            do {
                try configureMCPClient(for: target, requiresToken: requiresToken)
                clients += 1
            } catch { failures.append("\(target.name) · MCP — \(error.localizedDescription)") }
        }
        return (skills, clients, failures)
    }

    public func install(target: MiniBoxAgentTarget) throws {
        try withDirectory(target, create: true) { _, directory in
            if let existing = try readExistingSkill(directory), !Self.isMiniBoxManagedSkill(existing) {
                throw InstallationError.unmanagedFile
            }
            try replaceFile(directory, name: "SKILL.md", data: Data(Self.canonicalSkillMarkdown(serverPort: serverPort).utf8))
        }
    }

    private func replaceFile(_ directory: Int32, name: String, data: Data, mode: mode_t = 0o600) throws {
        // Atomic replacement relative to the pinned directory, even if an ancestor is renamed.
        let temporary = ".\(UUID().uuidString).tmp"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw fileError() }
        defer { unlinkat(directory, temporary, 0) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: data)
        if mode != 0o600 { guard fchmod(fd, mode) == 0 else { throw fileError() } }
        try file.close()
        guard renameat(directory, temporary, directory, name) == 0 else { throw fileError() }
    }

    private func fileMode(_ directory: Int32, name: String) -> mode_t? {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return info.st_mode & 0o777
    }

    // MARK: - Harness: listener and hooks (spec 2026-12-14 generation 5.1, section 4.7)

    /// The agent hosts whose hooks MiniBox manages. Claude Code gets the wake, context and
    /// Stop hooks; Codex gets only the Stop hook, because it has no asyncRewake.
    public enum HookHost: String, Sendable, CaseIterable {
        case claude, codex

        /// Relative to the home directory. Codex reads `$CODEX_HOME/hooks.json`, default `~/.codex`.
        public var settingsPath: String {
            switch self {
            case .claude: ".claude/settings.json"
            case .codex: ".codex/hooks.json"
            }
        }
    }

    public enum HarnessStatus: Sendable, Equatable {
        case installedCurrent, needsUpdate, notInstalled, symlinkRefused, inaccessible
    }

    public static let binRelativePath = ".minibox/bin"
    public static let listenerName = "minibox-listen"
    public static let hookName = "minibox-hook"
    /// Claude Code enforces `timeout` on asyncRewake hooks; minibox-hook stops its listener
    /// at 86,100 s, before this limit.
    public static let rewakeTimeoutSeconds = 86_400
    /// Every handler MiniBox writes runs this path, which is how uninstall finds only its own.
    static let hookMarker = "/\(binRelativePath)/\(hookName)"
    private static let bundledScripts = [(source: "minibox-listen.sh", name: listenerName),
                                         (source: "minibox-hook.sh", name: hookName)]

    public var binDirectory: URL { homeDirectory.appendingPathComponent(Self.binRelativePath) }
    public var listenerPath: String { binDirectory.appendingPathComponent(Self.listenerName).path }
    public var hookPath: String { binDirectory.appendingPathComponent(Self.hookName).path }

    /// The handlers MiniBox owns for one host, by hook event, in the order they are written.
    /// Shapes follow https://code.claude.com/docs/en/hooks and the Codex hooks page
    /// (https://learn.chatgpt.com/docs/hooks): event → matcher groups → command handlers.
    public static func hookHandlers(for host: HookHost, hookPath: String, serverPort: Int) -> [(event: String, handlers: [[String: Any]])] {
        let quoted = "'" + hookPath.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        let url = serverPort == 4789 ? "" : " --url http://127.0.0.1:\(serverPort)"
        func command(_ arguments: String, _ extra: [String: Any] = [:]) -> [String: Any] {
            ["type": "command", "command": "\(quoted) \(arguments)\(url)"].merging(extra) { _, new in new }
        }
        switch host {
        case .claude:
            return [
                ("SessionStart", [command("context", ["timeout": 10])]),
                ("UserPromptSubmit", [command("context", ["timeout": 10])]),
                ("Stop", [
                    // asyncRewake wakes an idle session on exit 2; async keeps a client that
                    // does not know asyncRewake from running the long poll in the foreground.
                    command("rewake", ["async": true, "asyncRewake": true, "timeout": rewakeTimeoutSeconds]),
                    command("stop --agent claude --wait-listener 3", ["timeout": 15])
                ])
            ]
        case .codex:
            return [("Stop", [command("stop --agent codex", ["timeout": 15])])]
        }
    }

    private static func isMiniBoxHandler(_ handler: Any) -> Bool {
        ((handler as? [String: Any])?["command"] as? String)?.contains(hookMarker) == true
    }

    /// Merges MiniBox's handlers into a settings document, or removes them when `install` is false.
    /// Other keys, events, groups and handlers are kept. A handler MiniBox wrote before is
    /// replaced in place, so a second run changes nothing. Returns nil when nothing changes.
    public static func mergingHooks(
        into existing: Data?, host: HookHost, hookPath: String, serverPort: Int, install: Bool
    ) throws -> Data? {
        let invalid = InstallationError.failures("Formato de \(host.settingsPath) inválido. Arquivo preservado.")
        // A file that is not UTF-8 is refused, never read as empty and overwritten.
        if let existing, !existing.isEmpty, String(data: existing, encoding: .utf8) == nil { throw invalid }
        let text = existing.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let original: [String: Any]
        if text.isEmpty {
            original = [:]
        } else {
            guard let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw invalid }
            original = parsed
        }
        var root = original
        guard var hooks = (root["hooks"] ?? [String: Any]()) as? [String: Any] else { throw invalid }
        var firstRemoved: [String: Int] = [:]
        var removedAny = false
        for (event, value) in hooks {
            guard let groups = value as? [Any] else { continue }
            var kept: [Any] = []
            var removedHere = false
            for group in groups {
                guard var dictionary = group as? [String: Any], let handlers = dictionary["hooks"] as? [Any],
                      handlers.contains(where: isMiniBoxHandler) else {
                    kept.append(group)
                    continue
                }
                removedAny = true
                removedHere = true
                if firstRemoved[event] == nil { firstRemoved[event] = kept.count }
                let others = handlers.filter { !isMiniBoxHandler($0) }
                if !others.isEmpty {
                    dictionary["hooks"] = others
                    kept.append(dictionary)
                }
            }
            if removedHere { hooks[event] = kept.isEmpty ? nil : kept }
        }
        if install {
            for (event, handlers) in hookHandlers(for: host, hookPath: hookPath, serverPort: serverPort) {
                if hooks[event] != nil && !(hooks[event] is [Any]) { throw invalid }
                var groups = hooks[event] as? [Any] ?? []
                let group: [String: Any] = ["hooks": handlers]
                groups.insert(group, at: min(firstRemoved[event] ?? groups.count, groups.count))
                hooks[event] = groups
            }
        }
        if hooks.isEmpty && (removedAny || root["hooks"] == nil) {
            root["hooks"] = nil
        } else {
            root["hooks"] = hooks
        }
        guard !NSDictionary(dictionary: root).isEqual(to: original) else { return nil }
        var data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        return data
    }

    private func bundledScript(_ source: String) throws -> Data {
        guard let directory = resourceDirectory,
              let data = try? Data(contentsOf: directory.appendingPathComponent(source)), !data.isEmpty else {
            throw InstallationError.failures("\(source) não está no pacote do MiniBox.")
        }
        return data
    }

    /// Installs `~/.minibox/bin/minibox-listen` and `~/.minibox/bin/minibox-hook` (mode 755).
    /// Rewrites a file only when its bytes or mode differ.
    @discardableResult
    public func installListenerTools() throws -> URL {
        let scripts = try Self.bundledScripts.map { (name: $0.name, data: try bundledScript($0.source)) }
        try withDirectory(.claude, relativePath: Self.binRelativePath, create: true) { _, directory in
            for script in scripts {
                if try readFile(directory, name: script.name) == script.data,
                   fileMode(directory, name: script.name) == 0o755 { continue }
                try replaceFile(directory, name: script.name, data: script.data, mode: 0o755)
            }
        }
        return binDirectory.appendingPathComponent(Self.listenerName)
    }

    /// Removes the two scripts MiniBox installed. Other files in `~/.minibox/bin` stay.
    public func uninstallListenerTools() throws {
        do {
            try withDirectory(.claude, relativePath: Self.binRelativePath, create: false) { _, directory in
                for script in Self.bundledScripts where try hasFile(directory, name: script.name) {
                    guard unlinkat(directory, script.name, 0) == 0 else { throw fileError() }
                }
            }
        } catch POSIXError.ENOENT { return }
    }

    /// A folder's own hooks. Claude Code reads this file only for sessions opened in that folder,
    /// and treats it as personal, outside the project's shared settings.
    public static let folderSettingsPath = ".claude/settings.local.json"

    /// The settings file for the host, or for one folder. Only Claude Code reads hooks per folder.
    private func hookFile(_ host: HookHost, folder: URL?) throws -> (target: MiniBoxAgentTarget, directory: String, name: String) {
        let path: String
        let target: MiniBoxAgentTarget
        if let folder {
            guard host == .claude else { throw InstallationError.failures("O Codex só aceita ganchos para todas as pastas.") }
            path = Self.folderSettingsPath
            target = .workspace(folder)
        } else {
            path = host.settingsPath
            target = .claude
        }
        return (target, (path as NSString).deletingLastPathComponent, (path as NSString).lastPathComponent)
    }

    /// Writes MiniBox's handlers into the host's settings, or into one folder's, keeping everything else.
    public func installHooks(for host: HookHost, folder: URL? = nil) throws {
        try editHooks(for: host, folder: folder, install: true)
    }

    /// Removes only the handlers MiniBox wrote. Missing settings, or a missing folder, are not an error.
    public func uninstallHooks(for host: HookHost, folder: URL? = nil) throws {
        do { try editHooks(for: host, folder: folder, install: false) } catch POSIXError.ENOENT { return }
    }

    /// The listener, the hook script and the host's hooks, together.
    public func installHarness(for host: HookHost) throws {
        try installListenerTools()
        try installHooks(for: host)
    }

    /// Removes the host's handlers, and the two scripts once no other host still runs them.
    /// Idempotent: a second call finds nothing to remove and writes nothing.
    public func uninstallHarness(for host: HookHost) throws {
        try uninstallHooks(for: host)
        guard !HookHost.allCases.contains(where: { $0 != host && hasHooks(for: $0) }) else { return }
        try uninstallListenerTools()
    }

    /// Whether the host's settings hold at least one MiniBox handler. A missing file holds none.
    public func hasHooks(for host: HookHost, folder: URL? = nil) -> Bool {
        let settings: Data?
        do {
            let file = try hookFile(host, folder: folder)
            settings = try withDirectory(file.target, relativePath: file.directory, create: false) { _, directory in
                try readFile(directory, name: file.name)
            }
        } catch { return false }
        return (try? Self.mergingHooks(into: settings, host: host, hookPath: hookPath,
                                       serverPort: serverPort, install: false)) != nil
    }

    private func editHooks(for host: HookHost, folder: URL?, install: Bool) throws {
        let file = try hookFile(host, folder: folder)
        let name = file.name
        try withDirectory(file.target, relativePath: file.directory, create: install) { _, directory in
            let existing = try readFile(directory, name: name)
            if existing == nil && !install { return }
            guard let updated = try Self.mergingHooks(into: existing, host: host, hookPath: hookPath,
                                                      serverPort: serverPort, install: install) else { return }
            guard try readFile(directory, name: name) == existing else {
                throw InstallationError.failures("Arquivo alterado durante a configuração. Tente novamente.")
            }
            try replaceFile(directory, name: name, data: updated, mode: fileMode(directory, name: name) ?? 0o600)
        }
    }

    /// `installedCurrent` only when both scripts match the bundle (mode 755) and every MiniBox
    /// handler for the host is present and current. `notInstalled` when neither part exists.
    public func inspectHarness(for host: HookHost) -> HarnessStatus {
        func missingIsEmpty<T>(_ empty: T, _ body: () throws -> T) throws -> T {
            do { return try body() } catch POSIXError.ENOENT { return empty }
        }
        do {
            let scripts = Self.bundledScripts.map { (name: $0.name, data: try? bundledScript($0.source)) }
            let installed: [(Data, mode_t?, Data?)] = try missingIsEmpty([]) {
                try withDirectory(.claude, relativePath: Self.binRelativePath, create: false) { _, directory in
                    try scripts.compactMap { script in
                        try readFile(directory, name: script.name).map { ($0, fileMode(directory, name: script.name), script.data) }
                    }
                }
            }
            let scriptsCurrent = installed.count == scripts.count
                && installed.allSatisfy { data, mode, bundled in mode == 0o755 && (bundled == nil || bundled == data) }
            let path = host.settingsPath
            let settings: Data? = try missingIsEmpty(nil) {
                try withDirectory(.claude, relativePath: (path as NSString).deletingLastPathComponent,
                                  create: false) { _, directory in
                    try readFile(directory, name: (path as NSString).lastPathComponent)
                }
            }
            let hooksMissing = try Self.mergingHooks(into: settings, host: host, hookPath: hookPath,
                                                     serverPort: serverPort, install: true) != nil
            let hooksPresent = try Self.mergingHooks(into: settings, host: host, hookPath: hookPath,
                                                     serverPort: serverPort, install: false) != nil
            if installed.isEmpty && !hooksPresent { return .notInstalled }
            return scriptsCurrent && !hooksMissing ? .installedCurrent : .needsUpdate
        } catch InstallationError.symlinkRefused { return .symlinkRefused }
        catch { return .inaccessible }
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

    private func hasFile(_ directory: Int32, name: String) throws -> Bool {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return false }
            throw fileError()
        }
        if info.st_mode & S_IFMT == S_IFLNK { throw InstallationError.symlinkRefused }
        guard info.st_mode & S_IFMT == S_IFREG else { throw InstallationError.invalidFile }
        return true
    }

    // Hold the parent and leaf descriptors for reads, replacements and non-recursive cleanup.
    private func withDirectory<T>(
        _ target: MiniBoxAgentTarget, baseHome: URL? = nil, relativePath: String? = nil, create: Bool,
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
        for part in (relativePath ?? skillDirectory(for: target, baseHome: baseHome)).split(separator: "/") {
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
