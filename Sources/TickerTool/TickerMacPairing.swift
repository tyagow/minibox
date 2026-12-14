import Foundation
import MiniBoxCore

/// Only the short-lived challenge is displayed. The pasted command contains no credential.
public struct TickerMacPairing: Sendable {
    public let name: String
    public let host: String
    public let code: String
    public let expires: Date
    var attempts = 0
    public var base: String { "https://\(host):14789" }

    init?(name: String, host: String, now: Date) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80,
              let host = MiniBoxAgentSkillInstaller.tailscaleHostname(host) else { return nil }
        self.name = clean
        self.host = host
        code = String(Int.random(in: 10_000_000...99_999_999))
        expires = now.addingTimeInterval(300)
    }

    public var setup: String {
        """
        /usr/bin/swift - <<'VETO_PAIR'
        import Foundation
        import Security
        final class NoRedirect: NSObject, URLSessionTaskDelegate {
            func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
                completionHandler(nil)
            }
        }
        func show(_ text: String) { FileHandle.standardOutput.write(Data((text + "\\n").utf8)) }
        func stop(_ text: String) -> Never { show(text); exit(1) }
        guard let input = getpass("Código do Radar: ") else { stop("Código ausente.") }
        var request = URLRequest(url: URL(string: "\(base)/api/v1/pair/mac")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["code": String(cString: input)])
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let body = try? JSONDecoder().decode([String:String].self, from: data),
              let token = body["token"] else { stop("Confira o código e a conexão com o Radar.") }
        let key: [String:Any] = [kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:"com.tiago.veto.radar", kSecAttrAccount as String:"\(host)"]
        var entry = key
        entry[kSecValueData as String] = Data(token.utf8)
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(entry as CFDictionary, nil)
        let update = [kSecValueData as String:Data(token.utf8)]
        guard status == errSecSuccess || (status == errSecDuplicateItem && SecItemUpdate(key as CFDictionary, update as CFDictionary) == errSecSuccess)
            else { stop("Falha no Chaves. Revogue este Mac no Radar e tente de novo.") }
        show("Salvo no Chaves. Endereço do Radar: \(base)/mcp")
        show("No Codex, execute uma vez: codex mcp add minibox --url \(base)/mcp --bearer-token-env-var MINIBOX_TOKEN")
        show(#"Para abrir o Codex: MINIBOX_TOKEN="$(/usr/bin/security find-generic-password -s com.tiago.veto.radar -a \(host) -w)" codex"#)
        VETO_PAIR
        """
    }
}
