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
            let hud = ticker.hudController
            MiniBoxHandoff.shared.onTriggerGlobalVoice = { [weak registry, weak hud] in
                guard registry?.isEnabled("ticker") == true, let hud else { return false }
                hud.startVoice()
                return true
            }
            hud.routeCommand = { [weak hud, weak prism, weak registry] text, item, generation in
                guard let hud, registry?.isEnabled("ticker") == true else { return }
                let route = await MiniBoxCapsuleIntentRouter.route(utterance: text, activePendingItem: item,
                                                                   appContext: MiniBoxAppContextStore.shared.currentSnapshot)
                guard registry?.isEnabled("ticker") == true else { return }
                switch route {
                // A question always reaches Prism. Only commands that change Ticker need the same item on screen.
                case let .askPrism(prompt, mode, workspace, preferPi):
                    guard registry?.isEnabled("prism") == true, let prism else {
                        hud.returnCommand(text, reason: "Ative o Prism nos Ajustes do MiniBox")
                        return
                    }
                    prism.openQuickChat(initialPrompt: prompt, mode: mode, workspacePath: workspace,
                                        preferPiFullPower: preferPi, autoRun: false)
                case _ where !hud.canApplyCommand(generation):
                    hud.returnCommand(text, reason: "O item aberto mudou. Confira e envie de novo")
                case let .applyPreset(preset):
                    hud.applySurfacePreset(preset)
                case .maximizeHUD:
                    if !hud.isMaximized { hud.toggleMaximize() }
                case let .switchSplashTier(tier):
                    await switchSplashTier(tier)
                case let .applyHUDControl(plan, _):
                    hud.applyCommand(plan)
                case let .confirmCardReply(id, _, _, _, actionID, _, _, note):
                    if let item, item.id == id { hud.prepareReply(item, actionID: actionID, note: note) }
                }
            }
            MiniBoxUnifiedSurfaceBus.shared.connect(
                ticker, snippets: prism,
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

    static func switchSplashTier(_ tier: MiniBoxSplashTier) async {
        // The shared state awaits the manager's ensureTier and keeps Prism in sync.
        let splash = MiniBoxSplashTierState.shared
        guard splash.switchingTo == nil else { return }
        ToastHUD.shared.show(title: "Ativando \(tier.displayName)…", symbolName: "cpu")
        if await splash.switchTo(tier) {
            ToastHUD.shared.show(title: "\(tier.displayName) ativo")
        } else {
            ToastHUD.shared.show(title: splash.statusMessage ?? "Splash indisponível",
                                 symbolName: "exclamationmark.triangle", accent: .orange)
        }
    }
}
