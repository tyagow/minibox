import MiniBoxCore
import PrismTool
import SwiftUI
import TickerTool

extension MiniBoxCatalog {
    /// What the dot at the edge of the screen can start. Only apps that are on appear.
    /// Titles and shortcuts here, in the menu and in the settings point at the same action ids.
    public static func centerActions(in registry: MiniAppRegistry) -> [MiniBoxCenterAction] {
        let chat = Color(red: 0.73, green: 0.67, blue: 1)
        let radar = registry.app(withID: "ticker") as? TickerMiniApp
        let waiting = radar?.store.pendingActionItems.count ?? 0
        let copied = PrismMiniApp.hasCopiedText
        let specs: [(app: String, id: String, title: String, detail: String, key: Character, symbol: String, color: Color)] = [
            ("ticker", "ticker", "Radar", waiting == 0 ? "Nada espera por você" : "Esperam a sua resposta: \(waiting)", "r",
             "dot.radiowaves.left.and.right", Color(red: 1, green: 0.54, blue: 0.39)),
            ("prism", "prism", "Chat vazio", "Não lê nada do seu Mac", "c", "bubble.left.fill", chat),
            ("prism", PrismMiniApp.anonymousActionID, "Chat anônimo", "Some quando você fecha", "a",
             "theatermasks.fill", Color(red: 0.46, green: 0.77, blue: 1)),
            ("prism", PrismMiniApp.diagramActionID, "Diagrama", copied ? "Desenha o que você copiou" : "Nada copiado. Você escreve", "d",
             "point.3.connected.trianglepath.dotted", Color(red: 0.95, green: 0.62, blue: 0.86)),
            ("prism", PrismMiniApp.voiceChatActionID, "Voz", copied ? "Fale sobre o que você copiou" : "Fale o que quiser", "v",
             "mic.fill", Color(red: 1, green: 0.80, blue: 0.38)),
            ("prism", PrismMiniApp.selectionActionID, "Explicar a seleção", "Lê o texto marcado na tela", "e",
             "text.viewfinder", Color(red: 0.42, green: 0.88, blue: 0.74)),
            ("snapshot", "snapshot", "Capturar a tela", "Marque uma área", "s",
             "camera.viewfinder", Color(red: 0.45, green: 0.80, blue: 0.91))
        ]
        return specs.compactMap { spec in
            guard registry.isEnabled(spec.app), let app = registry.app(withID: spec.app) else { return nil }
            let isPrimary = spec.id == spec.app
            let extra = app.additionalShortcuts.first { $0.id == spec.id }
            guard isPrimary || extra != nil else { return nil }
            let hotkey = isPrimary ? registry.hotkey(for: app) : extra.flatMap { registry.hotkey(for: $0) }
            return MiniBoxCenterAction(
                id: spec.id, title: spec.title, detail: spec.detail, key: spec.key, symbol: spec.symbol, color: spec.color,
                shortcut: hotkey?.displayString ?? "", badge: spec.id == "ticker" ? waiting : 0
            ) { [weak registry, weak radar] in
                if spec.id == "ticker" { radar?.hudController.openForReading() }
                else if isPrimary { registry?.launch(spec.id) } else { registry?.runShortcutAction(spec.id) }
            }
        }
    }
}
