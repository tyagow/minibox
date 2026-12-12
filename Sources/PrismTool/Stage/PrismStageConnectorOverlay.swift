import AppKit
import SwiftUI

// MARK: - Observable Connector State

/// Live state for the luminous Bézier tethers drawn beneath the Stage cards.
@MainActor
@Observable
final class PrismStageConnectorModel {
    var connectors: [PrismStageConnectorSpec] = []
    /// Target card frames (screen coordinates, AppKit y-up).
    var frames: [PrismStagePanelRole: CGRect] = [:]
    /// Overlay window frame (screen coordinates).
    var overlayFrame: CGRect = .zero
    var highlightedRole: PrismStagePanelRole?
    var narratedRole: PrismStagePanelRole?
    var reduceMotion: Bool = false
    var isVisible: Bool = true
    private(set) var isMorphingActive: Bool = false

    private var fromFrames: [PrismStagePanelRole: CGRect] = [:]
    private var morphStart: Date?
    private var morphClearTask: Task<Void, Never>?
    private let morphDuration: Double = PrismStageMetrics.morphDuration

    /// Only drive 30Hz animation ticks while morphing, hovering a card, or actively narrating — 0% CPU at rest.
    var shouldAnimatePulses: Bool {
        isVisible && !reduceMotion && (isMorphingActive || highlightedRole != nil || narratedRole != nil)
    }

    /// Smoothly morphs every tether toward new target frames over 0.34s (ease-in-out).
    func morph(to newFrames: [PrismStagePanelRole: CGRect], connectors newConnectors: [PrismStageConnectorSpec], animated: Bool) {
        morphClearTask?.cancel()
        morphClearTask = nil
        if animated && !reduceMotion {
            fromFrames = displayedFrames(at: Date())
            morphStart = Date()
            isMorphingActive = true
            let waitMs = Int((morphDuration + 0.06) * 1000)
            morphClearTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(waitMs))
                guard !Task.isCancelled, let self else { return }
                self.morphStart = nil
                self.fromFrames = [:]
                self.isMorphingActive = false
            }
        } else {
            morphStart = nil
            fromFrames = [:]
            isMorphingActive = false
        }
        frames = newFrames
        connectors = newConnectors
    }

    /// Live drag update — no interpolation, tethers stick to the card under the cursor.
    func setLiveFrame(_ frame: CGRect, for role: PrismStagePanelRole) {
        if morphStart != nil {
            fromFrames = displayedFrames(at: Date())
            fromFrames[role] = frame
        }
        frames[role] = frame
    }

    func isMorphing(at date: Date) -> Bool {
        guard let start = morphStart else { return false }
        return date.timeIntervalSince(start) < morphDuration
    }

    func displayedFrames(at date: Date) -> [PrismStagePanelRole: CGRect] {
        guard let start = morphStart else { return frames }
        let raw = date.timeIntervalSince(start) / morphDuration
        guard raw < 1 else { return frames }
        let p = CGFloat(raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2)
        var result = frames
        for (role, target) in frames {
            guard let origin = fromFrames[role] else { continue }
            result[role] = CGRect(
                x: origin.minX + (target.minX - origin.minX) * p,
                y: origin.minY + (target.minY - origin.minY) * p,
                width: origin.width + (target.width - origin.width) * p,
                height: origin.height + (target.height - origin.height) * p
            )
        }
        return result
    }
}

// MARK: - Render Snapshot

private struct PrismConnectorRenderItem {
    let curve: PrismStageConnectorCurve
    let emphasis: Double
    let phaseOffset: Double
}

// MARK: - Overlay View

struct PrismStageConnectorOverlayView: View {
    let model: PrismStageConnectorModel

    private static let accent = Color(red: 0.36, green: 0.44, blue: 0.96)
    private static let accentWarm = Color(red: 0.62, green: 0.50, blue: 1.0)
    private static let accentCool = Color(red: 0.38, green: 0.82, blue: 1.0)
    private static let pulsePeriod: Double = 2.6

