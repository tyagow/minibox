import CryptoKit
import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

@MainActor @Suite("Mobile operator hub")
struct MobileOperatorHubTests {
    typealias JSON = [String: Any]
    private let root: URL
    private let storage: MiniBoxProtectedSecretStore
    private let store: TickerStore
    private let hub: TickerMobileOperatorServer
    private let key = P256.Signing.PrivateKey()
    private let origin = "https://mac.example.ts.net:8443"

    init() {
        root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent("mobile-\(UUID())")
        storage = MiniBoxProtectedSecretStore(directoryURL: root.appendingPathComponent("devices"))
        store = TickerStore(storageURL: root.appendingPathComponent("board.json"))
        hub = TickerMobileOperatorServer(store: store, pairing: .init(storage: storage))
    }

    private func cleanup() {
        hub.stop()
        try? FileManager.default.removeItem(at: root)
    }

    private func json(_ bytes: Data) throws -> JSON {
        try #require(JSONSerialization.jsonObject(with: bytes) as? JSON)
    }

    private func call(_ path: String, _ token: String = "", _ body: JSON? = nil, method: String = "POST",
                      status: Int = 200) async throws -> JSON {
        let data = try body.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
        let result = await hub.handle(.init(method: body == nil ? "GET" : method, path: path,
                                            headers: ["Authorization": "Bearer " + token], body: data))
        #expect(result.statusCode == status, "\(path) got \(result.statusCode)")
        return try json(result.body)
    }

    private func enrollment(now: Date = Date()) throws -> JSON {
        try hub.pairing.beginPairing(origin: origin, now: now)
        let session = try #require(hub.pairing.session)
        let qr = try json(session.qr)
        #expect(session.code.count == 6 && session.expiresAt.timeIntervalSince(now) == 90)
        #expect(qr["short_code"] as? String == session.code)
        return ["device_name": "iPhone", "pairing_secret": try #require(qr["pairing_secret"] as? String),
                "public_key_der_base64": key.publicKey.derRepresentation.base64EncodedString()]
    }

    private func pair() async throws -> String {
        let result = try await call("/api/pair", "", enrollment())
        return try #require(result["bearer_token"] as? String)
    }

    private func row(_ token: String, _ id: UUID, archived: Bool = false) async throws -> JSON {
        let snapshot = try await call("/api/items", token)
        let rows = try #require(snapshot[archived ? "archived" : "active"] as? [JSON])
        return try #require(rows.first(where: { $0["id"] as? String == id.uuidString }))
    }

    @Test("Enrollment is single-use, rate-limited, digest-only, scoped and revocable")
    func enrollmentSecurity() async throws {
        defer { cleanup() }
        #expect(hub.status == .stopped)
        _ = try await call("/api/pair", "", enrollment(now: Date().addingTimeInterval(-91)), status: 401)
        var body = try enrollment()
        var bad = body
        bad["pairing_secret"] = "wrong"
        for _ in 0..<5 { _ = try await call("/api/pair", "", bad, status: 401) }
        _ = try await call("/api/pair", "", body, status: 429)
        body = try enrollment()
        bad = body
        bad["public_key_der_base64"] = Data([1]).base64EncodedString()
        _ = try await call("/api/pair", "", bad, status: 400)
        body["requested_scopes"] = ["radar.read"]
        let result = try await call("/api/pair", "", body)
        let token = try #require(result["bearer_token"] as? String)
        #expect(Data(base64Encoded: token)?.count == 32)
        _ = try await call("/api/pair", "", body, status: 401)
        let record = try #require(storage.read(service: "com.tiago.minibox.mobile", account: "hub-v1"))
        #expect(!record.contains(token) && record.contains(MiniBoxContextVault.sha256Hex(token)))
        let loaded = TickerMobilePairingStore(storage: storage)
        let device = try loaded.authenticate("Bearer " + token)
        #expect(loaded.hubID == hub.pairing.hubID)
        #expect(throws: MobileFailure.unauthorized) { try loaded.authenticate("Bearer " + token, now: device.expiresAt) }
        let item = try #require(store.post(text: "Compartilhado"))
        store.history.append(card: item.id.uuidString, agent: item.conversationAgent, turn: .init(role: .human, text: "Privado"))
        let evidence = try await call("/api/items/\(item.id)/evidence", token)
        #expect((evidence["thread_messages"] as? [JSON])?.compactMap { $0["text"] as? String } == ["Compartilhado"])
        _ = try await call("/api/items/\(item.id)/chat", token, [:], status: 403)
        _ = try await call("/api/items/\(UUID())/archive", token, [:], method: "PUT", status: 403)
        let browser = await hub.handle(.init(method: "GET", path: "/api/items",
            headers: ["Origin": "null", "Authorization": "Bearer " + token]))
        #expect(browser.statusCode == 403)
        try hub.revoke(device.id)
        _ = try await call("/api/items", token, status: 401)
        #expect(TickerMobilePairingStore(storage: storage).devices.isEmpty)
    }

