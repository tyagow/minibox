import Foundation
import Testing
@testable import TickerTool

/// A relaunch must never empty the board because one card cannot be read.
@MainActor
@Suite("Ticker board load safety", .serialized)
struct TickerBoardLoadSafetyTests {
    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("board-load-\(UUID().uuidString)", isDirectory: true)
    }

    /// Appends one card this build cannot decode to the saved items array.
    private func corrupt(_ url: URL) throws {
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        let broken: [String: Any] = ["id": 42, "text": ["not": "a string"]]
        let rewritten: Any
        if var items = object as? [Any] {
            items.append(broken)
            rewritten = items
        } else if var board = object as? [String: Any], var items = board["items"] as? [Any] {
            items.append(broken)
            board["items"] = items
            rewritten = board
        } else {
            Issue.record("Unexpected board shape")
            return
        }
        try JSONSerialization.data(withJSONObject: rewritten).write(to: url)
    }

    @Test("One unreadable card keeps every readable card and preserves the original file")
    func oneBadCardKeepsTheRest() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("ticker-board.json")
        let first = TickerStore(storageURL: url)
        _ = first.post(text: "Primeiro card inventado", source: "Agente A")
        _ = first.post(text: "Segundo card inventado", source: "Agente B")
        try corrupt(url)
        let original = try Data(contentsOf: url)

        let relaunched = TickerStore(storageURL: url)

        #expect(Set(relaunched.items.map(\.text)) == ["Primeiro card inventado", "Segundo card inventado"])
        let copies = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("ticker-board.unreadable-") }
        #expect(copies.count == 1)
        if let name = copies.first {
            #expect(try Data(contentsOf: root.appendingPathComponent(name)) == original)
        }
        #expect(relaunched.lastPersistenceError?.contains("1 card") == true)
    }

    @Test("A board with an archive keeps readable cards when one card is bad")
    func archivedBoardShape() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("ticker-board.json")
        let board: [String: Any] = [
            "items": [["id": 7]],
            "archivedItems": [] as [Any],
            "archivedRemoteFingerprints": [:] as [String: Any],
        ]
        let first = TickerStore(storageURL: url)
        _ = first.post(text: "Card que deve sobreviver", source: "Agente A")
        var saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [Any])
        saved.append(contentsOf: board["items"] as! [Any])
        let wrapped: [String: Any] = ["items": saved, "archivedItems": [] as [Any], "archivedRemoteFingerprints": [:] as [String: Any]]
        try JSONSerialization.data(withJSONObject: wrapped).write(to: url)

        let relaunched = TickerStore(storageURL: url)

        #expect(relaunched.items.map(\.text) == ["Card que deve sobreviver"])
        let copies = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("ticker-board.unreadable-") }
        #expect(copies.count == 1)
    }

    @Test("A clean board writes no unreadable copy")
    func cleanBoard() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("ticker-board.json")
        _ = TickerStore(storageURL: url).post(text: "Card limpo inventado", source: "Agente A")
        let relaunched = TickerStore(storageURL: url)
        #expect(relaunched.items.count == 1)
        let copies = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("ticker-board.unreadable-") }
        #expect(copies.isEmpty)
        #expect(relaunched.lastPersistenceError == nil)
    }
}
