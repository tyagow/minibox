import Foundation
import MiniBoxCore
import SwiftUI

@MainActor
public final class DiskSweepMiniApp: MiniApp {
    public static let openActionID = "disk-sweep.open"
    public static let cleanSafeActionID = "disk-sweep.clean-safe"
    public static let openSystemActionID = "disk-sweep.system"

    public let id = "disk-sweep"
    public let name = "Saúde do Mac"
    public let tagline = "Monitora CPU, RAM, swap, simuladores e disco; limpa caches e builds inativos e envia relatórios no Radar."
    public let symbolName = "internaldrive"
    public let accentColor = MiniBoxTheme.signalGreen
    public let category: MiniAppCategory = .system
    public let defaultHotkey: HotkeyDescriptor? = nil

    public let store: DiskSweepStore

    /// Wired by the host shell (`MiniBoxAppMain`) to open/focus the standalone Saúde do Mac window.
    public var onOpenMainWindow: (@MainActor () -> Void)?

    /// Wired by the host shell (`MiniBoxAppMain`) to post reports/alerts into Veto Radar.
    public var onPostRadarReport: (@MainActor (DiskSweepRadarReport) -> Void)? {
        get { store.onPostRadarReport }
        set { store.onPostRadarReport = newValue }
    }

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
                title: "Saúde do Mac e Limpar Disco",
                symbolName: symbolName
            ) { [weak self] in
                self?.openWindow(tab: .disk)
            },
            MiniAppMenuAction(
                id: Self.openSystemActionID,
                title: "Monitor M4 (CPU, Swap e Simuladores)",
                symbolName: "cpu"
            ) { [weak self] in
                self?.openWindow(tab: .system)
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

    public func openWindow(tab: MacHealthTab? = nil) {
        if let tab {
            store.activeTab = tab
        }
        onOpenMainWindow?()
        triggerPrimaryAction()
    }

    public func startBackgroundMonitor() {
        store.startSchedulerIfNeeded()
    }

    public func triggerPrimaryAction() {
        store.refreshVolume()
        store.refreshPulse()
        if store.results.isEmpty && !store.isScanning {
            store.scan()
        }
    }

    public func makeMainView() -> AnyView? {
        AnyView(DiskSweepMainView(store: store).miniBoxDisplay())
    }

    // MARK: - MCP (Read-Only Disk & M4 Health Status)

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

        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "mac_health",
                ownerAppID: "disk-sweep",
                description: "Returns live macOS CPU load, RAM/Swap pressure, thermal state, booted iOS Simulators, active Swift builds, and top resource-consuming process groups (read-only).",
                inputSchemaJSON: #"{"type":"object","properties":{}}"#
            ) { _ in
                let pulse = await Task.detached(priority: .utility) {
                    MacSystemPulseCollector.capture()
                }.value
                store.systemPulse = pulse
                store.refreshVolume()
                let report = DiskSweepReportBuilder.healthSnapshotReport(
                    volume: store.volume,
                    results: store.results,
                    pulse: pulse,
                    lowDiskThresholdGB: store.lowDiskThresholdGB,
                    isAlert: pulse.health == .critical
                )
                return (report.markdown, false)
            }
        )
    }
}