    @Test("Snapshot and evidence agree, only active mock bytes are available, archive is conditional and reversible")
    func board() async throws {
        defer { cleanup() }
        let token = try await pair()
        let markup = "<h1>Mock</h1>"
        let mock = try TickerVisualMockIngestion().ingest(raw: ["variants": [["id": "a", "label": "A", "html": markup]]])
        let item = try #require(store.post(text: "Update", details: "Prova", fullContent: "Prova", visual: .init(visualMock: mock)))
        let active = try await row(token, item.id)
        let revision = try #require(active["revision"] as? String)
        let path = "/api/items/\(item.id)"
        let evidence = try await call(path + "/evidence", token)
        #expect(evidence["canonical_body"] as? String == "Prova")
        #expect(evidence["body_digest"] as? String == MiniBoxContextVault.sha256Hex("Prova"))
        #expect(evidence["revision"] as? String == revision)
        let manifest = try #require(active["visual_mock"] as? JSON)
        let variant = try #require((manifest["variants"] as? [JSON])?.first)
        #expect(variant["sha256"] as? String == MiniBoxContextVault.sha256Hex(markup))
        #expect(variant["html"] == nil && variant["stored_path"] == nil)
        let assets = "/api/previews/\(item.id)/assets/"
        let request = TickerHTTPRequest(method: "GET", path: assets + "a", headers: ["Authorization": "Bearer " + token])
        let asset = await hub.handle(request)
        #expect(asset.body == Data(markup.utf8))
        _ = try await call(assets + "unknown", token, status: 404)
        _ = try await call(assets + "%2e%2e%2fprivate", token, status: 404)
        let archive: JSON = ["archived": true, "operation_id": UUID().uuidString, "expected_revision": revision]
        _ = try await call(path + "/archive", token, archive, method: "PUT")
        #expect(store.items.isEmpty && store.archivedItems.first?.id == item.id)
        let replay = try await call(path + "/archive", token, archive, method: "PUT")
        #expect(replay["idempotent"] as? Bool == true)
        _ = try await call(assets + "a", token, status: 404)
        let history = try await row(token, item.id, archived: true)
        var restore: JSON = ["archived": false, "operation_id": UUID().uuidString, "expected_revision": revision]
        _ = try await call(path + "/archive", token, restore, method: "PUT", status: 409)
        restore["expected_revision"] = history["revision"]
        restore["operation_id"] = UUID().uuidString
        _ = try await call(path + "/archive", token, restore, method: "PUT")
        #expect(store.items.first?.id == item.id && store.archivedItems.isEmpty)
        let turn: JSON = ["id": UUID().uuidString, "role": "question", "text": "Posso revisar depois?",
                          "timestamp": Date().ISO8601Format()]
        _ = try await call(path + "/chat", token, turn)
        _ = try await call(path + "/chat", token, turn)
        let updated = try await call(path + "/evidence", token)
        let turns = try #require(updated["thread_messages"] as? [JSON])
        #expect(turns.filter { $0["role"] as? String == "question" }.count == 1)
        #expect(updated["revision"] as? String != revision)
        #expect(updated["body_digest"] as? String == evidence["body_digest"] as? String)
    }

