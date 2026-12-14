import Foundation
import MiniBoxCore
import SwiftUI

@MainActor
public final class DiskSweepMiniApp: MiniApp {
    public static let openActionID = "disk-sweep.open"
    public static let cleanSafeActionID = "disk-sweep.clean-safe"

    public let id = "disk-sweep"
    public let name = "Limpar Disco"
    public let tagline = "Monitora espaço em disco, limpa caches seguros e mantém o Mac leve automaticamente."
    public let symbolName = "internaldrive"
    public let accentColor = MiniBoxTheme.signalGreen
    public let category: MiniAppCategory = .system
    public let defaultHotkey: HotkeyDescriptor? = nil

    public let store: DiskSweepStore

    /// Wired by the host shell (`MiniBoxAppMain`) to open/focus the standalone DiskSweep window.
    public var onOpenMainWindow: (@MainActor () -> Void)?

    public init(store: DiskSweepStore = .shared, registerMCPTools: Bool = true) {
        self.store = store
        if registerMCPTools {
            Self.registerMCPTools(store: store)
        }
    }

    public var menuActions: [MiniAppMenuAction] {
        [
            MiniAppMenuAction(
                id: Self.openActionID,
                title: "Limpar disco",
                symbolName: symbolName
            ) { [weak self] in
                self?.openWindow()
            },
            MiniAppMenuAction(
                id: Self.cleanSafeActionID,
                title: "Limpar caches seguros agora",
                symbolName: "sparkles"
            ) { [weak self] in
                self?.store.cleanSafeNow(mode: .manual)
            }
        ]
    }

    public func openWindow() {
        onOpenMainWindow?()
        triggerPrimaryAction()
    }

    public func startBackgroundMonitor() {
        store.startSchedulerIfNeeded()
    }

    public func triggerPrimaryAction() {
        store.refreshVolume()
        if store.results.isEmpty && !store.isScanning {
            store.scan()
        }
    }

    public func makeMainView() -> AnyView? {
        AnyView(DiskSweepMainView(store: store).miniBoxDisplay())
    }

    // MARK: - MCP (Read-Only Disk Status)

    private static func registerMCPTools(store: DiskSweepStore) {
        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "disk_status",
                ownerAppID: "disk-sweep",
                description: "Returns macOS disk capacity, available free space, auto-clean status, and last scanned reclaimable cache breakdown (read-only).",
                inputSchemaJSON: #"{"type":"object","properties":{"rescan":{"type":"boolean","description":"When true, scans safe cache targets before returning."}}}"#
            ) { argsJSON in
                let args = MiniBoxMCPRegistry.decodeArguments(argsJSON)
                let shouldRescan = (args["rescan"] as? Bool) ?? false
                store.refreshVolume()

                let results: [DiskSweepTargetResult]
                if shouldRescan || store.results.isEmpty {
                    let scanner = DiskSweepScanner()
                    results = await Task.detached(priority: .utility) {
                        await scanner.scanAll(targets: DiskSweepCatalog.defaultTargets)
                    }.value
                    store.results = results
                    store.lastScanAt = Date()
                } else {
                    results = store.results
                }

                let vol = store.volume
                var lines: [String] = [
                    "Disk Volume: \(DiskSweepFormatter.bytes(vol.availableBytes)) free of \(DiskSweepFormatter.bytes(vol.totalBytes)) (\(Int((vol.usedFraction * 100).rounded()))% used)",
                    "Health: \(vol.health(thresholdGB: store.lowDiskThresholdGB).label)",
                    "Auto-Clean: \(store.autoCleanEnabled ? "ON (\(store.schedule.title), threshold \(store.lowDiskThresholdGB) GB)" : "OFF")",
                    "Safe Reclaimable: \(DiskSweepFormatter.bytes(store.safeReclaimableBytes))",
                    "",
                    "Breakdown:"
                ]
                for item in results where item.totalBytes > 0 {
                    lines.append("- [\(item.target.safety.rawValue)] \(item.target.title): \(DiskSweepFormatter.bytes(item.totalBytes)) (\(item.itemCount) items)")
                }
                return (lines.joined(separator: "\n"), false)
            }
        )
    }
}