    var body: some View {
        let animatePulses = model.shouldAnimatePulses
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animatePulses)) { timeline in
            let items = renderItems(at: timeline.date)
            let time = timeline.date.timeIntervalSinceReferenceDate
            let showPulses = animatePulses
            Canvas { context, _ in
                Self.draw(items: items, time: time, showPulses: showPulses, in: &context)
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private func renderItems(at date: Date) -> [PrismConnectorRenderItem] {
        let frames = model.displayedFrames(at: date)
        let overlay = model.overlayFrame
        let focus = model.highlightedRole ?? model.narratedRole
        return model.connectors.enumerated().compactMap { index, spec in
            guard let a = frames[spec.from], let b = frames[spec.to] else { return nil }
            let screenCurve = PrismStageConnectorRouter.curve(from: a, to: b, style: spec.style)
            func local(_ p: CGPoint) -> CGPoint {
                CGPoint(x: p.x - overlay.minX, y: overlay.maxY - p.y)
            }
            let curve = PrismStageConnectorCurve(
                start: local(screenCurve.start),
                control1: local(screenCurve.control1),
                control2: local(screenCurve.control2),
                end: local(screenCurve.end)
            )
            let emphasis: Double
            if let focus {
                emphasis = spec.involves(focus) ? 0.85 : 0.18
            } else {
                emphasis = 0.30
            }
            return PrismConnectorRenderItem(curve: curve, emphasis: emphasis, phaseOffset: Double(index) * 0.23)
        }
    }

    private static func draw(items: [PrismConnectorRenderItem], time: Double, showPulses: Bool, in context: inout GraphicsContext) {
        for item in items {
            let c = item.curve
            var path = Path()
            path.move(to: c.start)
            path.addCurve(to: c.end, control1: c.control1, control2: c.control2)
            let e = item.emphasis

            // Whisper-fine architectural optical filament: subtle at rest, luminous on focus/morph.
            context.stroke(path, with: .color(accent.opacity(0.05 * e)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            context.stroke(path, with: .color(accent.opacity(0.14 * e)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            context.stroke(
                path,
                with: .linearGradient(
                    Gradient(colors: [
                        accentWarm.opacity(0.72 * e),
                        Color.white.opacity(0.54 * e),
                        accentCool.opacity(0.72 * e)
                    ]),
                    startPoint: c.start,
                    endPoint: c.end
                ),
                style: StrokeStyle(lineWidth: 0.9, lineCap: .round)
            )

            // Crisp anchor pins where tethers meet the glass edge.
            for point in [c.start, c.end] {
                let halo = CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9)
                context.stroke(Path(ellipseIn: halo), with: .color(accent.opacity(0.40 * e)), lineWidth: 0.85)
                let core = CGRect(x: point.x - 2.0, y: point.y - 2.0, width: 4.0, height: 4.0)
                context.fill(Path(ellipseIn: core), with: .color(Color.white.opacity(0.84 * e)))
            }

            // Traveling light pulses flowing from source → target.
            guard showPulses else { continue }
            for k in 0..<2 {
                let raw = time / pulsePeriod + Double(k) * 0.5 + item.phaseOffset
                let t = raw - floor(raw)
                let fade = sin(Double.pi * t)
                let p = c.point(at: CGFloat(t))
                let glow = CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)
                context.fill(
                    Path(ellipseIn: glow),
                    with: .radialGradient(
                        Gradient(colors: [accentCool.opacity(0.38 * fade * e), accentCool.opacity(0)]),
                        center: p,
                        startRadius: 0,
                        endRadius: 9
                    )
                )
                let core = CGRect(x: p.x - 2.2, y: p.y - 2.2, width: 4.4, height: 4.4)
                context.fill(Path(ellipseIn: core), with: .color(Color.white.opacity(0.92 * fade * e)))
            }
        }
    }
}

// MARK: - Overlay Window Controller

/// Full-screen, click-through, transparent panel ordered just below the Stage cards.
@MainActor
final class PrismStageConnectorOverlayController {
    let model = PrismStageConnectorModel()
    private var panel: NSPanel?

    var isShown: Bool { panel?.isVisible == true }

    func show(on screen: NSScreen, below stageWindows: [NSWindow], animated: Bool) {
        let frame = screen.frame
        let overlay: NSPanel
        if let existing = panel {
            overlay = existing
        } else {
            // minibox-audit:ignore APPKIT-004 -- Click-through connector overlay follows the Stage display
            overlay = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            overlay.isOpaque = false
            overlay.backgroundColor = .clear
            overlay.hasShadow = false
            overlay.ignoresMouseEvents = true
            overlay.hidesOnDeactivate = false
            overlay.isReleasedWhenClosed = false
            overlay.isFloatingPanel = false
            // Strictly one WindowServer layer below `.floating` so connectors can NEVER paint over Stage cards.
            overlay.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
            overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            overlay.animationBehavior = .none
            let host = NSHostingView(rootView: PrismStageConnectorOverlayView(model: model))
            host.frame = NSRect(origin: .zero, size: frame.size)
            host.autoresizingMask = [.width, .height]
            overlay.contentView = host
            panel = overlay
        }
        overlay.setFrame(frame, display: false)
        model.overlayFrame = frame
        model.isVisible = true

        overlay.alphaValue = animated ? 0 : 1
        overlay.orderFront(nil)
        orderBelow(stageWindows)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.32
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                overlay.animator().alphaValue = 1
            }
        }
    }

    /// Keeps the overlay aligned with the active display whenever the Stage moves across monitors.
    func syncScreen(_ screen: NSScreen) {
        let frame = screen.frame
        if model.overlayFrame != frame {
            model.overlayFrame = frame
            panel?.setFrame(frame, display: false)
        }
    }

    /// Re-orders the overlay just beneath the back-most Stage card (keeps cards always on top).
    /// Uses `NSWindow.windowNumbers(options:)` because `NSApp.orderedWindows` omits `NSPanel`s.
    func orderBelow(_ stageWindows: [NSWindow]) {
        guard let panel, model.isVisible else { return }
        let stageNumbers = Set(stageWindows.map(\.windowNumber))
        guard !stageNumbers.isEmpty else { return }

        if let numbers = NSWindow.windowNumbers(options: []) {
            if let backmostNumber = numbers.last(where: { stageNumbers.contains($0.intValue) })?.intValue {
                panel.order(.below, relativeTo: backmostNumber)
                return
            }
        }
        if let fallback = stageWindows.last {
            panel.order(.below, relativeTo: fallback.windowNumber)
        }
    }

    func hide(animated: Bool) {
        guard let panel else { return }
        model.isVisible = false
        guard animated else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.model.isVisible == false else { return }
                self.panel?.orderOut(nil)
            }
        })
    }

    func close() {
        model.isVisible = false
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}
