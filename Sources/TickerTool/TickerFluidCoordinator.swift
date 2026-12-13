import AppKit
import MiniBoxCore
import SwiftUI

/// Bridges `TickerHUDController` to `FluidSceneCoordinator` for Modo Livre (`Faixa` + `Leitura` + `Lente`).
@MainActor
final class TickerFluidCoordinator {
    private static let stripOriginKey = "minibox.ticker.fluidStripOrigin"

    private weak var controller: TickerHUDController?
    private let defaults: UserDefaults
    let scene: FluidSceneCoordinator

    private var savedStripOrigin: CGPoint?
    private var readingItemID: UUID?
    private var activeLensKind: FluidLensKind?
    private var lensDockedInlineIDs: Set<UUID> = []

    init(controller: TickerHUDController, defaults: UserDefaults, scene: FluidSceneCoordinator) {
        self.controller = controller
        self.defaults = defaults
        self.scene = scene
        if let raw = defaults.string(forKey: Self.stripOriginKey) {
            savedStripOrigin = NSPointFromString(raw)
        }
    }

    var isVisible: Bool {
        scene.isVisible(.strip) || scene.isVisible(.reading)
    }

    var stripFrame: CGRect? {
        scene.frame(for: .strip)
    }

    var readingFrame: CGRect? {
        scene.frame(for: .reading)
    }

    var lensFrame: CGRect? {
        scene.frame(for: .lens)
    }

    func showStrip(userInitiated: Bool) {
        guard let controller, controller.place == .floating, NSApp != nil else { return }
        let visible = activeVisibleFrame()
        let size = FluidSpatialLayout.preferredSize(for: .strip, scale: controller.config.displayScale.metrics)
        let origin = savedStripOrigin ?? CGPoint(x: (visible.midX - size.width / 2).rounded(), y: (visible.maxY - size.height - 14).rounded())
        let target = FluidSpatialLayout.clamp(CGRect(origin: origin, size: size), to: visible)

        scene.upsert(
            role: .strip,
            targetFrame: target,
            focusPolicy: .passive,
            accessibilityTitle: "Radar — Faixa",
            isProtected: false,
            isManuallyPositioned: savedStripOrigin != nil,
            profile: userInitiated ? .reposition : .bloom,
            onManualMove: { [weak self] moved in
                self?.saveStripOrigin(moved.origin)
            },
            content: TickerFluidStripView(controller: controller)
        )
    }

    func openReading(for item: TickerItem) {
        guard let controller, controller.place == .floating, NSApp != nil else { return }
        if !scene.isVisible(.strip) {
            showStrip(userInitiated: true)
        }
        readingItemID = item.id

        let visible = activeVisibleFrame()
        let anchor = scene.frame(for: .strip) ?? CGRect(x: visible.midX - 220, y: visible.maxY - 64, width: 440, height: 50)
        let scale = controller.config.displayScale.metrics
        let readingSize = FluidSpatialLayout.preferredSize(for: .reading, scale: scale)
        let readingRect = FluidSpatialLayout.solveReadingFrame(anchor: anchor, preferredSize: readingSize, in: visible)

        let extracted = TickerFluidLensPayload.extract(from: item)
        let wantsLens = extracted != nil && !lensDockedInlineIDs.contains(item.id)
        let lensRect: CGRect? = wantsLens ? extracted.flatMap { payload in
            let lensSize = FluidSpatialLayout.preferredSize(for: .lens, lensKind: payload.kind, scale: scale)
            let occupied = scene.occupiedFrames(excluding: [.strip, .reading, .lens])
            return FluidSpatialLayout.solveLensFrame(
                reading: readingRect,
                anchor: anchor,
                preferredSize: lensSize,
                occupied: occupied,
                in: visible
            )
        } : nil

        let detachedKind = (lensRect != nil) ? extracted?.kind : nil
        activeLensKind = detachedKind

        let readingView = TickerFluidReadingView(
            controller: controller,
            itemID: item.id,
            detachedLensKind: detachedKind,
            canDetachLens: extracted != nil,
            onToggleLens: { [weak self] in
                self?.toggleLens(for: item)
            },
            onClose: { [weak controller] in
                controller?.closeDetail()
            }
        )

        scene.upsert(
            role: .reading,
            targetFrame: readingRect,
            bloomFrom: anchor,
            focusPolicy: .keyOnClick,
            accessibilityTitle: "Radar — Leitura",
            isProtected: controller.isProtected,
            profile: .bloom,
            onEscape: { [weak controller] in
                controller?.closeDetail()
            },
            onKeyDown: { [weak self] event in
                self?.handleReadingKeyDown(event) ?? false
            },
            onPerformKeyEquivalent: { [weak self] event in
                self?.handleReadingKeyEquivalent(event) ?? false
            },
            content: readingView
        )

        if let payload = extracted, let lensRect {
            let lensView = TickerFluidLensView(
                payload: payload,
                sourceLabel: item.source,
                displayScale: controller.config.displayScale,
                accent: controller.config.accentSwatch.color,
                onDockInline: { [weak self] in
                    self?.dockLensInline(for: item)
                }
            )
            scene.upsert(
                role: .lens,
                targetFrame: lensRect,
                bloomFrom: readingRect,
                focusPolicy: .keyOnDemand,
                accessibilityTitle: "Radar — \(payload.kind.title)",
                isProtected: false,
                profile: .bloom,
                onEscape: { [weak self] in
                    self?.dockLensInline(for: item)
                },
                content: lensView
            )
        } else {
            scene.dismiss(role: .lens, retractTo: readingRect)
        }
    }

