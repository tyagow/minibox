import AppKit
import MiniBoxCatalog
import MiniBoxCore
import PrismTool
import TickerTool

/// Thin alias forwarding to `MiniBoxCatalog` so all mini-apps live in one testable catalog module.
@MainActor
enum AppRegistration {
    static func registerAll(into registry: MiniAppRegistry) {
        MiniBoxCatalog.registerAll(into: registry)
        guard NSApp != nil else { return }
        if let ticker = registry.app(withID: "ticker") as? TickerMiniApp,
           let prism = registry.app(withID: "prism") as? PrismMiniApp {
            MiniBoxUnifiedSurfaceBus.shared.connect(
                ticker,
                isBridgeEnabled: { [weak registry] in registry?.isEnabled("ticker") ?? false },
                isPrismEnabled: { [weak registry] in registry?.isEnabled("prism") ?? false },
                reveal: { [weak registry, weak prism] in
                    guard registry?.isEnabled("prism") == true else { return }
                    prism?.revealTickerDrawer()
                }
            )
        }
        MiniBoxContextVault.shared.refresh(workspaces: PrismWorkspaceStore.shared.savedProjects.map(\.path))
    }
}
