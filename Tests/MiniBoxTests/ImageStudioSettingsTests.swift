import SwiftUI
import Testing
@testable import MiniBoxApp
import MiniBoxCore

@MainActor
struct ImageStudioSettingsTests {
    @Test func search() {
        let desk = SettingsDesk()
        #expect(SettingEntry.imageStudioID == "ai-image")
        for query in ["ai-image", "higgsfield", "gemini", "nano banana", "estúdio de imagem", "imagem", "soul"] {
            let found = desk.navigation.results(query)
            #expect(found.contains { $0.id == SettingEntry.imageStudioID && $0.pane == .ai })
        }
    }

    @Test func dedicatedCredentials() {
        let desk = SettingsDesk()
        let store = MiniBoxImageProviderStore(defaults: desk.defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                              environmentProvider: { [:] })
        store.setGeminiAPIKey(" sample ")
        store.setHiggsfieldCredentials(keyID: "id", keySecret: "secret")
        #expect(store.resolveCredentials(for: .gemini) == .apiKey("sample"))
        #expect(store.resolveCredentials(for: .higgsfield) == .higgsfield(keyID: "id", keySecret: "secret"))
        store.clearCredentials(for: .gemini)
        store.clearCredentials(for: .higgsfield)
        #expect(!store.isConfigured(.gemini))
        #expect(!store.isConfigured(.higgsfield))
    }

    private struct Response: MiniBoxImageHTTPTransport {
        let code: Int
        let check: ImageConnectionCheck

        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let state = await check.state
            #expect(state == .testing)
            return (Data(), HTTPURLResponse(url: try #require(request.url), statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func connection() async {
        let desk = SettingsDesk()
        let store = MiniBoxImageProviderStore(defaults: desk.defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                              environmentProvider: { [:] })
        store.setGeminiAPIKey("sample")
        store.setHiggsfieldCredentials(keyID: "id", keySecret: "secret")
        let check = ImageConnectionCheck()
        #expect(check.state == .idle)
        await check.test(.gemini, engine: .init(store: store, transport: Response(code: 200, check: check)))
        #expect(check.state == .success)
        await check.test(.higgsfield, engine: .init(store: store, transport: Response(code: 401, check: check)))
        #expect(check.state == .failure("Credenciais inválidas ou sem permissão."))
    }
}

extension SettingsPreviewTests {
    @Test func replay() async throws {
        let desk = SettingsDesk()
        desk.navigation.open(.snapshot)
        for scale in [1.0, 1.25, 1.44] {
            let view = SettingsHome(navigation: desk.navigation).environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale))
            try await SurfacePreviewTests.write(view, NSSize(width: 900, height: 980), "replay-\(scale)")
        }
    }

    @Test func imageStudio() async throws {
        let desk = SettingsDesk()
        desk.context.jobs.vault.setSavedKey("preview", for: .gemini)
        desk.navigation.query = "nano banana"
        for scale in [1.0, 1.25, 1.44] {
            let view = SettingsHome(navigation: desk.navigation).environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale))
            try await SurfacePreviewTests.write(view, NSSize(width: 900, height: 1100), "studio-\(scale)")
        }
    }
}