    func closeReading(immediate: Bool = false) {
        let anchor = scene.frame(for: .strip)
        let readingAnchor = scene.frame(for: .reading) ?? anchor
        readingItemID = nil
        activeLensKind = nil
        scene.dismiss(role: .lens, retractTo: readingAnchor, immediate: immediate)
        scene.dismiss(role: .reading, retractTo: anchor, immediate: immediate)
    }

    func hideAll(immediate: Bool = true) {
        readingItemID = nil
        activeLensKind = nil
        scene.dismiss(role: .lens, immediate: immediate)
        scene.dismiss(role: .reading, immediate: immediate)
        scene.dismiss(role: .strip, immediate: immediate)
    }

    func resetPosition() {
        defaults.removeObject(forKey: Self.stripOriginKey)
        savedStripOrigin = nil
        if scene.isVisible(.strip) {
            showStrip(userInitiated: true)
            if let id = readingItemID, let item = controller?.store.items.first(where: { $0.id == id }) {
                openReading(for: item)
            }
        }
    }

    // MARK: - Lens Docking

    private func toggleLens(for item: TickerItem) {
        if activeLensKind != nil {
            dockLensInline(for: item)
        } else {
            lensDockedInlineIDs.remove(item.id)
            openReading(for: item)
        }
    }

    private func dockLensInline(for item: TickerItem) {
        lensDockedInlineIDs.insert(item.id)
        openReading(for: item)
    }

    // MARK: - Keyboard Triage (Preserving J/K/E/⌘Z when Leitura is key)

    private func handleReadingKeyEquivalent(_ event: NSEvent) -> Bool {
        guard let controller, let panel = scene.panel(for: .reading), panel.isKeyWindow,
              !(panel.firstResponder is NSTextView), !(panel.firstResponder is NSTextField) else { return false }
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers == "z" {
            return controller.undoArchive()
        }
        return false
    }

    private func handleReadingKeyDown(_ event: NSEvent) -> Bool {
        guard let controller, let panel = scene.panel(for: .reading), panel.isKeyWindow,
              !(panel.firstResponder is NSTextView), !(panel.firstResponder is NSTextField),
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "j", "\u{f701}":
            controller.moveSelection(by: 1)
            return true
        case "k", "\u{f700}":
            controller.moveSelection(by: -1)
            return true
        case "e", "\u{7f}", "\u{8}", "\u{f728}":
            if let item = controller.store.items.first(where: { $0.id == controller.state.selectedItemID }) {
                if !event.isARepeat { controller.archiveItem(item) }
                return true
            }
            return false
        default:
            return false
        }
    }

    // MARK: - Helpers

    private func saveStripOrigin(_ origin: CGPoint) {
        savedStripOrigin = origin
        defaults.set(NSStringFromPoint(origin), forKey: Self.stripOriginKey)
    }

    private func activeVisibleFrame() -> CGRect {
        guard NSApp != nil else { return CGRect(x: 0, y: 0, width: 1440, height: 900) }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
}
