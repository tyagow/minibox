import Foundation
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import SnapShotTool

@MainActor @Suite("Visual craft final polish")
struct VisualCraftFinalPolishTests {
    // MARK: #5 Good news never looks like danger

    @Test("Healthy statuses are recognized, any case or accent")
    func healthyStatuses() {
        for status in ["sem erros", "Sem Erros", "sem mudança", "sem mudanca", "SEM MUDANÇA", "ok", "OK.", "aprovado",
                       "passou", "estável", "Estavel", "clean", "pass", "  sem erros  ", "ok · 184 ms"] {
            #expect(MiniBoxCanvasStatusTone.isHealthy(status), "\(status) should read as healthy")
        }
    }

    @Test("Real problems still read as danger")
    func problemStatuses() {
        for status in ["falhou", "3 erros", "erro", "regressão", "bloqueado", "", "okay falhou"] {
            #expect(!MiniBoxCanvasStatusTone.isHealthy(status), "\(status) should not read as healthy")
        }
        #expect(MiniBoxCanvasStatusTone.isDanger(isException: true, status: "falhou"))
        #expect(!MiniBoxCanvasStatusTone.isDanger(isException: false, status: "falhou"))
    }

    @Test("A flagged row with good news is not drawn destructive")
    func flaggedHealthyRowIsCalm() {
        #expect(!MiniBoxCanvasStatusTone.isDanger(isException: true, status: "sem erros"))
        #expect(!MiniBoxCanvasStatusTone.isDanger(isException: true, status: "sem mudança"))
        #expect(!MiniBoxCanvasStatusTone.isDanger(isException: true, status: "Passou"))
    }

    // MARK: #4 PT-BR model chip

    @Test("Tier labels are PT-BR, wire values unchanged")
    func tierLabels() {
        #expect(MiniBoxSplashTier.fast.tierName == "Rápida")
        #expect(MiniBoxSplashTier.deep.tierName == "Profunda")
        #expect(MiniBoxSplashTier.fast.shortBadge.contains("Rápida"))
        #expect(MiniBoxSplashTier.deep.shortBadge.contains("Profunda"))
        #expect(!MiniBoxSplashTier.fast.shortBadge.contains("Fast"))
        #expect(MiniBoxSplashTier.fast.rawValue == "fast")
        #expect(MiniBoxSplashTier.deep.rawValue == "deep")
    }

    @Test("Effort labels are PT-BR, raw values unchanged")
    func effortLabels() throws {
        let expected: [MiniBoxAIEffort: String] = [.off: "Desligado", .low: "Baixo", .medium: "Médio", .high: "Alto", .xhigh: "Máximo"]
        for (effort, label) in expected { #expect(effort.label == label) }
        #expect(MiniBoxAIEffort.allCases.map(\.rawValue) == ["off", "low", "medium", "high", "xhigh"])
        // Persistence still round-trips through the raw value.
        let data = try JSONEncoder().encode(MiniBoxAIEffort.xhigh)
        #expect(String(data: data, encoding: .utf8) == "\"xhigh\"")
        #expect(try JSONDecoder().decode(MiniBoxAIEffort.self, from: data) == .xhigh)
    }

    // MARK: #9 Rail icon weight

    @Test("Chat rests as an outline and fills only when selected")
    func railIconWeight() {
        #expect(MainPlace.chat.railSymbol(isOn: false) == "bubble.left")
        #expect(MainPlace.chat.railSymbol(isOn: true) == "bubble.left.fill")
        for place in [MainPlace.radar, .snapshot, .settings] {
            #expect(place.railSymbol(isOn: false) == place.symbol)
            #expect(place.railSymbol(isOn: true) == place.symbol)
            #expect(!place.railSymbol(isOn: false).hasSuffix(".fill"))
        }
    }

    // MARK: #16 Settings header

    @Test("Settings header repeats no status while browsing")
    func settingsHeader() {
        #expect(SettingsHome.headline(nil) == nil)
        #expect(SettingsHome.headline([]) == "Nenhum resultado")
    }
}
