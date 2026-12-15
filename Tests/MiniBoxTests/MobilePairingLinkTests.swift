import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

@MainActor @Suite("Mobile pairing link and browser page")
struct MobilePairingLinkTests {
    private let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        .appendingPathComponent("mobile-link-\(UUID())")

    private func decode(_ link: String) throws -> [String: Any] {
        let prefix = "minibox-mobile://pair?p="
        #expect(link.hasPrefix(prefix))
        var packed = String(link.dropFirst(prefix.count))
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while packed.count % 4 != 0 { packed += "=" }
        let data = try #require(Data(base64Encoded: packed))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("The QR opens the app with the same offer, and the manual code is the secret with spaces")
    func linkCarriesTheOffer() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let pairing = TickerMobilePairingStore(
            storage: MiniBoxProtectedSecretStore(directoryURL: root.appendingPathComponent("devices")))
        let origin = "https://mac.example.ts.net:8443"
        try pairing.beginPairing(origin: origin)
        let session = try #require(pairing.session)
        let qr = try #require(JSONSerialization.jsonObject(with: session.qr) as? [String: Any])
        let fromLink = try decode(session.link)
        #expect(fromLink["pairing_secret"] as? String == qr["pairing_secret"] as? String)
        #expect(fromLink["short_code"] as? String == session.code)
        #expect(session.origin == origin)
        let secret = try #require(qr["pairing_secret"] as? String)
        #expect(session.manualCode.filter { !$0.isWhitespace } == secret)
        #expect(!session.link.contains(" "))
    }

    @Test("Grouping keeps base64url dashes and underscores intact")
    func groupedKeepsDashes() {
        let secret = "ab-d_fgh-jkl"
        let grouped = TickerMobilePairingStore.Session.grouped(secret)
        #expect(grouped == "ab-d _fgh -jkl")
        #expect(grouped.filter { !$0.isWhitespace } == secret)
    }

    @Test("A browser gets a plain page with no data; the app API is unchanged")
    func browserPage() async {
        let store = TickerStore(storageURL: root.appendingPathComponent("board.json"))
        let hub = TickerMobileOperatorServer(
            store: store,
            pairing: .init(storage: MiniBoxProtectedSecretStore(directoryURL: root.appendingPathComponent("devices"))))
        defer { hub.stop(); try? FileManager.default.removeItem(at: root) }
        let html = "text/html,application/xhtml+xml,*/*;q=0.8"
        let page = await hub.handle(.init(method: "GET", path: "/", headers: ["Accept": html, "Cookie": "x=1"],
                                          body: Data()))
        #expect(page.statusCode == 200)
        #expect(page.contentType.hasPrefix("text/html"))
        #expect(page.extraHeaders["Cache-Control"] == "no-store")
        let text = String(decoding: page.body, as: UTF8.self)
        #expect(text.contains("app Veto para iPhone"))
        #expect(!text.contains("bearer") && !text.contains("<script"))
        let api = await hub.handle(.init(method: "GET", path: "/api/items", headers: ["Accept": html], body: Data()))
        #expect(api.statusCode != 200)
        let post = await hub.handle(.init(method: "POST", path: "/", headers: ["Accept": html], body: Data()))
        #expect(post.statusCode != 200)
    }
}
