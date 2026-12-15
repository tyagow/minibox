import DiskSweepTool
import MiniBoxCore
import PrismTool
import SnapShotTool
import TickerTool

/// Single registration point for all built-in and community mini-apps hosted inside MiniBox.
///
/// To add a new mini-app:
/// 1. Run `./scripts/new-miniapp.sh YourTool --category developer --tagline "What it does"`
/// 2. Add the new target to `Package.swift` and to `MiniBoxCatalog`'s dependencies.
/// 3. Import it and register one line below — MiniBox automatically wires its Menu Bar item,
///    Launcher Hub sidebar entry, Global Hotkey, URL scheme (`minibox://run/<id>`),
///    Settings tab, and CI contract tests.
@MainActor
public enum MiniBoxCatalog {
    public static func registerAll(into registry: MiniAppRegistry) {
        registry.register(SnapShotMiniApp())
        registry.register(PrismMiniApp())
        registry.register(TickerMiniApp())
        registry.register(DiskSweepMiniApp())
    }
}