    private func question() throws -> TickerItem {
        try #require(store.post(text: "Escolha", interaction: .init(actions: [
            .init(id: "yes", label: "Sim"), .init(id: "no", label: "Não")
        ])))
    }

    private func signed(_ token: String, item: TickerItem, action: String, raw: Bool = false, pins: [JSON]? = nil) async throws -> JSON {
        let card = try await row(token, item.id)
        let name = try #require(card["interaction_id"] as? String)
        var command: JSON = ["action_id": action, "operation_id": UUID().uuidString,
                             "expected_revision": card["revision"] as Any, "expected_round_hash": card["round_hash"] as Any]
        var payload: JSON = ["action_id": action, "input_text": "ok"]
        payload["visual_pins"] = pins
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        command["payload_sha256"] = MiniBoxContextVault.sha256Hex(String(decoding: data, as: UTF8.self))
        let challenge = try await call("/api/interactions/\(name)/challenge", token, command)
        let encoded = try #require(challenge["canonical_bytes_to_sign_base64"] as? String)
        let bytes = try #require(Data(base64Encoded: encoded))
        let nonce = try #require(challenge["nonce_base64"] as? String)
        #expect(bytes.suffix(32).base64EncodedString() == nonce)
        let signature = try key.signature(for: bytes)
        command["signature_base64"] = (raw ? signature.rawRepresentation : signature.derRepresentation).base64EncodedString()
        command["challenge_id"] = challenge["challenge_id"]
        command["payload_sha256"] = nil
        command.merge(payload) { _, value in value }
        return command
    }

    @Test("Signed one-shot decisions serialize with the actual HUD draft and survive reconnect")
    func decisions() async throws {
        defer { cleanup() }
        let token = try await pair()
        let item = try question()
        let interaction = try #require(item.interaction?.interactionID)
        let path = "/api/interactions/\(interaction)/respond"
        let current = try await row(token, item.id)
        _ = try await call("/api/items/\(item.id)/archive", token, [
            "archived": true, "operation_id": UUID().uuidString, "expected_revision": current["revision"] as Any
        ], method: "PUT", status: 409)
        let valid = try await signed(token, item: item, action: "yes")
        var forged = valid
        forged["signature_base64"] = Data(repeating: 0, count: 64).base64EncodedString()
        _ = try await call(path, token, forged, status: 403)
        _ = try await call(path, token, valid, status: 403)
        var changed = try await signed(token, item: item, action: "yes")
        changed["input_text"] = "alterado"
        _ = try await call(path, token, changed, status: 403)
        let stale = try await signed(token, item: item, action: "yes")
        _ = store.updateInteraction(interactionID: interaction) {
            $0.threadMessages.append(.init(role: .agent, author: "Agent", text: "Nova rodada"))
        }
        _ = try await call(path, token, stale, status: 409)
        let live = try #require(store.item(interactionID: interaction))
        let draft = store.decisions.draft(for: live)
        let winner = try await signed(token, item: live, action: "yes", raw: true)
        let other = try await signed(token, item: live, action: "no")
        let receipt = try await call(path, token, winner)
        let response = try #require(store.item(interactionID: interaction)?.interaction?.response)
        #expect(receipt["response_id"] as? String == response.id.uuidString)
        #expect(response.inputText == "ok" && response.actionID == "yes")
        #expect(TickerResponseInboxStore(board: store).contains(response.id.uuidString, itemID: item.id))
        #expect(store.decisions.commit(draft, actionID: "no", explicitClick: true, store: store) == nil)
        _ = try await call(path, token, other, status: 409)
        let replay = try await call(path, token, winner)
        #expect(replay["response_id"] as? String == response.id.uuidString)
        var reuse = winner
        reuse["input_text"] = "changed"
        _ = try await call(path, token, reuse, status: 409)
        let op = try #require(winner["operation_id"] as? String)
        let restarted = TickerMobileOperatorServer(store: store, pairing: .init(storage: storage))
        let result = await restarted.handle(.init(method: "GET", path: "/api/operations/" + op, headers: ["Authorization": "Bearer " + token]))
        #expect(try json(result.body)["status"] as? String == "accepted")
        let otherDevice = try await pair()
        let hidden = try await call("/api/operations/" + op, otherDevice)
        #expect(hidden["status"] as? String == "unknown")
        let second = try question()
        let lost = try await signed(token, item: second, action: "no")
        let mac = store.decisions.commit(store.decisions.draft(for: second), actionID: "yes", explicitClick: true, store: store)
        guard case .committed = mac else { Issue.record("Mac failed to commit"); return }
        let name = try #require(second.interaction?.interactionID)
        _ = try await call("/api/interactions/\(name)/respond", token, lost, status: 409)

        let stream = UUID()
        let remote = try #require(store.post(text: "Remote", streamID: stream, interaction: .init(
            ownerPrincipalID: "stream:\(stream)", actions: [.init(id: "yes", label: "Sim")])))
        let remoteName = try #require(remote.interaction?.interactionID)
        let remoteAnswer = try await signed(token, item: remote, action: "yes")
        store.decisions.draft(for: remote).isSendingRemote = true
        _ = try await call("/api/interactions/\(remoteName)/respond", token, remoteAnswer, status: 409)
    }

    @Test("Mobile mock pins stay local even if a signed remote answer includes them")
    func remotePins() async throws {
        defer { cleanup() }
        let token = try await pair()
        let stream = UUID()
        let mock = try TickerVisualMockIngestion().ingest(raw: ["allow_pins": true,
            "variants": [["id": "a", "label": "A", "html": "<p>Mock</p>"]]])
        let item = try #require(store.post(text: "Remote", visual: .init(visualMock: mock), streamID: stream,
            interaction: .init(ownerPrincipalID: "stream:\(stream)", actions: [.init(id: "yes", label: "Sim")])))
        let card = try await row(token, item.id)
        #expect((card["visual_mock"] as? JSON)?["allow_pins"] as? Bool == false)
        let name = try #require(item.interaction?.interactionID)
        // A regression reaches the busy gate (409) without contacting a stream.
        store.decisions.draft(for: item).isSendingRemote = true
        let answer = try await signed(token, item: item, action: "yes", pins: [["variant_id": "a", "comment": "Private"]])
        _ = try await call("/api/interactions/\(name)/respond", token, answer, status: 422)
        #expect(store.item(interactionID: name)?.interaction?.response == nil)
    }

    @Test("Loopback HTTP and SSE deliver content-free resets and board changes")
    func socket() async throws {
        defer { cleanup() }
        let token = try await pair()
        var port = 0
        for _ in 0..<6 {
            let candidate = Int.random(in: 50000...62000)
            hub.start(port: candidate)
            for _ in 0..<150 where !hub.status.isRunning {
                if case .failed = hub.status { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            if hub.status == .running(port: candidate, external: false) {
                port = candidate
                break
            }
            hub.stop()
        }
        try #require(hub.status == .running(port: port, external: false))
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 600
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let base = URL(string: "http://127.0.0.1:\(port)/api/")!
        var request = URLRequest(url: base.appendingPathComponent("v1/capabilities"))
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)
        #expect(http.value(forHTTPHeaderField: "X-MiniBox-Protocol-Generation") == String(MiniBoxCapabilityRegistry.currentGeneration))
        #expect(http.value(forHTTPHeaderField: "Access-Control-Allow-Headers") == nil)
        request.url = base.appendingPathComponent("events/stream")
        request.setValue("old", forHTTPHeaderField: "Last-Event-ID")
        let (bytes, _) = try await session.bytes(for: request)
        var lines = bytes.lines.makeAsyncIterator()
        func nextSSELine() async throws -> String? {
            while let line = try await lines.next() {
                if line.isEmpty || line.hasPrefix(":") { continue }
                return line
            }
            return nil
        }
        _ = try await nextSSELine()
        let reset = try await nextSSELine()
        #expect(reset == "event: reset")
        let empty = try await nextSSELine()
        #expect(empty == "data: {}")
        let item = try #require(store.post(text: "Private"))
        let id = try await nextSSELine()
        #expect(id?.hasPrefix("id: ") == true)
        let change = try await nextSSELine()
        let data = try await nextSSELine()
        #expect(change == "event: board.changed" && data == "data: {}")
        _ = store.archive(id: item.id)
        _ = try await nextSSELine()
        let archive = try await nextSSELine()
        #expect(archive == "event: board.changed")
        let history = try await row(token, item.id, archived: true)
        #expect(history["archived_at"] is String)
    }

    // MARK: Archive never blocked by a question that cannot be answered (MiniBoxArchivePolicy)

    private func archiveCall(_ token: String, _ item: TickerItem, confirmed: Bool? = nil, status: Int) async throws {
        let current = try await row(token, item.id)
        var body: JSON = ["archived": true, "operation_id": UUID().uuidString, "expected_revision": current["revision"] as Any]
        body["confirmed_open_question"] = confirmed
        _ = try await call("/api/items/\(item.id)/archive", token, body, method: "PUT", status: status)
    }

    @Test("Expired, answered, cancelled and option-less rounds archive without choosing anything")
    func unanswerableRoundsArchive() async throws {
        defer { cleanup() }
        let token = try await pair()
        let expired = try #require(store.post(text: "Expirou", interaction: .init(
            expiresAt: Date().addingTimeInterval(-60), actions: [.init(id: "yes", label: "Sim")])))
        let empty = try #require(store.post(text: "Sem opções", interaction: .init(actions: [])))
        let emptySheet = try #require(store.post(text: "Folha vazia", interaction: .init(
            actions: [.init(id: "submit", label: "Enviar")], decisionSheet: .init(items: []))))
        let answered = try #require(store.post(text: "Respondida", interaction: .init(
            status: .responded, actions: [.init(id: "yes", label: "Sim")])))
        let cancelled = try #require(store.post(text: "Cancelada", interaction: .init(
            status: .cancelled, actions: [.init(id: "yes", label: "Sim")])))
        let expected: [(TickerItem, String)] = [(expired, "expired"), (empty, "noOptions"), (emptySheet, "noOptions"),
                                                (answered, "closed"), (cancelled, "closed")]
        for (item, question) in expected {
            let current = try await row(token, item.id)
            #expect(current["archive_question"] as? String == question, "\(item.text)")
            try await archiveCall(token, item, status: 200)
            #expect(store.archivedItems.contains { $0.id == item.id }, "\(item.text)")
        }
        #expect(store.items.isEmpty)
    }

    @Test("An open, answerable round asks for confirmation but is never impossible to archive")
    func answerableRoundNeedsConfirmation() async throws {
        defer { cleanup() }
        let token = try await pair()
        let item = try question()
        #expect(try await row(token, item.id)["archive_question"] as? String == "answerable")
        try await archiveCall(token, item, status: 409)
        try await archiveCall(token, item, confirmed: false, status: 409)
        #expect(store.items.first?.id == item.id)
        try await archiveCall(token, item, confirmed: true, status: 200)
        #expect(store.archivedItems.first?.id == item.id && store.items.isEmpty)
    }

    @Test("A device that may not answer sees the round as option-less and can archive it")
    func readOnlyDeviceArchivesOpenRound() async throws {
        defer { cleanup() }
        var body = try enrollment()
        body["requested_scopes"] = ["radar.read", "archive.write"]
        let result = try await call("/api/pair", "", body)
        let token = try #require(result["bearer_token"] as? String)
        let item = try question()
        let current = try await row(token, item.id)
        #expect((current["actions"] as? [JSON])?.isEmpty == true)
        #expect(current["archive_question"] as? String == "noOptions")
        try await archiveCall(token, item, status: 200)
        #expect(store.archivedItems.first?.id == item.id)
    }

    @Test("Batch archive keeps only rounds that can still be answered")
    func batchArchiveSkipsOnlyAnswerableRounds() throws {
        defer { cleanup() }
        let open = try question()
        let expired = try #require(store.post(text: "Expirou", interaction: .init(
            expiresAt: Date().addingTimeInterval(-60), actions: [.init(id: "yes", label: "Sim")])))
        let emptySheet = try #require(store.post(text: "Folha vazia", interaction: .init(
            actions: [.init(id: "submit", label: "Enviar")], decisionSheet: .init(items: []))))
        let archived = Set(store.archiveCompletedAndRead().map(\.id))
        #expect(archived == [expired.id, emptySheet.id])
        #expect(store.items.map(\.id) == [open.id])
    }
}
