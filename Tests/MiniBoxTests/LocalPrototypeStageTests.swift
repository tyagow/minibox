import Foundation
import MiniBoxCore
import Testing

struct LocalPrototypeStageTests {
    private typealias Detector = MiniBoxLocalPrototypeDetector

    @Test func explicitLoopbackOnly() throws {
        for raw in ["http://127.0.0.1:8794/", "http://localhost:3000/proto", "https://[::1]:65535/"] {
            let url = try #require(URL(string: raw))
            #expect(Detector.isAllowedLoopbackPrototypeURL(url))
        }
        for raw in [
            "https://example.com", "http://127.0.0.1.evil.com:8794/", "http://10.0.0.5:8794/",
            "http://192.168.1.2:8794/", "http://100.64.0.1:8794/", "http://0.0.0.0:8794/",
            "http://[::ffff:127.0.0.1]:8794/", "http://:8794/", "http://%6cocalhost:8794/",
            "file:///etc/passwd", "javascript:alert(1)", "http://user:pass@127.0.0.1:8794/",
            "http://127.0.0.1:4789/health", "http://localhost:1023/", "http://localhost/",
            "http://localhost:65536/"
        ] {
            let url = try #require(URL(string: raw))
            #expect(!Detector.isAllowedLoopbackPrototypeURL(url), "\(raw)")
        }
        #expect(Detector.extractLinks(urlString: "http://localhost:3000", details: "http://localhost:4789",
                                      fullContent: nil, excludedPorts: [3000]).isEmpty)
    }

    @Test func originIncludesSchemeHostAndPort() throws {
        let origin = "http://127.0.0.1:8794"
        let route = try #require(URL(string: origin + "/linhas?tab=1#detalhes"))
        #expect(Detector.isSameLoopbackOrigin(route, allowedOrigin: origin))
        for raw in ["http://127.0.0.1:8795/", "http://example.com:8794/", "http://localhost:8794/",
                    "https://127.0.0.1:8794/", "file:///tmp/index.html"] {
            let url = try #require(URL(string: raw))
            #expect(!Detector.isSameLoopbackOrigin(url, allowedOrigin: origin))
        }
    }

    @Test func extractsDecisionRoutesInOrder() {
        let root = "http://127.0.0.1:8794"
        let decision = Detector.extractLinks(urlString: nil, details: "Abra: http://127.0.0.1:8794/", fullContent: nil)
        #expect(decision.first?.id == root + "/")
        #expect(decision.first?.originKey == root)
        #expect(decision.first?.label == "Protótipo")

        let links = Detector.extractLinks(
            urlString: root, details: "[As Linhas](\(root)/linhas) [Início](\(root)/)",
            fullContent: "Grade: \(root)/grid\n\(root)/linhas \(root)/lado-a.html. https://example.com"
        )
        #expect(links.map(\.id) == [root + "/", root + "/linhas", root + "/grid", root + "/lado-a.html"])
        #expect(links.map(\.label) == ["Início", "As Linhas", "Grade", "lado a"])
        let many = (1...10).map { "\(root)/\($0)" }.joined(separator: " ")
        #expect(Detector.extractLinks(urlString: nil, details: many, fullContent: nil).count == 8)
    }

    @MainActor @Test func stageAcceptsInitialVariantAndActions() {
        let links = Detector.extractLinks(urlString: "http://localhost:3000/", details: "http://localhost:3000/b", fullContent: nil)
        _ = MiniBoxLocalPrototypeStageView(links: links, initialURL: links.last?.url,
                                           onOpenExternal: { _ in }, onToggleTheater: {})
    }
}
